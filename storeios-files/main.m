// StoreiOS Files 1.3 — trình quản lý tập tin kiểu Filza cho máy không jailbreak.
// Giao diện và luồng quản lý tập tin viết mới hoàn toàn.
// Chỉ tái dùng tầng truy cập hotd0g (WQHotdog) từ kolbicz/WQFiles, GPL-3.0.
// Không có chức năng quét dọn rác / dọn bộ nhớ đệm / xóa dữ liệu ứng dụng.
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <sys/stat.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <zlib.h>
#import <objc/runtime.h>
#import "WQHotdog.h"

// ---- Cầu nối cho WQHotdog (nó cần wq_log + bản địa hóa) ----
void wq_log(NSString *format, ...) {
    va_list ap; va_start(ap, format);
    NSString *s = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);
    NSLog(@"[hotd0g] %@", s);
}
NSString *WQLocalized(NSString *key) { return key; }
NSString *WQLocalizedFormat(NSString *key, ...) {
    va_list ap; va_start(ap, key);
    NSString *s = [[NSString alloc] initWithFormat:key arguments:ap];
    va_end(ap);
    return s;
}

static UIColor *SFAccent(void) { return [UIColor colorWithRed:0.05 green:0.45 blue:0.95 alpha:1]; }
static NSString *SFDateStr(NSDate *d) {
    if (!d || d.timeIntervalSince1970 < 315532800) return @"";
    return [NSDateFormatter localizedStringFromDate:d dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
}
static NSString *SFDocuments(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}
static NSString *SFCanonical(NSString *path) {
    return [path hasPrefix:@"/var/"] ? [@"/private" stringByAppendingString:path] : path;
}
// hotd0g trên iOS 18 chỉ cấp: /private/var/mobile, Containers, Media.
// /private/var/mobile/Library bị từ chối trên iOS 15-18; /Library ở gốc
// là thư mục hệ thống thuộc root, hotd0g không cấp bao giờ.
static BOOL SFHotdogReachable(NSString *path) {
    NSString *c = SFCanonical(path);
    if ([c isEqualToString:@"/private/var/mobile/Library"] ||
        [c hasPrefix:@"/private/var/mobile/Library/"]) return NO;
    return wq_hotdog_supports(c);
}
static BOOL SFNoAccess(NSString *path) {
    NSString *c = SFCanonical(path);
    if ([c hasPrefix:SFDocuments()]) return NO;
    if (SFHotdogReachable(c)) return NO;
    return access(c.fileSystemRepresentation, R_OK | X_OK) != 0;
}
static void SFGrant(NSString *path) {
    static NSMutableSet *granted;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ granted = [NSMutableSet set]; });
    if (!path.length || [granted containsObject:path]) return;
    NSString *p = [path hasPrefix:@"/var/"] ? [@"/private" stringByAppendingString:path] : path;
    if (wq_hotdog_supports(p)) {
        int64_t h = wq_hotdog_token(p);
        if (h >= 0) [granted addObject:path];
        NSString *parent = p.stringByDeletingLastPathComponent;
        if (wq_hotdog_supports(parent)) wq_hotdog_token(parent);
    }
}
static NSArray<NSString *> *SFListNames(NSString *path, NSError **err) {
    SFGrant(path);
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:err];
    if (names) return names;
    NSString *p = [path hasPrefix:@"/var/"] ? [@"/private" stringByAppendingString:path] : path;
    NSArray *full = wq_hotdog_list_dir(p);
    if (full) {
        NSMutableArray *out = [NSMutableArray array];
        for (NSString *f in full) [out addObject:f.lastPathComponent];
        if (err) *err = nil;
        return out;
    }
    return nil;
}
static BOOL SFIsDir(NSString *path) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) { SFGrant(path); if (lstat(path.fileSystemRepresentation, &st) != 0) return NO; }
    if (S_ISLNK(st.st_mode)) {
        BOOL d = NO; [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&d]; return d;
    }
    return S_ISDIR(st.st_mode);
}
static NSDictionary *SFAttrs(NSString *path) {
    SFGrant(path.stringByDeletingLastPathComponent);
    return [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil] ?: @{};
}
static NSString *SFSizeStr(unsigned long long n) {
    return [NSByteCountFormatter stringFromByteCount:(long long)n countStyle:NSByteCountFormatterCountStyleFile];
}
static NSString *SFContainerLabel(NSString *path) {
    NSString *meta = [path stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    SFGrant(path);
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:meta];
    return d[@"MCMMetadataIdentifier"];
}
static NSMutableArray *SFStore(NSString *key) {
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    return a ? [a mutableCopy] : [NSMutableArray array];
}
static void SFSaveStore(NSString *key, NSArray *a) {
    [[NSUserDefaults standardUserDefaults] setObject:a forKey:key];
}
static void SFAddHistory(NSString *path) {
    NSMutableArray *h = SFStore(@"history");
    [h removeObject:path]; [h insertObject:path atIndex:0];
    while (h.count > 100) [h removeLastObject];
    SFSaveStore(@"history", h);
}

// ---- ZIP / IPA (zlib) ----
static uint32_t SFRead32(const uint8_t *p) { return p[0] | (p[1]<<8) | (p[2]<<16) | ((uint32_t)p[3]<<24); }
static uint16_t SFRead16(const uint8_t *p) { return p[0] | (p[1]<<8); }
static BOOL SFExtractZip(NSString *zipPath, NSString *destDir, NSString **errOut) {
    SFGrant(zipPath.stringByDeletingLastPathComponent);
    NSData *data = [NSData dataWithContentsOfFile:zipPath];
    if (!data) { *errOut = @"Không đọc được tập tin nén."; return NO; }
    const uint8_t *b = data.bytes; NSUInteger len = data.length, off = 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:nil];
    BOOL any = NO;
    while (off + 30 <= len && SFRead32(b+off) == 0x04034b50) {
        uint16_t method = SFRead16(b+off+8);
        uint32_t csize = SFRead32(b+off+18), usize = SFRead32(b+off+22);
        uint16_t nlen = SFRead16(b+off+26), elen = SFRead16(b+off+28);
        if (off + 30 + nlen + elen > len) break;
        NSString *name = [[NSString alloc] initWithBytes:b+off+30 length:nlen encoding:NSUTF8StringEncoding];
        NSUInteger dataOff = off + 30 + nlen + elen;
        if (dataOff + csize > len) break;
        // Chặn path traversal
        if (name.length && ![name containsString:@".."]) {
            NSString *target = [destDir stringByAppendingPathComponent:name];
            if ([name hasSuffix:@"/"]) {
                [fm createDirectoryAtPath:target withIntermediateDirectories:YES attributes:nil error:nil];
            } else {
                [fm createDirectoryAtPath:target.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
                NSData *out = nil;
                if (method == 0) {
                    out = [NSData dataWithBytes:b+dataOff length:csize];
                } else if (method == 8) {
                    NSMutableData *buf = [NSMutableData dataWithLength:usize];
                    z_stream zs = {0};
                    zs.next_in = (Bytef *)(b+dataOff); zs.avail_in = csize;
                    zs.next_out = buf.mutableBytes; zs.avail_out = (uInt)usize;
                    if (inflateInit2(&zs, -15) == Z_OK) {
                        int r = inflate(&zs, Z_FINISH);
                        inflateEnd(&zs);
                        if (r == Z_STREAM_END || r == Z_OK) { buf.length = zs.total_out; out = buf; }
                    }
                }
                if (out) { [out writeToFile:target atomically:NO]; any = YES; }
            }
        }
        off = dataOff + csize;
    }
    if (!any) { *errOut = @"Không giải nén được (định dạng không hỗ trợ hoặc tập tin hỏng)."; return NO; }
    return YES;
}

