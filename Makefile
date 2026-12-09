SHELL := /bin/bash
.SHELLFLAGS := -o pipefail -c

all: ipa

ipa:
	mkdir -p sandbox-app/Assets.xcassets/AppIcon.appiconset
	base64 -D sandbox-app/icon.b64 > sandbox-app/Assets.xcassets/AppIcon.appiconset/icon-1024.png
	printf '%s' '{"images":[{"filename":"icon-1024.png","idiom":"iphone","scale":"1x","size":"1024x1024"},{"filename":"icon-1024.png","idiom":"ipad","scale":"1x","size":"1024x1024"},{"filename":"icon-1024.png","idiom":"ios-marketing","scale":"1x","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' > sandbox-app/Assets.xcassets/AppIcon.appiconset/Contents.json
	printf '%s' '{"info":{"author":"xcode","version":1}}' > sandbox-app/Assets.xcassets/Contents.json
	brew list xcodegen >/dev/null 2>&1 || brew install xcodegen
	cd sandbox-app && xcodegen generate
	cd sandbox-app && xcodebuild -project IPATool.xcodeproj -scheme IPATool -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build 2>&1 | tee /tmp/app_build.log
	mkdir -p Payload
	cp -R sandbox-app/build/Build/Products/Release-iphoneos/IPATool.app Payload/
	zip -qry APP.ipa Payload
	ls -lh APP.ipa
