// FakeOS v33 - WAImmortal-style network-only OS spoof for Muse app.
// Adapted from WAImmortal (MIT, teebee1337): spoof only what the app reports
// to servers, from process start, to the latest patched build for this
// hardware (iPhone XS -> iOS 18.7.12 / 22H390). Runtime APIs stay truthful.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <string.h>
#import <stdio.h>
#import <limits.h>
#import <sys/sysctl.h>
#import <dlfcn.h>
#import <pthread.h>

struct fakeos_rebinding { const char *name; void *replacement; void **replaced; };
int fakeos_rebind_symbols(struct fakeos_rebinding rebindings[], size_t nel);

static NSString *const kFakeVersion = @"18.7.12";
static NSString *const kFakeBuild = @"22H390";
static NSString *gRealVersion = nil;
static NSString *gRealBuild = nil;
static NSData *gPlistSnapshot = nil;
static char gPlistSnapshotPath[PATH_MAX] = {0};
static int gBuildMIB[CTL_MAXNAME];
static size_t gBuildMIBLen = 0;
static int gVersionMIB[CTL_MAXNAME];
static size_t gVersionMIBLen = 0;

static FILE *gLog = NULL;
static pthread_mutex_t gLogLock = PTHREAD_MUTEX_INITIALIZER;
static void flog(const char *fmt, ...) {
    pthread_mutex_lock(&gLogLock);
    if (!gLog) {
        NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/FakeOS.log"];
        gLog = fopen(p.fileSystemRepresentation, "a");
        if (!gLog) { pthread_mutex_unlock(&gLogLock); return; }
    }
    va_list ap; va_start(ap, fmt);
    vfprintf(gLog, fmt, ap);
    va_end(ap);
    fputc('\n', gLog); fflush(gLog);
    pthread_mutex_unlock(&gLogLock);
}

static NSString *readSysctlString(const char *key) {
    char buf[128] = {0};
    size_t len = sizeof(buf);
    if (sysctlbyname(key, buf, &len, NULL, 0) != 0 || len < 2) return nil;
    return [NSString stringWithUTF8String:buf];
}

static int writeSysctlString(const char *value, void *oldp, size_t *oldlenp) {
    size_t need = strlen(value) + 1;
    if (!oldp) { *oldlenp = need; return 0; }
    if (*oldlenp < need) { *oldlenp = need; return -1; }
    memcpy(oldp, value, need);
    *oldlenp = need;
    return 0;
}

static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t);
static int (*orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t);
static FILE *(*orig_fopen)(const char *, const char *);
static FILE *(*orig_fopen_extsn)(const char *, const char *);
static CFReadStreamRef (*orig_CFReadStreamCreateWithFile)(CFAllocatorRef, CFURLRef);
static NSString *(*orig_METAOSGetVersionString)(void);
typedef CFDictionaryRef (*CFCopyFn)(void);
static CFCopyFn orig_CFCopySystemVersionDictionary;

static int my_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name && !newp && oldlenp) {
        if (!strcmp(name, "kern.osproductversion")) {
            flog("hit sysctlbyname kern.osproductversion -> %s", kFakeVersion.UTF8String);
            return writeSysctlString(kFakeVersion.UTF8String, oldp, oldlenp);
        }
        if (!strcmp(name, "kern.osversion")) {
            flog("hit sysctlbyname kern.osversion -> %s", kFakeBuild.UTF8String);
            return writeSysctlString(kFakeBuild.UTF8String, oldp, oldlenp);
        }
    }
    return (orig_sysctlbyname ?: sysctlbyname)(name, oldp, oldlenp, newp, newlen);
}

static BOOL mibMatches(int *name, u_int namelen, int *mib, size_t mibLen) {
    if (!name || !mibLen || namelen != mibLen) return NO;
    return memcmp(name, mib, mibLen * sizeof(int)) == 0;
}