static NSArray<NSDictionary *> *SFZipEntries(NSString *zipPath) {
    SFGrant(zipPath.stringByDeletingLastPathComponent);
    NSData *data = [NSData dataWithContentsOfFile:zipPath];
    if (!data) return @[];
    const uint8_t *b = data.bytes; NSUInteger len = data.length, off = 0;
    NSMutableArray *out = [NSMutableArray array];
    while (off + 30 <= len && SFRead32(b+off) == 0x04034b50) {
        uint16_t method = SFRead16(b+off+8);
        uint32_t csize = SFRead32(b+off+18), usize = SFRead32(b+off+22);
        uint16_t nlen = SFRead16(b+off+26), elen = SFRead16(b+off+28);
        if (off + 30 + nlen + elen > len) break;
        NSString *name = [[NSString alloc] initWithBytes:b+off+30 length:nlen encoding:NSUTF8StringEncoding] ?: @"";
        NSUInteger dataOff = off + 30 + nlen + elen;
        if (dataOff + csize > len) break;
        [out addObject:@{@"name": name, @"method": @(method), @"csize": @(csize), @"usize": @(usize), @"off": @(dataOff)}];
        off = dataOff + csize;
    }
    return out;
}
static NSData *SFZipEntryData(NSString *zipPath, NSDictionary *e) {
    NSData *data = [NSData dataWithContentsOfFile:zipPath];
    if (!data) return nil;
    const uint8_t *b = data.bytes;
    NSUInteger off = [e[@"off"] unsignedIntegerValue];
    uint32_t csize = [e[@"csize"] unsignedIntValue], usize = [e[@"usize"] unsignedIntValue];
    if (off + csize > data.length) return nil;
    if ([e[@"method"] intValue] == 0) return [NSData dataWithBytes:b+off length:csize];
    if ([e[@"method"] intValue] != 8) return nil;
    NSMutableData *buf = [NSMutableData dataWithLength:usize];
    z_stream zs = {0};
    zs.next_in = (Bytef *)(b+off); zs.avail_in = csize;
    zs.next_out = buf.mutableBytes; zs.avail_out = (uInt)usize;
    NSData *out = nil;
    if (inflateInit2(&zs, -15) == Z_OK) {
        int r = inflate(&zs, Z_FINISH); inflateEnd(&zs);
        if (r == Z_STREAM_END || r == Z_OK) { buf.length = zs.total_out; out = buf; }
    }
    return out;
}
static BOOL SFMachOEncrypted(NSData *d) {
    if (d.length < 32) return NO;
    const uint8_t *b = d.bytes;
    uint32_t magic = SFRead32(b);
    if (magic == 0xcafebabe || magic == 0xbebafeca) return NO;
    BOOL is64 = (magic == 0xfeedfacf);
    if (!is64 && magic != 0xfeedface) return NO;
    uint32_t ncmds = SFRead32(b+16);
    NSUInteger off = is64 ? 32 : 28;
    for (uint32_t i = 0; i < ncmds && off + 8 <= d.length; i++) {
        uint32_t cmd = SFRead32(b+off), cmdsize = SFRead32(b+off+4);
        if ((cmd == 0x21 || cmd == 0x2c) && off + 20 <= d.length)
            return SFRead32(b+off+16) != 0;
        if (cmdsize < 8) break;
        off += cmdsize;
    }
    return NO;
}
static void SFAppend16(NSMutableData *d, uint16_t v) { uint8_t p[2] = {v & 0xff, v >> 8}; [d appendBytes:p length:2]; }
static void SFAppend32(NSMutableData *d, uint32_t v) { uint8_t p[4] = {v & 0xff, (v>>8)&0xff, (v>>16)&0xff, (v>>24)&0xff}; [d appendBytes:p length:4]; }
static BOOL SFPackZip(NSArray<NSString *> *items, NSString *baseDir, NSString *zipPath, NSString **errOut) {
    // Thu thập tập tin đệ quy, đường dẫn trong zip tương đối với baseDir
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *item in items) {
        SFGrant(item.stringByDeletingLastPathComponent);
        if (SFIsDir(item)) {
            NSDirectoryEnumerator *en = [fm enumeratorAtPath:item];
            NSString *rel;
            while ((rel = [en nextObject])) {
                NSString *full = [item stringByAppendingPathComponent:rel];
                if (!SFIsDir(full)) [files addObject:full];
            }
        } else [files addObject:item];
    }
    if (!files.count) { *errOut = @"Không có tập tin nào để đóng gói."; return NO; }
    NSMutableData *zip = [NSMutableData data];
    NSMutableData *central = [NSMutableData data];
    NSUInteger count = 0;
    for (NSString *full in files) {
        SFGrant(full.stringByDeletingLastPathComponent);
        NSData *data = [NSData dataWithContentsOfFile:full];
        if (!data) continue;
        NSString *rel = [full hasPrefix:baseDir] ? [full substringFromIndex:baseDir.length] : full.lastPathComponent;
        while ([rel hasPrefix:@"/"]) rel = [rel substringFromIndex:1];
        NSData *nameData = [rel dataUsingEncoding:NSUTF8StringEncoding];
        uint32_t crc = (uint32_t)crc32(crc32(0, Z_NULL, 0), data.bytes, (uInt)data.length);
        NSUInteger localOff = zip.length;
        SFAppend32(zip, 0x04034b50); SFAppend16(zip, 20); SFAppend16(zip, 0x0800);
        SFAppend16(zip, 0); SFAppend16(zip, 0); SFAppend16(zip, 0x21);
        SFAppend32(zip, crc); SFAppend32(zip, (uint32_t)data.length); SFAppend32(zip, (uint32_t)data.length);
        SFAppend16(zip, (uint16_t)nameData.length); SFAppend16(zip, 0);
        [zip appendData:nameData]; [zip appendData:data];
        SFAppend32(central, 0x02014b50); SFAppend16(central, 20); SFAppend16(central, 20);
        SFAppend16(central, 0x0800); SFAppend16(central, 0); SFAppend16(central, 0); SFAppend16(central, 0x21);
        SFAppend32(central, crc); SFAppend32(central, (uint32_t)data.length); SFAppend32(central, (uint32_t)data.length);
        SFAppend16(central, (uint16_t)nameData.length);
        SFAppend16(central, 0); SFAppend16(central, 0); SFAppend16(central, 0); SFAppend16(central, 0);
        SFAppend32(central, 0); SFAppend32(central, (uint32_t)localOff);
        [central appendData:nameData];
        count++;
    }
    NSUInteger centralOff = zip.length;
    [zip appendData:central];
    SFAppend32(zip, 0x06054b50); SFAppend16(zip, 0); SFAppend16(zip, 0);
    SFAppend16(zip, (uint16_t)count); SFAppend16(zip, (uint16_t)count);
    SFAppend32(zip, (uint32_t)central.length); SFAppend32(zip, (uint32_t)centralOff); SFAppend16(zip, 0);
    SFGrant(zipPath.stringByDeletingLastPathComponent);
    if (![zip writeToFile:zipPath atomically:NO]) { *errOut = @"Không ghi được tập tin đóng gói."; return NO; }
    return YES;
}

// ---- Cài IPA mã hóa không ký (kiểu BoarSign) ----
// Máy chủ HTTP cục bộ chỉ nghe 127.0.0.1, phục vụ IPA nguyên trạng.
// Tệp kê khai HTTPS do install.storeios.net tạo, trỏ gói về địa chỉ cục bộ.
// Không ký lại, không sửa IPA, không tải IPA lên máy chủ.
static int SFInstallFD = -1;
static NSString *SFInstallPath = nil;
static NSString *SFInstallToken = nil;
static NSInteger SFInstallPort = 0;
static UIBackgroundTaskIdentifier SFInstallBG = UIBackgroundTaskInvalid;
static NSDate *SFInstallDeadline = nil;
static BOOL SFInstallServedFull = NO;

