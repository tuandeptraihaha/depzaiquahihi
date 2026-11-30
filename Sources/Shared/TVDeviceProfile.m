#import "TVDeviceProfile.h"
#import "TVConstants.h"
#include <stdlib.h>

@implementation TVDevicePreset
@end

@implementation TVIOSVersionPreset
@end

@implementation TVDeviceProfile

+ (TVDevicePreset *)presetWithName:(NSString *)name machine:(NSString *)machine model:(NSString *)model prefix:(NSString *)prefix {
    TVDevicePreset *p = [[TVDevicePreset alloc] init];
    p.marketingName = name;
    p.hardwareMachine = machine;
    p.hardwareModel = model;
    p.modelPrefix = prefix;
    return p;
}

+ (TVIOSVersionPreset *)iosPreset:(NSString *)ver build:(NSString *)build {
    TVIOSVersionPreset *p = [[TVIOSVersionPreset alloc] init];
    p.systemVersion = ver;
    p.buildVersion = build;
    return p;
}

+ (NSArray<TVDevicePreset *> *)allDevicePresets {
    static NSArray<TVDevicePreset *> *presets = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        presets = @[
            [self presetWithName:@"iPhone 7" machine:@"iPhone9,3" model:@"D101AP" prefix:@"MN8X"],
            [self presetWithName:@"iPhone 7 Plus" machine:@"iPhone9,4" model:@"D111AP" prefix:@"MNQM"],
            [self presetWithName:@"iPhone 8" machine:@"iPhone10,4" model:@"D201AP" prefix:@"MQ6K"],
            [self presetWithName:@"iPhone 8 Plus" machine:@"iPhone10,5" model:@"D211AP" prefix:@"MQ8L"],
            [self presetWithName:@"iPhone X" machine:@"iPhone10,6" model:@"D221AP" prefix:@"MQAC"],
            [self presetWithName:@"iPhone XR" machine:@"iPhone11,8" model:@"N841AP" prefix:@"MRY4"],
            [self presetWithName:@"iPhone XS" machine:@"iPhone11,2" model:@"D321AP" prefix:@"MT9E"],
            [self presetWithName:@"iPhone XS Max" machine:@"iPhone11,6" model:@"D331pAP" prefix:@"MT50"],
            [self presetWithName:@"iPhone 11" machine:@"iPhone12,1" model:@"N104AP" prefix:@"MWLT"],
            [self presetWithName:@"iPhone 11 Pro" machine:@"iPhone12,3" model:@"D421AP" prefix:@"MWC2"],
            [self presetWithName:@"iPhone 11 Pro Max" machine:@"iPhone12,5" model:@"D431AP" prefix:@"MWHF"],
            [self presetWithName:@"iPhone SE (2nd Gen)" machine:@"iPhone12,8" model:@"D79AP" prefix:@"MX9R"],
            [self presetWithName:@"iPhone 12 mini" machine:@"iPhone13,1" model:@"D52gAP" prefix:@"MGDX"],
            [self presetWithName:@"iPhone 12" machine:@"iPhone13,2" model:@"D53gAP" prefix:@"MGJA"],
            [self presetWithName:@"iPhone 12 Pro" machine:@"iPhone13,3" model:@"D53pAP" prefix:@"MGMN"],
            [self presetWithName:@"iPhone 12 Pro Max" machine:@"iPhone13,4" model:@"D54pAP" prefix:@"MGD7"],
            [self presetWithName:@"iPhone 13 mini" machine:@"iPhone14,4" model:@"D16AP" prefix:@"MLK0"],
            [self presetWithName:@"iPhone 13" machine:@"iPhone14,5" model:@"D17AP" prefix:@"MLPF"],
            [self presetWithName:@"iPhone 13 Pro" machine:@"iPhone14,2" model:@"D63AP" prefix:@"MLT5"],
            [self presetWithName:@"iPhone 13 Pro Max" machine:@"iPhone14,3" model:@"D64AP" prefix:@"MLKL"],
            [self presetWithName:@"iPhone SE (3rd Gen)" machine:@"iPhone14,6" model:@"D49AP" prefix:@"MMX5"],
            [self presetWithName:@"iPhone 14" machine:@"iPhone14,7" model:@"D27AP" prefix:@"MPUF"],
            [self presetWithName:@"iPhone 14 Plus" machine:@"iPhone14,8" model:@"D28AP" prefix:@"MQ3A"],
            [self presetWithName:@"iPhone 14 Pro" machine:@"iPhone15,2" model:@"D73AP" prefix:@"MQ0G"],
            [self presetWithName:@"iPhone 14 Pro Max" machine:@"iPhone15,3" model:@"D74AP" prefix:@"MQ9P"],
            [self presetWithName:@"iPhone 15" machine:@"iPhone15,4" model:@"D37AP" prefix:@"MTP0"],
            [self presetWithName:@"iPhone 15 Plus" machine:@"iPhone15,5" model:@"D38AP" prefix:@"MU0Y"],
            [self presetWithName:@"iPhone 15 Pro" machine:@"iPhone16,1" model:@"D83AP" prefix:@"MTU7"],
            [self presetWithName:@"iPhone 15 Pro Max" machine:@"iPhone16,2" model:@"D84AP" prefix:@"MU79"],
            [self presetWithName:@"iPhone 16" machine:@"iPhone17,3" model:@"D47AP" prefix:@"MYEA"],
            [self presetWithName:@"iPhone 16 Plus" machine:@"iPhone17,4" model:@"D48AP" prefix:@"MY1P"],
            [self presetWithName:@"iPhone 16 Pro" machine:@"iPhone17,1" model:@"D93AP" prefix:@"MYNH"],
            [self presetWithName:@"iPhone 16 Pro Max" machine:@"iPhone17,2" model:@"D94AP" prefix:@"MYWV"]
        ];
    });
    return presets;
}

