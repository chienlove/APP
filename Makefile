# Adsterra revenue viewer IPA v1.5 2026-12-19
all:
	set -euo pipefail; \
	echo "::notice::stage xcode"; xcodebuild -version; \
	rm -rf work; mkdir -p work/Payload/Adsterra.app; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/adsterra-app/adsterra/App.swift -o work/App.swift; \
	grep -Fq 'api3.adsterratools.com' work/App.swift; \
	SDK="$$(xcrun --sdk iphoneos --show-sdk-path)"; \
	echo "::notice::stage compile sdk=$$SDK"; \
	xcrun -sdk iphoneos swiftc -O -parse-as-library -target arm64-apple-ios16.0 -sdk "$$SDK" work/App.swift -o work/Payload/Adsterra.app/Adsterra; \
	printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' '<plist version="1.0"><dict>' '<key>CFBundleExecutable</key><string>Adsterra</string>' '<key>CFBundleIdentifier</key><string>net.storeios.adsterra</string>' '<key>CFBundleName</key><string>Adsterra</string>' '<key>CFBundleDisplayName</key><string>Adsterra</string>' '<key>CFBundlePackageType</key><string>APPL</string>' '<key>CFBundleShortVersionString</key><string>1.0</string>' '<key>CFBundleVersion</key><string>1</string>' '<key>LSRequiresIPhoneOS</key><true/>' '<key>MinimumOSVersion</key><string>16.0</string>' '<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>' '<key>CFBundleIcons</key><dict><key>CFBundlePrimaryIcon</key><dict><key>CFBundleIconFiles</key><array><string>AppIcon1024</string></array><key>CFBundleIconName</key><string>AppIcon1024</string></dict></dict>' '<key>UILaunchStoryboardName</key><string></string>' '</dict></plist>' > work/Payload/Adsterra.app/Info.plist; \
	python3 -c "import struct,zlib; W=1024; rows=[]; [rows.append(b'\x00'+b''.join((b'\xff\xff\xff' if (abs(x-512)<(y-180)*0.62 and y>180 and not (abs(x-512)<(y-430)*0.55 and y>430)) else b'\xe0\x00\x1a') for x in range(W))) for y in range(W)]; raw=b''.join(rows); chunk=lambda t,d: struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d)&0xffffffff); png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',W,W,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(raw))+chunk(b'IEND',b''); open('work/Payload/Adsterra.app/AppIcon1024.png','wb').write(png)"; \
	mkdir -p /tmp/tools; arch="$$(uname -m)"; case "$$arch" in arm64) asset=ldid_macosx_arm64;; x86_64) asset=ldid_macosx_x86_64;; *) echo "::error::unsupported arch $$arch"; exit 1;; esac; \
	curl -fsSL "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/$$asset" -o /tmp/tools/ldid; chmod +x /tmp/tools/ldid; \
	/tmp/tools/ldid -S work/Payload/Adsterra.app/Adsterra; \
	cd work; zip -qry ../APP.ipa Payload; cd ..; \
	unzip -l APP.ipa; shasum -a 256 APP.ipa; ls -lh APP.ipa