static void SFInstallStop(void) {
    int fd = SFInstallFD;
    SFInstallFD = -1;
    if (fd >= 0) { shutdown(fd, SHUT_RDWR); close(fd); }
    SFInstallPath = nil; SFInstallToken = nil; SFInstallPort = 0;
    SFInstallDeadline = nil; SFInstallServedFull = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        if (SFInstallBG != UIBackgroundTaskInvalid) {
            [[UIApplication sharedApplication] endBackgroundTask:SFInstallBG];
            SFInstallBG = UIBackgroundTaskInvalid;
        }
    });
}
static void SFInstallArmStop(NSTimeInterval delay) {
    NSString *token = SFInstallToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            if (!token || ![token isEqualToString:SFInstallToken]) return;
            if (SFInstallServedFull || (SFInstallDeadline && SFInstallDeadline.timeIntervalSinceNow <= 0))
                SFInstallStop();
        });
}
static BOOL SFSendAll(int fd, const void *buf, NSUInteger len) {
    const uint8_t *p = buf;
    while (len > 0) {
        ssize_t n = send(fd, p, len, 0);
        if (n <= 0) return NO;
        p += n; len -= (NSUInteger)n;
    }
    return YES;
}
static void SFInstallHandle(int fd) {
    struct timeval tv = { .tv_sec = 15, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    tv.tv_sec = 60;
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    NSMutableData *req = [NSMutableData data];
    uint8_t buf[4096];
    while (req.length < 16384) {
        ssize_t n = recv(fd, buf, sizeof(buf), 0);
        if (n <= 0) break;
        [req appendBytes:buf length:(NSUInteger)n];
        if ([req rangeOfData:[@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding]
                     options:0 range:NSMakeRange(0, req.length)].location != NSNotFound) break;
    }
    NSString *head = [[NSString alloc] initWithData:req encoding:NSUTF8StringEncoding] ?: @"";
    NSArray<NSString *> *lines = [head componentsSeparatedByString:@"\r\n"];
    NSArray<NSString *> *first = [lines.firstObject componentsSeparatedByString:@" "];
    NSString *method = first.count > 0 ? first[0] : @"";
    NSString *path = first.count > 1 ? first[1] : @"";
    path = [path componentsSeparatedByString:@"?"].firstObject ?: @"";
    NSString *want = [NSString stringWithFormat:@"/%@.ipa", SFInstallToken ?: @""];
    NSString *filePath = SFInstallPath;
    if (!filePath || ![path isEqualToString:want] ||
        (![method isEqualToString:@"GET"] && ![method isEqualToString:@"HEAD"])) {
        const char *r = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        SFSendAll(fd, r, strlen(r));
        close(fd);
        return;
    }
    SFGrant(filePath.stringByDeletingLastPathComponent);
    unsigned long long size = [SFAttrs(filePath)[NSFileSize] unsignedLongLongValue];
    unsigned long long start = 0, end = size ? size - 1 : 0;
    BOOL ranged = NO;
    for (NSString *line in lines) {
        if ([line.lowercaseString hasPrefix:@"range:"]) {
            NSString *v = [[line substringFromIndex:6]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if ([v hasPrefix:@"bytes="]) {
                NSArray<NSString *> *parts = [[v substringFromIndex:6] componentsSeparatedByString:@"-"];
                if (parts.count == 2) {
                    ranged = YES;
                    if (parts[0].length && parts[1].length) {
                        start = parts[0].longLongValue;
                        end = MIN((unsigned long long)parts[1].longLongValue, size ? size - 1 : 0);
                    } else if (parts[0].length) {
                        start = parts[0].longLongValue;
                    } else if (parts[1].length) {
                        unsigned long long n = parts[1].longLongValue;
                        start = size > n ? size - n : 0;
                    }
                }
            }
        }
    }
    if (size == 0 || start >= size || end < start) {
        NSString *r = [NSString stringWithFormat:
            @"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */%llu\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", size];
        NSData *rd = [r dataUsingEncoding:NSUTF8StringEncoding];
        SFSendAll(fd, rd.bytes, rd.length);
        close(fd);
        return;
    }
    unsigned long long length = end - start + 1;
    NSMutableString *resp = [NSMutableString stringWithFormat:@"HTTP/1.1 %@\r\n",
        ranged ? @"206 Partial Content" : @"200 OK"];
    [resp appendString:@"Content-Type: application/octet-stream\r\n"];
    [resp appendFormat:@"Content-Length: %llu\r\n", length];
    [resp appendString:@"Accept-Ranges: bytes\r\n"];
    if (ranged) [resp appendFormat:@"Content-Range: bytes %llu-%llu/%llu\r\n", start, end, size];
    [resp appendString:@"Connection: close\r\n\r\n"];
    NSData *rd = [resp dataUsingEncoding:NSUTF8StringEncoding];
    BOOL ok = SFSendAll(fd, rd.bytes, rd.length);
    unsigned long long sent = 0;
    if (ok && [method isEqualToString:@"GET"]) {
        NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:filePath];
        if (!fh) ok = NO;
        else {
            @try {
                [fh seekToFileOffset:start];
                unsigned long long remain = length;
                while (remain > 0) {
                    @autoreleasepool {
                        NSData *chunk = [fh readDataOfLength:(NSUInteger)MIN(remain, 262144ULL)];
                        if (!chunk.length) { ok = NO; break; }
                        if (!SFSendAll(fd, chunk.bytes, chunk.length)) { ok = NO; break; }
                        sent += chunk.length;
                        remain -= chunk.length;
                    }
                }
            } @catch (NSException *e) { ok = NO; }
            [fh closeFile];
        }
    }
    close(fd);
    if (ok && [method isEqualToString:@"GET"] && sent == length && end == size - 1) {
        SFInstallServedFull = YES;
        SFInstallArmStop(180);
    }
}
static NSString *SFInstallStart(NSString *path, NSString **errOut) {
    SFInstallStop();
    SFGrant(path.stringByDeletingLastPathComponent);
    if (![[NSFileManager defaultManager] isReadableFileAtPath:path]) {
        *errOut = @"Không đọc được tập tin IPA đã chọn.";
        return nil;
    }
    uint8_t raw[16];
    arc4random_buf(raw, sizeof(raw));
    NSMutableString *token = [NSMutableString string];
    for (int i = 0; i < 16; i++) [token appendFormat:@"%02x", raw[i]];
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) { *errOut = @"Không tạo được máy chủ cục bộ."; return nil; }
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    BOOL bound = NO;
    for (int port = 52301; port <= 52311 && !bound; port++) {
        addr.sin_port = htons((uint16_t)port);
        bound = bind(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0;
    }
    if (!bound) {
        addr.sin_port = 0;
        bound = bind(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0;
    }
    if (!bound || listen(fd, 8) != 0) {
        close(fd);
        *errOut = @"Không mở được cổng cục bộ để phục vụ IPA.";
        return nil;
    }
    socklen_t alen = sizeof(addr);
    getsockname(fd, (struct sockaddr *)&addr, &alen);
    SFInstallFD = fd;
    SFInstallPath = [path copy];
    SFInstallToken = [token copy];
    SFInstallPort = ntohs(addr.sin_port);
    SFInstallDeadline = [NSDate dateWithTimeIntervalSinceNow:1800];
    SFInstallServedFull = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication sharedApplication].idleTimerDisabled = YES;
        SFInstallBG = [[UIApplication sharedApplication]
            beginBackgroundTaskWithName:@"StoreiOSFilesInstallServer"
            expirationHandler:^{ SFInstallStop(); }];
    });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        while (SFInstallFD == fd) {
            fd_set rf;
            FD_ZERO(&rf);
            FD_SET(fd, &rf);
            struct timeval tv = { .tv_sec = 1, .tv_usec = 0 };
            if (select(fd + 1, &rf, NULL, NULL, &tv) <= 0) continue;
            int c = accept(fd, NULL, NULL);
            if (c < 0) continue;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                SFInstallHandle(c);
            });
        }
    });
    SFInstallArmStop(1800);
    return [NSString stringWithFormat:@"http://127.0.0.1:%ld/%@.ipa",
        (long)SFInstallPort, SFInstallToken];
}
static NSDictionary *SFIPAPlist(NSString *full) {
    for (NSDictionary *e in SFZipEntries(full)) {
        NSString *n = e[@"name"];
        if ([n hasPrefix:@"Payload/"] && [n hasSuffix:@".app/Info.plist"] &&
            [n componentsSeparatedByString:@"/"].count == 3) {
            NSData *d = SFZipEntryData(full, e);
            if (d) return [NSPropertyListSerialization propertyListWithData:d options:0 format:nil error:nil];
        }
    }
    return nil;
}
static void SFPostJSON(NSString *url, NSDictionary *body,
                       void (^done)(NSDictionary *json, NSString *err)) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    r.HTTPMethod = @"POST";
    r.timeoutInterval = 30;
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [r setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1 StoreiOSFiles/1.3"
        forHTTPHeaderField:@"User-Agent"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    [[[NSURLSession sharedSession] dataTaskWithRequest:r
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *e) {
            NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if (![json isKindOfClass:[NSDictionary class]]) json = nil;
            NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
            NSString *err = nil;
            if (e) err = e.localizedDescription;
            else if (code < 200 || code >= 300)
                err = json[@"error"] ?: [NSString stringWithFormat:@"Máy chủ trả lỗi HTTP %ld.", (long)code];
            dispatch_async(dispatch_get_main_queue(), ^{ done(json, err); });
        }] resume];
}

