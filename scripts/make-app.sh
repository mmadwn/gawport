#!/bin/bash
# Build Gawport.app from the SwiftPM executables (no Xcode required).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
VERSION="$(cat VERSION)"
# BoringSSL compiles its file names in; without the map they start with this Mac's folders.
build() { swift build -c "$CONFIG" -Xcc "-ffile-prefix-map=$PWD=." --product "$1"; }
build GawportApp
build gawport

BIN=".build/$CONFIG"
APP="build/Gawport.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/GawportApp" "$BIN/gawport" "$APP/Contents/MacOS/"
# The linker lists every object file, with its folder, for the debugger.
strip -S "$APP/Contents/MacOS/"*
cp -R Resources/*.lproj Resources/Gawport.icns Resources/guest-helper.dex Resources/gawport-home.apk Resources/controls "$APP/Contents/Resources/"
# The About window shows this file.
python3 -I scripts/make-licenses.py .build/checkouts "$APP/Contents/Resources/Licenses.txt"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>GawportApp</string>
    <key>CFBundleIdentifier</key><string>com.mmadwn.gawport</string>
    <key>CFBundleName</key><string>Gawport</string>
    <key>CFBundleDisplayName</key><string>Gawport</string>
    <key>CFBundleIconFile</key><string>Gawport</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>id</string></array>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSCameraUsageDescription</key><string>Android apps see this Mac's camera when you turn it on for a device.</string>
    <key>NSMicrophoneUsageDescription</key><string>Android apps hear this Mac's microphone when you turn it on for a device.</string>
</dict>
</plist>
PLIST

# Ad-hoc: valid, but not from an identified developer. Inside out, because the
# app's seal covers the CLI's.
codesign --force --sign - "$APP/Contents/MacOS/gawport"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
# Not through a pipe: strings skips the symbol table, and pipefail turns its broken pipe into "none".
if LC_ALL=C grep -rqF -e "$HOME" -e "$PWD" "$APP"; then
    echo "$APP contains paths of this Mac" >&2
    exit 1
fi
echo "built $APP $VERSION"
