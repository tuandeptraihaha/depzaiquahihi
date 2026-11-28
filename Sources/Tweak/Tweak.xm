#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <AdSupport/AdSupport.h>
#import <sys/utsname.h>
#import <sys/sysctl.h>
#import <string.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <substrate.h>
#import "TVFloatingManager.h"
#import "../Shared/TVConstants.h"
#import "../Shared/TVDeviceProfile.h"

static TVDeviceProfile *gActiveSpoofProfile = nil;
static BOOL gIsSafariProcess = NO;
static BOOL gIsPreferencesProcess = NO;

static NSString *tv_darwinKernelReleaseForIOSVersion(NSString *sysVer) {
    NSInteger major = [[sysVer componentsSeparatedByString:@"."].firstObject integerValue];
    if (major >= 18) return @"24.1.0";
    if (major == 17) return @"23.5.0";
    if (major == 16) return @"22.6.0";
    return @"21.6.0";
}

static NSString *tv_spoofedUserAgentFromOriginal(NSString *origUA, NSString *sysVer, BOOL isSafari) {
    NSString *ver = sysVer.length > 0 ? sysVer : @"17.5.1";
    NSString *verUnderscore = [ver stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    NSArray<NSString *> *parts = [ver componentsSeparatedByString:@"."];
    NSString *majorMinor = (parts.count >= 2)
        ? [NSString stringWithFormat:@"%@.%@", parts[0], parts[1]]
        : ver;

    if (origUA.length == 0 || isSafari) {
        return [NSString stringWithFormat:@"Mozilla/5.0 (iPhone; CPU iPhone OS %@ like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/%@ Mobile/15E148 Safari/604.1",
                verUnderscore, majorMinor];
    }

    NSString *updated = origUA;
    NSRegularExpression *osRe = [NSRegularExpression regularExpressionWithPattern:@"CPU iPhone OS [0-9_]+" options:0 error:nil];
    if (osRe) {
        updated = [osRe stringByReplacingMatchesInString:updated
                                                 options:0
                                                   range:NSMakeRange(0, updated.length)
                                            withTemplate:[NSString stringWithFormat:@"CPU iPhone OS %@", verUnderscore]];
    }
    NSRegularExpression *iosRe = [NSRegularExpression regularExpressionWithPattern:@"iOS [0-9]+(\\.[0-9]+)+" options:0 error:nil];
    if (iosRe) {
        updated = [iosRe stringByReplacingMatchesInString:updated
                                                  options:0
                                                    range:NSMakeRange(0, updated.length)
                                             withTemplate:[NSString stringWithFormat:@"iOS %@", ver]];
    }
    NSRegularExpression *verRe = [NSRegularExpression regularExpressionWithPattern:@"Version/[0-9.]+" options:0 error:nil];
    if (verRe) {
        updated = [verRe stringByReplacingMatchesInString:updated
                                                  options:0
                                                    range:NSMakeRange(0, updated.length)
                                             withTemplate:[NSString stringWithFormat:@"Version/%@", majorMinor]];
    }
    if (gActiveSpoofProfile.hardwareMachine.length > 0) {
        NSRegularExpression *machRe = [NSRegularExpression regularExpressionWithPattern:@"iPhone[0-9]+,[0-9]+" options:0 error:nil];
        if (machRe) {
            updated = [machRe stringByReplacingMatchesInString:updated
                                                       options:0
                                                         range:NSMakeRange(0, updated.length)
                                                  withTemplate:gActiveSpoofProfile.hardwareMachine];
        }
    }
    if (gActiveSpoofProfile.marketingName.length > 0) {
        NSRegularExpression *nameRe = [NSRegularExpression regularExpressionWithPattern:@"iPhone [0-9]+( Plus| Pro Max| Pro| mini)?" options:0 error:nil];
        if (nameRe) {
            updated = [nameRe stringByReplacingMatchesInString:updated
                                                       options:0
                                                         range:NSMakeRange(0, updated.length)
                                                  withTemplate:gActiveSpoofProfile.marketingName];
        }
    }
    return updated;
}

static int tv_writeSysctlString(NSString *replacement, void *oldp, size_t *oldlenp) {
    const char *cstr = replacement.UTF8String;
    size_t needed = strlen(cstr) + 1;
    if (!oldlenp) return -1;
    if (!oldp) {
        *oldlenp = needed;
        return 0;
    }
    size_t copyLen = MIN(*oldlenp, needed);
    memcpy(oldp, cstr, copyLen);
    if (copyLen > 0) ((char *)oldp)[copyLen - 1] = '\0';
    *oldlenp = needed;
    return 0;
}

static NSString *tv_sysctlReplacementForMIB(int *name, u_int namelen) {
    if (!name || namelen < 2 || !gActiveSpoofProfile.spoofEnabled) return nil;
    if (name[0] == CTL_HW) {
        if (name[1] == HW_MACHINE || name[1] == 26 /* HW_PRODUCT */) {
            return gActiveSpoofProfile.hardwareMachine;
        } else if (name[1] == HW_MODEL || name[1] == 27 /* HW_TARGET */) {
            return gActiveSpoofProfile.hardwareModel;
        }
    } else if (name[0] == CTL_KERN) {
        if (name[1] == KERN_OSRELEASE && gActiveSpoofProfile.systemVersion.length > 0) {
            return tv_darwinKernelReleaseForIOSVersion(gActiveSpoofProfile.systemVersion);
        } else if (name[1] == 65 /* KERN_OSVERSION */) {
            return gActiveSpoofProfile.buildVersion;
        } else if (name[1] == KERN_HOSTNAME) {
            return gActiveSpoofProfile.deviceName;
        }
    }
    return nil;
}

#pragma mark - C / MobileGestalt / IOKit Hooks

static int (*orig_uname)(struct utsname *);
static int hook_uname(struct utsname *name) {
    int rc = orig_uname(name);
    if (rc == 0 && name && gActiveSpoofProfile.spoofEnabled) {
        if (gActiveSpoofProfile.hardwareMachine.length > 0) {
            strlcpy(name->machine, gActiveSpoofProfile.hardwareMachine.UTF8String, sizeof(name->machine));
        }
        if (gActiveSpoofProfile.deviceName.length > 0) {
            strlcpy(name->nodename, gActiveSpoofProfile.deviceName.UTF8String, sizeof(name->nodename));
        }
        if (gActiveSpoofProfile.systemVersion.length > 0) {
            strlcpy(name->release, tv_darwinKernelReleaseForIOSVersion(gActiveSpoofProfile.systemVersion).UTF8String, sizeof(name->release));
        }
    }
    return rc;
}

static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t);
static int hook_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name && gActiveSpoofProfile.spoofEnabled) {
        NSString *replacement = nil;
        if (strcmp(name, "hw.machine") == 0 || strcmp(name, "hw.product") == 0) {
            replacement = gActiveSpoofProfile.hardwareMachine;
        } else if (strcmp(name, "hw.model") == 0 || strcmp(name, "hw.target") == 0) {
            replacement = gActiveSpoofProfile.hardwareModel;
        } else if (strcmp(name, "kern.osversion") == 0) {
            replacement = gActiveSpoofProfile.buildVersion;
        } else if (strcmp(name, "kern.osrelease") == 0 && gActiveSpoofProfile.systemVersion.length > 0) {
            replacement = tv_darwinKernelReleaseForIOSVersion(gActiveSpoofProfile.systemVersion);
        } else if (strcmp(name, "kern.hostname") == 0) {
            replacement = gActiveSpoofProfile.deviceName;
        }
        if (replacement.length > 0 && oldlenp) {
            return tv_writeSysctlString(replacement, oldp, oldlenp);
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int (*orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t);
static int hook_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    NSString *replacement = tv_sysctlReplacementForMIB(name, namelen);
    if (replacement.length > 0 && oldlenp) {
        return tv_writeSysctlString(replacement, oldp, oldlenp);
    }
    return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

static int (*orig___sysctl)(int *, u_int, void *, size_t *, void *, size_t);
static int hook___sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    NSString *replacement = tv_sysctlReplacementForMIB(name, namelen);
    if (replacement.length > 0 && oldlenp) {
        return tv_writeSysctlString(replacement, oldp, oldlenp);
    }
    return orig___sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

static NSString *tv_gestaltStringForKey(NSString *key) {
    if (key.length == 0 || !gActiveSpoofProfile.spoofEnabled) return nil;
    if ([key isEqualToString:@"ProductType"]) return gActiveSpoofProfile.hardwareMachine;
    if ([key isEqualToString:@"MarketingName"] ||
        [key isEqualToString:@"ProductModel"] ||
        [key isEqualToString:@"ModelName"] ||
        [key isEqualToString:@"ProductName"]) return gActiveSpoofProfile.marketingName;
    if ([key isEqualToString:@"HWModelStr"] ||
        [key isEqualToString:@"BoardId"]) return gActiveSpoofProfile.hardwareModel;
    if ([key isEqualToString:@"ProductVersion"]) return gActiveSpoofProfile.systemVersion;
    if ([key isEqualToString:@"BuildVersion"]) return gActiveSpoofProfile.buildVersion;
    if ([key isEqualToString:@"ModelNumber"]) return gActiveSpoofProfile.modelNumber;
    if ([key isEqualToString:@"SerialNumber"]) return gActiveSpoofProfile.serialNumber;
    if ([key isEqualToString:@"InternationalMobileEquipmentIdentity"] ||
        [key isEqualToString:@"InternationalMobileEquipmentIdentity2"]) return gActiveSpoofProfile.imei;
    if ([key isEqualToString:@"MobileEquipmentIdentifier"]) return gActiveSpoofProfile.meid;
    if ([key isEqualToString:@"UserAssignedDeviceName"] ||
        [key isEqualToString:@"DeviceName"]) return gActiveSpoofProfile.deviceName;
    if ([key isEqualToString:@"UniqueDeviceID"]) return gActiveSpoofProfile.idfv;
    if (gIsPreferencesProcess && [key isEqualToString:@"RegionInfo"]) return @"";
    return nil;
}

static CFTypeRef (*orig_MGCopyAnswer)(CFStringRef property);
static CFTypeRef hook_MGCopyAnswer(CFStringRef property) {
    if (property) {
        NSString *val = tv_gestaltStringForKey((__bridge NSString *)property);
        if (val != nil && (val.length > 0 || [(__bridge NSString *)property isEqualToString:@"RegionInfo"])) {
            return CFBridgingRetain([val copy]);
        }
    }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(property) : NULL;
}

static CFTypeRef (*orig_MGCopyAnswerWithError)(CFStringRef property, int *error);
static CFTypeRef hook_MGCopyAnswerWithError(CFStringRef property, int *error) {
    if (property) {
        NSString *val = tv_gestaltStringForKey((__bridge NSString *)property);
        if (val.length > 0) {
            if (error) *error = 0;
            return CFBridgingRetain([val copy]);
        }
    }
    return orig_MGCopyAnswerWithError ? orig_MGCopyAnswerWithError(property, error) : NULL;
}

static CFStringRef (*orig_MGGetStringAnswer)(CFStringRef property);
static CFStringRef hook_MGGetStringAnswer(CFStringRef property) {
    if (property) {
        NSString *val = tv_gestaltStringForKey((__bridge NSString *)property);
        if (val.length > 0) {
            return (CFStringRef)CFBridgingRetain([val copy]);
        }
    }
    return orig_MGGetStringAnswer ? orig_MGGetStringAnswer(property) : NULL;
}

static CFTypeRef tv_ioRegistryReplacement(CFStringRef key) {
    if (!key || !gActiveSpoofProfile.spoofEnabled) return NULL;
    if ((CFStringCompare(key, CFSTR("IOPlatformSerialNumber"), 0) == kCFCompareEqualTo ||
         CFStringCompare(key, CFSTR("serial-number"), 0) == kCFCompareEqualTo) &&
        gActiveSpoofProfile.serialNumber.length > 0) {
        if (CFStringCompare(key, CFSTR("serial-number"), 0) == kCFCompareEqualTo) {
            const char *s = gActiveSpoofProfile.serialNumber.UTF8String;
            return CFDataCreate(kCFAllocatorDefault, (const UInt8 *)s, (CFIndex)(strlen(s) + 1));
        }
        return CFBridgingRetain([gActiveSpoofProfile.serialNumber copy]);
    }
    if (CFStringCompare(key, CFSTR("model"), 0) == kCFCompareEqualTo &&
        gActiveSpoofProfile.hardwareMachine.length > 0) {
        const char *m = gActiveSpoofProfile.hardwareMachine.UTF8String;
        return CFDataCreate(kCFAllocatorDefault, (const UInt8 *)m, (CFIndex)(strlen(m) + 1));
    }
    if (CFStringCompare(key, CFSTR("target-type"), 0) == kCFCompareEqualTo &&
        gActiveSpoofProfile.hardwareModel.length > 0) {
        const char *t = gActiveSpoofProfile.hardwareModel.UTF8String;
        return CFDataCreate(kCFAllocatorDefault, (const UInt8 *)t, (CFIndex)(strlen(t) + 1));
    }
    return NULL;
}

static CFTypeRef (*orig_IORegistryEntryCreateCFProperty)(uint32_t entry, CFStringRef key, CFAllocatorRef allocator, uint32_t options);
static CFTypeRef hook_IORegistryEntryCreateCFProperty(uint32_t entry, CFStringRef key, CFAllocatorRef allocator, uint32_t options) {
    CFTypeRef rep = tv_ioRegistryReplacement(key);
    if (rep) return rep;
    return orig_IORegistryEntryCreateCFProperty ? orig_IORegistryEntryCreateCFProperty(entry, key, allocator, options) : NULL;
}

static CFTypeRef (*orig_IORegistryEntrySearchCFProperty)(uint32_t entry, const char *plane, CFStringRef key, CFAllocatorRef allocator, uint32_t options);
static CFTypeRef hook_IORegistryEntrySearchCFProperty(uint32_t entry, const char *plane, CFStringRef key, CFAllocatorRef allocator, uint32_t options) {
    CFTypeRef rep = tv_ioRegistryReplacement(key);
    if (rep) return rep;
    return orig_IORegistryEntrySearchCFProperty ? orig_IORegistryEntrySearchCFProperty(entry, plane, key, allocator, options) : NULL;
}

static CFDictionaryRef (*orig_CFCopySystemVersionDictionary)(void);
static CFDictionaryRef hook_CFCopySystemVersionDictionary(void) {
    CFDictionaryRef orig = orig_CFCopySystemVersionDictionary ? orig_CFCopySystemVersionDictionary() : NULL;
    if (!orig || !gActiveSpoofProfile.spoofEnabled) return orig;
    NSMutableDictionary *mut = [(__bridge NSDictionary *)orig mutableCopy];
    CFRelease(orig);
    if (gActiveSpoofProfile.systemVersion.length > 0) {
        mut[@"ProductVersion"] = gActiveSpoofProfile.systemVersion;
    }
    if (gActiveSpoofProfile.buildVersion.length > 0) {
        mut[@"ProductBuildVersion"] = gActiveSpoofProfile.buildVersion;
    }
    return (CFDictionaryRef)CFBridgingRetain(mut);
}

@class TVAboutVCClass;

@interface CTMobileEquipmentInfo : NSObject
@end

@interface AboutDataSource : NSObject
@end

#pragma mark - Objective-C Hooks

%group TVSpringBoardGroup

%hook SpringBoard
- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [[TVFloatingManager sharedManager] installFloatingUI];
}
%end

%end

%group TVAppSpoofGroup

%hook UIDevice
- (NSString *)name {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.deviceName.length > 0) {
        return gActiveSpoofProfile.deviceName;
    }
    return %orig;
}

