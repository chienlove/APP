# StoreiOS Files 1.0 — Filza-style file manager, new UI, hotd0g layer only (GPL-3.0)
all:
	set -euo pipefail; \
	echo "::notice::stage xcode"; xcodebuild -version; \
	rm -rf upstream src app simapp Payload; mkdir -p src; \
	echo "::notice::stage fetch-ours"; \
	for f in main.m Info.plist entitlements.plist; do curl -fsSL https://raw.githubusercontent.com/chienlove/APP/main/storeios-files/$$f -o src/$$f; done; \
	grep -q 'StoreiOS Files 1.0' src/main.m; grep -q 'SFBrowserVC' src/main.m; \
	! grep -q 'WQCache\|wq_purge\|CacheCleaner' src/main.m; \
	echo "::notice::stage clone-upstream"; git clone https://github.com/kolbicz/WQFiles.git upstream; \
	git -C upstream checkout c5b0bfde64796e3570dfc8d85e42169921ef81a2; \
	cp upstream/WQHotdog.h upstream/WQHotdog.m upstream/WQAccess.h upstream/WQAccessSafety.h upstream/WQLocalization.h upstream/WQLaunchServices.h upstream/LICENSE src/; \
	ls src; test ! -e src/WQCache.m; test ! -e src/main.m.orig; \
	curl -fsSL https://muse.ai/files/1384062721448835/1191146629996297/47y7owvvmdjt1buaaf2zibot/AppIcon1024-finder.png -o /tmp/AppIcon1024.png; \
	mkdir -p 'Payload/StoreiOSFiles.app'; cp src/Info.plist src/LICENSE 'Payload/StoreiOSFiles.app/'; \
	sips -z 120 120 /tmp/AppIcon1024.png --out 'Payload/StoreiOSFiles.app/AppIcon60x60@2x.png' >/dev/null; \
	sips -z 180 180 /tmp/AppIcon1024.png --out 'Payload/StoreiOSFiles.app/AppIcon60x60@3x.png' >/dev/null; \
	sips -z 152 152 /tmp/AppIcon1024.png --out 'Payload/StoreiOSFiles.app/AppIcon76x76@2x.png' >/dev/null; \
	sips -z 167 167 /tmp/AppIcon1024.png --out 'Payload/StoreiOSFiles.app/AppIcon83.5x83.5@2x.png' >/dev/null; \
	echo "::notice::stage compile-device"; \
	SDK=$$(xcrun --sdk iphoneos --show-sdk-path); \
	clang -arch arm64 -isysroot $$SDK -miphoneos-version-min=15.0 -fobjc-arc -O2 -Wno-deprecated-declarations -Isrc src/main.m src/WQHotdog.m -framework UIKit -framework Foundation -framework UniformTypeIdentifiers -framework Security -lz -o 'Payload/StoreiOSFiles.app/StoreiOSFiles' 2>/tmp/clang.err || { python3 -c "import pathlib;ls=pathlib.Path('/tmp/clang.err').read_text(errors='replace').splitlines();print('::error::'+'%0A'.join(ls[:40]))"; exit 1; }; \
	codesign -f -s - --entitlements src/entitlements.plist 'Payload/StoreiOSFiles.app'; \
	zip -qry APP.ipa Payload; \
	echo "::notice::stage verify"; unzip -t APP.ipa >/dev/null; unzip -l APP.ipa; \
	/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' 'Payload/StoreiOSFiles.app/Info.plist'; \
	/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' 'Payload/StoreiOSFiles.app/Info.plist'; \
	! strings 'Payload/StoreiOSFiles.app/StoreiOSFiles' | grep -qi 'cache cleaner'; \
	strings 'Payload/StoreiOSFiles.app/StoreiOSFiles' | grep -q 'Bảng tạm'; \
	echo "::notice::stage preview-sim"; \
	mkdir -p simapp/StoreiOSFiles.app; cp -R Payload/StoreiOSFiles.app/. simapp/StoreiOSFiles.app/; \
	SSDK=$$(xcrun --sdk iphonesimulator --show-sdk-path); \
	clang -arch arm64 -isysroot $$SSDK -mios-simulator-version-min=15.0 -fobjc-arc -O2 -Wno-deprecated-declarations -Isrc src/main.m src/WQHotdog.m -framework UIKit -framework Foundation -framework UniformTypeIdentifiers -framework Security -lz -o simapp/StoreiOSFiles.app/StoreiOSFiles || echo '::warning::sim compile failed'; \
	DEV=$$(xcrun simctl list devices available | grep -E 'iPhone' | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'); echo "sim device $$DEV"; \
	if [ -n "$$DEV" ]; then xcrun simctl boot $$DEV || true; xcrun simctl bootstatus $$DEV -b || true; xcrun simctl install $$DEV simapp/StoreiOSFiles.app || true; xcrun simctl launch $$DEV net.storeios.files || true; sleep 4; xcrun simctl io $$DEV screenshot preview.png || true; fi; \
	ls -lh APP.ipa preview.png 2>/dev/null || ls -lh APP.ipa; shasum -a 256 APP.ipa; \
	git config user.name "github-actions"; git config user.email "actions@github.com"; \
	git checkout -B storeios-files-ipa; git add -f APP.ipa; git add -f preview.png 2>/dev/null || true; \
	git commit -m "StoreiOS Files 1.0 IPA"; git push -f origin storeios-files-ipa; \
	echo "::notice::ipa-pushed-branch storeios-files-ipa"
