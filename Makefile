# WQFiles 0.9.92 Finder UI build v2 2026-12-25 (GPL-3.0; Filza-style, no cleanup)
all:
	set -euo pipefail; \
	echo "::notice::stage xcode"; xcodebuild -version; \
	rm -rf upstream; \
	echo "::notice::stage clone"; git clone https://github.com/kolbicz/WQFiles.git upstream; \
	git -C upstream checkout c5b0bfde64796e3570dfc8d85e42169921ef81a2; \
	grep -A1 CFBundleShortVersionString upstream/Info.plist | grep -q 0.9.92; \
	test -d upstream/vi.lproj; test -f upstream/icons/AppIcon1024.png; \
	echo "::notice::stage patch"; curl -fsSL https://raw.githubusercontent.com/chienlove/APP/main/patches/wqfiles-ipa.py -o /tmp/wqfiles-ipa.py; \
	python3 /tmp/wqfiles-ipa.py upstream/main.m; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/main/patches/wqfiles-finder-ui.py -o /tmp/wqfiles-finder-ui.py; \
	python3 /tmp/wqfiles-finder-ui.py upstream; \
	grep -q 'WQFinderUI2026' upstream/main.m; grep -q 'face.smiling.fill' upstream/main.m; \
	curl -fsSL https://muse.ai/files/1384062721448835/1191146629996297/47y7owvvmdjt1buaaf2zibot/AppIcon1024-finder.png -o /tmp/AppIcon1024.png; \
	cp /tmp/AppIcon1024.png upstream/icons/AppIcon1024.png; cp /tmp/AppIcon1024.png upstream/icons/AppIcon1024-dark.png; cp /tmp/AppIcon1024.png upstream/icons/AppIcon1024-tinted.png; \
	grep -q 'caseInsensitiveCompare:@"ipa"' upstream/main.m; \
	echo "::notice::stage build"; cd upstream; ./build.sh > /tmp/build.log 2>&1 || { python3 -c "import pathlib;lines=pathlib.Path('/tmp/build.log').read_text(errors='replace').splitlines();print('::error::'+'%0A'.join(lines[-25:]))"; exit 1; }; tail -5 /tmp/build.log; cd ..; \
	test -f upstream/WQFiles.ipa; cp upstream/WQFiles.ipa APP.ipa; \
	echo "::notice::stage verify"; unzip -t APP.ipa > /dev/null; unzip -l APP.ipa > /tmp/ipa-list.txt; grep -c WQFiles.app /tmp/ipa-list.txt; \
	rm -rf /tmp/ipa-check; mkdir -p /tmp/ipa-check; unzip -q APP.ipa -d /tmp/ipa-check; \
	/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' /tmp/ipa-check/Payload/WQFiles.app/Info.plist; \
	/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /tmp/ipa-check/Payload/WQFiles.app/Info.plist; \
	/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' /tmp/ipa-check/Payload/WQFiles.app/Info.plist; \
	test -d /tmp/ipa-check/Payload/WQFiles.app/vi.lproj; \
	echo "::notice::stage repack-test"; rm -rf /tmp/repack; mkdir -p /tmp/repack; \
	cp -R /tmp/ipa-check/Payload /tmp/repack/Payload; \
	cd /tmp/repack && zip -qry /tmp/repacked.ipa Payload && cd - > /dev/null; \
	unzip -l /tmp/repacked.ipa > /tmp/repack-list.txt; grep -q 'Payload/WQFiles.app/Info.plist' /tmp/repack-list.txt; \
	unzip -t /tmp/repacked.ipa > /dev/null; echo "::notice::repack-ok"; \
	shasum -a 256 APP.ipa; ls -lh APP.ipa; \
	git config user.name "github-actions"; git config user.email "actions@github.com"; \
	git checkout -B wqfiles-finder-ui; git add -f APP.ipa; git commit -m "WQFiles 0.9.92 Finder UI IPA"; git push -f origin wqfiles-finder-ui; \
	echo "::notice::ipa-pushed-branch wqfiles-finder-ui"
