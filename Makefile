all: ipa

ipa:
	SDK=$$(xcrun --sdk iphoneos --show-sdk-path); \
	clang -arch arm64 -isysroot $$SDK -miphoneos-version-min=15.0 \
	  -dynamiclib -Wl,-undefined,dynamic_lookup -framework Foundation -framework UIKit \
	  -install_name @rpath/FakeOS-v31.dylib \
	  -o FakeOS-v31.dylib fakeos/FakeOS.m > /tmp/app_build.log 2>&1 || { grep -E 'error:|warning:' /tmp/app_build.log | head -20 | while IFS= read -r l; do echo "::error::$$l"; done; cat /tmp/app_build.log; exit 1; }
	file FakeOS-v31.dylib
	nm -u FakeOS-v31.dylib | grep CFCopySystemVersionDictionary && { echo "::error::CFCopy still undefined"; exit 1; } || echo "CFCopy check ok"
	rm -f APP.ipa
	zip -qry APP.ipa FakeOS-v31.dylib fakeos/FakeOS.m
	ls -lh APP.ipa FakeOS-v31.dylib

# v31 retry
