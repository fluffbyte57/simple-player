#!/bin/bash
# Builds the iPhone app. Needs Xcode and the .NET 10 SDK.
#   ios/build.sh             build/SimplePlayer.ipa, to install with a sideloading tool
#   ios/build.sh simulator   build/SimplePlayer.app with the self test, for the iPhone simulator
set -euo pipefail
cd "$(dirname "$0")"
if [ "${1:-phone}" = simulator ]; then SDK=iphonesimulator; if [ "$(uname -m)" = x86_64 ]; then TARGET=x86_64-apple-ios16.0-simulator; RID=iossimulator-x64; else TARGET=arm64-apple-ios16.0-simulator; RID=iossimulator-arm64; fi; FLAGS=(-Onone -DDEBUG); PLATFORM=iPhoneSimulator
else SDK=iphoneos; TARGET=arm64-apple-ios16.0; RID=ios-arm64; FLAGS=(-O -whole-module-optimization); PLATFORM=iPhoneOS; fi
rm -rf build; APP=build/SimplePlayer.app; FW="$APP/Frameworks/decoder.framework"; mkdir -p "$FW"

dotnet publish decoder/decoder.csproj -c Release -r "$RID" -o build/decoder --nologo -v quiet
cp build/decoder/decoder.dylib "$FW/decoder"
install_name_tool -id @rpath/decoder.framework/decoder "$FW/decoder"

plist() { # file, name, extra lines
cat > "$1" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$2</string><key>CFBundleExecutable</key><string>$2</string>
<key>CFBundleShortVersionString</key><string>1.8.0</string><key>CFBundleVersion</key><string>14</string>
<key>MinimumOSVersion</key><string>16.0</string><key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM</string></array>
$3
</dict></plist>
P
}
plist "$FW/Info.plist" decoder '<key>CFBundleIdentifier</key><string>io.github.simple-player.decoder</string><key>CFBundlePackageType</key><string>FMWK</string>'
plist "$APP/Info.plist" SimplePlayer '<key>CFBundleIdentifier</key><string>io.github.simple-player.ios</string><key>CFBundleDisplayName</key><string>Simple Player</string>
<key>CFBundlePackageType</key><string>APPL</string><key>LSRequiresIPhoneOS</key><true/><key>UILaunchScreen</key><dict/>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array><key>UIRequiredDeviceCapabilities</key><array><string>arm64</string></array>
<key>UIBackgroundModes</key><array><string>audio</string></array>
<key>NSPhotoLibraryAddUsageDescription</key><string>Saves your Replay pictures to Photos.</string>
<key>UIFileSharingEnabled</key><true/><key>LSSupportsOpeningDocumentsInPlace</key><true/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
<key>UISupportedInterfaceOrientations~ipad</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationPortraitUpsideDown</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
'

SHARED=../mac/Sources/SimplePlayer
xcrun -sdk "$SDK" swiftc -target "$TARGET" -swift-version 5 -parse-as-library -module-name SimplePlayer "${FLAGS[@]}" \
  Sources/*.swift "$SHARED"/{Platform,Song,Library,Helper,Lyrics,SingAlong,Covers,Marks,Glass,Playlists,Player,HeadModel,IconShapes,RoomView}.swift \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks -o "$APP/SimplePlayer"
# The icon, as an asset catalog like any App Store app has
ICONS=build/Assets.xcassets/AppIcon.appiconset; mkdir -p "$ICONS"; swift icon.swift "$ICONS/icon.png"
echo '{"info":{"version":1,"author":"xcode"}}' > build/Assets.xcassets/Contents.json
echo '{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"version":1,"author":"xcode"}}' > "$ICONS/Contents.json"
xcrun actool build/Assets.xcassets --compile "$APP" --platform "$SDK" --minimum-deployment-target 16.0 --target-device iphone --target-device ipad --app-icon AppIcon --output-partial-info-plist build/icon.plist > /dev/null
/usr/libexec/PlistBuddy -c "Merge build/icon.plist" "$APP/Info.plist"
# The app's page in the Settings app
mkdir -p "$APP/Settings.bundle"; cat > "$APP/Settings.bundle/Root.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>PreferenceSpecifiers</key><array>
<dict><key>Type</key><string>PSGroupSpecifier</string><key>Title</key><string>Swear words</string><key>FooterText</key><string>Covers swears with a beep and stars them out in the lyrics. It needs an .lrc file next to the song. Most of those only say when a line starts, so now and then a word may slip through. "Extra careful" bleeps the whole line instead.</string></dict>
<dict><key>Type</key><string>PSToggleSwitchSpecifier</string><key>Title</key><string>Bleep swears</string><key>Key</key><string>bleep</string><key>DefaultValue</key><false/></dict>
<dict><key>Type</key><string>PSToggleSwitchSpecifier</string><key>Title</key><string>Extra careful</string><key>Key</key><string>bleep careful</string><key>DefaultValue</key><false/></dict>
</array></dict></plist>
P
plutil -lint "$APP/Settings.bundle/Root.plist" > /dev/null
cp "../lib/Cavern licence.md" "Karaoke model licence.md" "$APP/"
bash get-model.sh; xcrun coremlcompiler compile model/karaoke.mlpackage "$APP" --platform iOS --deployment-target 16.0 > /dev/null; [ -d "$APP/karaoke.mlmodelc" ]
# Signed for nobody in particular; the sideloading tool signs it again with your own Apple ID
codesign --force --sign - "$FW"; codesign --force --sign - "$APP"
if [ "$SDK" = iphoneos ]; then rm -rf build/Payload; mkdir build/Payload; cp -R "$APP" build/Payload/; (cd build && zip -qry SimplePlayer.ipa Payload); fi
echo "Built ios/$APP"