- (NSString *)systemVersion {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.systemVersion.length > 0) {
        return gActiveSpoofProfile.systemVersion;
    }
    return %orig;
}

- (NSUUID *)identifierForVendor {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.idfv.length > 0) {
        NSUUID *u = [[NSUUID alloc] initWithUUIDString:gActiveSpoofProfile.idfv];
        if (u) return u;
    }
    return %orig;
}

- (id)_deviceInfoForKey:(NSString *)key {
    NSString *val = tv_gestaltStringForKey(key);
    if (val.length > 0) {
        return val;
    }
    return %orig;
}
%end

%hook NSProcessInfo
- (NSString *)operatingSystemVersionString {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.systemVersion.length > 0 && gActiveSpoofProfile.buildVersion.length > 0) {
        return [NSString stringWithFormat:@"Version %@ (Build %@)", gActiveSpoofProfile.systemVersion, gActiveSpoofProfile.buildVersion];
    }
    return %orig;
}

- (NSOperatingSystemVersion)operatingSystemVersion {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.systemVersion.length > 0) {
        NSArray<NSString *> *parts = [gActiveSpoofProfile.systemVersion componentsSeparatedByString:@"."];
        NSOperatingSystemVersion ver = {0, 0, 0};
        if (parts.count >= 1) ver.majorVersion = parts[0].integerValue;
        if (parts.count >= 2) ver.minorVersion = parts[1].integerValue;
        if (parts.count >= 3) ver.patchVersion = parts[2].integerValue;
        if (ver.majorVersion > 0) return ver;
    }
    return %orig;
}

