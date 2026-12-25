#!/usr/bin/env python3
# WQFiles IPA pack/unpack supplement (GPL-3.0, same license as WQFiles).
# 1) .ipa files get the same Extract treatment as .zip (tap + long-press).
# 2) Compressing a Payload folder (or a folder containing Payload/*.app)
#    produces a .ipa keeping the Payload/*.app structure instead of a .zip.
import pathlib, sys

p = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "main.m")
s = p.read_text()

old_tap = 'if ([self canEditHere] && [item.name.pathExtension caseInsensitiveCompare:@"zip"] == NSOrderedSame) {'
new_tap = 'if ([self canEditHere] && ([item.name.pathExtension caseInsensitiveCompare:@"zip"] == NSOrderedSame || [item.name.pathExtension caseInsensitiveCompare:@"ipa"] == NSOrderedSame)) {'
assert s.count(old_tap) == 1, "tap anchor"
s = s.replace(old_tap, new_tap)

old_menu = '''            if (!current.isDir && current.isRegular &&
                [current.name.pathExtension caseInsensitiveCompare:@"zip"] == NSOrderedSame) {'''
new_menu = '''            if (!current.isDir && current.isRegular &&
                ([current.name.pathExtension caseInsensitiveCompare:@"zip"] == NSOrderedSame ||
                 [current.name.pathExtension caseInsensitiveCompare:@"ipa"] == NSOrderedSame)) {'''
assert s.count(old_menu) == 1, "menu anchor"
s = s.replace(old_menu, new_menu)

old_compress = '''- (void)compressPaths:(NSArray<NSString *> *)paths
{
    NSString *base = paths.count == 1 ? paths.firstObject.lastPathComponent : @"Archive";
    NSString *zipName = [self unusedName:base extension:@"zip"];'''
new_compress = '''- (void)compressPaths:(NSArray<NSString *> *)paths
{
    // IPA packaging: a Payload folder, or a folder holding Payload/*.app,
    // compresses to a .ipa with the Payload structure at the archive root.
    NSString *extension = @"zip";
    NSString *appName = nil;
    if (paths.count == 1) {
        NSString *only = paths.firstObject;
        NSFileManager *fm = NSFileManager.defaultManager;
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:only isDirectory:&isDir] && isDir) {
            NSString *payload = [only.lastPathComponent isEqualToString:@"Payload"]
                ? only : [only stringByAppendingPathComponent:@"Payload"];
            for (NSString *name in [fm contentsOfDirectoryAtPath:payload error:nil]) {
                if ([name.pathExtension caseInsensitiveCompare:@"app"] == NSOrderedSame) {
                    extension = @"ipa";
                    appName = name.stringByDeletingPathExtension;
                    if (![payload isEqualToString:only]) {
                        NSMutableArray<NSString *> *children = [NSMutableArray new];
                        for (NSString *child in [fm contentsOfDirectoryAtPath:only error:nil])
                            [children addObject:[only stringByAppendingPathComponent:child]];
                        if (children.count) paths = children;
                    }
                    break;
                }
            }
        }
    }
    NSString *base = paths.count == 1 ? paths.firstObject.lastPathComponent : @"Archive";
    if (appName.length) base = appName;
    NSString *zipName = [self unusedName:base extension:extension];'''
assert s.count(old_compress) == 1, "compress anchor"
s = s.replace(old_compress, new_compress)

p.write_text(s)
print("wqfiles-ipa patch applied")