@interface SFEditorVC : UIViewController
@property (nonatomic, copy) NSString *path;
@end
@implementation SFEditorVC { UITextView *_tv; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.path.lastPathComponent;
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _tv = [[UITextView alloc] initWithFrame:self.view.bounds];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    _tv.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _tv.autocorrectionType = UITextAutocorrectionTypeNo;
    [self.view addSubview:_tv];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    SFGrant(self.path.stringByDeletingLastPathComponent);
    NSString *ext = self.path.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"plist"]) {
        id obj = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:self.path] options:0 format:nil error:nil];
        if (obj) {
            NSData *xml = [NSPropertyListSerialization dataWithPropertyList:obj format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
            _tv.text = [[NSString alloc] initWithData:xml encoding:NSUTF8StringEncoding];
            return;
        }
    }
    _tv.text = [NSString stringWithContentsOfFile:self.path encoding:NSUTF8StringEncoding error:nil] ?: @"(Không đọc được dạng văn bản)";
}
- (void)save {
    SFGrant(self.path.stringByDeletingLastPathComponent);
    NSError *e = nil;
    BOOL ok = [_tv.text writeToFile:self.path atomically:NO encoding:NSUTF8StringEncoding error:&e];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:ok ? @"Đã lưu" : @"Không lưu được"
        message:ok ? nil : (e.localizedDescription ?: @"iOS từ chối ghi tập tin này (không có quyền root).")
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end

@interface SFBrowserVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource, UICollectionViewDelegate, UISearchBarDelegate, UIDocumentPickerDelegate>
@property (nonatomic, copy) NSString *path;
@end

@implementation SFBrowserVC {
    UITableView *_table; UICollectionView *_grid;
    UIScrollView *_crumbs; UISearchBar *_search; UIView *_sortBar; NSMutableArray<UIButton *> *_sortButtons; UIButton *_modeButton;
    NSArray<NSString *> *_names; NSArray<NSString *> *_shown;
    NSInteger _sort; BOOL _gridMode; BOOL _showHidden;
    NSMutableArray<NSString *> *_clip; BOOL _clipCut;
}
- (instancetype)initWithPath:(NSString *)path {
    if ((self = [super init])) { _path = [path copy]; _clip = [NSMutableArray array]; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _showHidden = [[NSUserDefaults standardUserDefaults] boolForKey:@"showHidden"];
    CGFloat top = 0;
    _crumbs = [[UIScrollView alloc] initWithFrame:CGRectMake(0, top, self.view.bounds.size.width, 36)];
    _crumbs.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _crumbs.showsHorizontalScrollIndicator = NO;
    _crumbs.backgroundColor = [UIColor secondarySystemBackgroundColor];
    [self.view addSubview:_crumbs];
    _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 36, self.view.bounds.size.width, 48)];
    _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _search.placeholder = @"Tìm trong thư mục";
    _search.delegate = self;
    [self.view addSubview:_search];
    UIView *sortBar = [[UIView alloc] initWithFrame:CGRectMake(0, 84, self.view.bounds.size.width, 36)]; _sortBar = sortBar;
    sortBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sortBar.backgroundColor = [UIColor systemBackgroundColor];
    [self.view addSubview:sortBar];
    NSArray *titles = @[@"Tên", @"Ngày", @"Dung lượng"];
    _sortButtons = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.titleLabel.font = [UIFont systemFontOfSize:15];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [b setTitle:[NSString stringWithFormat:@"⇅ %@", titles[i]] forState:UIControlStateNormal];
        b.tag = i; [b addTarget:self action:@selector(sortTap:) forControlEvents:UIControlEventTouchUpInside];
        [sortBar addSubview:b]; [_sortButtons addObject:b];
    }
    UIButton *mode = [UIButton buttonWithType:UIButtonTypeSystem]; _modeButton = mode;
    mode.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [mode setImage:[UIImage systemImageNamed:@"square.grid.2x2"] forState:UIControlStateNormal];
    [mode addTarget:self action:@selector(modeTap:) forControlEvents:UIControlEventTouchUpInside];
    [sortBar addSubview:mode];
    CGRect body = CGRectMake(0, 120, self.view.bounds.size.width, self.view.bounds.size.height - 120);
    _table = [[UITableView alloc] initWithFrame:body style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self; _table.delegate = self;
    _table.allowsMultipleSelectionDuringEditing = YES;
    _table.rowHeight = 52;
    [self.view addSubview:_table];
    UICollectionViewFlowLayout *fl = [[UICollectionViewFlowLayout alloc] init];
    fl.itemSize = CGSizeMake(84, 96); fl.minimumInteritemSpacing = 8; fl.minimumLineSpacing = 12;
    fl.sectionInset = UIEdgeInsetsMake(12, 12, 12, 12);
    _grid = [[UICollectionView alloc] initWithFrame:body collectionViewLayout:fl];
    _grid.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _grid.backgroundColor = [UIColor systemBackgroundColor];
    _grid.dataSource = self; _grid.delegate = self;
    [_grid registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"c"];
    _grid.hidden = YES;
    [self.view addSubview:_grid];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithTitle:@"Sửa" style:UIBarButtonItemStylePlain target:self action:@selector(editTap)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addTap)],
    ];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"]
        style:UIBarButtonItemStylePlain target:self action:@selector(rootsTap)];
    UIRefreshControl *rc = [[UIRefreshControl alloc] init];
    [rc addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    _table.refreshControl = rc;
    [self reload];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat top = self.view.safeAreaInsets.top;
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    _crumbs.frame = CGRectMake(0, top, w, 36);
    _search.frame = CGRectMake(0, top + 36, w, 48);
    _sortBar.frame = CGRectMake(0, top + 84, w, 36);
    _modeButton.frame = CGRectMake(w - 48, 2, 40, 32);
    CGFloat bw = (w - 48 - 16) / 3.0;
    for (NSInteger i = 0; i < _sortButtons.count; i++)
        _sortButtons[i].frame = CGRectMake(12 + i * bw, 2, bw - 6, 32);
    CGFloat bottom = self.view.safeAreaInsets.bottom;
    CGRect body = CGRectMake(0, top + 120, w, h - top - 120 - bottom);
    _table.frame = body;
    _grid.frame = body;
    _table.contentInset = UIEdgeInsetsMake(0, 0, 12, 0);
    _table.verticalScrollIndicatorInsets = _table.contentInset;
    _grid.contentInset = UIEdgeInsetsMake(0, 0, 12, 0);
    _grid.verticalScrollIndicatorInsets = _grid.contentInset;
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self buildCrumbs]; }
- (void)buildCrumbs {
    for (UIView *v in _crumbs.subviews) [v removeFromSuperview];
    NSArray *parts = [self.path componentsSeparatedByString:@"/"];
    NSMutableString *acc = [NSMutableString string];
    CGFloat x = 8;
    NSMutableArray *crumbs = [NSMutableArray arrayWithObject:@[@"/", @"/"]];
    for (NSString *p in parts) {
        if (!p.length) continue;
        [acc appendFormat:@"/%@", p];
        [crumbs addObject:@[p, [acc copy]]];
    }
    for (NSArray *c in crumbs) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:c[0] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        [b sizeToFit];
        b.frame = CGRectMake(x, 4, b.frame.size.width + 10, 28);
        objc_setAssociatedObject(b, "p", c[1], OBJC_ASSOCIATION_COPY_NONATOMIC);
        [b addTarget:self action:@selector(crumbTap:) forControlEvents:UIControlEventTouchUpInside];
        [_crumbs addSubview:b];
        x += b.frame.size.width;
        UILabel *sep = [[UILabel alloc] initWithFrame:CGRectMake(x, 4, 14, 28)];
        sep.text = @"/"; sep.textColor = [UIColor secondaryLabelColor];
        [_crumbs addSubview:sep];
        x += 14;
    }
    _crumbs.contentSize = CGSizeMake(x + 8, 36);
    [_crumbs setContentOffset:CGPointMake(MAX(0, x - _crumbs.bounds.size.width), 0) animated:NO];
    self.navigationItem.title = self.path.lastPathComponent.length ? self.path.lastPathComponent : @"/";
}
- (void)crumbTap:(UIButton *)b {
    NSString *p = objc_getAssociatedObject(b, "p");
    if (![p isEqualToString:self.path])
        [self.navigationController pushViewController:[[SFBrowserVC alloc] initWithPath:p] animated:YES];
}
- (void)rootsTap {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Đi tới" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *roots = @[
        @[@"Dữ liệu ứng dụng", @"/private/var/mobile/Containers/Data/Application"],
        @[@"Media", @"/private/var/mobile/Media"],
        @[@"Trên iPhone của tôi", SFDocuments()],
        @[@"Thư viện ứng dụng", @"/private/var/mobile/Containers/Bundle/Application"],
        @[@"mobile", @"/private/var/mobile"],
        @[@"/ (gốc hệ thống)", @"/"],
    ];
    for (NSArray *r in roots) {
        [a addAction:[UIAlertAction actionWithTitle:r[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
            [self.navigationController pushViewController:[[SFBrowserVC alloc] initWithPath:r[1]] animated:YES];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.barButtonItem = self.navigationItem.leftBarButtonItem;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)reload {
    [_table.refreshControl endRefreshing];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *e = nil;
        NSArray *names = SFListNames(self.path, &e);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!names) {
                self->_names = @[]; self->_shown = @[];
                [self->_table reloadData]; [self->_grid reloadData];
                NSString *c = SFCanonical(self.path);
                NSString *why;
                if (!SFHotdogReachable(c) && ![c hasPrefix:SFDocuments()]) {
                    why = @"Đây là thư mục hệ thống thuộc quyền root. hotd0g trên iOS 18 chỉ cấp quyền vùng chứa ứng dụng và Media trong /private/var/mobile, không cấp thư mục hệ thống ở gốc như /Library.\n\nDữ liệu ứng dụng nằm ở lối tắt Dữ liệu ứng dụng (biểu tượng thư mục góc trái).";
                } else if (!wq_hotdog_has_carrier()) {
                    why = @"Chưa thiết lập cục bộ hotd0g. Vào tab Cài đặt, chọn Thiết lập cục bộ hotd0g và chọn một thư mục trong Trên iPhone của tôi một lần, rồi mở lại Dữ liệu ứng dụng hoặc Media.";
                } else {
                    why = [NSString stringWithFormat:@"%@\n\nĐã thiết lập hotd0g nhưng iOS vẫn từ chối thư mục này.", e.localizedDescription ?: wq_hotdog_status()];
                }
                [self alert:@"Không mở được thư mục" msg:why];
                return;
            }
            NSMutableArray *m = [NSMutableArray array];
            for (NSString *n in names) if (self->_showHidden || ![n hasPrefix:@"."]) [m addObject:n];
            self->_names = m;
            [self applySortFilter];
            SFAddHistory(self.path);
        });
    });
}
- (void)applySortFilter {
    NSString *q = _search.text ?: @"";
    NSMutableArray *m = [NSMutableArray array];
    for (NSString *n in _names) if (!q.length || [n localizedCaseInsensitiveContainsString:q]) [m addObject:n];
    NSString *base = self.path;
    [m sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        BOOL da = SFIsDir([base stringByAppendingPathComponent:a]);
        BOOL db = SFIsDir([base stringByAppendingPathComponent:b]);
        if (da != db) return da ? NSOrderedAscending : NSOrderedDescending;
        if (self->_sort == 1) {
            NSDate *ta = SFAttrs([base stringByAppendingPathComponent:a])[NSFileModificationDate] ?: [NSDate distantPast];
            NSDate *tb = SFAttrs([base stringByAppendingPathComponent:b])[NSFileModificationDate] ?: [NSDate distantPast];
            return [tb compare:ta];
        }
        if (self->_sort == 2) {
            unsigned long long sa = [SFAttrs([base stringByAppendingPathComponent:a])[NSFileSize] unsignedLongLongValue];
            unsigned long long sb = [SFAttrs([base stringByAppendingPathComponent:b])[NSFileSize] unsignedLongLongValue];
            return sa > sb ? NSOrderedAscending : (sa < sb ? NSOrderedDescending : NSOrderedSame);
        }
        return [a localizedStandardCompare:b];
    }];
    _shown = m;
    [_table reloadData]; [_grid reloadData];
}
- (void)sortTap:(UIButton *)b { _sort = b.tag; [self applySortFilter]; }
- (void)modeTap:(UIButton *)b {
    _gridMode = !_gridMode;
    _table.hidden = _gridMode; _grid.hidden = !_gridMode;
    [b setImage:[UIImage systemImageNamed:_gridMode ? @"list.bullet" : @"square.grid.2x2"] forState:UIControlStateNormal];
}
- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)t { [self applySortFilter]; }
- (void)alert:(NSString *)t msg:(NSString *)m {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:t message:m preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (NSString *)full:(NSString *)name { return [self.path stringByAppendingPathComponent:name]; }
- (UIImage *)iconFor:(NSString *)name {
    NSString *ext = name.pathExtension.lowercaseString;
    NSString *sym = @"doc";
    if (SFIsDir([self full:name])) sym = @"folder.fill";
    else if ([@[@"ipa", @"zip"] containsObject:ext]) sym = @"archivebox.fill";
    else if ([@[@"png", @"jpg", @"jpeg", @"heic", @"gif"] containsObject:ext]) sym = @"photo.fill";
    else if ([@[@"mp4", @"mov", @"m4v"] containsObject:ext]) sym = @"film.fill";
    else if ([@[@"mp3", @"m4a", @"wav"] containsObject:ext]) sym = @"music.note";
    else if ([ext isEqualToString:@"plist"]) sym = @"list.bullet.rectangle.fill";
    else if ([@[@"db", @"sqlite"] containsObject:ext]) sym = @"cylinder.fill";
    UIImage *img = [UIImage systemImageNamed:sym];
    return [img imageWithTintColor:SFAccent() renderingMode:UIImageRenderingModeAlwaysOriginal];
}
- (NSString *)subtitleFor:(NSString *)name {
    NSString *full = [self full:name];
    if (SFNoAccess(full)) return @"Không có quyền — thư mục hệ thống";
    if ([self.path hasSuffix:@"Containers/Data/Application"] || [self.path hasSuffix:@"Containers/Bundle/Application"]) {
        NSString *label = SFContainerLabel(full);
        if (label) return label;
    }
    NSDictionary *at = SFAttrs(full);
    NSString *ds = SFDateStr(at[NSFileModificationDate]);
    if (SFIsDir(full)) return ds;
    NSString *size = SFSizeStr([at[NSFileSize] unsignedLongLongValue]);
    return ds.length ? [NSString stringWithFormat:@"%@ · %@", size, ds] : size;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _shown.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"c"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    NSString *name = _shown[ip.row];
    c.textLabel.text = name;
    c.detailTextLabel.text = [self subtitleFor:name];
    c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    c.imageView.image = [self iconFor:name];
    BOOL noAccess = SFNoAccess([self full:name]);
    c.textLabel.textColor = noAccess ? [UIColor tertiaryLabelColor] : [UIColor labelColor];
    c.imageView.alpha = noAccess ? 0.35 : 1.0;
    c.selectionStyle = noAccess ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    UIButton *info = [UIButton buttonWithType:UIButtonTypeInfoLight];
    info.tag = ip.row;
    [info addTarget:self action:@selector(infoTap:) forControlEvents:UIControlEventTouchUpInside];
    c.accessoryView = info;
    return c;
}
- (void)infoTap:(UIButton *)b { [self showInfo:[self full:_shown[b.tag]]]; }
- (void)showInfo:(NSString *)full {
    NSDictionary *at = SFAttrs(full);
    struct stat st; BOOL hasStat = lstat(full.fileSystemRepresentation, &st) == 0;
    BOOL isLink = hasStat && S_ISLNK(st.st_mode);
    NSString *target = isLink ? [[NSFileManager defaultManager] destinationOfSymbolicLinkAtPath:full error:nil] : nil;
    NSString *perm = @"—";
    if (hasStat) {
        char buf[16]; snprintf(buf, sizeof(buf), "%03o", st.st_mode & 0777);
        NSMutableString *rwx = [NSMutableString string];
        const char *bits = "rwxrwxrwx";
        for (int i = 0; i < 9; i++) [rwx appendFormat:@"%c", (st.st_mode & (1 << (8 - i))) ? bits[i] : '-'];
        perm = [NSString stringWithFormat:@"%s (%@)", buf, rwx];
    }
    NSString *created = SFDateStr(at[NSFileCreationDate]);
    NSString *modified = SFDateStr(at[NSFileModificationDate]);
    NSMutableString *msg = [NSMutableString stringWithFormat:@"Đường dẫn:\n%@\n\nLoại: %@%@\nDung lượng: %@\nNgày tạo: %@\nSửa đổi: %@\nQuyền: %@",
        full, SFIsDir(full) ? @"Thư mục" : @"Tập tin", isLink ? @" (liên kết tượng trưng)" : @"",
        SFSizeStr([at[NSFileSize] unsignedLongLongValue]),
        created.length ? created : @"—", modified.length ? modified : @"—", perm];
    if (hasStat) [msg appendFormat:@"\nChủ sở hữu: %u · Nhóm: %u", st.st_uid, st.st_gid];
    if (target) [msg appendFormat:@"\nTrỏ tới: %@", target];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:full.lastPathComponent message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Sao chép đường dẫn" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
        [UIPasteboard generalPasteboard].string = full;
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)showArchiveInfo:(NSString *)full {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSDictionary *> *entries = SFZipEntries(full);
        unsigned long long total = 0;
        NSDictionary *infoEntry = nil;
        for (NSDictionary *e in entries) {
            total += [e[@"usize"] unsignedLongLongValue];
            NSString *n = e[@"name"];
            if ([n hasPrefix:@"Payload/"] && [n hasSuffix:@".app/Info.plist"] &&
                [n componentsSeparatedByString:@"/"].count == 3) infoEntry = e;
        }
        NSDictionary *plist = nil;
        if (infoEntry) {
            NSData *d = SFZipEntryData(full, infoEntry);
            if (d) plist = [NSPropertyListSerialization propertyListWithData:d options:0 format:nil error:nil];
        }
        BOOL encrypted = NO; BOOL checkedEnc = NO;
        NSString *exec = plist[@"CFBundleExecutable"];
        if (exec.length) {
            for (NSDictionary *e in entries) {
                NSString *n = e[@"name"];
                if ([n hasPrefix:@"Payload/"] && [n hasSuffix:[@"/" stringByAppendingString:exec]] &&
                    [n componentsSeparatedByString:@"/"].count == 3) {
                    NSData *d = SFZipEntryData(full, e);
                    if (d) { encrypted = SFMachOEncrypted(d); checkedEnc = YES; }
                    break;
                }
            }
        }
        NSDictionary *at = SFAttrs(full);
        NSMutableString *msg = [NSMutableString string];
        if (plist) {
            [msg appendFormat:@"Tên ứng dụng: %@\nMã ứng dụng: %@\nPhiên bản: %@ (%@)\niOS tối thiểu: %@\nCòn mã hóa FairPlay: %@\n",
                plist[@"CFBundleDisplayName"] ?: plist[@"CFBundleName"] ?: @"—",
                plist[@"CFBundleIdentifier"] ?: @"—",
                plist[@"CFBundleShortVersionString"] ?: @"—", plist[@"CFBundleVersion"] ?: @"—",
                plist[@"MinimumOSVersion"] ?: @"—",
                checkedEnc ? (encrypted ? @"Có" : @"Không") : @"Không đọc được"];
        }
        [msg appendFormat:@"Dung lượng gói: %@\nSố mục trong gói: %lu\nDung lượng sau giải nén: %@",
            SFSizeStr([at[NSFileSize] unsignedLongLongValue]),
            (unsigned long)entries.count, SFSizeStr(total)];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIAlertController *a = [UIAlertController alertControllerWithTitle:full.lastPathComponent message:msg preferredStyle:UIAlertControllerStyleAlert];
            if ([full.pathExtension.lowercaseString isEqualToString:@"ipa"]) {
                [a addAction:[UIAlertAction actionWithTitle:@"Cài IPA mã hóa không ký" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
                    [self installUnsigned:full];
                }]];
            }
            [a addAction:[UIAlertAction actionWithTitle:@"Giải nén ra thư mục cùng cấp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
                [self extractItem:full];
            }]];
            [a addAction:[UIAlertAction actionWithTitle:@"Chia sẻ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
                [self shareItems:@[full]];
            }]];
            [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
        });
    });
}
- (void)installUnsigned:(NSString *)full {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Cài IPA mã hóa không ký"
        message:@"Ứng dụng sẽ mở máy chủ cục bộ ngay trên máy này để iOS tải IPA nguyên trạng, không ký lại và không sửa tập tin.\n\nIPA không được tải lên máy chủ. Chỉ tên, mã ứng dụng, phiên bản và địa chỉ cục bộ được gửi tới install.storeios.net để tạo tệp kê khai cài đặt.\n\nIPA mã hóa chỉ mở được nếu đúng tài khoản Apple đã mua ứng dụng đó. Cài được không đồng nghĩa mở được.\n\nKhi hộp hệ thống hiện, bấm Cài đặt. Giữ StoreiOS Files mở, không khóa màn hình cho tới khi tải xong."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cài không ký" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
        [self startInstallUnsigned:full];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)startInstallUnsigned:(NSString *)full {
    UIAlertController *busy = [UIAlertController alertControllerWithTitle:@"Đang chuẩn bị cài đặt…"
        message:@"Đang mở máy chủ cục bộ và tạo tệp kê khai trên install.storeios.net."
        preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:busy animated:YES completion:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSDictionary *plist = SFIPAPlist(full);
            NSString *bundleId = plist[@"CFBundleIdentifier"];
            NSString *version = plist[@"CFBundleShortVersionString"] ?: plist[@"CFBundleVersion"];
            NSString *title = plist[@"CFBundleDisplayName"] ?: plist[@"CFBundleName"] ?: full.lastPathComponent.stringByDeletingPathExtension;
            unsigned long long size = [SFAttrs(full)[NSFileSize] unsignedLongLongValue];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!bundleId.length || !version.length) {
                    [busy dismissViewControllerAnimated:YES completion:^{
                        [self alert:@"Không đọc được thông tin IPA"
                            msg:@"Không tìm thấy mã ứng dụng hoặc phiên bản trong Info.plist của gói này, nên không tạo được tệp kê khai cài đặt."];
                    }];
                    return;
                }
                NSString *err = nil;
                NSString *packageUrl = SFInstallStart(full, &err);
                if (!packageUrl) {
                    [busy dismissViewControllerAnimated:YES completion:^{
                        [self alert:@"Không mở được máy chủ cục bộ" msg:err ?: @"Đã xảy ra lỗi không rõ."];
                    }];
                    return;
                }
                NSDictionary *meta = @{
                    @"ipaUrl": packageUrl, @"packageUrl": packageUrl,
                    @"name": title, @"title": title, @"version": version,
                    @"bundleId": bundleId, @"size": @(size),
                    @"minOs": plist[@"MinimumOSVersion"] ?: @"",
                };
                SFPostJSON(@"https://install.storeios.net/api/links", meta, ^(NSDictionary *json, NSString *e1) {
                    NSString *manifest = nil;
                    if (!e1 && [json[@"id"] isKindOfClass:[NSString class]])
                        manifest = [NSString stringWithFormat:@"https://install.storeios.net/plist/%@.plist", json[@"id"]];
                    if (manifest) {
                        [busy dismissViewControllerAnimated:YES completion:^{ [self openInstallManifest:manifest]; }];
                        return;
                    }
                    SFPostJSON(@"https://install.storeios.net/api/local-manifest", meta, ^(NSDictionary *json2, NSString *e2) {
                        NSString *m2 = nil;
                        if (!e2 && [json2[@"manifestUrl"] isKindOfClass:[NSString class]]) m2 = json2[@"manifestUrl"];
                        else if (!e2 && [json2[@"id"] isKindOfClass:[NSString class]])
                            m2 = [NSString stringWithFormat:@"https://install.storeios.net/plist/%@.plist", json2[@"id"]];
                        [busy dismissViewControllerAnimated:YES completion:^{
                            if (m2) { [self openInstallManifest:m2]; return; }
                            SFInstallStop();
                            [self alert:@"Chưa tạo được tệp kê khai"
                                msg:[NSString stringWithFormat:@"Máy chủ cục bộ đã mở được, nhưng install.storeios.net chưa nhận địa chỉ gói cục bộ.\n\n/api/links: %@\n/api/local-manifest: %@\n\nCần áp bản vá Worker local-manifest cho install.storeios.net trước, rồi thử lại. IPA chưa được tải lên máy chủ.",
                                    e1 ?: @"không có mã liên kết", e2 ?: @"không có địa chỉ tệp kê khai"]];
                        }];
                    });
                });
            });
        });
    }];
}
- (void)openInstallManifest:(NSString *)manifest {
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet alphanumericCharacterSet];
    [allowed addCharactersInString:@"-._~"];
    NSString *enc = [manifest stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"itms-services://?action=download-manifest&url=%@", enc]];
    [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:^(BOOL ok) {
        if (!ok) {
            SFInstallStop();
            [self alert:@"iOS không mở được liên kết cài đặt"
                msg:@"Hệ thống từ chối mở liên kết cài đặt trực tiếp. Hãy chụp lại màn hình này và báo lại nguyên văn."];
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                if (self.presentedViewController) return;
                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Đang chờ iOS cài đặt"
                    message:@"Bấm Cài đặt ở hộp hệ thống nếu hộp đó đang hiện. Giữ StoreiOS Files mở và không khóa màn hình cho tới khi ứng dụng tải xong trên màn hình chính.\n\nMáy chủ cục bộ tự dừng sau khi iOS tải xong hoặc sau 30 phút. Nếu iOS báo lỗi, chụp lại nguyên văn lỗi."
                    preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"Để máy chủ chạy" style:UIAlertActionStyleCancel handler:nil]];
                [a addAction:[UIAlertAction actionWithTitle:@"Dừng máy chủ" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *_) {
                    SFInstallStop();
                }]];
                [self presentViewController:a animated:YES completion:nil];
            });
    }];
}
- (void)openItem:(NSString *)name {
    NSString *full = [self full:name];
    if (SFNoAccess(full)) {
        [self alert:@"Không có quyền"
            msg:@"Đây là thư mục hệ thống thuộc quyền root, hotd0g không cấp quyền thư mục này trên iOS 18. Dữ liệu ứng dụng nằm ở lối tắt Dữ liệu ứng dụng (biểu tượng thư mục góc trái), Media cũng ở đó."];
        return;
    }
    if (SFIsDir(full)) {
        [self.navigationController pushViewController:[[SFBrowserVC alloc] initWithPath:full] animated:YES];
        return;
    }
    NSString *ext = name.pathExtension.lowercaseString;
    if ([@[@"ipa", @"zip"] containsObject:ext]) { [self showArchiveInfo:full]; return; }
    if ([@[@"txt", @"plist", @"json", @"xml", @"log", @"md", @"strings", @"html", @"js", @"css"] containsObject:ext]) {
        SFEditorVC *e = [[SFEditorVC alloc] init]; e.path = full;
        [self.navigationController pushViewController:e animated:YES];
        return;
    }
    [self itemMenu:full];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (tv.editing) return;
    [tv deselectRowAtIndexPath:ip animated:YES];
    [self openItem:_shown[ip.row]];
}
- (UIContextMenuConfiguration *)tableView:(UITableView *)tv contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)p {
    NSString *full = [self full:_shown[ip.row]];
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil
        actionProvider:^UIMenu *(NSArray *_) { return [self menuFor:full]; }];
}
- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s { return _shown.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
    UICollectionViewCell *c = [cv dequeueReusableCellWithReuseIdentifier:@"c" forIndexPath:ip];
    for (UIView *v in c.contentView.subviews) [v removeFromSuperview];
    UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(22, 4, 40, 40)];
    iv.image = [self iconFor:_shown[ip.row]]; iv.contentMode = UIViewContentModeScaleAspectFit;
    [c.contentView addSubview:iv];
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 48, 84, 44)];
    l.text = _shown[ip.row]; l.font = [UIFont systemFontOfSize:11];
    l.numberOfLines = 3; l.textAlignment = NSTextAlignmentCenter;
    BOOL noAccess = SFNoAccess([self full:_shown[ip.item]]);
    l.textColor = noAccess ? [UIColor tertiaryLabelColor] : [UIColor labelColor];
    iv.alpha = noAccess ? 0.35 : 1.0;
    [c.contentView addSubview:l];
    return c;
}
- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip { [self openItem:_shown[ip.row]]; }

