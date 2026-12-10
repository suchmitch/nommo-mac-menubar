# Nommo Settings

A tiny macOS menu bar app for the Razer Nommo V2 X (macOS 14.4+):

- **Power saving:** sets the auto-standby timer, a setting Razer Synapse only offers on Windows. The setting is stored in the speakers and needs a USB connection.
- **Extra quiet:** the speakers only go 28 dB below full volume, so even the lowest macOS volume step is loud. This turns all sound down by an extra amount (0–40 dB) before it reaches the Nommo. It only runs while the Nommo is the sound output; with other speakers or headphones it does nothing. It needs the "system audio recording" permission, which macOS asks for again after every rebuild.

## Install on a Mac

You need Apple's command line tools (they include Swift). If you don't have them, the first command will offer to install them:

```bash
xcode-select --install
```

Then download and build:

```bash
git clone git@github.com:suchmitch/nommo-mac-menubar.git
cd nommo-mac-menubar
./build.sh
```

Move `Nommo Settings.app` to your Applications folder and open it. A speaker icon appears in the menu bar. Allow the "record your system audio" prompt so Extra quiet works, and turn on **Open at login**.

After changing the code, run `./build.sh` again. macOS will ask for the audio permission again after each rebuild.

## Files

- `NommoSettings.swift`: the menu bar interface and speaker commands
- `QuietMode.swift`: the Extra quiet audio routing
- `build.sh`: builds `Nommo Settings.app`
- `assets/AppIcon.icns`: the app icon

## How it talks to the speakers

The speakers (USB `1532:055e`) accept Razer's standard 90-byte command packets through HID feature report 7. The standby time is in seconds (0–65535):

| Command | Class | ID |
| --- | --- | --- |
| Get standby time | `0x07` | `0x83` |
| Set standby time | `0x07` | `0x03` |
| Firmware version | `0x00` | `0x81` |
