# ldprobe test IPA 2026-12-23 (zhosix/ldprobe PoC, iOS 17+, unsigned)
all:
	set -euo pipefail; \
	echo "::notice::stage xcode"; xcodebuild -version; \
	rm -rf ldprobe work; \
	git clone https://github.com/zhosix/ldprobe.git ldprobe; \
	git -C ldprobe checkout 8516a4e8d526cb2c7b9dc10d41c365f39af16072; \
	echo "::notice::stage build"; \
	cd ldprobe; SKIP_CODESIGN=1 ./poc/build.sh; cd ..; \
	echo "::notice::stage find-app"; find ldprobe -name '*.app' -maxdepth 6 -print; \
	APP="$$(find ldprobe -name 'LDProbe.app' -maxdepth 6 | head -1)"; \
	test -n "$$APP"; test -f "$$APP/LDProbe"; test -f "$$APP/Info.plist"; \
	mkdir -p work/Payload; cp -R "$$APP" work/Payload/LDProbe.app; \
	/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' work/Payload/LDProbe.app/Info.plist; \
	/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' work/Payload/LDProbe.app/Info.plist || true; \
	mkdir -p /tmp/tools; arch="$$(uname -m)"; case "$$arch" in arm64) asset=ldid_macosx_arm64;; x86_64) asset=ldid_macosx_x86_64;; *) echo "::error::unsupported arch $$arch"; exit 1;; esac; \
	curl -fsSL "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/$$asset" -o /tmp/tools/ldid; chmod +x /tmp/tools/ldid; \
	/tmp/tools/ldid -S work/Payload/LDProbe.app/LDProbe; \
	cd work; zip -qry ../APP.ipa Payload; cd ..; \
	unzip -l APP.ipa; shasum -a 256 APP.ipa; ls -lh APP.ipa
	git config user.name "github-actions"; git config user.email "actions@github.com"; \
	git checkout -B ldprobe-ipa; git add -f APP.ipa; git commit -m "ldprobe test IPA"; git push -f origin ldprobe-ipa; \
	echo "::notice::ipa-pushed-branch ldprobe-ipa"