- (UIMenu *)menuFor:(NSString *)full {
    __weak typeof(self) ws = self;
    NSMutableArray *acts = [NSMutableArray array];
    [acts addObject:[UIAction actionWithTitle:@"Sao chép" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(__kindof UIAction *_) { [ws setClip:@[full] cut:NO]; }]];
    [acts addObject:[UIAction actionWithTitle:@"Cắt" image:[UIImage systemImageNamed:@"scissors"] identifier:nil handler:^(__kindof UIAction *_) { [ws setClip:@[full] cut:YES]; }]];
    [acts addObject:[UIAction actionWithTitle:@"Đổi tên" image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(__kindof UIAction *_) { [ws renameItem:full]; }]];
    [acts addObject:[UIAction actionWithTitle:@"Yêu thích" image:[UIImage systemImageNamed:@"star"] identifier:nil handler:^(__kindof UIAction *_) { [ws toggleFav:full]; }]];
    [acts addObject:[UIAction actionWithTitle:@"Chia sẻ" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(__kindof UIAction *_) { [ws shareItems:@[full]]; }]];
    NSString *ext = full.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"ipa"]) {
        [acts addObject:[UIAction actionWithTitle:@"Cài IPA mã hóa không ký" image:[UIImage systemImageNamed:@"square.and.arrow.down"] identifier:nil handler:^(__kindof UIAction *_) { [ws installUnsigned:full]; }]];
    }
    if ([@[@"ipa", @"zip"] containsObject:ext]) {
        [acts addObject:[UIAction actionWithTitle:@"Giải nén tại đây" image:[UIImage systemImageNamed:@"archivebox"] identifier:nil handler:^(__kindof UIAction *_) { [ws extractItem:full]; }]];
    }
    if (SFIsDir(full)) {
        BOOL isPayload = [full.lastPathComponent isEqualToString:@"Payload"];
        [acts addObject:[UIAction actionWithTitle:isPayload ? @"Đóng gói thành IPA" : @"Nén thành ZIP"
            image:[UIImage systemImageNamed:@"archivebox.fill"] identifier:nil handler:^(__kindof UIAction *_) { [ws packItem:full]; }]];
    }
    [acts addObject:[UIAction actionWithTitle:@"Thông tin" image:[UIImage systemImageNamed:@"info.circle"] identifier:nil handler:^(__kindof UIAction *_) { [ws showInfo:full]; }]];
    UIAction *del = [UIAction actionWithTitle:@"Xóa" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(__kindof UIAction *_) { [ws confirmDelete:@[full]]; }];
    del.attributes = UIMenuElementAttributesDestructive;
    [acts addObject:del];
    return [UIMenu menuWithTitle:full.lastPathComponent children:acts];
}
- (void)itemMenu:(NSString *)full {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:full.lastPathComponent message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"Mở dạng văn bản" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
        SFEditorVC *e = [[SFEditorVC alloc] init]; e.path = full;
        [self.navigationController pushViewController:e animated:YES];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Chia sẻ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) { [self shareItems:@[full]]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Thông tin" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) { [self showInfo:full]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)setClip:(NSArray *)items cut:(BOOL)cut {
    _clip = [items mutableCopy]; _clipCut = cut;
    SFSaveStore(@"clipboard", items);
    [[NSUserDefaults standardUserDefaults] setBool:cut forKey:@"clipCut"];
    [self alert:cut ? @"Đã cắt" : @"Đã sao chép"
        msg:[NSString stringWithFormat:@"%lu mục trong bảng tạm. Tới thư mục đích, bấm + rồi chọn Dán.", (unsigned long)items.count]];
}
- (void)toggleFav:(NSString *)full {
    NSMutableArray *f = SFStore(@"favorites");
    if ([f containsObject:full]) [f removeObject:full]; else [f addObject:full];
    SFSaveStore(@"favorites", f);
}
- (void)shareItems:(NSArray<NSString *> *)items {
    NSMutableArray *urls = [NSMutableArray array];
    for (NSString *p in items) { SFGrant(p.stringByDeletingLastPathComponent); [urls addObject:[NSURL fileURLWithPath:p]]; }
    UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:urls applicationActivities:nil];
    a.popoverPresentationController.sourceView = self.view;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)renameItem:(NSString *)full {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Đổi tên" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) { t.text = full.lastPathComponent; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đổi" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
        NSString *nn = a.textFields.firstObject.text;
        if (!nn.length) return;
        SFGrant(full.stringByDeletingLastPathComponent);
        NSError *e = nil;
        NSString *dest = [full.stringByDeletingLastPathComponent stringByAppendingPathComponent:nn];
        if (![[NSFileManager defaultManager] moveItemAtPath:full toPath:dest error:&e])
            [self alert:@"Không đổi tên được" msg:e.localizedDescription ?: @"iOS từ chối."];
        [self reload];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)confirmDelete:(NSArray<NSString *> *)items {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xóa vĩnh viễn?"
        message:[NSString stringWithFormat:@"%lu mục sẽ bị xóa thật, không khôi phục được. Ứng dụng không tự xóa dữ liệu ứng dụng nào ngoài mục anh chọn.", (unsigned long)items.count]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xóa" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *_) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *fail = nil;
            for (NSString *p in items) {
                SFGrant(p.stringByDeletingLastPathComponent); SFGrant(p);
                NSError *e = nil;
                if (![[NSFileManager defaultManager] removeItemAtPath:p error:&e]) fail = e.localizedDescription;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (fail) [self alert:@"Một số mục không xóa được" msg:fail];
                [self reload];
            });
        });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)extractItem:(NSString *)full {
    NSString *dest = [self.path stringByAppendingPathComponent:full.lastPathComponent.stringByDeletingPathExtension];
    [self busy:@"Đang giải nén…" work:^NSString *{
        NSString *err = nil;
        return SFExtractZip(full, dest, &err) ? nil : err;
    }];
}
- (void)packItem:(NSString *)full {
    BOOL isPayload = [full.lastPathComponent isEqualToString:@"Payload"];
    NSString *outName = isPayload ? @"UngDung.ipa" : [full.lastPathComponent stringByAppendingPathExtension:@"zip"];
    NSString *out = [self.path stringByAppendingPathComponent:outName];
    NSString *base = isPayload ? full.stringByDeletingLastPathComponent : self.path;
    [self busy:@"Đang đóng gói…" work:^NSString *{
        NSString *err = nil;
        return SFPackZip(@[full], base, out, &err) ? nil : err;
    }];
}
- (void)busy:(NSString *)title work:(NSString *(^)(void))work {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:a animated:YES completion:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *err = work();
            dispatch_async(dispatch_get_main_queue(), ^{
                [a dismissViewControllerAnimated:YES completion:^{
                    if (err) [self alert:@"Không xong" msg:err];
                    [self reload];
                }];
            });
        });
    }];
}
- (void)editTap {
    BOOL on = !_table.editing;
    [_table setEditing:on animated:YES];
    self.navigationItem.rightBarButtonItems.firstObject.title = on ? @"Xong" : @"Sửa";
    if (on) {
        UIBarButtonItem *copy = [[UIBarButtonItem alloc] initWithTitle:@"Sao chép" style:UIBarButtonItemStylePlain target:self action:@selector(selCopy)];
        UIBarButtonItem *cut = [[UIBarButtonItem alloc] initWithTitle:@"Cắt" style:UIBarButtonItemStylePlain target:self action:@selector(selCut)];
        UIBarButtonItem *share = [[UIBarButtonItem alloc] initWithTitle:@"Chia sẻ" style:UIBarButtonItemStylePlain target:self action:@selector(selShare)];
        UIBarButtonItem *del = [[UIBarButtonItem alloc] initWithTitle:@"Xóa" style:UIBarButtonItemStylePlain target:self action:@selector(selDelete)];
        del.tintColor = [UIColor systemRedColor];
        UIBarButtonItem *sp = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
        self.toolbarItems = @[copy, sp, cut, sp, share, sp, del];
        [self.navigationController setToolbarHidden:NO animated:YES];
    } else {
        [self.navigationController setToolbarHidden:YES animated:YES];
    }
}
- (NSArray<NSString *> *)selectedPaths {
    NSMutableArray *out = [NSMutableArray array];
    for (NSIndexPath *ip in _table.indexPathsForSelectedRows ?: @[]) [out addObject:[self full:_shown[ip.row]]];
    return out;
}
- (void)selCopy { if ([self selectedPaths].count) [self setClip:[self selectedPaths] cut:NO]; }
- (void)selCut { if ([self selectedPaths].count) [self setClip:[self selectedPaths] cut:YES]; }
- (void)selShare { if ([self selectedPaths].count) [self shareItems:[self selectedPaths]]; }
- (void)selDelete { if ([self selectedPaths].count) [self confirmDelete:[self selectedPaths]]; }
- (void)addTap {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Tạo mới / Nhập / Dán" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"Thư mục mới" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) { [self createItem:YES]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Tập tin mới" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) { [self createItem:NO]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Nhập từ Tệp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) { [self importTap]; }]];
    NSArray *clip = SFStore(@"clipboard");
    if (clip.count) {
        BOOL cut = [[NSUserDefaults standardUserDefaults] boolForKey:@"clipCut"];
        [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Dán %lu mục (%@)", (unsigned long)clip.count, cut ? @"cắt" : @"sao chép"]
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) { [self pasteClip:clip cut:cut]; }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.lastObject;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)importTap {
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeItem] asCopy:YES];
    p.delegate = self;
    p.allowsMultipleSelection = YES;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSURL *> *conflicts = [NSMutableArray array];
    for (NSURL *u in urls) {
        NSString *dest = [self.path stringByAppendingPathComponent:u.lastPathComponent];
        if ([fm fileExistsAtPath:dest]) [conflicts addObject:u];
    }
    if (!conflicts.count) { [self performImport:urls mode:0]; return; }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSURL *u in conflicts) [names addObject:u.lastPathComponent];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Tập tin đã tồn tại"
        message:[NSString stringWithFormat:@"%lu tập tin trùng tên trong thư mục đang mở:\n%@\n\nGhi đè sẽ thay thế tập tin cũ. Đổi tên sẽ giữ cả hai, tập tin mới thêm số ở cuối tên.",
            (unsigned long)conflicts.count, [names componentsJoinedByString:@"\n"]]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Ghi đè" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *_) {
        [self performImport:urls mode:1];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đổi tên" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
        [self performImport:urls mode:2];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy nhập" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)performImport:(NSArray<NSURL *> *)urls mode:(NSInteger)mode {
    NSString *dir = self.path;
    UIAlertController *busy = [UIAlertController alertControllerWithTitle:@"Đang nhập tập tin…"
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:busy animated:YES completion:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSFileManager *fm = [NSFileManager defaultManager];
            SFGrant(dir);
            NSUInteger okCount = 0;
            NSMutableArray<NSString *> *fails = [NSMutableArray array];
            for (NSURL *u in urls) {
                BOOL scoped = [u startAccessingSecurityScopedResource];
                NSString *dest = [dir stringByAppendingPathComponent:u.lastPathComponent];
                NSError *e = nil;
                if ([fm fileExistsAtPath:dest]) {
                    if (mode == 1) {
                        SFGrant(dest);
                        if (![fm removeItemAtPath:dest error:&e]) {
                            [fails addObject:[NSString stringWithFormat:@"%@: %@", u.lastPathComponent,
                                e.localizedDescription ?: @"không xóa được tập tin cũ"]];
                            if (scoped) [u stopAccessingSecurityScopedResource];
                            continue;
                        }
                    } else {
                        NSString *base = u.lastPathComponent.stringByDeletingPathExtension;
                        NSString *ext = u.pathExtension;
                        NSInteger n = 2;
                        do {
                            NSString *nn = ext.length
                                ? [NSString stringWithFormat:@"%@ %ld.%@", base, (long)n, ext]
                                : [NSString stringWithFormat:@"%@ %ld", base, (long)n];
                            dest = [dir stringByAppendingPathComponent:nn];
                            n++;
                        } while ([fm fileExistsAtPath:dest]);
                    }
                }
                if ([fm copyItemAtPath:u.path toPath:dest error:&e]) okCount++;
                else [fails addObject:[NSString stringWithFormat:@"%@: %@", u.lastPathComponent,
                    e.localizedDescription ?: @"iOS từ chối ghi vào thư mục này"]];
                if (scoped) [u stopAccessingSecurityScopedResource];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [busy dismissViewControllerAnimated:YES completion:^{
                    [self reload];
                    if (fails.count) {
                        [self alert:@"Nhập chưa trọn"
                            msg:[NSString stringWithFormat:@"Đã nhập %lu tập tin vào thư mục đang mở.\n\nKhông nhập được:\n%@",
                                (unsigned long)okCount, [fails componentsJoinedByString:@"\n"]]];
                    } else {
                        [self alert:@"Đã nhập xong"
                            msg:[NSString stringWithFormat:@"Đã nhập %lu tập tin vào thư mục đang mở.",
                                (unsigned long)okCount]];
                    }
                }];
            });
        });
    }];
}
- (void)createItem:(BOOL)dir {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:dir ? @"Thư mục mới" : @"Tập tin mới" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) { t.placeholder = @"Tên"; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Tạo" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
        NSString *nn = a.textFields.firstObject.text;
        if (!nn.length) return;
        SFGrant(self.path);
        NSString *dest = [self.path stringByAppendingPathComponent:nn];
        NSError *e = nil; BOOL ok;
        if (dir) ok = [[NSFileManager defaultManager] createDirectoryAtPath:dest withIntermediateDirectories:NO attributes:nil error:&e];
        else ok = [[NSFileManager defaultManager] createFileAtPath:dest contents:[NSData data] attributes:nil];
        if (!ok) [self alert:@"Không tạo được" msg:e.localizedDescription ?: @"iOS từ chối ghi vào thư mục này."];
        [self reload];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)pasteClip:(NSArray<NSString *> *)clip cut:(BOOL)cut {
    [self busy:@"Đang dán…" work:^NSString *{
        NSFileManager *fm = [NSFileManager defaultManager];
        SFGrant(self.path);
        for (NSString *src in clip) {
            SFGrant(src.stringByDeletingLastPathComponent); SFGrant(src);
            NSString *dest = [self.path stringByAppendingPathComponent:src.lastPathComponent];
            if ([fm fileExistsAtPath:dest]) {
                NSString *base = src.lastPathComponent.stringByDeletingPathExtension;
                NSString *ext = src.pathExtension;
                dest = [self.path stringByAppendingPathComponent:ext.length ? [NSString stringWithFormat:@"%@ 2.%@", base, ext] : [base stringByAppendingString:@" 2"]];
            }
            NSError *e = nil;
            BOOL ok = cut ? [fm moveItemAtPath:src toPath:dest error:&e] : [fm copyItemAtPath:src toPath:dest error:&e];
            if (!ok) return e.localizedDescription ?: @"iOS từ chối dán vào thư mục này.";
        }
        if (cut) SFSaveStore(@"clipboard", @[]);
        return nil;
    }];
}
@end

