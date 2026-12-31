#!/bin/bash
# Builds "Simple Player.app" for Intel and Apple silicon Macs.
# Needs Xcode (or its command line tools) and the .NET 10 SDK.    Usage: mac/build.sh [release|debug]
set -euo pipefail
cd "$(dirname "$0")"
MODE="${1:-release}"
OUT=build; APP="$OUT/Simple Player.app"
rm -rf build; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x64; do dotnet publish decoder/decoder.csproj -c Release -r "osx-$arch" -o "$OUT/decoder-$arch" --nologo -v quiet; done
lipo -create "$OUT/decoder-arm64/decoder" "$OUT/decoder-x64/decoder" -output "$APP/Contents/MacOS/decoder"

swift build -c "$MODE" --arch arm64 --arch x86_64
cp "$(swift build -c "$MODE" --arch arm64 --arch x86_64 --show-bin-path)/SimplePlayer" "$APP/Contents/MacOS/Simple Player"
cp "../lib/Cavern licence.md" "$APP/Contents/Resources/"

swift icon.swift "$OUT/icon.iconset" && iconutil -c icns "$OUT/icon.iconset" -o "$APP/Contents/Resources/icon.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Simple Player</string>
<key>CFBundleExecutable</key><string>Simple Player</string>
<key>CFBundleIdentifier</key><string>io.github.simple-player</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.1</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
# Signed for this machine only ("ad hoc"): there's no paid Apple developer account behind it
codesign --force --sign - "$APP/Contents/MacOS/decoder"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
(cd "$OUT" && ditto -c -k --keepParent "Simple Player.app" SimplePlayer-mac.zip)
echo "Built mac/$APP"
