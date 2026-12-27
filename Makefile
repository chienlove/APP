# IPATool Install 1.0 — cai IPA mot cham + nhan biet loai IPA, 2026-12-27
all:
	set -euo pipefail; \
	echo "::notice::stage xcode"; xcodebuild -version; \
	rm -rf work; mkdir -p work/Payload/IPAToolInstall.app; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/ipatool-install/ipatool-install/App.swift -o work/App.swift; \
	grep -Fq 'IPAToolInstallApp' work/App.swift; grep -Fq 'decryptedUnsigned' work/App.swift; \
	SDK="$$(xcrun --sdk iphoneos --show-sdk-path)"; \
	echo "::notice::stage compile sdk=$$SDK"; \
	xcrun -sdk iphoneos swiftc -O -parse-as-library -target arm64-apple-ios16.0 -sdk "$$SDK" work/App.swift -o work/Payload/IPAToolInstall.app/IPAToolInstall 2>/tmp/swiftc.err || { python3 -c "import pathlib;ls=pathlib.Path('/tmp/swiftc.err').read_text(errors='replace').splitlines();print('::error::'+'%0A'.join(ls[:50]))"; exit 1; }; \
	printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' '<plist version="1.0"><dict>' '<key>CFBundleExecutable</key><string>IPAToolInstall</string>' '<key>CFBundleIdentifier</key><string>net.storeios.ipatoolinstall</string>' '<key>CFBundleName</key><string>IPATool Install</string>' '<key>CFBundleDisplayName</key><string>IPATool Install</string>' '<key>CFBundlePackageType</key><string>APPL</string>' '<key>CFBundleShortVersionString</key><string>1.0</string>' '<key>CFBundleVersion</key><string>1</string>' '<key>LSRequiresIPhoneOS</key><true/>' '<key>MinimumOSVersion</key><string>16.0</string>' '<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>' '<key>CFBundleIcons</key><dict><key>CFBundlePrimaryIcon</key><dict><key>CFBundleIconFiles</key><array><string>AppIcon1024</string></array><key>CFBundleIconName</key><string>AppIcon1024</string></dict></dict>' '<key>UILaunchStoryboardName</key><string></string>' '<key>NSLocalNetworkUsageDescription</key><string>IPATool Install mở máy chủ cục bộ trên máy này để iOS cài IPA nguyên trạng.</string>' '<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>' '</dict></plist>' > work/Payload/IPAToolInstall.app/Info.plist; \
	python3 -c "import struct,zlib,math; W=1024; rows=[]; \
	def px(x,y): \
	 t=(x+y)/(2*W); r=int(26+(115-26)*t); g=int(115+(64-115)*t); b=int(255+(242-255)*t); \
	 dx=x-512; \
	 arrow=(abs(dx)<58 and 215<y<520) or (abs(dx)<(y-460)*0.95 and 460<y<600); \
	 tray=(262<x<762 and 720<y<800) or (262<x<332 and 640<y<800) or (692<x<762 and 640<y<800); \
	 return b'\xff\xff\xff' if (arrow or tray) else bytes((r,g,b)); \
	[rows.append(b'\x00'+b''.join(px(x,y) for x in range(W))) for y in range(W)]; raw=b''.join(rows); chunk=lambda t,d: struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d)&0xffffffff); png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',W,W,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(raw))+chunk(b'IEND',b''); open('work/Payload/IPAToolInstall.app/AppIcon1024.png','wb').write(png)"; \
	mkdir -p /tmp/tools; arch="$$(uname -m)"; case "$$arch" in arm64) asset=ldid_macosx_arm64;; x86_64) asset=ldid_macosx_x86_64;; *) echo "::error::unsupported arch $$arch"; exit 1;; esac; \
	curl -fsSL "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/$$asset" -o /tmp/tools/ldid; chmod +x /tmp/tools/ldid; \
	/tmp/tools/ldid -S work/Payload/IPAToolInstall.app/IPAToolInstall; \
	cd work; zip -qry ../APP.ipa Payload; cd ..; \
	unzip -t APP.ipa >/dev/null; unzip -l APP.ipa; ls -lh APP.ipa; shasum -a 256 APP.ipa; \
	git config user.name "github-actions"; git config user.email "actions@github.com"; \
	git checkout -B ipatool-install-ipa; git add -f APP.ipa; \
	git commit -m "IPATool Install 1.0 IPA"; git push -f origin ipatool-install-ipa; \
	echo "::notice::ipa-pushed-branch ipatool-install-ipa"