- (BOOL)isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion)version {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.systemVersion.length > 0) {
        NSOperatingSystemVersion cur = [self operatingSystemVersion];
        if (cur.majorVersion != version.majorVersion) return cur.majorVersion > version.majorVersion;
        if (cur.minorVersion != version.minorVersion) return cur.minorVersion > version.minorVersion;
        return cur.patchVersion >= version.patchVersion;
    }
    return %orig;
}

- (NSString *)hostName {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.deviceName.length > 0) {
        return gActiveSpoofProfile.deviceName;
    }
    return %orig;
}
%end

%hook ASIdentifierManager
- (NSUUID *)advertisingIdentifier {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.idfa.length > 0) {
        NSUUID *u = [[NSUUID alloc] initWithUUIDString:gActiveSpoofProfile.idfa];
        if (u) return u;
    }
    return %orig;
}
%end

%hook WKWebView
- (instancetype)initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    WKWebView *wv = %orig;
    if (wv && gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.systemVersion.length > 0) {
        NSString *existing = wv.customUserAgent;
        if (gIsSafariProcess || existing.length == 0) {
            wv.customUserAgent = tv_spoofedUserAgentFromOriginal(existing, gActiveSpoofProfile.systemVersion, gIsSafariProcess);
        } else {
            wv.customUserAgent = tv_spoofedUserAgentFromOriginal(existing, gActiveSpoofProfile.systemVersion, NO);
        }
    }
    return wv;
}

