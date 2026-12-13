all: ipa

ipa:
	SDK=$$(xcrun --sdk iphoneos --show-sdk-path); \
	clang -arch arm64 -isysroot $$SDK -miphoneos-version-min=15.0 \
	  -dynamiclib -framework Foundation -framework UIKit \
	  -install_name @rpath/FakeOS-v26.dylib \
	  -o FakeOS-v26.dylib fakeos/FakeOS.m
	file FakeOS-v26.dylib
	rm -f APP.ipa
	zip -qry APP.ipa FakeOS-v26.dylib fakeos/FakeOS.m
	ls -lh APP.ipa FakeOS-v26.dylib
