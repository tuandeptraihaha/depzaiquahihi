#import "TVBackupModel.h"

@implementation TVBackupModel

- (instancetype)init {
    self = [super init];
    if (self) {
        _appGroupIdentifiers = @[];
    }
    return self;
}

- (NSDictionary *)toDictionary {
    NSMutableDictionary *dict = [@{
        @"formatVersion": @1,
        @"backupID": self.backupID ?: @"",
        @"profileName": self.profileName ?: @"",
        @"bundleIdentifier": self.bundleIdentifier ?: @"",
        @"appName": self.appName ?: @"",
        @"appVersion": self.appVersion ?: @"",
        @"createdAtISO": self.createdAtISO ?: @"",
        @"createdTimestamp": @(self.createdTimestamp),
        @"sizeBytes": @(self.sizeBytes),
        @"includeCaches": @(self.includeCaches),
        @"appGroupCount": @(self.appGroupCount),
        @"keychainItemCount": @(self.keychainItemCount),
        @"restoreCount": @(self.restoreCount),
        @"lastRestoredTimestamp": @(self.lastRestoredTimestamp),
        @"appGroupIdentifiers": self.appGroupIdentifiers ?: @[]
    } mutableCopy];
    if (self.lastRestoredAtISO.length > 0) {
        dict[@"lastRestoredAtISO"] = self.lastRestoredAtISO;
    }
    if (self.deviceProfile) {
        dict[@"deviceProfile"] = [self.deviceProfile toDictionary];
    }
    return dict;
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict directoryPath:(NSString *)dirPath {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *backupID = dict[@"backupID"];
    NSString *bundleID = dict[@"bundleIdentifier"];
    if (![backupID isKindOfClass:[NSString class]] || backupID.length == 0) return nil;
    if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return nil;

    TVBackupModel *model = [[TVBackupModel alloc] init];
    model.backupID = backupID;
    model.profileName = [dict[@"profileName"] isKindOfClass:[NSString class]] ? dict[@"profileName"] : backupID;
    model.bundleIdentifier = bundleID;
    model.appName = [dict[@"appName"] isKindOfClass:[NSString class]] ? dict[@"appName"] : bundleID;
    model.appVersion = [dict[@"appVersion"] isKindOfClass:[NSString class]] ? dict[@"appVersion"] : @"";
    model.createdAtISO = [dict[@"createdAtISO"] isKindOfClass:[NSString class]] ? dict[@"createdAtISO"] : @"";
    model.createdTimestamp = [dict[@"createdTimestamp"] doubleValue];
    model.sizeBytes = [dict[@"sizeBytes"] unsignedLongLongValue];
    model.includeCaches = [dict[@"includeCaches"] boolValue];
    model.appGroupCount = [dict[@"appGroupCount"] integerValue];
    model.keychainItemCount = [dict[@"keychainItemCount"] integerValue];
    model.restoreCount = [dict[@"restoreCount"] integerValue];
    model.lastRestoredTimestamp = [dict[@"lastRestoredTimestamp"] doubleValue];
    if ([dict[@"lastRestoredAtISO"] isKindOfClass:[NSString class]]) {
        model.lastRestoredAtISO = dict[@"lastRestoredAtISO"];
    }
    if ([dict[@"appGroupIdentifiers"] isKindOfClass:[NSArray class]]) {
        model.appGroupIdentifiers = dict[@"appGroupIdentifiers"];
    }
    if ([dict[@"deviceProfile"] isKindOfClass:[NSDictionary class]]) {
        model.deviceProfile = [TVDeviceProfile fromDictionary:dict[@"deviceProfile"]];
    }
    model.directoryPath = dirPath;
    return model;
}

- (NSString *)formattedSize {
    double bytes = (double)self.sizeBytes;
    if (bytes < 1024.0) return [NSString stringWithFormat:@"%.0f B", bytes];
    if (bytes < 1024.0 * 1024.0) return [NSString stringWithFormat:@"%.1f KB", bytes / 1024.0];
    if (bytes < 1024.0 * 1024.0 * 1024.0) return [NSString stringWithFormat:@"%.1f MB", bytes / (1024.0 * 1024.0)];
    return [NSString stringWithFormat:@"%.2f GB", bytes / (1024.0 * 1024.0 * 1024.0)];
}

- (NSString *)formattedDate {
    if (self.createdTimestamp <= 0) {
        return self.createdAtISO.length > 0 ? self.createdAtISO : @"Unknown date";
    }
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:self.createdTimestamp];
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"dd/MM/yyyy HH:mm";
    });
    return [formatter stringFromDate:date];
}

- (NSString *)formattedLastRestoredDate {
    if (self.lastRestoredTimestamp <= 0) {
        return self.lastRestoredAtISO.length > 0 ? self.lastRestoredAtISO : @"Chưa restore";
    }
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:self.lastRestoredTimestamp];
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"dd/MM/yyyy HH:mm";
    });
    return [formatter stringFromDate:date];
}

- (NSString *)formattedRestoreSummary {
    if (self.restoreCount <= 0) {
        return @"Chưa restore lần nào";
    }
    return [NSString stringWithFormat:@"Đã restore: %ld lần • Ngày: %@",
            (long)self.restoreCount,
            [self formattedLastRestoredDate]];
}

@end