+ (NSArray<TVIOSVersionPreset *> *)allIOSVersionPresets {
    static NSArray<TVIOSVersionPreset *> *versions = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        versions = @[
            [self iosPreset:@"15.6.1" build:@"19G82"],
            [self iosPreset:@"16.1.2" build:@"20B110"],
            [self iosPreset:@"16.5" build:@"20F66"],
            [self iosPreset:@"16.6.1" build:@"20G81"],
            [self iosPreset:@"17.2.1" build:@"21C66"],
            [self iosPreset:@"17.4.1" build:@"21E236"],
            [self iosPreset:@"17.5.1" build:@"21F90"],
            [self iosPreset:@"17.6.1" build:@"21G93"],
            [self iosPreset:@"18.0.1" build:@"22A3370"],
            [self iosPreset:@"18.1.1" build:@"22B91"]
        ];
    });
    return versions;
}

+ (NSString *)generateRandomSerialNumber {
    static NSString *const chars = @"ABCDEFGHJKLMNPQRSTUVWXYZ0123456789";
    // Modern randomized 10-character Apple serial format
    NSMutableString *serial = [NSMutableString stringWithCapacity:10];
    for (int i = 0; i < 10; i++) {
        uint32_t idx = arc4random_uniform((uint32_t)chars.length);
        [serial appendFormat:@"%C", [chars characterAtIndex:idx]];
    }
    return serial;
}

+ (NSString *)generateRandomModelNumberWithPrefix:(nullable NSString *)prefix {
    NSArray<NSString *> *regions = @[@"VN/A", @"LL/A", @"ZP/A", @"J/A", @"KH/A"];
    NSString *base = prefix.length >= 4 ? [prefix substringToIndex:4] : @"MU79";
    NSString *region = regions[arc4random_uniform((uint32_t)regions.count)];
    uint32_t digit = arc4random_uniform(10);
    return [NSString stringWithFormat:@"%@%u%@", base, digit, region];
}

+ (NSString *)generateRandomIMEI {
    NSArray<NSString *> *tacs = @[@"35391210", @"35482911", @"35678910", @"35824009", @"35910212"];
    NSString *tac = tacs[arc4random_uniform((uint32_t)tacs.count)];
    int digits[15];
    for (int i = 0; i < 8; i++) {
        digits[i] = [tac characterAtIndex:i] - '0';
    }
    for (int i = 8; i < 14; i++) {
        digits[i] = (int)arc4random_uniform(10);
    }
    // Compute Luhn check digit
    int sum = 0;
    for (int i = 0; i < 14; i++) {
        int d = digits[i];
        if (i % 2 == 1) {
            d *= 2;
            if (d > 9) d -= 9;
        }
        sum += d;
    }
    digits[14] = (10 - (sum % 10)) % 10;

    NSMutableString *imei = [NSMutableString stringWithCapacity:15];
    for (int i = 0; i < 15; i++) {
        [imei appendFormat:@"%d", digits[i]];
    }
    return imei;
}

