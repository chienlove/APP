all: ipa

ipa:
	set -x; mkdir -p sandbox-app/Assets.xcassets/AppIcon.appiconset
	base64 -D sandbox-app/icon.b64 > sandbox-app/Assets.xcassets/AppIcon.appiconset/icon-1024.png
	printf '%s' '{"images":[{"filename":"icon-1024.png","idiom":"iphone","scale":"1x","size":"1024x1024"},{"filename":"icon-1024.png","idiom":"ipad","scale":"1x","size":"1024x1024"},{"filename":"icon-1024.png","idiom":"ios-marketing","scale":"1x","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' > sandbox-app/Assets.xcassets/AppIcon.appiconset/Contents.json
	printf '%s' '{"info":{"author":"xcode","version":1}}' > sandbox-app/Assets.xcassets/Contents.json
	curl -sL https://github.com/yonaskolb/XcodeGen/releases/download/2.42.0/xcodegen.zip -o /tmp/xcodegen.zip && unzip -oq /tmp/xcodegen.zip -d /tmp && /tmp/xcodegen/bin/xcodegen --version
	cd sandbox-app && /tmp/xcodegen/bin/xcodegen generate
	cd sandbox-app && xcodebuild -project IPATool.xcodeproj -scheme IPATool -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
	mkdir -p Payload
	cp -R sandbox-app/build/Build/Products/Release-iphoneos/IPATool.app Payload/
	zip -qry APP.ipa Payload
	ls -lh APP.ipa