- (void)setCustomUserAgent:(NSString *)customUserAgent {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.systemVersion.length > 0 && customUserAgent.length > 0) {
        %orig(tv_spoofedUserAgentFromOriginal(customUserAgent, gActiveSpoofProfile.systemVersion, gIsSafariProcess));
        return;
    }
    %orig;
}
%end

%hook NSMutableURLRequest
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    if (gActiveSpoofProfile.spoofEnabled &&
        gActiveSpoofProfile.systemVersion.length > 0 &&
        field &&
        [field caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame &&
        value.length > 0) {
        %orig(tv_spoofedUserAgentFromOriginal(value, gActiveSpoofProfile.systemVersion, gIsSafariProcess), field);
        return;
    }
    %orig;
}

- (void)setAllHTTPHeaderFields:(NSDictionary<NSString *, NSString *> *)headerFields {
    if (gActiveSpoofProfile.spoofEnabled &&
        gActiveSpoofProfile.systemVersion.length > 0 &&
        [headerFields isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *mut = [headerFields mutableCopy];
        BOOL changed = NO;
        for (NSString *k in headerFields) {
            if ([k caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame &&
                [headerFields[k] isKindOfClass:[NSString class]]) {
                mut[k] = tv_spoofedUserAgentFromOriginal(headerFields[k], gActiveSpoofProfile.systemVersion, gIsSafariProcess);
                changed = YES;
            }
        }
        if (changed) {
            %orig(mut);
            return;
        }
    }
    %orig;
}
%end

%hook CTMobileEquipmentInfo
- (NSString *)IMEI {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.imei.length > 0) {
        return gActiveSpoofProfile.imei;
    }
    return %orig;
}

- (NSString *)MEID {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.meid.length > 0) {
        return gActiveSpoofProfile.meid;
    }
    return %orig;
}
%end

