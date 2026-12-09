#!/bin/bash
set -x
mkdir -p sandbox-app/Assets.xcassets/AppIcon.appiconset
base64 -D sandbox-app/icon.b64 > /tmp/icon-1024.png
cd sandbox-app/Assets.xcassets/AppIcon.appiconset
for s in 40 58 60 80 87 120 152 167 180 1024; do sips -z $s $s /tmp/icon-1024.png --out icon-$s.png >/dev/null; done
cat > Contents.json <<'JSON'
{"images":[
{"filename":"icon-40.png","idiom":"iphone","scale":"2x","size":"20x20"},
{"filename":"icon-60.png","idiom":"iphone","scale":"3x","size":"20x20"},
{"filename":"icon-58.png","idiom":"iphone","scale":"2x","size":"29x29"},
{"filename":"icon-87.png","idiom":"iphone","scale":"3x","size":"29x29"},
{"filename":"icon-80.png","idiom":"iphone","scale":"2x","size":"40x40"},
{"filename":"icon-120.png","idiom":"iphone","scale":"3x","size":"40x40"},
{"filename":"icon-120.png","idiom":"iphone","scale":"2x","size":"60x60"},
{"filename":"icon-180.png","idiom":"iphone","scale":"3x","size":"60x60"},
{"filename":"icon-152.png","idiom":"ipad","scale":"2x","size":"76x76"},
{"filename":"icon-167.png","idiom":"ipad","scale":"2x","size":"83.5x83.5"},
{"filename":"icon-1024.png","idiom":"ios-marketing","scale":"1x","size":"1024x1024"}
],"info":{"author":"xcode","version":1}}
JSON
cd ../../..
printf '%s' '{"info":{"author":"xcode","version":1}}' > sandbox-app/Assets.xcassets/Contents.json
curl -sL https://github.com/yonaskolb/XcodeGen/releases/download/2.42.0/xcodegen.zip -o /tmp/xcodegen.zip
unzip -oq /tmp/xcodegen.zip -d /tmp
cd sandbox-app
/tmp/xcodegen/bin/xcodegen generate
xcodebuild -project IPATool.xcodeproj -scheme IPATool -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build > /tmp/xcode.log 2>&1
code=$?
grep -E 'error:|BUILD' /tmp/xcode.log | head -30
if [ $code -ne 0 ]; then grep 'error:' /tmp/xcode.log | head -10 | while IFS= read -r line; do echo "::error::$line"; done; exit $code; fi
cd ..
mkdir -p Payload
cp -R sandbox-app/build/Build/Products/Release-iphoneos/IPATool.app Payload/
zip -qry APP.ipa Payload
ls -lh APP.ipa
