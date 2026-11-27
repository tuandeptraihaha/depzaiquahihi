#import <UIKit/UIKit.h>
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

#pragma mark - C / MobileGestalt Hooks (inside target app)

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
        else if ([key isEqualToString:@"HWModelStr"]) val = gActiveSpoofProfile.hardwareModel;
        else if ([key isEqualToString:@"ProductVersion"]) val = gActiveSpoofProfile.systemVersion;
        else if ([key isEqualToString:@"BuildVersion"]) val = gActiveSpoofProfile.buildVersion;
        else if ([key isEqualToString:@"ModelNumber"]) val = gActiveSpoofProfile.modelNumber;
        else if ([key isEqualToString:@"SerialNumber"]) val = gActiveSpoofProfile.serialNumber;
        else if ([key isEqualToString:@"InternationalMobileEquipmentIdentity"]) val = gActiveSpoofProfile.imei;
        else if ([key isEqualToString:@"UserAssignedDeviceName"]) val = gActiveSpoofProfile.deviceName;
        else if ([key isEqualToString:@"UniqueDeviceID"]) val = gActiveSpoofProfile.idfv;

        if (val.length > 0) {
            return CFBridgingRetain([val copy]);
        }
    }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(property) : NULL;
}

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

%end

%ctor {
    @autoreleasepool {
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier ?: @"";
        if ([bundleID isEqualToString:@"com.apple.springboard"]) {
            %init(TVSpringBoardGroup);
            return;
        }

        if (bundleID.length == 0 || [bundleID hasPrefix:@"com.apple."] || [bundleID isEqualToString:kTVBundleIdentifier]) {
            return;
        }

        NSString *profilePath = [NSHomeDirectory() stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath];
        NSData *data = [NSData dataWithContentsOfFile:profilePath];
        if (!data) return;

        NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        TVDeviceProfile *profile = [TVDeviceProfile fromDictionary:dict];
        if (!profile || !profile.spoofEnabled) return;

        gActiveSpoofProfile = profile;
        %init(TVAppSpoofGroup);

        MSHookFunction((void *)uname, (void *)hook_uname, (void **)&orig_uname);
        MSHookFunction((void *)sysctlbyname, (void *)hook_sysctlbyname, (void **)&orig_sysctlbyname);

        void *mgHandle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
        if (mgHandle) {
            void *mgSym = dlsym(mgHandle, "MGCopyAnswer");
            if (mgSym) {
                MSHookFunction(mgSym, (void *)hook_MGCopyAnswer, (void **)&orig_MGCopyAnswer);
            }
        }
    }
}