+ (instancetype)randomProfileWithPreset:(nullable TVDevicePreset *)preset
                             iosVersion:(nullable TVIOSVersionPreset *)iosPreset {
    NSArray<TVDevicePreset *> *devices = [self allDevicePresets];
    NSArray<TVIOSVersionPreset *> *versions = [self allIOSVersionPresets];

    TVDevicePreset *chosenDevice = preset ?: devices[arc4random_uniform((uint32_t)devices.count)];
    TVIOSVersionPreset *chosenIOS = iosPreset ?: versions[arc4random_uniform((uint32_t)versions.count)];

    TVDeviceProfile *profile = [[TVDeviceProfile alloc] init];
    profile.spoofEnabled = YES;
    profile.applyToGlobalSystem = YES;
    profile.marketingName = chosenDevice.marketingName;
    profile.hardwareMachine = chosenDevice.hardwareMachine;
    profile.hardwareModel = chosenDevice.hardwareModel;
    profile.deviceName = [NSString stringWithFormat:@"iPhone (%u)", 100 + arc4random_uniform(900)];
    profile.systemVersion = chosenIOS.systemVersion;
    profile.buildVersion = chosenIOS.buildVersion;
    profile.modelNumber = [self generateRandomModelNumberWithPrefix:chosenDevice.modelPrefix];
    profile.serialNumber = [self generateRandomSerialNumber];
    profile.imei = [self generateRandomIMEI];
    profile.meid = profile.imei.length >= 14 ? [profile.imei substringToIndex:14] : profile.imei;
    profile.idfv = [[NSUUID UUID] UUIDString];
    profile.idfa = [[NSUUID UUID] UUIDString];
    return profile;
}