%end

static id tv_spoofedAboutValueForKey(NSString *key, id origVal) {
    if (!gActiveSpoofProfile.spoofEnabled || key.length == 0) return origVal;
    NSString *lower = key.lowercaseString;
    if ([lower isEqualToString:@"productmodelname"] ||
        [lower isEqualToString:@"modelname"] ||
        [lower isEqualToString:@"model_name"] ||
        [lower isEqualToString:@"marketingname"]) {
        if (gActiveSpoofProfile.marketingName.length > 0) return gActiveSpoofProfile.marketingName;
    } else if ([lower isEqualToString:@"productmodel"] ||
               [lower containsString:@"modelnumber"] ||
               [lower containsString:@"model_number"]) {
        if (gActiveSpoofProfile.modelNumber.length > 0) return gActiveSpoofProfile.modelNumber;
    } else if ([lower containsString:@"serial"] || [lower isEqualToString:@"csn"]) {
        if (gActiveSpoofProfile.serialNumber.length > 0) return gActiveSpoofProfile.serialNumber;
    } else if ([lower isEqualToString:@"imei"] ||
               [lower hasPrefix:@"imei_"] ||
               [lower isEqualToString:@"imei1"] ||
               [lower isEqualToString:@"imei2"]) {
        if (gActiveSpoofProfile.imei.length > 0) return gActiveSpoofProfile.imei;
    } else if ([lower isEqualToString:@"meid"] || [lower hasPrefix:@"meid_"]) {
        if (gActiveSpoofProfile.meid.length > 0) return gActiveSpoofProfile.meid;
    } else if ([lower isEqualToString:@"name"] || [lower containsString:@"device_name"]) {
        if (gActiveSpoofProfile.deviceName.length > 0) return gActiveSpoofProfile.deviceName;
    } else if ([lower containsString:@"sw_version"] ||
               [lower containsString:@"osversion"] ||
               [lower containsString:@"os_version"] ||
               [lower containsString:@"productversion"] ||
               [lower containsString:@"software"]) {
        if (gActiveSpoofProfile.systemVersion.length > 0) {
            if ([origVal isKindOfClass:[NSString class]] && [((NSString *)origVal) containsString:@"("] && gActiveSpoofProfile.buildVersion.length > 0) {
                return [NSString stringWithFormat:@"%@ (%@)", gActiveSpoofProfile.systemVersion, gActiveSpoofProfile.buildVersion];
            }
            return gActiveSpoofProfile.systemVersion;
        }
    }
    return origVal;
}

