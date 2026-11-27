#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <AdSupport/AdSupport.h>
#import <sys/utsname.h>
#import <sys/sysctl.h>
#import <string.h>
#import <dlfcn.h>
#import <substrate.h>
#import "TVFloatingManager.h"
#import "../Shared/TVConstants.h"
#import "../Shared/TVDeviceProfile.h"

static TVDeviceProfile *gActiveSpoofProfile = nil;
static BOOL gIsSafariProcess = NO;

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
    NSRegularExpression *verRe = [NSRegularExpression regularExpressionWithPattern:@"Version/[0-9.]+" options:0 error:nil];
    if (verRe) {
        updated = [verRe stringByReplacingMatchesInString:updated
                                                  options:0
                                                    range:NSMakeRange(0, updated.length)
                                             withTemplate:[NSString stringWithFormat:@"Version/%@", majorMinor]];
    }
    return updated;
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
    }
    return rc;
}

static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t);
static int hook_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name && gActiveSpoofProfile.spoofEnabled) {
        NSString *replacement = nil;
        if (strcmp(name, "hw.machine") == 0) {
            replacement = gActiveSpoofProfile.hardwareMachine;
        } else if (strcmp(name, "hw.model") == 0) {
            replacement = gActiveSpoofProfile.hardwareModel;
        } else if (strcmp(name, "kern.osversion") == 0) {
            replacement = gActiveSpoofProfile.buildVersion;
        }
        if (replacement.length > 0) {
            const char *cstr = replacement.UTF8String;
            size_t needed = strlen(cstr) + 1;
            if (oldlenp) {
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
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static CFTypeRef (*orig_MGCopyAnswer)(CFStringRef property);
static CFTypeRef hook_MGCopyAnswer(CFStringRef property) {
    if (property && gActiveSpoofProfile.spoofEnabled) {
        NSString *key = (__bridge NSString *)property;
        NSString *val = nil;
        if ([key isEqualToString:@"ProductType"]) val = gActiveSpoofProfile.hardwareMachine;
        else if ([key isEqualToString:@"MarketingName"] ||
                 [key isEqualToString:@"ProductModel"] ||
                 [key isEqualToString:@"ModelName"]) val = gActiveSpoofProfile.marketingName;
        else if ([key isEqualToString:@"HWModelStr"]) val = gActiveSpoofProfile.hardwareModel;
        else if ([key isEqualToString:@"ProductVersion"]) val = gActiveSpoofProfile.systemVersion;
        else if ([key isEqualToString:@"BuildVersion"]) val = gActiveSpoofProfile.buildVersion;
        else if ([key isEqualToString:@"ModelNumber"]) val = gActiveSpoofProfile.modelNumber;
        else if ([key isEqualToString:@"SerialNumber"]) val = gActiveSpoofProfile.serialNumber;
        else if ([key isEqualToString:@"InternationalMobileEquipmentIdentity"] ||
                 [key isEqualToString:@"InternationalMobileEquipmentIdentity2"]) val = gActiveSpoofProfile.imei;
        else if ([key isEqualToString:@"MobileEquipmentIdentifier"]) val = gActiveSpoofProfile.meid;
        else if ([key isEqualToString:@"UserAssignedDeviceName"] ||
                 [key isEqualToString:@"DeviceName"]) val = gActiveSpoofProfile.deviceName;
        else if ([key isEqualToString:@"UniqueDeviceID"]) val = gActiveSpoofProfile.idfv;

        if (val.length > 0) {
            return CFBridgingRetain([val copy]);
        }
    }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(property) : NULL;
}

static CFTypeRef (*orig_IORegistryEntryCreateCFProperty)(uint32_t entry, CFStringRef key, CFAllocatorRef allocator, uint32_t options);
static CFTypeRef hook_IORegistryEntryCreateCFProperty(uint32_t entry, CFStringRef key, CFAllocatorRef allocator, uint32_t options) {
    if (key && gActiveSpoofProfile.spoofEnabled) {
        if (CFStringCompare(key, CFSTR("IOPlatformSerialNumber"), 0) == kCFCompareEqualTo &&
            gActiveSpoofProfile.serialNumber.length > 0) {
            return CFBridgingRetain([gActiveSpoofProfile.serialNumber copy]);
        }
    }
    return orig_IORegistryEntryCreateCFProperty ? orig_IORegistryEntryCreateCFProperty(entry, key, allocator, options) : NULL;
}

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
%end

%hook NSProcessInfo
- (NSString *)operatingSystemVersionString {
    if (gActiveSpoofProfile.spoofEnabled && gActiveSpoofProfile.systemVersion.length > 0 && gActiveSpoofProfile.buildVersion.length > 0) {
        return [NSString stringWithFormat:@"Version %@ (Build %@)", gActiveSpoofProfile.systemVersion, gActiveSpoofProfile.buildVersion];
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
    if ([lower isEqualToString:@"productmodel"] ||
        [lower isEqualToString:@"modelname"] ||
        [lower isEqualToString:@"model_name"] ||
        [lower isEqualToString:@"marketingname"]) {
        if (gActiveSpoofProfile.marketingName.length > 0) return gActiveSpoofProfile.marketingName;
    } else if ([lower isEqualToString:@"modelnumber"] || [lower isEqualToString:@"model_number"]) {
        if (gActiveSpoofProfile.modelNumber.length > 0) return gActiveSpoofProfile.modelNumber;
    } else if ([lower isEqualToString:@"serialnumber"] || [lower isEqualToString:@"serial_number"] || [lower isEqualToString:@"csn"]) {
        if (gActiveSpoofProfile.serialNumber.length > 0) return gActiveSpoofProfile.serialNumber;
    } else if ([lower isEqualToString:@"imei"] ||
               [lower isEqualToString:@"imei_key"] ||
               [lower isEqualToString:@"imei1"] ||
               [lower isEqualToString:@"imei2"]) {
        if (gActiveSpoofProfile.imei.length > 0) return gActiveSpoofProfile.imei;
    } else if ([lower isEqualToString:@"meid"] || [lower isEqualToString:@"meid_key"]) {
        if (gActiveSpoofProfile.meid.length > 0) return gActiveSpoofProfile.meid;
    } else if ([lower isEqualToString:@"name"] || [lower isEqualToString:@"device_name"]) {
        if (gActiveSpoofProfile.deviceName.length > 0) return gActiveSpoofProfile.deviceName;
    } else if ([lower isEqualToString:@"osversion"] || [lower isEqualToString:@"os_version"] || [lower isEqualToString:@"productversion"]) {
        if (gActiveSpoofProfile.systemVersion.length > 0) {
            if ([origVal isKindOfClass:[NSString class]] && [((NSString *)origVal) containsString:@"("] && gActiveSpoofProfile.buildVersion.length > 0) {
                return [NSString stringWithFormat:@"%@ (%@)", gActiveSpoofProfile.systemVersion, gActiveSpoofProfile.buildVersion];
            }
            return gActiveSpoofProfile.systemVersion;
        }
    }
    return origVal;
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
        }

        MSHookFunction((void *)uname, (void *)hook_uname, (void **)&orig_uname);
        MSHookFunction((void *)sysctlbyname, (void *)hook_sysctlbyname, (void **)&orig_sysctlbyname);

        void *mgHandle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
        if (mgHandle) {
            void *mgSym = dlsym(mgHandle, "MGCopyAnswer");
            if (mgSym) {
                MSHookFunction(mgSym, (void *)hook_MGCopyAnswer, (void **)&orig_MGCopyAnswer);
            }
        }

        void *ioHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (ioHandle) {
            void *ioSym = dlsym(ioHandle, "IORegistryEntryCreateCFProperty");
            if (ioSym) {
                MSHookFunction(ioSym, (void *)hook_IORegistryEntryCreateCFProperty, (void **)&orig_IORegistryEntryCreateCFProperty);
            }
        }
    }
}