static int my_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (!newp && oldlenp) {
        if (mibMatches(name, namelen, gVersionMIB, gVersionMIBLen)) {
            flog("hit sysctl MIB kern.osproductversion -> %s", kFakeVersion.UTF8String);
            return writeSysctlString(kFakeVersion.UTF8String, oldp, oldlenp);
        }
        if (mibMatches(name, namelen, gBuildMIB, gBuildMIBLen)) {
            flog("hit sysctl MIB kern.osversion -> %s", kFakeBuild.UTF8String);
            return writeSysctlString(kFakeBuild.UTF8String, oldp, oldlenp);
        }
    }
    return (orig_sysctl ?: sysctl)(name, namelen, oldp, oldlenp, newp, newlen);
}

static BOOL isSystemVersionPath(id pathOrURL) {
    NSString *p = nil;
    if ([pathOrURL isKindOfClass:[NSURL class]]) {
        NSURL *u = (NSURL *)pathOrURL;
        if (!u.isFileURL) return NO;
        p = u.path;
    } else if ([pathOrURL isKindOfClass:[NSString class]]) {
        p = (NSString *)pathOrURL;
    }
    if (!p.length) return NO;
    return [[p stringByStandardizingPath] isEqualToString:@"/System/Library/CoreServices/SystemVersion.plist"];
}

static NSDictionary *rewritePlistDict(NSDictionary *dict) {
    if (![dict isKindOfClass:[NSDictionary class]]) return dict;
    NSMutableDictionary *mut = [dict mutableCopy];
    mut[@"ProductVersion"] = kFakeVersion;
    mut[@"ProductBuildVersion"] = kFakeBuild;
    return [dict isKindOfClass:[NSMutableDictionary class]] ? mut : [mut copy];
}

static NSData *rewritePlistData(NSData *data, id pathOrURL) {
    if (!data || !isSystemVersionPath(pathOrURL)) return data;
    flog("hit SystemVersion.plist data read");
    if (gPlistSnapshot) return [data isKindOfClass:[NSMutableData class]] ? [gPlistSnapshot mutableCopy] : gPlistSnapshot;
    return data;
}

static void preparePlistSnapshot(void) {
    NSData *data = [NSData dataWithContentsOfFile:@"/System/Library/CoreServices/SystemVersion.plist"];
    if (!data) return;
    id parsed = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil];
    if (![parsed isKindOfClass:[NSDictionary class]]) return;
    NSData *out = [NSPropertyListSerialization dataWithPropertyList:rewritePlistDict(parsed)
                                                             format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    if (!out) return;
    gPlistSnapshot = out;
    NSString *caches = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject];
    if (!caches.length) return;
    NSString *dir = [caches stringByAppendingPathComponent:@"FakeOS"];
    NSString *path = [dir stringByAppendingPathComponent:@"SystemVersion.plist"];
    if ([[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil] &&
        [out writeToFile:path options:NSDataWritingAtomic error:nil]) {
        snprintf(gPlistSnapshotPath, sizeof(gPlistSnapshotPath), "%s", path.fileSystemRepresentation);
    }
}

static FILE *redirectFopen(const char *path, const char *mode, FILE *(*fn)(const char *, const char *)) {
    if (gPlistSnapshotPath[0] && path && mode && mode[0] == 'r' && !strchr(mode, '+') &&
        strcmp(path, "/System/Library/CoreServices/SystemVersion.plist") == 0) {
        flog("hit fopen SystemVersion.plist");
        FILE *f = fn(gPlistSnapshotPath, mode);
        if (f) return f;
    }
    return fn(path, mode);
}
static FILE *my_fopen(const char *path, const char *mode) {
    return redirectFopen(path, mode, orig_fopen ?: fopen);
}
static FILE *my_fopen_extsn(const char *path, const char *mode) {
    return redirectFopen(path, mode, orig_fopen_extsn ?: orig_fopen ?: fopen);
}