static void tv_applySpoofToAboutCell(id controller, UITableViewCell *cell, NSIndexPath *indexPath) {
    if (!cell || !gActiveSpoofProfile.spoofEnabled) return;

    NSString *specId = @"";
    if ([controller respondsToSelector:@selector(specifierAtIndexPath:)]) {
        id (*getSpec)(id, SEL, id) = (id (*)(id, SEL, id))objc_msgSend;
        id spec = getSpec(controller, @selector(specifierAtIndexPath:), indexPath);
        if (spec && [spec respondsToSelector:@selector(identifier)]) {
            specId = [[spec performSelector:@selector(identifier)] description].lowercaseString ?: @"";
        }
    }

    NSString *title = cell.textLabel.text.lowercaseString ?: @"";
    NSString *origDetail = cell.detailTextLabel.text;
    NSString *replacement = nil;

    // Match explicit localized title first so ProductModel (Model Number) never collides with Model Name
    if ([title isEqualToString:@"số máy"] ||
        [title isEqualToString:@"model number"] ||
        [specId containsString:@"modelnumber"] ||
        [specId containsString:@"model_number"] ||
        [specId isEqualToString:@"productmodel"]) {
        if (gActiveSpoofProfile.modelNumber.length > 0) replacement = gActiveSpoofProfile.modelNumber;
    } else if ([title isEqualToString:@"tên kiểu máy"] ||
               [title isEqualToString:@"model name"] ||
               [specId isEqualToString:@"productmodelname"] ||
               [specId containsString:@"modelname"] ||
               [specId containsString:@"model_name"]) {
        if (gActiveSpoofProfile.marketingName.length > 0) replacement = gActiveSpoofProfile.marketingName;
    } else if ([specId containsString:@"sw_version"] ||
               [specId containsString:@"osversion"] ||
               [specId containsString:@"software"] ||
               [title containsString:@"phiên bản"] ||
               [title isEqualToString:@"software version"] ||
               [title isEqualToString:@"ios version"]) {
        if (gActiveSpoofProfile.systemVersion.length > 0) {
            if ([origDetail containsString:@"("] && gActiveSpoofProfile.buildVersion.length > 0) {
                replacement = [NSString stringWithFormat:@"%@ (%@)", gActiveSpoofProfile.systemVersion, gActiveSpoofProfile.buildVersion];
            } else {
                replacement = gActiveSpoofProfile.systemVersion;
            }
        }
    } else if ([specId containsString:@"serial"] ||
               [title isEqualToString:@"số sê-ri"] ||
               [title isEqualToString:@"serial number"]) {
        if (gActiveSpoofProfile.serialNumber.length > 0) replacement = gActiveSpoofProfile.serialNumber;
    } else if ([specId isEqualToString:@"imei"] ||
               [specId hasPrefix:@"imei"] ||
               [title isEqualToString:@"imei"] ||
               [title hasPrefix:@"imei "]) {
        if (gActiveSpoofProfile.imei.length > 0) replacement = gActiveSpoofProfile.imei;
    } else if ([specId isEqualToString:@"meid"] ||
               [title isEqualToString:@"meid"]) {
        if (gActiveSpoofProfile.meid.length > 0) replacement = gActiveSpoofProfile.meid;
    } else if ([specId isEqualToString:@"name"] ||
               [title isEqualToString:@"tên"] ||
               [title isEqualToString:@"name"]) {
        if (gActiveSpoofProfile.deviceName.length > 0) replacement = gActiveSpoofProfile.deviceName;
    }

    if (replacement.length > 0) {
        cell.detailTextLabel.text = replacement;
        [cell setNeedsLayout];
    }
}

