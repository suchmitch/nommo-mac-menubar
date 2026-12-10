// Quiet mode: the Nommo's own volume only goes down to about -28 dB, so the lowest macOS
// volume step is still loud. While the Nommo is the current sound output, this taps all
// system audio (Core Audio process tap, macOS 14.4+), mutes the original, and plays it to the
// Nommo turned down by `reductionDB`. With any other output selected, nothing is touched.
import CoreAudio
import Foundation

final class QuietMode: ObservableObject {
    @Published var enabled: Bool { didSet { save(); update() } }
    @Published var reductionDB: Double { didSet { save(); setGain() } }
    @Published private(set) var status = ""

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let gain = UnsafeMutablePointer<Float>.allocate(capacity: 1)  // read on the audio thread

    init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "quietEnabled") as? Bool ?? true
        reductionDB = d.object(forKey: "quietReductionDB") as? Double ?? 25
        setGain()
        // Re-check whenever the output device changes (switching speakers, plugging/unplugging).
        var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            self?.update()
        }
        update()
    }

    var isRunning: Bool { procID != nil }

    private func save() {
        UserDefaults.standard.set(enabled, forKey: "quietEnabled")
        UserDefaults.standard.set(reductionDB, forKey: "quietReductionDB")
    }

    private func setGain() { gain.pointee = Float(pow(10, -reductionDB / 20)) }

    /// Starts or stops the tap so it only runs while the Nommo is the default output.
    func update() {
        let output = Self.defaultOutput()
        let onNommo = output.map { Self.name(of: $0).contains("Nommo") } ?? false
        if enabled && onNommo {
            if !isRunning, let output { start(on: output) }
        } else if isRunning {
            stop()
        }
        if !enabled { status = "Off" }
        else if !onNommo { status = "Paused: another output is selected" }
        else if isRunning { status = "Active on Nommo" }
    }

    private func start(on device: AudioObjectID) {
        // Tap every process except this app, and mute the originals while the tap is read.
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [Self.ownProcessObject()].filter { $0 != 0 })
        desc.uuid = UUID()
        desc.name = "Nommo Quiet"
        desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped
        guard AudioHardwareCreateProcessTap(desc, &tapID) == noErr else { return fail("Couldn't capture system audio") }

        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Nommo Quiet",
            kAudioAggregateDeviceUIDKey: "local.nommo-settings.quiet.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: Self.uid(of: device),
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: Self.uid(of: device)]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregateID) == noErr
        else { return fail("Couldn't set up audio routing") }

        let gain = self.gain
        let err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, input, _, output, _ in
            let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let outs = UnsafeMutableAudioBufferListPointer(output)
            let g = gain.pointee
            for i in 0..<outs.count {
                let ob = outs[i]
                guard let od = ob.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let oc = max(Int(ob.mNumberChannels), 1)
                let oFrames = Int(ob.mDataByteSize) / 4 / oc
                var done = 0
                if i < ins.count, let id = ins[i].mData?.assumingMemoryBound(to: Float.self) {
                    let ic = max(Int(ins[i].mNumberChannels), 1)
                    done = min(oFrames, Int(ins[i].mDataByteSize) / 4 / ic)
                    for f in 0..<done { for c in 0..<oc { od[f * oc + c] = id[f * ic + c % ic] * g } }
                }
                for s in (done * oc)..<(oFrames * oc) { od[s] = 0 }
            }
        }
        guard err == noErr, let procID, AudioDeviceStart(aggregateID, procID) == noErr
        else { return fail("Couldn't start audio") }
        status = "Active on Nommo"
    }

    func stop() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func fail(_ message: String) {
        stop()
        status = message + " (check System Settings › Privacy & Security › Screen & System Audio Recording)"
    }

    // MARK: Core Audio helpers

    private static func address(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func defaultOutput() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
        var addr = address(sel)
        var value: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let value else { return "" }
        return value.takeRetainedValue() as String
    }

    static func name(of id: AudioObjectID) -> String { string(id, kAudioObjectPropertyName) }
    static func uid(of id: AudioObjectID) -> String { string(id, kAudioDevicePropertyDeviceUID) }

    private static func ownProcessObject() -> AudioObjectID {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid(); var obj = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                   UInt32(MemoryLayout<pid_t>.size), &pid, &size, &obj)
        return obj
    }
}
