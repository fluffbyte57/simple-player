#!/bin/bash
# Builds the iPhone app. Needs Xcode and the .NET 10 SDK.
#   ios/build.sh             build/SimplePlayer.ipa, to install with a sideloading tool
#   ios/build.sh simulator   build/SimplePlayer.app with the self test, for the iPhone simulator
set -euo pipefail
cd "$(dirname "$0")"
if [ "${1:-phone}" = simulator ]; then SDK=iphonesimulator; if [ "$(uname -m)" = x86_64 ]; then TARGET=x86_64-apple-ios16.0-simulator; RID=iossimulator-x64; else TARGET=arm64-apple-ios16.0-simulator; RID=iossimulator-arm64; fi; FLAGS=("${OPT:--Onone}" -DDEBUG -whole-module-optimization -num-threads 4); PLATFORM=iPhoneSimulator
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
<key>CFBundleShortVersionString</key><string>1.9.17</string><key>CFBundleVersion</key><string>32</string>
<key>MinimumOSVersion</key><string>16.0</string><key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM</string></array>
$3
</dict></plist>
P
}
plist "$FW/Info.plist" decoder '<key>CFBundleIdentifier</key><string>io.github.simple-player.decoder</string><key>CFBundlePackageType</key><string>FMWK</string>'
plist "$APP/Info.plist" SimplePlayer '<key>CFBundleIdentifier</key><string>io.github.simple-player.ios</string><key>CFBundleDisplayName</key><string>Simple Player</string>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array><string>en</string></array>
<key>CFBundlePackageType</key><string>APPL</string><key>LSRequiresIPhoneOS</key><true/><key>UILaunchScreen</key><dict/>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array><key>UIRequiredDeviceCapabilities</key><array><string>arm64</string></array>
<key>UIBackgroundModes</key><array><string>audio</string><string>location</string><string>processing</string></array><key>BGTaskSchedulerPermittedIdentifiers</key><array><string>io.github.simple-player.night</string></array>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>NSLocationWhenInUseUsageDescription</key><string>Remembers where you listened to a song, for the map in Replay. It stays on your iPhone.</string>
<key>NSLocationAlwaysAndWhenInUseUsageDescription</key><string>With "Always", the map in Replay also knows about songs you play while the iPhone is locked. It stays on your iPhone.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Hears when each word of a song is sung, so the lyrics keep up. It happens on your iPhone.</string>
<key>NSCameraUsageDescription</key><string>Takes the picture behind the words on a lyric card.</string>
<key>NSPhotoLibraryAddUsageDescription</key><string>Saves your Replay pictures to Photos.</string>
<key>UIFileSharingEnabled</key><true/><key>LSSupportsOpeningDocumentsInPlace</key><true/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
<key>UISupportedInterfaceOrientations~ipad</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationPortraitUpsideDown</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
'