%group TVPreferencesGroup

%hook AboutDataSource
- (id)valueForSpecifier:(id)specifier {
    id origVal = %orig;
    if (!gActiveSpoofProfile.spoofEnabled) return origVal;
    NSString *ident = [specifier respondsToSelector:@selector(identifier)]
        ? [[specifier performSelector:@selector(identifier)] description]
        : @"";
    return tv_spoofedAboutValueForKey(ident, origVal);
}

- (void)_setValue:(id)val forSpecifierWithKey:(id)key {
    id replaced = [key isKindOfClass:[NSString class]] ? tv_spoofedAboutValueForKey((NSString *)key, val) : val;
    %orig(replaced, key);
}

- (id)_modelNameString:(id)specifier {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.marketingName.length > 0) {
        return gActiveSpoofProfile.marketingName;
    }
    return %orig;
}

- (id)_myDeviceName:(id)specifier {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.deviceName.length > 0) {
        return gActiveSpoofProfile.deviceName;
    }
    return %orig;
}
%end

%end

%group TVAboutControllerGroup

%hook TVAboutVCClass
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = %orig;
    tv_applySpoofToAboutCell(self, cell, indexPath);
    return cell;
}
%end

%end

static TVDeviceProfile *tv_loadProfileAtPath(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [TVDeviceProfile fromDictionary:dict];
}

