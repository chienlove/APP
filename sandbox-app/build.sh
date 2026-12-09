#!/bin/bash
set -x
set -e
mkdir -p Payload/IPATool.app
base64 -D sandbox-app/icon.b64 > Payload/IPATool.app/AppIcon1024.png || base64 -d sandbox-app/icon.b64 > Payload/IPATool.app/AppIcon1024.png
cat > Payload/IPATool.app/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>IPATool</string>
<key>CFBundleIdentifier</key><string>net.storeios.ipatool.sandbox</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>IPATool</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleIconFiles</key><array><string>AppIcon1024</string></array>
<key>LSRequiresIPhoneOS</key><true/>
<key>MinimumOSVersion</key><string>16.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string></array>
</dict></plist>
PLIST
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
echo "SDK=$SDK"
set +e
xcrun swiftc -parse-as-library -sdk "$SDK" -target arm64-apple-ios16.0 -O -o Payload/IPATool.app/IPATool sandbox-app/Sources/App.swift > /tmp/swift.log 2>&1
CODE=$?
cat /tmp/swift.log
grep -E 'error:' /tmp/swift.log | head -30 | while IFS= read -r line; do echo "::error::$line"; done
if [ $CODE -ne 0 ]; then exit $CODE; fi
set -e
zip -qry APP.ipa Payload
ls -lh APP.ipa