static CFReadStreamRef my_CFReadStreamCreateWithFile(CFAllocatorRef alloc, CFURLRef url) {
    if (gPlistSnapshot && url && isSystemVersionPath((__bridge NSURL *)url)) {
        flog("hit CFReadStreamCreateWithFile SystemVersion.plist");
        return CFReadStreamCreateWithBytesNoCopy(alloc, gPlistSnapshot.bytes,
                                                 (CFIndex)gPlistSnapshot.length, kCFAllocatorNull);
    }
    return (orig_CFReadStreamCreateWithFile ?: CFReadStreamCreateWithFile)(alloc, url);
}

static CFDictionaryRef my_CFCopySystemVersionDictionary(void) {
    CFCopyFn f = orig_CFCopySystemVersionDictionary;
    if (!f) f = (CFCopyFn)dlsym(RTLD_DEFAULT, "CFCopySystemVersionDictionary");
    if (!f) return NULL;
    CFDictionaryRef d = f();
    if (!d) return NULL;
    flog("hit CFCopySystemVersionDictionary");
    NSDictionary *rewritten = rewritePlistDict((__bridge NSDictionary *)d);
    CFRelease(d);
    return (__bridge_retained CFDictionaryRef)rewritten;
}

static NSString *my_METAOSGetVersionString(void) {
    flog("hit METAOSGetVersionString -> %s", kFakeVersion.UTF8String);
    return kFakeVersion;
}

static NSString *rewriteNetworkString(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || !s.length) return s;
    NSString *r = s;
    if (gRealVersion.length) r = [r stringByReplacingOccurrencesOfString:gRealVersion withString:kFakeVersion];
    if (gRealBuild.length) r = [r stringByReplacingOccurrencesOfString:gRealBuild withString:kFakeBuild];
    r = [r stringByReplacingOccurrencesOfString:@"18_7_2" withString:@"18_7_12"];
    r = [r stringByReplacingOccurrencesOfString:@"FBSV/18.7.2" withString:@"FBSV/18.7.12"];
    return r;
}

static IMP o_dictFile, o_dictURL, o_dataFile, o_dataURL, o_setHdr, o_addHdr, o_setBody;
static id f_dictFile(id self, SEL _cmd, NSString *path) {
    id res = ((id (*)(id, SEL, NSString *))o_dictFile)(self, _cmd, path);
    if (isSystemVersionPath(path)) { flog("hit NSDictionary SystemVersion.plist"); return rewritePlistDict(res); }
    return res;
}
static id f_dictURL(id self, SEL _cmd, NSURL *url) {
    id res = ((id (*)(id, SEL, NSURL *))o_dictURL)(self, _cmd, url);
    if (isSystemVersionPath(url)) { flog("hit NSDictionary URL SystemVersion.plist"); return rewritePlistDict(res); }
    return res;
}
static id f_dataFile(id self, SEL _cmd, NSString *path) {
    id res = ((id (*)(id, SEL, NSString *))o_dataFile)(self, _cmd, path);
    return rewritePlistData(res, path);
}
static id f_dataURL(id self, SEL _cmd, NSURL *url) {
    id res = ((id (*)(id, SEL, NSURL *))o_dataURL)(self, _cmd, url);
    return rewritePlistData(res, url);
}
static void f_setHdr(id self, SEL _cmd, NSString *value, NSString *field) {
    NSString *v = rewriteNetworkString(value);
    if (![v isEqual:value]) flog("rewrite header %s", field.UTF8String ?: "?");
    ((void (*)(id, SEL, NSString *, NSString *))o_setHdr)(self, _cmd, v, field);
}
static void f_addHdr(id self, SEL _cmd, NSString *value, NSString *field) {
    NSString *v = rewriteNetworkString(value);
    if (![v isEqual:value]) flog("rewrite add-header %s", field.UTF8String ?: "?");
    ((void (*)(id, SEL, NSString *, NSString *))o_addHdr)(self, _cmd, v, field);
}
static void f_setBody(id self, SEL _cmd, NSData *body) {
    NSData *b = body;
    if (body.length && body.length < 1048576) {
        NSString *s = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        if (s) {
            NSString *r = rewriteNetworkString(s);
            if (![r isEqual:s]) { flog("rewrite HTTP body (%lu bytes)", (unsigned long)body.length); b = [r dataUsingEncoding:NSUTF8StringEncoding]; }
        }
    }
    ((void (*)(id, SEL, NSData *))o_setBody)(self, _cmd, b);
}

