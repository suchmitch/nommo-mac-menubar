// Nommo Settings — a minimal macOS app for the Razer Nommo V2 X (USB 1532:055e).
// Talks Razer's standard 90-byte control protocol over HID feature report 7.
// Reverse-engineered: class 0x07 cmd 0x03 = set auto-standby time (seconds, big-endian u16),
//                     class 0x07 cmd 0x83 = get it; class 0x00 cmd 0x81 = firmware version.
import SwiftUI
import IOKit.hid
import ServiceManagement

final class Nommo {
    static let vendorID = 0x1532, productID = 0x055e

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    init() {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: Self.vendorID,
                                                kIOHIDProductIDKey: Self.productID] as CFDictionary)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private var device: IOHIDDevice? {
        (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first
    }

    /// Sends one command and returns the 80 argument bytes of the reply, or nil on failure.
    private func send(cls: UInt8, cmd: UInt8, size: UInt8, args: [UInt8] = []) -> [UInt8]? {
        guard let dev = device else { return nil }
        var pkt = [UInt8](repeating: 0, count: 90)
        pkt[1] = 0x1f                  // transaction id
        pkt[5] = size                  // data size
        pkt[6] = cls; pkt[7] = cmd
        for (i, b) in args.enumerated() { pkt[8 + i] = b }
        pkt[88] = pkt[2..<88].reduce(0, ^)   // XOR checksum

        let report = [UInt8(0x07)] + pkt
        guard IOHIDDeviceSetReport(dev, kIOHIDReportTypeFeature, 7, report, report.count) == kIOReturnSuccess
        else { return nil }

        for _ in 0..<10 {
            usleep(20_000)
            var buf = [UInt8](repeating: 0, count: 91)
            var len = CFIndex(buf.count)
            guard IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 7, &buf, &len) == kIOReturnSuccess,
                  len >= 91 else { return nil }
            switch buf[1] {               // status byte
            case 0x02 where buf[7] == cls && buf[8] == cmd: return Array(buf[9..<89])
            case 0x01: continue           // busy, poll again
            default: return nil
            }
        }
        return nil
    }

    var isConnected: Bool { device != nil }

    func firmware() -> String? {
        guard let a = send(cls: 0x00, cmd: 0x81, size: 0x02) else { return nil }
        return "\(a[0]).\(a[1])"
    }

    func standbySeconds() -> Int? {
        guard let a = send(cls: 0x07, cmd: 0x83, size: 0x02) else { return nil }
        return Int(a[0]) << 8 | Int(a[1])
    }

    func setStandby(seconds: Int) -> Bool {
        let s = UInt16(clamping: seconds)
        guard send(cls: 0x07, cmd: 0x03, size: 0x02, args: [UInt8(s >> 8), UInt8(s & 0xff)]) != nil
        else { return false }
        return standbySeconds() == Int(s)
    }
}

struct ContentView: View {
    private let nommo = Nommo()
    @ObservedObject var quiet: QuietMode
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    private static let presets: [(String, Int)] = [
        ("5 minutes", 300), ("10 minutes", 600), ("15 minutes", 900), ("30 minutes", 1800),
        ("45 minutes", 2700), ("1 hour", 3600), ("2 hours", 7200), ("4 hours", 14400),
        ("8 hours", 28800), ("Maximum (~18 hours)", 65535),
    ]

    @State private var current: Int?
    @State private var selection = 3600
    @State private var firmware: String?
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "hifispeaker.2.fill").font(.title)
                VStack(alignment: .leading) {
                    Text("Razer Nommo V2 X").font(.headline)
                    Text(firmware.map { "Connected · firmware \($0)" } ?? "Not found, connect over USB")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("Power saving").font(.subheadline.bold())
            Text("Speakers go to standby after this long without audio.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Current") { Text(current.map(Self.describe) ?? "—") }
            Picker("Standby after", selection: $selection) {
                ForEach(Self.presets, id: \.1) { Text($0.0).tag($0.1) }
                if let c = current, !Self.presets.contains(where: { $0.1 == c }) {
                    Text(Self.describe(c)).tag(c)
                }
            }
            HStack {
                Button("Refresh", action: refresh)
                Spacer()
                Button("Apply") {
                    status = nommo.setStandby(seconds: selection) ? "Saved." : "Failed to write setting."
                    current = nommo.standbySeconds()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(firmware == nil || selection == current)
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }

            Divider()
            Toggle(isOn: $quiet.enabled) { Text("Extra quiet").font(.subheadline.bold()) }
                .toggleStyle(.switch)
            Text("Turns all sound down before it reaches the Nommo, so the lowest volume steps get quieter. Only active while the Nommo is the sound output.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Slider(value: $quiet.reductionDB, in: 0...40, step: 1)
                Text("−\(Int(quiet.reductionDB)) dB").monospacedDigit().frame(width: 52, alignment: .trailing)
            }
            .disabled(!quiet.enabled)
            Text(quiet.status).font(.caption).foregroundStyle(.secondary)

            Divider()
            HStack {
                Toggle("Open at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                Spacer()
                Button("Quit") { quiet.stop(); NSApp.terminate(nil) }
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear { refresh(); quiet.update() }
    }

    private func refresh() {
        firmware = nommo.firmware()
        current = nommo.standbySeconds()
        if let c = current { selection = c }
        status = firmware == nil ? "Speakers not detected." : ""
    }

    static func describe(_ s: Int) -> String {
        if let p = presets.first(where: { $0.1 == s }) { return p.0 }
        return s % 60 == 0 ? "\(s / 60) minutes" : "\(s) seconds"
    }
}

@main
struct NommoSettingsApp: App {
    @StateObject private var quiet = QuietMode()

    var body: some Scene {
        MenuBarExtra("Nommo Settings", systemImage: "hifispeaker.2.fill") { ContentView(quiet: quiet) }
            .menuBarExtraStyle(.window)
    }
}
