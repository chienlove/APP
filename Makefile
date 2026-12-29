# SideStore vi4.7-direct9-appleauth test 2026-12-29 retry12 anisette-source-indicator white-text-fix (direct9 + apple-auth v0.1.6 Mac identity on-device anisette, remote fallback)
all:
	set -euo pipefail; \
	echo "::notice::stage xcode $(uname -m) $(xcodebuild -version | tr "\n" " ")"; xcodebuild -version; xcodebuild -showsdks | grep -i iphoneos || true; \
	rm -rf upstream; \
	echo "::notice::stage clone"; git clone --filter=blob:none https://github.com/SideStore/SideStore.git upstream; \
	git -C upstream checkout 613382511840fe3a8bcbb604eeb16edee492ce8e; \
	echo "::notice::stage submodule"; git -C upstream submodule update --init --recursive; \
	actual="$$(git -C upstream/Dependencies/minimuxer rev-parse HEAD)"; \
	echo "minimuxer HEAD: $$actual"; \
	test "$$actual" = "f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb"; \
	echo "::notice::stage patch"; curl -fsSL https://raw.githubusercontent.com/chienlove/APP/sidestore-heartbeat-build/patches/minimuxer-heartbeat.patch -o /tmp/minimuxer-heartbeat.patch; \
	git -C upstream/Dependencies/minimuxer apply --check /tmp/minimuxer-heartbeat.patch; \
	git -C upstream/Dependencies/minimuxer apply /tmp/minimuxer-heartbeat.patch; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/sidestore-heartbeat-build/patches/sidestore-vi.patch -o /tmp/sidestore-vi.patch; \
	git -C upstream apply --check /tmp/sidestore-vi.patch; \
	git -C upstream apply /tmp/sidestore-vi.patch; \
	grep -Fq 'Mac OS X;26.6;25F84' upstream/SideStore/AppConstants.swift; \
	grep -Fq 'let resolvedClientInfo   = AppConstants.Anisette.defaultClientInfo' upstream/SideStore/Core/Anisette/AnisetteConfigManager.swift; \
	grep -Fq 'useOnDeviceAnisette): false' 'upstream/AltStore/Core/Extensions/UserDefaults+AltStore.swift'; \
	grep -Fq 'Việt hóa: Chien Love' upstream/AltStore/Settings/SettingsViewController.swift; \
	grep -Fq 'holdLockdownHeartbeat(serviceName: serviceName)' upstream/Dependencies/minimuxer/DeviceGateway/idevice/IdeviceGateway.swift; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/sidestore-heartbeat-build/patches/minimuxer-direct.patch -o /tmp/minimuxer-direct.patch; \
	git -C upstream/Dependencies/minimuxer apply --check /tmp/minimuxer-direct.patch; \
	git -C upstream/Dependencies/minimuxer apply /tmp/minimuxer-direct.patch; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/sidestore-heartbeat-build/patches/sidestore-direct.patch -o /tmp/sidestore-direct.patch; \
	git -C upstream apply --check /tmp/sidestore-direct.patch; \
	git -C upstream apply /tmp/sidestore-direct.patch; \
	grep -Fq 'case directLocal' upstream/Dependencies/minimuxer/Sources/MinimuxerApi.swift; \
	grep -Fq 'IPV6_BOUND_IF' upstream/Dependencies/minimuxer/Sources/Services/DirectLockdownProxy.swift; \
	grep -Fq '::ffff:' upstream/Dependencies/minimuxer/Sources/Services/NetworkObserverService.swift; \
	grep -Fq 'Kết nối trực tiếp không VPN' 'upstream/SideStore/Views/Settings/Advanced/Connection/ConnectionConfigView.swift'; \
	grep -Fq 'useDirectConnection): false' 'upstream/AltStore/Core/Extensions/UserDefaults+AltStore.swift'; \
	grep -Fq 'refreshDirectStatus' 'upstream/SideStore/Views/Settings/Advanced/Connection/ConnectionConfigView.swift'; \
	grep -Fq '.padding(.top, 16)' 'upstream/SideStore/Views/Settings/Advanced/Connection/ConnectionConfigView.swift'; \
	grep -Fq '.background(Color(.systemGroupedBackground))' 'upstream/SideStore/Views/Settings/Advanced/Connection/ConnectionConfigView.swift'; \
	grep -Fq 'SideStore không kết nối được tới điểm cuối của thiết bị' upstream/SideStore/Core/Operations/Errors/OperationError.swift; \
	grep -Fq '!ConnectionConfig.shared.useDirectConnection' upstream/SideStore/Core/Operations/PipelineRunner.swift; \
	grep -Fq 'profileDates' upstream/SideStore/Core/Operations/StandaloneOperations/InjectBatchProfilesOperation.swift; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/sidestore-heartbeat-build/patches/sidestore-direct7.patch -o /tmp/sidestore-direct7.patch; \
	git -C upstream apply --check /tmp/sidestore-direct7.patch; \
	git -C upstream apply /tmp/sidestore-direct7.patch; \
	grep -Fq 'ensureLockdownRecordAvailable' upstream/SideStore/Core/Pairing/PairingFileManager.swift; \
	grep -Fq 'Chỉ Remote Pairing' 'upstream/SideStore/Views/Settings/Advanced/Connection/ConnectionConfigView.swift'; \
	grep -Fq 'profileInstall=success' upstream/SideStore/Core/DeviceApi/MinimuxerWrapper.swift; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/sidestore-heartbeat-build/patches/sidesign-direct9.patch -o /tmp/sidesign-direct9.patch; \
	git -C upstream/Dependencies/SideSign apply --check /tmp/sidesign-direct9.patch; \
	git -C upstream/Dependencies/SideSign apply /tmp/sidesign-direct9.patch; \
	grep -Fq 'com.apple.dt.Xcode' upstream/Dependencies/SideSign/Sources/DeveloperPortal/Authentication.swift; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/sidestore-heartbeat-build/patches/sidestore-direct8.patch -o /tmp/sidestore-direct8.patch; \
	git -C upstream apply --check /tmp/sidestore-direct8.patch; \
	git -C upstream apply /tmp/sidestore-direct8.patch; \
	grep -Fq 'attempt < 20' upstream/SideStore/Core/Operations/StandaloneOperations/SignInOperation.swift; \
	grep -Fq 'Apple ID của bạn được dùng để cấu hình' upstream/AltStore/Authentication/Authentication.storyboard; \
	grep -Fq 'Việt hóa: Chien Love' upstream/AltStore/Settings/SettingsViewController.swift; \
	echo "::notice::stage appleauth"; curl -fsSL https://github.com/apple-auth/apple-auth/releases/download/v0.1.6/AppleAuth.zip -o /tmp/AppleAuth.zip; 	rm -rf /tmp/appleauth-pkg upstream/Dependencies/AppleAuth; mkdir -p /tmp/appleauth-pkg; unzip -q /tmp/AppleAuth.zip -d /tmp/appleauth-pkg; 	pkg="$$(find /tmp/appleauth-pkg -maxdepth 3 -name Package.swift -print -quit)"; test -n "$$pkg"; cp -R "$$(dirname "$$pkg")" upstream/Dependencies/AppleAuth; 	test -d upstream/Dependencies/AppleAuth/Artifacts/apple_auth.xcframework; 	mkdir -p upstream/Dependencies/AppleAuth/Sources/AppleAuthNative/include/apple_auth; \
	cp upstream/Dependencies/AppleAuth/Artifacts/apple_auth.xcframework/ios-arm64/Headers/apple_auth/*.h upstream/Dependencies/AppleAuth/Sources/AppleAuthNative/include/apple_auth/; \
	printf '%s\n' 'module AppleAuthNative {' '    header "apple_auth/client_c_api.h"' '    export *' '}' > upstream/Dependencies/AppleAuth/Sources/AppleAuthNative/include/module.modulemap; \
	printf '%s\n' 'int appleauth_native_dummy(void) { return 0; }' > upstream/Dependencies/AppleAuth/Sources/AppleAuthNative/dummy.c; \
	printf '%s\n' '// swift-tools-version: 5.9' 'import PackageDescription' 'let package = Package(name: "AppleAuth", platforms: [.iOS(.v13), .macOS(.v12)], products: [.library(name: "AppleAuth", targets: ["AppleAuth"])], targets: [.target(name: "AppleAuthNative", cSettings: [.headerSearchPath("../../Artifacts/apple_auth.xcframework/ios-arm64/Headers")], linkerSettings: [.linkedLibrary("c++"), .linkedLibrary("z"), .linkedFramework("CoreFoundation"), .unsafeFlags(["-L", "Dependencies/AppleAuth/Artifacts/apple_auth.xcframework/ios-arm64", "-lapple_auth"])]), .target(name: "AppleAuth", dependencies: ["AppleAuthNative"])])' > upstream/Dependencies/AppleAuth/Package.swift; \
	grep -rl 'import apple_auth' upstream/Dependencies/AppleAuth/Sources/AppleAuth | xargs sed -i '' 's/import apple_auth/import AppleAuthNative/'; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/sidestore-heartbeat-build/patches/sidestore-appleauth.patch -o /tmp/sidestore-appleauth.patch; 	git -C upstream apply --check /tmp/sidestore-appleauth.patch; 	git -C upstream apply /tmp/sidestore-appleauth.patch; 	grep -Fq 'replacingOccurrences(of: "<macOS;"' upstream/SideStore/Core/Anisette/AppleAuthAnisetteManager.swift; \
	grep -Fq 'AppleAuthAnisetteManager.shared.disable()' upstream/SideStore/Core/Operations/StandaloneOperations/SignInOperation.swift; \
	grep -Fq 'AppleAuthAnisetteManager.shared.fetchAnisetteData' upstream/SideStore/Core/Anisette/AnisetteProvider.swift; 	grep -Fq 'Dependencies/AppleAuth' upstream/AltStore.xcodeproj/project.pbxproj; 	echo "::notice::stage tools"; mkdir -p /tmp/tools; arch="$$(uname -m)"; case "$$arch" in arm64) asset=ldid_macosx_arm64;; x86_64) asset=ldid_macosx_x86_64;; *) echo "::error::unsupported arch $$arch"; exit 1;; esac; curl -fsSL "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/$$asset" -o /tmp/tools/ldid; chmod +x /tmp/tools/ldid; printf '#!/bin/sh\nexec cat\n' > /tmp/tools/xcbeautify; chmod +x /tmp/tools/xcbeautify; export PATH="/tmp/tools:$$PATH"; command -v ldid; command -v xcbeautify; ldid 2>&1 | head -1 || true; \
	echo "::notice::stage build"; cd upstream; \
	version="$$(python3 scripts/ci/workflow.py get-marketing-version)"; \
	python3 scripts/ci/workflow.py set-marketing-version "$${version}-vi4.7-direct9-appleauth3"; \
	status=0; { set -e; mkdir -p build/logs; echo "::notice::stage make-build"; NSUnbufferedIO=YES make -B build 2>&1 | tee build/logs/build.log | xcbeautify --renderer github-actions; echo "::notice::stage fakesign"; make fakesign | tee -a build/logs/build.log; echo "::notice::stage ipa"; make ipa | tee -a build/logs/build.log; } > /tmp/sidestore-build.log 2>&1 || status=$$?; cp /tmp/sidestore-build.log /tmp/app_build.log; tail -120 /tmp/sidestore-build.log; echo "::notice::build-status $$status"; test $$status -eq 0 || python3 -c "import pathlib; lines=[]; [lines.extend(pathlib.Path(p).read_text(errors='ignore').splitlines()) for p in ['/tmp/sidestore-build.log','build/logs/build.log'] if pathlib.Path(p).exists()]; hits=[x for x in lines if 'error:' in x.lower()][:20] or lines[-20:]; [print('::error::'+x.replace('%','%25').replace(chr(13),'%0D')[:500]) for x in hits]"; test $$status -eq 0; \
	echo "::notice::stage post-check"; ls -lh; ls -lh *.ipa 2>/dev/null || echo "::error::no ipa in upstream root"; \
	test -f SideStore.ipa; \
	cp SideStore.ipa ../APP.ipa; \
	cd ..; \
	unzip -l APP.ipa > /tmp/ipa-list.txt; grep -Fq 'Payload/SideStore.app/SideStore' /tmp/ipa-list.txt; echo "::notice::ipa-list-ok"; \
	rm -rf /tmp/ipa-check; mkdir -p /tmp/ipa-check; \
	unzip -q APP.ipa 'Payload/SideStore.app/Info.plist' -d /tmp/ipa-check; \
	bundle_id="$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' /tmp/ipa-check/Payload/SideStore.app/Info.plist)"; \
	echo "CFBundleIdentifier: $$bundle_id"; \
	case "$$bundle_id" in com.SideStore.SideStore*) ;; *) echo "Unexpected bundle ID" >&2; exit 1;; esac; \
	shasum -a 256 APP.ipa; ls -lh APP.ipa; \
	git config user.name "github-actions"; git config user.email "actions@github.com"; \
	git checkout -B sidestore-appleauth-ipa; git add -f APP.ipa; git commit -m "SideStore vi4.7-direct9-appleauth3 test IPA"; git push -f origin sidestore-appleauth-ipa; \
	echo "::notice::ipa-pushed-branch sidestore-appleauth-ipa"
