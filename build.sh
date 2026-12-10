#!/bin/zsh
# Builds "Nommo Settings.app" next to this script.
set -e
cd "$(dirname "$0")"
APP="Nommo Settings.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -parse-as-library NommoSettings.swift QuietMode.swift -o "$APP/Contents/MacOS/NommoSettings"
cp assets/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Nommo Settings</string>
  <key>CFBundleIdentifier</key><string>local.nommo-settings</string>
  <key>CFBundleExecutable</key><string>NommoSettings</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>LSUIElement</key><true/>
  <key>NSAudioCaptureUsageDescription</key><string>Nommo Settings turns down system sound before it reaches your Nommo speakers so the lowest volume steps are quieter.</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
codesign --force --sign - "$APP"
echo "Built $APP"