@interface SFListVC : UITableViewController
@property (nonatomic, copy) NSString *storeKey;
@end
@implementation SFListVC
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return SFStore(self.storeKey).count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"c"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    NSString *p = SFStore(self.storeKey)[ip.row];
    c.textLabel.text = p.lastPathComponent.length ? p.lastPathComponent : p;
    c.detailTextLabel.text = p;
    c.imageView.image = [[UIImage systemImageNamed:SFIsDir(p) ? @"folder.fill" : @"doc.fill"]
        imageWithTintColor:SFAccent() renderingMode:UIImageRenderingModeAlwaysOriginal];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSString *p = SFStore(self.storeKey)[ip.row];
    NSString *dir = SFIsDir(p) ? p : p.stringByDeletingLastPathComponent;
    [self.navigationController pushViewController:[[SFBrowserVC alloc] initWithPath:dir] animated:YES];
}
- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    NSMutableArray *a = SFStore(self.storeKey);
    [a removeObjectAtIndex:ip.row];
    SFSaveStore(self.storeKey, a);
    [tv deleteRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic];
}
@end

@interface SFSettingsVC : UITableViewController <UIDocumentPickerDelegate>
@end
@implementation SFSettingsVC
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Cài đặt"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 2 : (s == 1 ? 1 : 3); }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return @[@"Truy cập tập tin", @"Hiển thị", @"Giới thiệu"][s];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"c"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    c.accessoryView = nil; c.accessoryType = UITableViewCellAccessoryNone;
    if (ip.section == 0 && ip.row == 0) {
        c.textLabel.text = @"Thiết lập cục bộ hotd0g";
        c.detailTextLabel.text = @"iOS 18: chọn một thư mục trong Trên iPhone của tôi (chỉ đánh dấu, không đọc)";
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 0) {
        c.textLabel.text = @"Trạng thái truy cập";
        c.detailTextLabel.text = wq_hotdog_has_carrier() ? @"Đã sẵn sàng" : wq_hotdog_status();
    } else if (ip.section == 1) {
        c.textLabel.text = @"Hiện tập tin ẩn";
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = [[NSUserDefaults standardUserDefaults] boolForKey:@"showHidden"];
        [sw addTarget:self action:@selector(hiddenSwitch:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
    } else if (ip.row == 0) {
        c.textLabel.text = @"StoreiOS Files 1.3";
        c.detailTextLabel.text = @"Quản lý tập tin kiểu Filza cho máy không jailbreak. Không có quét dọn rác.";
    } else if (ip.row == 1) {
        c.textLabel.text = @"Giới hạn thật";
        c.detailTextLabel.text = @"Không có quyền root: một số thư mục hệ thống chỉ xem hoặc không mở được. IPA mã hóa cài không ký qua máy chủ cục bộ, chỉ mở được nếu đúng tài khoản đã mua.";
        c.detailTextLabel.numberOfLines = 0;
    } else {
        c.textLabel.text = @"Mã nguồn và giấy phép";
        c.detailTextLabel.text = @"Tầng truy cập hotd0g từ kolbicz/WQFiles (GPL-3.0), giao diện viết mới.";
        c.detailTextLabel.numberOfLines = 0;
    }
    return c;
}
- (void)hiddenSwitch:(UISwitch *)sw { [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:@"showHidden"]; }
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 0) {
        UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    }
}
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject;
    BOOL ok = u && wq_hotdog_set_carrier_url(u);
    UIAlertController *a = [UIAlertController alertControllerWithTitle:ok ? @"Đã thiết lập" : @"Chưa thiết lập được"
        message:ok ? @"Giờ mở Dữ liệu ứng dụng hoặc Media để kiểm tra." : wq_hotdog_status()
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
    [self.tableView reloadData];
}
@end