SHARED=../mac/Sources/SimplePlayer
# The compiler writes down everything about the Siri parts, the same way Xcode asks for it
echo '["AnyResolverProviding","AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage","AppShortcutProviding","AppShortcutsProvider","DynamicOptionsProvider","EntityQuery","ExtensionPointDefining","IntentValueQuery","Resolver","TransientEntity","_AssistantIntentsProvider","_GenerativeFunctionExtractable","_IntentValueRepresentable"]' > build/protocols.json
CONST=(-emit-const-values-path build/SimplePlayer.swiftconstvalues -Xfrontend -const-gather-protocols-file -Xfrontend build/protocols.json)
[ "${SDK_MAJOR:=$(xcrun --sdk "$SDK" --show-sdk-version | cut -d. -f1)}" -ge 27 ] && CONST+=(-Xlinker -weak_framework -Xlinker MediaIntents)
xcrun -sdk "$SDK" swiftc -target "$TARGET" -swift-version 5 -parse-as-library -module-name SimplePlayer "${FLAGS[@]}" "${CONST[@]}" \
  Sources/*.swift "$SHARED"/{Platform,Song,Library,Helper,Lyrics,SingAlong,Covers,Marks,Glass,Playlists,Player,HeadModel,IconShapes,RoomView}.swift \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks -o "$APP/SimplePlayer"
# The icon, as an asset catalog like any App Store app has
ICONS=build/Assets.xcassets/AppIcon.appiconset; mkdir -p "$ICONS"; swift icon.swift "$ICONS/icon.png"
echo '{"info":{"version":1,"author":"xcode"}}' > build/Assets.xcassets/Contents.json
echo '{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"version":1,"author":"xcode"}}' > "$ICONS/Contents.json"
xcrun actool build/Assets.xcassets --compile "$APP" --platform "$SDK" --minimum-deployment-target 16.0 --target-device iphone --target-device ipad --app-icon AppIcon --output-partial-info-plist build/icon.plist > /dev/null
/usr/libexec/PlistBuddy -c "Merge build/icon.plist" "$APP/Info.plist"
# What Siri and Shortcuts can do with the app, and the sentences for it
TOOLS="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain"; HERE=$PWD
ls -d "$HERE"/Sources/*.swift > build/sources.txt; for f in Platform Song Library Helper Lyrics SingAlong Covers Marks Glass Playlists Player HeadModel IconShapes RoomView; do echo "$HERE/$SHARED/$f.swift"; done >> build/sources.txt
echo "$HERE/build/SimplePlayer.swiftconstvalues" > build/consts.txt; : > build/none.txt; mkdir -p build/ssu
"$TOOLS/usr/bin/appintentsmetadataprocessor" --toolchain-dir "$TOOLS" --module-name SimplePlayer --sdk-root "$(xcrun --sdk "$SDK" --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" --platform-family iOS --deployment-target 16.0 \
  --bundle-identifier io.github.simple-player.ios --output "$HERE/$APP" --target-triple "$TARGET" --binary-file "$HERE/$APP/SimplePlayer" --dependency-file build/deps.dat --stringsdata-file build/siri.stringsdata --source-file-list build/sources.txt \
  --metadata-file-list build/none.txt --static-metadata-file-list build/none.txt --swift-const-vals-list build/consts.txt --compile-time-extraction --deployment-aware-processing --validate-assistant-intents --no-app-shortcuts-localization --force
"$TOOLS/usr/bin/appintentsnltrainingprocessor" --infoplist-path "$HERE/$APP/Info.plist" --temp-dir-path "$HERE/build/ssu" --bundle-id io.github.simple-player.ios --product-path "$HERE/$APP" --extracted-metadata-path "$HERE/$APP/Metadata.appintents" --metadata-file-list "$HERE/build/none.txt" --source-file "$HERE/$APP/Info.plist" --archive-ssu-assets > build/siri.log 2>&1 || { cat build/siri.log; exit 1; }
LC_ALL=C grep -a 'nltraining' build/siri.log | cut -c40-240 || true; tail -c 400 build/siri.log | LC_ALL=C tr -cd '\11\12\15\40-\176'; ls -R "$APP/Metadata.appintents"
# Without a language in Info.plist the sentences come out empty and Siri understands nothing
grep -q "top song" "$APP/Metadata.appintents/root.ssu.yaml"; [ -s "$APP/Metadata.appintents/nlu/nlu.lzfse" ]
python3 - "$APP/Metadata.appintents/extract.actionsdata" <<'P'
import json,sys
d=json.load(open(sys.argv[1])); a=d.get("actions",{}); s=d.get("autoShortcuts",[])
print("Siri: actions", sorted(a), "| sentences", sum(len(x.get("phraseTemplates",[])) for x in s), "| queries", sorted(d.get("queries",{})) if isinstance(d.get("queries"),dict) else len(d.get("queries",[])))
assert "PlayMusic" in a and len(s) >= 6
P
# The app's page in the Settings app
mkdir -p "$APP/Settings.bundle"; cat > "$APP/Settings.bundle/Root.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>PreferenceSpecifiers</key><array>
<dict><key>Type</key><string>PSGroupSpecifier</string><key>Title</key><string>Covers</string><key>FooterText</key><string>3D covers move as if the picture had space in it, in the player and on the lock screen (iOS 26 and newer). "Expand" is an experiment: on the lock screen the picture goes on above and below and gets softer, instead of melting into colors. "Living covers" is another one: water ripples, clouds drift and leaves get a breath of wind, where the cover has any. Open the app once after changing it. On the charger, with the app open, it gets all your covers ready ahead of time.</string></dict>
<dict><key>Type</key><string>PSToggleSwitchSpecifier</string><key>Title</key><string>3D covers</string><key>Key</key><string>deep covers</string><key>DefaultValue</key><true/></dict>
<dict><key>Type</key><string>PSToggleSwitchSpecifier</string><key>Title</key><string>Expand on lock screen (experimental)</string><key>Key</key><string>wide covers</string><key>DefaultValue</key><false/></dict>
<dict><key>Type</key><string>PSToggleSwitchSpecifier</string><key>Title</key><string>Living covers (experimental)</string><key>Key</key><string>living covers</string><key>DefaultValue</key><false/></dict>
<dict><key>Type</key><string>PSGroupSpecifier</string><key>Title</key><string>Swear words</string><key>FooterText</key><string>Covers swears with a record scratch or a beep and stars them out in the lyrics. It needs an .lrc file next to the song. Most of those only say when a line starts, so now and then a word may slip through. "Extra careful" bleeps the whole line instead.</string></dict>
<dict><key>Type</key><string>PSToggleSwitchSpecifier</string><key>Title</key><string>Bleep swears</string><key>Key</key><string>bleep</string><key>DefaultValue</key><false/></dict>
<dict><key>Type</key><string>PSMultiValueSpecifier</string><key>Title</key><string>Sound</string><key>Key</key><string>bleep sound</string><key>DefaultValue</key><string>scratch</string><key>Titles</key><array><string>Record scratch</string><string>Classic beep</string></array><key>Values</key><array><string>scratch</string><string>beep</string></array></dict>
<dict><key>Type</key><string>PSToggleSwitchSpecifier</string><key>Title</key><string>Extra careful</string><key>Key</key><string>bleep careful</string><key>DefaultValue</key><false/></dict>
<dict><key>Type</key><string>PSGroupSpecifier</string><key>Title</key><string>Lyrics</string><key>FooterText</key><string>Listens to the singer once per song, on this iPhone, so words light up and get bleeped at the right moment. Only while the app is open, and at night on the charger. On the charger with the app open it goes through all your songs. Not in Low Power Mode or below 20% battery.</string></dict>
<dict><key>Type</key><string>PSToggleSwitchSpecifier</string><key>Title</key><string>Fine-tune lyrics</string><key>Key</key><string>tune lyrics</string><key>DefaultValue</key><true/></dict>
<dict><key>Type</key><string>PSTitleValueSpecifier</string><key>Title</key><string>Last song</string><key>Key</key><string>heard last</string><key>DefaultValue</key><string>None yet</string></dict>
<dict><key>Type</key><string>PSTitleValueSpecifier</string><key>Title</key><string>At night</string><key>Key</key><string>night last</string><key>DefaultValue</key><string>Not yet</string></dict>
<dict><key>Type</key><string>PSGroupSpecifier</string><key>Title</key><string>If the music stops</string><key>FooterText</key><string>The last time it stopped without you, and why. "Why it stopped.txt" in the Simple Player folder in Files has the whole list.</string></dict>
<dict><key>Type</key><string>PSTitleValueSpecifier</string><key>Title</key><string>Last time</string><key>Key</key><string>why stopped</string><key>DefaultValue</key><string>It hasn't</string></dict>
<dict><key>Type</key><string>PSGroupSpecifier</string><key>Title</key><string>Siri</string><key>FooterText</key><string>What Siri asked the app for last, and what came of it. Handy when it plays the wrong song.</string></dict>
<dict><key>Type</key><string>PSTitleValueSpecifier</string><key>Title</key><string>Asked for</string><key>Key</key><string>siri asked</string><key>DefaultValue</key><string>Nothing yet</string></dict>
<dict><key>Type</key><string>PSTitleValueSpecifier</string><key>Title</key><string>Result</string><key>Key</key><string>siri answer</string><key>DefaultValue</key><string>-</string></dict>
</array></dict></plist>
P
plutil -lint "$APP/Settings.bundle/Root.plist" > /dev/null
cp "../lib/Cavern licence.md" "Karaoke model licence.md" "Cover models licence.md" "$APP/"
bash get-model.sh; xcrun coremlcompiler compile model/karaoke.mlpackage "$APP" --platform iOS --deployment-target 16.0 > /dev/null; [ -d "$APP/karaoke.mlmodelc" ]
for m in depth fill parts; do xcrun coremlcompiler compile model/$m.mlpackage "$APP" --platform iOS --deployment-target 17.0 > /dev/null; [ -d "$APP/$m.mlmodelc" ]; done
# Signed for nobody in particular; the sideloading tool signs it again with your own Apple ID
codesign --force --sign - "$FW"; codesign --force --sign - "$APP"
if [ "$SDK" = iphoneos ]; then rm -rf build/Payload; mkdir build/Payload; cp -R "$APP" build/Payload/; (cd build && zip -qry SimplePlayer.ipa Payload); fi
echo "Built ios/$APP"