%ctor {
    @autoreleasepool {
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier ?: @"";
        if ([bundleID isEqualToString:@"com.apple.springboard"]) {
            %init(TVSpringBoardGroup);
            return;
        }

        if (bundleID.length == 0 || [bundleID isEqualToString:kTVBundleIdentifier]) {
            return;
        }

        BOOL isPreferences = [bundleID isEqualToString:@"com.apple.Preferences"];
        BOOL isSafari = [bundleID isEqualToString:@"com.apple.mobilesafari"] ||
                        [bundleID isEqualToString:@"com.apple.SafariViewService"];

        if ([bundleID hasPrefix:@"com.apple."] && !isPreferences && !isSafari) {
            return;
        }

        gIsSafariProcess = isSafari;
        gIsPreferencesProcess = isPreferences;

        NSString *localPath = [NSHomeDirectory() stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath];
        TVDeviceProfile *profile = tv_loadProfileAtPath(localPath);
        if (!profile && (isPreferences || isSafari)) {
            profile = tv_loadProfileAtPath(kTVGlobalDeviceProfileFile);
        }

        if (!profile || !profile.spoofEnabled) return;
        if ((isPreferences || isSafari) && !profile.applyToGlobalSystem) return;

        gActiveSpoofProfile = profile;
        %init(TVAppSpoofGroup);

        if (isPreferences) {
            dlopen("/System/Library/PrivateFrameworks/PreferencesUI.framework/PreferencesUI", RTLD_LAZY);
            dlopen("/System/Library/PrivateFrameworks/GeneralSettingsUI.framework/GeneralSettingsUI", RTLD_LAZY);
            if (NSClassFromString(@"AboutDataSource")) {
                %init(TVPreferencesGroup);
            }
            Class aboutCls = NSClassFromString(@"PSGAboutController")
                ?: NSClassFromString(@"PSUIAboutController")
                ?: NSClassFromString(@"AboutController");
            if (aboutCls) {
                %init(TVAboutControllerGroup, TVAboutVCClass = aboutCls);
            }
        }

        void *cfHandle = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_LAZY);
        if (cfHandle) {
            void *cfSysVer = dlsym(cfHandle, "_CFCopySystemVersionDictionary");
            if (!cfSysVer) cfSysVer = dlsym(cfHandle, "CFCopySystemVersionDictionary");
            if (cfSysVer) {
                MSHookFunction(cfSysVer, (void *)hook_CFCopySystemVersionDictionary, (void **)&orig_CFCopySystemVersionDictionary);
            }
        }

        MSHookFunction((void *)uname, (void *)hook_uname, (void **)&orig_uname);
        MSHookFunction((void *)sysctlbyname, (void *)hook_sysctlbyname, (void **)&orig_sysctlbyname);
        MSHookFunction((void *)sysctl, (void *)hook_sysctl, (void **)&orig_sysctl);
        void *rawSysctl = dlsym(RTLD_DEFAULT, "__sysctl");
        if (rawSysctl && rawSysctl != (void *)sysctl) {
            MSHookFunction(rawSysctl, (void *)hook___sysctl, (void **)&orig___sysctl);
        }

        void *mgHandle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
        if (mgHandle) {
            void *mgSym = dlsym(mgHandle, "MGCopyAnswer");
            if (mgSym) {
                MSHookFunction(mgSym, (void *)hook_MGCopyAnswer, (void **)&orig_MGCopyAnswer);
            }
            void *mgErrSym = dlsym(mgHandle, "MGCopyAnswerWithError");
            if (mgErrSym) {
                MSHookFunction(mgErrSym, (void *)hook_MGCopyAnswerWithError, (void **)&orig_MGCopyAnswerWithError);
            }
            void *mgStrSym = dlsym(mgHandle, "MGGetStringAnswer");
            if (mgStrSym) {
                MSHookFunction(mgStrSym, (void *)hook_MGGetStringAnswer, (void **)&orig_MGGetStringAnswer);
            }
        }

        void *ioHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (ioHandle) {
            void *ioSym = dlsym(ioHandle, "IORegistryEntryCreateCFProperty");
            if (ioSym) {
                MSHookFunction(ioSym, (void *)hook_IORegistryEntryCreateCFProperty, (void **)&orig_IORegistryEntryCreateCFProperty);
            }
            void *ioSearchSym = dlsym(ioHandle, "IORegistryEntrySearchCFProperty");
            if (ioSearchSym) {
                MSHookFunction(ioSearchSym, (void *)hook_IORegistryEntrySearchCFProperty, (void **)&orig_IORegistryEntrySearchCFProperty);
            }
        }

        if (!isPreferences && !isSafari) {
            NSString *markerPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences/com.tikvault.tweak_active.json"];
            NSData *marker = [NSJSONSerialization dataWithJSONObject:@{
                @"bundleID": bundleID,
                @"machine": profile.hardwareMachine ?: @"",
                @"marketingName": profile.marketingName ?: @"",
                @"systemVersion": profile.systemVersion ?: @""
            } options:0 error:nil];
            [marker writeToFile:markerPath atomically:YES];
        }
    }
}
