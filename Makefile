all: ipa

ipa:
	set -e; \
	mkdir -p fakeos; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/fakeos-v33/fakeos/FakeOS.m -o fakeos/FakeOS.m; \
	curl -fsSL https://raw.githubusercontent.com/chienlove/APP/fakeos-v33/fakeos/rebind.m -o fakeos/rebind.m; \
	grep -Fq '18.7.12' fakeos/FakeOS.m; \
	grep -Fq '22H390' fakeos/FakeOS.m; \
	SDK=$$(xcrun --sdk iphoneos --show-sdk-path); \
	clang -arch arm64 -isysroot $$SDK -miphoneos-version-min=15.0 \
	  -dynamiclib -Wl,-undefined,dynamic_lookup -framework Foundation -framework UIKit \
	  -install_name @rpath/FakeOS-v33.dylib \
	  -o FakeOS-v33.dylib fakeos/FakeOS.m fakeos/rebind.m > /tmp/app_build.log 2>&1 || { grep -E 'error:|warning:' /tmp/app_build.log | head -20 | while IFS= read -r l; do echo "::error::$$l"; done; cat /tmp/app_build.log; exit 1; }; \
	file FakeOS-v33.dylib; \
	nm -u FakeOS-v33.dylib | grep CFCopySystemVersionDictionary && { echo "::error::CFCopy still undefined"; exit 1; } || echo "CFCopy check ok"; \
	rm -f APP.ipa; \
	zip -qry APP.ipa FakeOS-v33.dylib fakeos/FakeOS.m; \
	ls -lh APP.ipa FakeOS-v33.dylib

# FakeOS v33 WAImmortal-style build retry1