@interface SFAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation SFAppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    SFBrowserVC *browser = [[SFBrowserVC alloc] initWithPath:@"/private/var/mobile"];
    UINavigationController *nav1 = [[UINavigationController alloc] initWithRootViewController:browser];
    nav1.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Cửa sổ" image:[UIImage systemImageNamed:@"macwindow"] tag:0];
    SFListVC *clip = [[SFListVC alloc] initWithStyle:UITableViewStylePlain];
    clip.storeKey = @"clipboard"; clip.title = @"Bảng tạm";
    UINavigationController *nav2 = [[UINavigationController alloc] initWithRootViewController:clip];
    nav2.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Bảng tạm" image:[UIImage systemImageNamed:@"doc.on.clipboard"] tag:1];
    SFListVC *hist = [[SFListVC alloc] initWithStyle:UITableViewStylePlain];
    hist.storeKey = @"history"; hist.title = @"Lịch sử";
    UINavigationController *nav3 = [[UINavigationController alloc] initWithRootViewController:hist];
    nav3.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Lịch sử" image:[UIImage systemImageNamed:@"clock"] tag:2];
    SFListVC *fav = [[SFListVC alloc] initWithStyle:UITableViewStylePlain];
    fav.storeKey = @"favorites"; fav.title = @"Yêu thích";
    UINavigationController *nav4 = [[UINavigationController alloc] initWithRootViewController:fav];
    nav4.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Yêu thích" image:[UIImage systemImageNamed:@"star"] tag:3];
    SFSettingsVC *set = [[SFSettingsVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav5 = [[UINavigationController alloc] initWithRootViewController:set];
    nav5.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Cài đặt" image:[UIImage systemImageNamed:@"gearshape"] tag:4];
    UITabBarController *tabs = [[UITabBarController alloc] init];
    tabs.viewControllers = @[nav2, nav3, nav4, nav5, nav1];
    tabs.selectedIndex = 4;
    tabs.tabBar.tintColor = SFAccent();
    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([SFAppDelegate class])); }
}
