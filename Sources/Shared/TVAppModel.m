#import "TVAppModel.h"

@implementation TVAppGroupInfo

- (NSDictionary *)toDictionary {
    return @{
        @"groupIdentifier": self.groupIdentifier ?: @"",
        @"containerUUID": self.containerUUID ?: @"",
        @"containerPath": self.containerPath ?: @""
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *groupId = dict[@"groupIdentifier"];
    NSString *path = dict[@"containerPath"];
    if (![groupId isKindOfClass:[NSString class]] || groupId.length == 0) return nil;
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return nil;

    TVAppGroupInfo *info = [[TVAppGroupInfo alloc] init];
    info.groupIdentifier = groupId;
    info.containerUUID = [dict[@"containerUUID"] isKindOfClass:[NSString class]] ? dict[@"containerUUID"] : @"";
    info.containerPath = path;
    return info;
}

@end

@implementation TVAppModel

- (instancetype)init {
    self = [super init];
    if (self) {
        _appGroups = @[];
        _keychainAccessGroups = @[];
    }
    return self;
}

- (NSDictionary *)toDictionary {
    NSMutableArray *groupsArray = [NSMutableArray arrayWithCapacity:self.appGroups.count];
    for (TVAppGroupInfo *group in self.appGroups) {
        [groupsArray addObject:[group toDictionary]];
    }
    return @{
        @"bundleIdentifier": self.bundleIdentifier ?: @"",
        @"displayName": self.displayName ?: @"",
        @"version": self.version ?: @"",
        @"executableName": self.executableName ?: @"",
        @"bundlePath": self.bundlePath ?: @"",
        @"dataUUID": self.dataUUID ?: @"",
        @"dataContainerPath": self.dataContainerPath ?: @"",
        @"applicationIdentifier": self.applicationIdentifier ?: @"",
        @"appGroups": groupsArray,
        @"keychainAccessGroups": self.keychainAccessGroups ?: @[],
        @"isTikTokVariant": @(self.isTikTokVariant)
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *bundleID = dict[@"bundleIdentifier"];
    if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return nil;

    TVAppModel *model = [[TVAppModel alloc] init];
    model.bundleIdentifier = bundleID;
    model.displayName = [dict[@"displayName"] isKindOfClass:[NSString class]] ? dict[@"displayName"] : bundleID;
    model.version = [dict[@"version"] isKindOfClass:[NSString class]] ? dict[@"version"] : @"";
    model.executableName = [dict[@"executableName"] isKindOfClass:[NSString class]] ? dict[@"executableName"] : @"";
    model.bundlePath = [dict[@"bundlePath"] isKindOfClass:[NSString class]] ? dict[@"bundlePath"] : @"";
    model.dataUUID = [dict[@"dataUUID"] isKindOfClass:[NSString class]] && ((NSString *)dict[@"dataUUID"]).length > 0 ? dict[@"dataUUID"] : nil;
    model.dataContainerPath = [dict[@"dataContainerPath"] isKindOfClass:[NSString class]] && ((NSString *)dict[@"dataContainerPath"]).length > 0 ? dict[@"dataContainerPath"] : nil;
    model.applicationIdentifier = [dict[@"applicationIdentifier"] isKindOfClass:[NSString class]] && ((NSString *)dict[@"applicationIdentifier"]).length > 0 ? dict[@"applicationIdentifier"] : nil;
    model.isTikTokVariant = [dict[@"isTikTokVariant"] boolValue];

    NSMutableArray<TVAppGroupInfo *> *parsedGroups = [NSMutableArray array];
    NSArray *rawGroups = dict[@"appGroups"];
    if ([rawGroups isKindOfClass:[NSArray class]]) {
        for (NSDictionary *gDict in rawGroups) {
            TVAppGroupInfo *info = [TVAppGroupInfo fromDictionary:gDict];
            if (info) [parsedGroups addObject:info];
        }
    }
    model.appGroups = parsedGroups;

    NSArray *rawKC = dict[@"keychainAccessGroups"];
    if ([rawKC isKindOfClass:[NSArray class]]) {
        model.keychainAccessGroups = rawKC;
    }
    return model;
}

@end
