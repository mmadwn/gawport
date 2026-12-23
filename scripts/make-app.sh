#!/bin/bash
# Build Nemu.app from the SwiftPM executables (no Xcode required).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
VERSION="$(cat VERSION)"
swift build -c "$CONFIG" --product NemuApp
swift build -c "$CONFIG" --product nemuctl

BIN=".build/$CONFIG"
APP="build/Nemu.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/NemuApp" "$BIN/nemuctl" "$APP/Contents/MacOS/"
cp -R Resources/*.lproj Resources/Nemu.icns "$APP/Contents/Resources/"
# The standard About panel shows this file.
python3 -I scripts/make-credits.py .build/checkouts "$APP/Contents/Resources/Credits.html"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>NemuApp</string>
    <key>CFBundleIdentifier</key><string>com.mmadwn.nemu</string>
    <key>CFBundleName</key><string>Nemu</string>
    <key>CFBundleDisplayName</key><string>Nemu</string>
    <key>CFBundleIconFile</key><string>Nemu</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>id</string></array>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSCameraUsageDescription</key><string>Android apps see this Mac's camera when you turn it on for an instance.</string>
    <key>NSMicrophoneUsageDescription</key><string>Android apps hear this Mac's microphone when you turn it on for an instance.</string>
</dict>
</plist>
PLIST

# Ad-hoc: valid, but not from an identified developer. Inside out, because the
# app's seal covers the CLI's.
codesign --force --sign - "$APP/Contents/MacOS/nemuctl"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "built $APP $VERSION"
