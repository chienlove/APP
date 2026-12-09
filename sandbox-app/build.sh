#!/bin/bash
set -x
mkdir -p sandbox-app/Assets.xcassets/AppIcon.appiconset
base64 -D sandbox-app/icon.b64 > sandbox-app/Assets.xcassets/AppIcon.appiconset/icon-1024.png
printf '%s' '{"images":[{"filename":"icon-1024.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' > sandbox-app/Assets.xcassets/AppIcon.appiconset/Contents.json
printf '%s' '{"info":{"author":"xcode","version":1}}' > sandbox-app/Assets.xcassets/Contents.json
curl -sL https://github.com/yonaskolb/XcodeGen/releases/download/2.42.0/xcodegen.zip -o /tmp/xcodegen.zip
unzip -oq /tmp/xcodegen.zip -d /tmp
/tmp/xcodegen/bin/xcodegen --version
cd sandbox-app
/tmp/xcodegen/bin/xcodegen generate
ls -la
xcodebuild -list -project IPATool.xcodeproj
xcodebuild -project IPATool.xcodeproj -scheme IPATool -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build > /tmp/xcode.log 2>&1
code=$?
grep -E 'error:|BUILD' /tmp/xcode.log | head -30
if [ $code -ne 0 ]; then echo "::error::$(grep -m1 'error:' /tmp/xcode.log)"; exit $code; fi
cd ..
mkdir -p Payload
cp -R sandbox-app/build/Build/Products/Release-iphoneos/IPATool.app Payload/
zip -qry APP.ipa Payload
ls -lh APP.ipa
