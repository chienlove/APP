#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <string.h>
#import <stdio.h>
#import <sys/sysctl.h>
#import <dlfcn.h>
#import <pthread.h>

static BOOL gSpoof = NO;
static BOOL gSeen2FA = NO;
static NSString *gFakeUUID = nil;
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

static NSArray *gRules = nil;
static NSArray *rules(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *defs = @[
            @[@"iPhone(8|9|10|11|12|13|14|15),[0-9]+", @"iPhone16,2"],
            @[@"iPhone OS [0-9]+_[0-9]+(_[0-9]+)?", @"iPhone OS 26_2"],
            @[@"CPU OS [0-9]+_[0-9]+(_[0-9]+)?", @"CPU OS 26_2"],
            @[@"Mobile/[0-9A-Za-z]+", @"Mobile/23C55"],
            @[@"FBSV/[0-9._]+", @"FBSV/26.2"],
            @[@"FBDV/[^;\\]]+", @"FBDV/iPhone16,2"],
            @[@"Version/[0-9.]+", @"Version/26.2"],
            @[@"(\"(os_version|osVersion|os_ver|device_os_version|client_os_version|system_version|sdk_version)\"\\s*:\\s*\")[0-9][0-9._]*(\")", @"$126.2$3"],
            @[@"((os_version|device_os_version|client_os_version)=)[0-9][0-9._]*", @"$126.2"],
            @[@"iOS[ _/]1[0-8][._][0-9][0-9._]*", @"iOS 26.2"],
            @[@"18\\.7\\.2", @"26.2"],
            @[@"22H124", @"23C55"],
        ];
        NSMutableArray *out = [NSMutableArray array];
        for (NSArray *d in defs) {
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:d[0] options:0 error:nil];
            if (re) [out addObject:@[re, d[1]]];
        }
        gRules = [out copy];
        flog("regex rules compiled lazily: %lu", (unsigned long)gRules.count);
    });
    return gRules;
}
static NSString *rewrite(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || !s.length) return s;
    NSString *r = s;
    for (NSArray *rule in rules())
        r = [rule[0] stringByReplacingMatchesInString:r options:0 range:NSMakeRange(0, r.length) withTemplate:rule[1]];
    return r;
}
static BOOL sensitiveField(NSString *f) {
    if (!f) return YES;
    NSString *l = f.lowercaseString;
    for (NSString *k in @[@"authorization",@"cookie",@"token",@"password",@"secret",@"device",@"uuid",@"session",@"auth"])
        if ([l containsString:k]) return YES;
    return NO;
}
static NSString *redactBody(NSString *s) {
    if (!s) return @"";
    NSString *r = s;
    NSArray *pats = @[
        @"(\"(access_token|token|password|code|otp|device_id|family_device_id|uuid|session_id)\"\\s*:\\s*\")[^\"]*(\")",
        @"((access_token|token|password|code|otp|device_id|family_device_id|uuid|session_id)=)[^&]*",
    ];
    for (NSString *pat in pats) {
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:NSRegularExpressionCaseInsensitive error:nil];
        if (re) r = [re stringByReplacingMatchesInString:r options:0 range:NSMakeRange(0,r.length) withTemplate:@"$1<redacted>$3"];
    }
    if (r.length > 600) r = [[r substringToIndex:600] stringByAppendingString:@"...<truncated>"];
    return r;
}
static void dumpHeader(NSString *field, NSString *value) {
    if (!gSpoof) return;
    if (sensitiveField(field)) flog("POST2FA header %s = <redacted len=%lu>", field.UTF8String ?: "?", (unsigned long)value.length);
    else flog("POST2FA header %s = %.600s", field.UTF8String ?: "?", value.UTF8String ?: "");
}