static void swizzleClass(Class cls, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getClassMethod(cls, sel);
    if (m) *orig = method_setImplementation(m, imp);
}
static void swizzleInstance(Class cls, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(cls, sel);
    if (m) *orig = method_setImplementation(m, imp);
}

__attribute__((constructor)) static void fakeos_init(void) {
    @autoreleasepool {
        gRealVersion = readSysctlString("kern.osproductversion") ?: UIDevice.currentDevice.systemVersion;
        gRealBuild = readSysctlString("kern.osversion") ?: @"";
        NSString *machine = readSysctlString("hw.machine") ?: @"?";
        size_t count = CTL_MAXNAME;
        if (sysctlnametomib("kern.osversion", gBuildMIB, &count) == 0) gBuildMIBLen = count;
        count = CTL_MAXNAME;
        if (sysctlnametomib("kern.osproductversion", gVersionMIB, &count) == 0) gVersionMIBLen = count;
        preparePlistSnapshot();
        flog("=== FakeOS v33 WAImmortal-style bundle=%s machine=%s real=%s/%s report=%s/%s ===",
             NSBundle.mainBundle.bundleIdentifier.UTF8String ?: "?",
             machine.UTF8String, gRealVersion.UTF8String, gRealBuild.UTF8String,
             kFakeVersion.UTF8String, kFakeBuild.UTF8String);
        flog("METAOSGetVersionString present=%d", dlsym(RTLD_DEFAULT, "METAOSGetVersionString") != NULL);

        swizzleClass(NSDictionary.class, @selector(dictionaryWithContentsOfFile:), (IMP)f_dictFile, &o_dictFile);
        swizzleClass(NSDictionary.class, @selector(dictionaryWithContentsOfURL:), (IMP)f_dictURL, &o_dictURL);
        swizzleClass(NSData.class, @selector(dataWithContentsOfFile:), (IMP)f_dataFile, &o_dataFile);
        swizzleClass(NSData.class, @selector(dataWithContentsOfURL:), (IMP)f_dataURL, &o_dataURL);
        swizzleInstance(NSMutableURLRequest.class, @selector(setValue:forHTTPHeaderField:), (IMP)f_setHdr, &o_setHdr);
        swizzleInstance(NSMutableURLRequest.class, @selector(addValue:forHTTPHeaderField:), (IMP)f_addHdr, &o_addHdr);
        swizzleInstance(NSMutableURLRequest.class, @selector(setHTTPBody:), (IMP)f_setBody, &o_setBody);

        struct fakeos_rebinding rebindings[] = {
            {"sysctlbyname", (void *)my_sysctlbyname, (void **)&orig_sysctlbyname},
            {"sysctl", (void *)my_sysctl, (void **)&orig_sysctl},
            {"fopen", (void *)my_fopen, (void **)&orig_fopen},
            {"fopen$DARWIN_EXTSN", (void *)my_fopen_extsn, (void **)&orig_fopen_extsn},
            {"CFReadStreamCreateWithFile", (void *)my_CFReadStreamCreateWithFile, (void **)&orig_CFReadStreamCreateWithFile},
            {"CFCopySystemVersionDictionary", (void *)my_CFCopySystemVersionDictionary, (void **)&orig_CFCopySystemVersionDictionary},
            {"METAOSGetVersionString", (void *)my_METAOSGetVersionString, (void **)&orig_METAOSGetVersionString},
        };
        fakeos_rebind_symbols(rebindings, sizeof(rebindings) / sizeof(rebindings[0]));
        flog("hooks installed (network-only spoof ON from launch)");
    }
}