+ (instancetype)uniqueRandomProfileAvoidingRecords:(nullable NSArray<NSDictionary *> *)records
                                   previousMachine:(nullable NSString *)prevMachine {
    NSMutableSet<NSString *> *usedSerials = [NSMutableSet set];
    NSMutableSet<NSString *> *usedIMEIs = [NSMutableSet set];
    NSMutableSet<NSString *> *usedMEIDs = [NSMutableSet set];
    NSMutableSet<NSString *> *usedModelNums = [NSMutableSet set];
    NSMutableSet<NSString *> *usedIDFVs = [NSMutableSet set];
    NSMutableSet<NSString *> *usedIDFAs = [NSMutableSet set];
    NSMutableSet<NSString *> *usedNames = [NSMutableSet set];
    NSMutableArray<NSString *> *recentMachines = [NSMutableArray array];

    for (NSDictionary *rec in records) {
        if (![rec isKindOfClass:[NSDictionary class]]) continue;
        NSString *sn = [rec[@"serialNumber"] isKindOfClass:[NSString class]] ? rec[@"serialNumber"] : nil;
        NSString *im = [rec[@"imei"] isKindOfClass:[NSString class]] ? rec[@"imei"] : nil;
        NSString *me = [rec[@"meid"] isKindOfClass:[NSString class]] ? rec[@"meid"] : nil;
        NSString *mn = [rec[@"modelNumber"] isKindOfClass:[NSString class]] ? rec[@"modelNumber"] : nil;
        NSString *fv = [rec[@"idfv"] isKindOfClass:[NSString class]] ? [rec[@"idfv"] uppercaseString] : nil;
        NSString *fa = [rec[@"idfa"] isKindOfClass:[NSString class]] ? [rec[@"idfa"] uppercaseString] : nil;
        NSString *dn = [rec[@"deviceName"] isKindOfClass:[NSString class]] ? rec[@"deviceName"] : nil;
        NSString *hm = [rec[@"hardwareMachine"] isKindOfClass:[NSString class]] ? rec[@"hardwareMachine"] : nil;

        if (sn.length > 0) [usedSerials addObject:sn];
        if (im.length > 0) [usedIMEIs addObject:im];
        if (me.length > 0) [usedMEIDs addObject:me];
        if (mn.length > 0) [usedModelNums addObject:mn];
        if (fv.length > 0) [usedIDFVs addObject:fv];
        if (fa.length > 0) [usedIDFAs addObject:fa];
        if (dn.length > 0) [usedNames addObject:dn];
        if (hm.length > 0) [recentMachines addObject:hm];
    }

    NSArray<TVDevicePreset *> *devices = [self allDevicePresets];
    NSArray<TVIOSVersionPreset *> *versions = [self allIOSVersionPresets];

    NSMutableArray<TVDevicePreset *> *candidateDevices = [NSMutableArray array];
    for (TVDevicePreset *p in devices) {
        if (prevMachine.length > 0 && [p.hardwareMachine isEqualToString:prevMachine]) continue;
        [candidateDevices addObject:p];
    }
    if (candidateDevices.count == 0) {
        [candidateDevices addObjectsFromArray:devices];
    }

    NSSet<NSString *> *recentWindow = [NSSet setWithArray:
        (recentMachines.count > 4 ? [recentMachines subarrayWithRange:NSMakeRange(recentMachines.count - 4, 4)] : recentMachines)];
    NSMutableArray<TVDevicePreset *> *freshDevices = [NSMutableArray array];
    for (TVDevicePreset *p in candidateDevices) {
        if (![recentWindow containsObject:p.hardwareMachine]) {
            [freshDevices addObject:p];
        }
    }
    NSArray<TVDevicePreset *> *devicePool = freshDevices.count > 0 ? freshDevices : candidateDevices;
    TVDevicePreset *chosenDevice = devicePool[arc4random_uniform((uint32_t)devicePool.count)];
    TVIOSVersionPreset *chosenIOS = versions[arc4random_uniform((uint32_t)versions.count)];

    TVDeviceProfile *profile = [self randomProfileWithPreset:chosenDevice iosVersion:chosenIOS];

    for (int i = 0; i < 64; i++) {
        NSString *candidate = [NSString stringWithFormat:@"iPhone (%u)", 1000 + arc4random_uniform(9000)];
        if (![usedNames containsObject:candidate]) {
            profile.deviceName = candidate;
            break;
        }
    }
    for (int i = 0; i < 64 && [usedModelNums containsObject:profile.modelNumber]; i++) {
        profile.modelNumber = [self generateRandomModelNumberWithPrefix:chosenDevice.modelPrefix];
    }
    for (int i = 0; i < 64 && [usedSerials containsObject:profile.serialNumber]; i++) {
        profile.serialNumber = [self generateRandomSerialNumber];
    }
    for (int i = 0; i < 64; i++) {
        NSString *im = profile.imei;
        NSString *me = im.length >= 14 ? [im substringToIndex:14] : im;
        if (![usedIMEIs containsObject:im] && ![usedMEIDs containsObject:me]) {
            profile.meid = me;
            break;
        }
        profile.imei = [self generateRandomIMEI];
        profile.meid = profile.imei.length >= 14 ? [profile.imei substringToIndex:14] : profile.imei;
    }
    for (int i = 0; i < 64 && [usedIDFVs containsObject:[profile.idfv uppercaseString]]; i++) {
        profile.idfv = [[NSUUID UUID] UUIDString];
    }
    for (int i = 0; i < 64 && ([usedIDFAs containsObject:[profile.idfa uppercaseString]] ||
                              [[profile.idfa uppercaseString] isEqualToString:[profile.idfv uppercaseString]]); i++) {
        profile.idfa = [[NSUUID UUID] UUIDString];
    }

    return profile;
}

+ (BOOL)autoChangeAfterBackupEnabled {
    NSData *data = [NSData dataWithContentsOfFile:kTVAutoChangePrefFile];
    if (data) {
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]] && parsed[@"enabled"] != nil) {
            return [parsed[@"enabled"] boolValue];
        }
    }
    id val = [[NSUserDefaults standardUserDefaults] objectForKey:@"TVAutoChangeAfterBackup"];
    return val ? [val boolValue] : YES;
}