static IMP o_sysVer, o_osVer, o_atLeast, o_osStr, o_resign, o_didAppear, o_setHdr, o_addHdr, o_setBody;
static NSString *f_sysVer(id self, SEL _cmd) {
    if (gSpoof) return @"26.2";
    return ((NSString *(*)(id, SEL))o_sysVer)(self, _cmd);
}
static NSOperatingSystemVersion f_osVer(id self, SEL _cmd) {
    if (gSpoof) return (NSOperatingSystemVersion){26, 2, 0};
    return ((NSOperatingSystemVersion (*)(id, SEL))o_osVer)(self, _cmd);
}
static BOOL f_atLeast(id self, SEL _cmd, NSOperatingSystemVersion v) {
    if (gSpoof) return v.majorVersion < 26 || (v.majorVersion == 26 && v.minorVersion <= 2);
    return ((BOOL (*)(id, SEL, NSOperatingSystemVersion))o_atLeast)(self, _cmd, v);
}
static NSString *f_osStr(id self, SEL _cmd) {
    if (gSpoof) return @"Version 26.2 (Build 23C55)";
    return ((NSString *(*)(id, SEL))o_osStr)(self, _cmd);
}
static BOOL f_resign(id self, SEL _cmd) {
    BOOL r = ((BOOL (*)(id, SEL))o_resign)(self, _cmd);
    if (gSeen2FA && !gSpoof) {
        gSpoof = YES;
        flog(">>> SPOOF ON (2FA field resigned) version now 26.2 model iPhone16,2");
    }
    return r;
}
static void f_didAppear(id self, SEL _cmd, BOOL animated) {
    const char *name = class_getName([self class]);
    flog("viewDidAppear %s", name);
    if (name && strstr(name, "TwoFactorCode")) {
        gSeen2FA = YES;
        gSpoof = YES;
        flog(">>> SPOOF ON at 2FA screen seen (before submit) version 26.2 model iPhone16,2");
    }
    ((void (*)(id, SEL, BOOL))o_didAppear)(self, _cmd, animated);
}
static void f_setHdr(id self, SEL _cmd, NSString *value, NSString *field) {
    NSString *v = rewrite(value);
    if (gFakeUUID && field && [field.lowercaseString containsString:@"device-id"]) v = gFakeUUID;
    dumpHeader(field, v);
    if (![v isEqual:value]) flog("rewrite header %s", field.UTF8String);
    ((void (*)(id, SEL, NSString *, NSString *))o_setHdr)(self, _cmd, v, field);
}
static void f_addHdr(id self, SEL _cmd, NSString *value, NSString *field) {
    NSString *v = rewrite(value);
    if (gFakeUUID && field && [field.lowercaseString containsString:@"device-id"]) v = gFakeUUID;
    dumpHeader(field, v);
    if (![v isEqual:value]) flog("rewrite add-header %s", field.UTF8String);
    ((void (*)(id, SEL, NSString *, NSString *))o_addHdr)(self, _cmd, v, field);
}
static void f_setBody(id self, SEL _cmd, NSData *body) {
    NSData *b = body;
    if (body.length) {
        NSString *s = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        if (s) {
            NSString *r = rewrite(s);
            if (gFakeUUID) {
                NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(\"(device_id|family_device_id)\"\\s*:\\s*\")[^\"]*(\")" options:0 error:nil];
                if (re) r = [re stringByReplacingMatchesInString:r options:0 range:NSMakeRange(0,r.length) withTemplate:[NSString stringWithFormat:@"$1%@$3", gFakeUUID]];
            }
            if (gSpoof) flog("POST2FA body = %s", redactBody(r).UTF8String);
            if (![r isEqual:s]) {
                flog("rewrite HTTP body (%lu bytes)", (unsigned long)body.length);
                b = [r dataUsingEncoding:NSUTF8StringEncoding];
            }
        }
    }
    ((void (*)(id, SEL, NSData *))o_setBody)(self, _cmd, b);
}

static void swizzle(Class cls, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(cls, sel);
    if (m) *orig = method_setImplementation(m, imp);
}

extern int sysctlbyname(const char *, void *, size_t *, void *, size_t);
static int my_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (gSpoof && name && oldp && oldlenp) {
        const char *fake = NULL;
        if (!strcmp(name, "kern.osproductversion")) fake = "26.2";
        else if (!strcmp(name, "kern.osversion")) fake = "23C55";
        else if (!strcmp(name, "hw.machine") || !strcmp(name, "hw.model")) fake = "iPhone16,2";
        if (fake) {
            size_t need = strlen(fake) + 1;
            if (*oldlenp >= need) { memcpy(oldp, fake, need); *oldlenp = need; return 0; }
            *oldlenp = need; return -1;
        }
    }
    return sysctlbyname(name, oldp, oldlenp, newp, newlen);
}
typedef CFDictionaryRef (*CFCopyFn)(void);
static CFCopyFn realCFCopy(void){return (CFCopyFn)dlsym(RTLD_DEFAULT,"CFCopySystemVersionDictionary");}
static CFDictionaryRef my_CFCopySystemVersionDictionary(void) {
    CFCopyFn f=realCFCopy(); if(!f) return NULL; CFDictionaryRef d = f();
    if (!gSpoof || !d) return d;
    NSMutableDictionary *m = [(__bridge NSDictionary *)d mutableCopy];
    CFRelease(d);
    m[@"ProductVersion"] = @"26.2";
    m[@"ProductBuildVersion"] = @"23C55";
    return (__bridge_retained CFDictionaryRef)m;
}
typedef struct { const void *replacement; const void *replacee; } interpose_t;
__attribute__((used)) static const interpose_t interposers[]
    __attribute__((section("__DATA,__interpose"))) = {
    {(const void *)my_sysctlbyname, (const void *)sysctlbyname},
};

static id pf_nil(id self, SEL _cmd) { return nil; }
static long pf_zero(id self, SEL _cmd) { return 0; }

__attribute__((constructor)) static void init31(void) {
    gFakeUUID = [NSUUID UUID].UUIDString;
    flog("=== FakeOS v32 (no alert block; lazy regex; redacted post-2FA dump; model iPhone16,2; spoof after 2FA) bundle=%s ===",
         NSBundle.mainBundle.bundleIdentifier.UTF8String);
    swizzle(UIDevice.class, @selector(systemVersion), (IMP)f_sysVer, &o_sysVer);
    swizzle(NSProcessInfo.class, @selector(operatingSystemVersion), (IMP)f_osVer, &o_osVer);
    swizzle(NSProcessInfo.class, @selector(isOperatingSystemAtLeastVersion:), (IMP)f_atLeast, &o_atLeast);
    swizzle(NSProcessInfo.class, @selector(operatingSystemVersionString), (IMP)f_osStr, &o_osStr);
    swizzle(UITextField.class, @selector(resignFirstResponder), (IMP)f_resign, &o_resign);
    swizzle(UIViewController.class, @selector(viewDidAppear:), (IMP)f_didAppear, &o_didAppear);
    swizzle(NSMutableURLRequest.class, @selector(setValue:forHTTPHeaderField:), (IMP)f_setHdr, &o_setHdr);
    swizzle(NSMutableURLRequest.class, @selector(addValue:forHTTPHeaderField:), (IMP)f_addHdr, &o_addHdr);
    swizzle(NSMutableURLRequest.class, @selector(setHTTPBody:), (IMP)f_setBody, &o_setBody);
    Class g = objc_getClass("UIWindowSceneGeometry");
    if (g && !class_getInstanceMethod(g, @selector(coordinateSpace)))
        class_addMethod(g, @selector(coordinateSpace), (IMP)pf_nil, "@@:");
    Class f = objc_getClass("_UIFormSheetPresentationController");
    if (f && !class_getInstanceMethod(f, @selector(preferredPlacement)))
        class_addMethod(f, @selector(preferredPlacement), (IMP)pf_zero, "q@:");
    flog("hooks installed (spoof OFF)");
}