+ (void)setAutoChangeAfterBackupEnabled:(BOOL)enabled {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:enabled forKey:@"TVAutoChangeAfterBackup"];
    [ud synchronize];
    [[NSFileManager defaultManager] createDirectoryAtPath:kTVBackupsRootDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"enabled": @(enabled)} options:0 error:nil];
    if (data) {
        [data writeToFile:kTVAutoChangePrefFile atomically:YES];
    }
}

- (NSDictionary *)toDictionary {
    NSString *effectiveMeid = self.meid.length > 0
        ? self.meid
        : (self.imei.length >= 14 ? [self.imei substringToIndex:14] : self.imei);
    return @{
        @"spoofEnabled": @(self.spoofEnabled),
        @"applyToGlobalSystem": @(self.applyToGlobalSystem),
        @"marketingName": self.marketingName ?: @"",
        @"hardwareMachine": self.hardwareMachine ?: @"",
        @"hardwareModel": self.hardwareModel ?: @"",
        @"deviceName": self.deviceName ?: @"iPhone",
        @"systemVersion": self.systemVersion ?: @"",
        @"buildVersion": self.buildVersion ?: @"",
        @"modelNumber": self.modelNumber ?: @"",
        @"serialNumber": self.serialNumber ?: @"",
        @"imei": self.imei ?: @"",
        @"meid": effectiveMeid ?: @"",
        @"idfv": self.idfv ?: @"",
        @"idfa": self.idfa ?: @""
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    TVDeviceProfile *p = [[TVDeviceProfile alloc] init];
    p.spoofEnabled = dict[@"spoofEnabled"] ? [dict[@"spoofEnabled"] boolValue] : YES;
    p.applyToGlobalSystem = dict[@"applyToGlobalSystem"] ? [dict[@"applyToGlobalSystem"] boolValue] : YES;
    p.marketingName = [dict[@"marketingName"] isKindOfClass:[NSString class]] ? dict[@"marketingName"] : @"iPhone";
    p.hardwareMachine = [dict[@"hardwareMachine"] isKindOfClass:[NSString class]] ? dict[@"hardwareMachine"] : @"";
    p.hardwareModel = [dict[@"hardwareModel"] isKindOfClass:[NSString class]] ? dict[@"hardwareModel"] : @"";
    p.deviceName = [dict[@"deviceName"] isKindOfClass:[NSString class]] ? dict[@"deviceName"] : @"iPhone";
    p.systemVersion = [dict[@"systemVersion"] isKindOfClass:[NSString class]] ? dict[@"systemVersion"] : @"";
    p.buildVersion = [dict[@"buildVersion"] isKindOfClass:[NSString class]] ? dict[@"buildVersion"] : @"";
    p.modelNumber = [dict[@"modelNumber"] isKindOfClass:[NSString class]] ? dict[@"modelNumber"] : @"";
    p.serialNumber = [dict[@"serialNumber"] isKindOfClass:[NSString class]] ? dict[@"serialNumber"] : @"";
    p.imei = [dict[@"imei"] isKindOfClass:[NSString class]] ? dict[@"imei"] : @"";
    p.meid = [dict[@"meid"] isKindOfClass:[NSString class]] && ((NSString *)dict[@"meid"]).length > 0
        ? dict[@"meid"]
        : (p.imei.length >= 14 ? [p.imei substringToIndex:14] : p.imei);
    p.idfv = [dict[@"idfv"] isKindOfClass:[NSString class]] ? dict[@"idfv"] : @"";
    p.idfa = [dict[@"idfa"] isKindOfClass:[NSString class]] ? dict[@"idfa"] : @"";
    return p;
}

- (NSString *)shortSummary {
    if (!self.spoofEnabled) {
        if (self.marketingName.length > 0 || self.hardwareMachine.length > 0) {
            return [NSString stringWithFormat:@"Máy gốc (%@ • iOS %@)",
                    self.marketingName.length ? self.marketingName : self.hardwareMachine,
                    self.systemVersion.length ? self.systemVersion : @"?"];
        }
        return @"Máy gốc (Chưa fake device)";
    }
    return [NSString stringWithFormat:@"%@ • iOS %@ • SN:%@",
            self.marketingName.length ? self.marketingName : self.hardwareMachine,
            self.systemVersion.length ? self.systemVersion : @"?",
            self.serialNumber.length ? self.serialNumber : @"-"];
}

@end
