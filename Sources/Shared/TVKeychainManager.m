#import "TVKeychainManager.h"
#import <Security/Security.h>

@implementation TVKeychainManager

+ (NSArray<NSString *> *)keychainClasses {
    return @[
        (__bridge NSString *)kSecClassGenericPassword,
        (__bridge NSString *)kSecClassInternetPassword,
        (__bridge NSString *)kSecClassKey,
        (__bridge NSString *)kSecClassCertificate
    ];
}

+ (NSArray<NSString *> *)candidateAccessGroupsForApp:(TVAppModel *)app
                                   discoveredGroups:(nullable NSArray<NSString *> *)discoveredGroups {
    NSMutableOrderedSet<NSString *> *groups = [NSMutableOrderedSet orderedSet];

    if (app.applicationIdentifier.length > 0) {
        [groups addObject:app.applicationIdentifier];
    }
    for (NSString *grp in app.keychainAccessGroups) {
        if ([grp isKindOfClass:[NSString class]] && grp.length > 0 && ![grp isEqualToString:@"*"]) {
            [groups addObject:grp];
        }
    }
    for (TVAppGroupInfo *ag in app.appGroups) {
        if (ag.groupIdentifier.length > 0) {
            [groups addObject:ag.groupIdentifier];
        }
    }
    for (NSString *grp in discoveredGroups) {
        if ([grp isKindOfClass:[NSString class]] && grp.length > 0) {
            [groups addObject:grp];
        }
    }
    if (app.bundleIdentifier.length > 0) {
        [groups addObject:app.bundleIdentifier];
    }

    return groups.array;
}

+ (BOOL)accessGroup:(NSString *)agrp matchesApp:(TVAppModel *)app explicitGroups:(NSSet<NSString *> *)explicitGroups {
    if (agrp.length == 0) return NO;
    if ([explicitGroups containsObject:agrp]) return YES;

    NSString *bundleID = app.bundleIdentifier.lowercaseString;
    NSString *lowerAgrp = agrp.lowercaseString;
    if (bundleID.length > 0 && [lowerAgrp containsString:bundleID]) {
        return YES;
    }
    for (TVAppGroupInfo *ag in app.appGroups) {
        NSString *gid = ag.groupIdentifier.lowercaseString;
        if (gid.length > 0 && [lowerAgrp containsString:gid]) {
            return YES;
        }
    }
    if (app.isTikTokVariant) {
        for (NSString *kw in @[@"musically", @"tiktok", @"aweme", @"zhiliaoapp", @"bytedance", @"douyin", @"com.ss.", @"pangle"]) {
            if ([lowerAgrp containsString:kw]) return YES;
        }
    }
    return NO;
}

+ (NSDictionary *)sanitizedExportDictionaryFromItem:(NSDictionary *)rawItem secClass:(NSString *)secClass {
    NSMutableDictionary *clean = [NSMutableDictionary dictionary];
    clean[@"__TVSecClass"] = secClass;

    [rawItem enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
        if (![key isKindOfClass:[NSString class]] && ![key isKindOfClass:[NSNumber class]]) {
            return;
        }
        NSString *keyStr = [key description];
        // Skip system-managed / non-serializable or read-only reference keys
        if ([keyStr isEqualToString:(__bridge NSString *)kSecValueRef] ||
            [keyStr isEqualToString:(__bridge NSString *)kSecValuePersistentRef] ||
            [keyStr isEqualToString:(__bridge NSString *)kSecAttrCreationDate] ||
            [keyStr isEqualToString:(__bridge NSString *)kSecAttrModificationDate] ||
            [keyStr isEqualToString:@"sha1"] ||
            [keyStr isEqualToString:@"tomb"] ||
            [keyStr isEqualToString:@"rowid"]) {
            return;
        }

        if ([obj isKindOfClass:[NSData class]] ||
            [obj isKindOfClass:[NSString class]] ||
            [obj isKindOfClass:[NSNumber class]] ||
            [obj isKindOfClass:[NSDate class]]) {
            clean[keyStr] = obj;
        }
    }];

    return clean;
}

+ (BOOL)exportKeychainForApp:(TVAppModel *)app
            discoveredGroups:(nullable NSArray<NSString *> *)discoveredGroups
                      toFile:(NSString *)plistPath
                   itemCount:(nullable NSInteger *)outCount
                       error:(NSError **)error {
    NSArray<NSString *> *candidates = [self candidateAccessGroupsForApp:app discoveredGroups:discoveredGroups];
    NSSet<NSString *> *explicitSet = [NSSet setWithArray:candidates];
    NSMutableArray<NSDictionary *> *exportedItems = [NSMutableArray array];
    NSMutableSet<NSString *> *seenFingerprints = [NSMutableSet set];

    for (NSString *secClass in [self keychainClasses]) {
        // 1) Query explicitly per known access group
        for (NSString *agrp in candidates) {
            NSDictionary *query = @{
                (__bridge id)kSecClass: secClass,
                (__bridge id)kSecAttrAccessGroup: agrp,
                (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny,
                (__bridge id)kSecReturnAttributes: @YES,
                (__bridge id)kSecReturnData: @YES,
                (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll
            };

            CFTypeRef result = NULL;
            OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
            if (status == errSecSuccess && result != NULL) {
                NSArray *items = CFBridgingRelease(result);
                if ([items isKindOfClass:[NSArray class]]) {
                    for (NSDictionary *item in items) {
                        if (![item isKindOfClass:[NSDictionary class]]) continue;
                        NSString *fp = [NSString stringWithFormat:@"%@|%@|%@|%@",
                                        secClass,
                                        item[(__bridge id)kSecAttrAccessGroup] ?: @"",
                                        item[(__bridge id)kSecAttrService] ?: @"",
                                        item[(__bridge id)kSecAttrAccount] ?: @""];
                        if (![seenFingerprints containsObject:fp]) {
                            [seenFingerprints addObject:fp];
                            [exportedItems addObject:[self sanitizedExportDictionaryFromItem:item secClass:secClass]];
                        }
                    }
                }
            } else if (result != NULL) {
                CFRelease(result);
            }
        }

        // 2) Fallback: wildcard query across accessible groups, filtered strictly to target app
        NSDictionary *wildcardQuery = @{
            (__bridge id)kSecClass: secClass,
            (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny,
            (__bridge id)kSecReturnAttributes: @YES,
            (__bridge id)kSecReturnData: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll
        };
        CFTypeRef allResult = NULL;
        OSStatus allStatus = SecItemCopyMatching((__bridge CFDictionaryRef)wildcardQuery, &allResult);
        if (allStatus == errSecSuccess && allResult != NULL) {
            NSArray *items = CFBridgingRelease(allResult);
            if ([items isKindOfClass:[NSArray class]]) {
                for (NSDictionary *item in items) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    NSString *agrp = item[(__bridge id)kSecAttrAccessGroup];
                    if (![self accessGroup:agrp matchesApp:app explicitGroups:explicitSet]) {
                        continue;
                    }
                    NSString *fp = [NSString stringWithFormat:@"%@|%@|%@|%@",
                                    secClass,
                                    agrp ?: @"",
                                    item[(__bridge id)kSecAttrService] ?: @"",
                                    item[(__bridge id)kSecAttrAccount] ?: @""];
                    if (![seenFingerprints containsObject:fp]) {
                        [seenFingerprints addObject:fp];
                        [exportedItems addObject:[self sanitizedExportDictionaryFromItem:item secClass:secClass]];
                    }
                }
            }
        } else if (allResult != NULL) {
            CFRelease(allResult);
        }
    }

    NSDictionary *payload = @{
        @"formatVersion": @1,
        @"bundleIdentifier": app.bundleIdentifier ?: @"",
        @"items": exportedItems
    };

    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:payload
                                                                   format:NSPropertyListBinaryFormat_v1_0
                                                                  options:0
                                                                    error:error];
    if (!plistData) {
        return NO;
    }

    if (![plistData writeToFile:plistPath options:NSDataWritingAtomic error:error]) {
        return NO;
    }

    if (outCount) {
        *outCount = exportedItems.count;
    }
    return YES;
}

+ (BOOL)wipeKeychainForApp:(TVAppModel *)app
          discoveredGroups:(nullable NSArray<NSString *> *)discoveredGroups
              deletedCount:(nullable NSInteger *)outCount
                     error:(NSError **)error {
    NSArray<NSString *> *candidates = [self candidateAccessGroupsForApp:app discoveredGroups:discoveredGroups];
    NSSet<NSString *> *explicitSet = [NSSet setWithArray:candidates];
    NSInteger deleted = 0;
    OSStatus lastErrStatus = errSecSuccess;

    for (NSString *secClass in [self keychainClasses]) {
        for (NSString *agrp in candidates) {
            NSDictionary *deleteQuery = @{
                (__bridge id)kSecClass: secClass,
                (__bridge id)kSecAttrAccessGroup: agrp,
                (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny
            };
            OSStatus status = SecItemDelete((__bridge CFDictionaryRef)deleteQuery);
            if (status == errSecSuccess) {
                deleted++;
            } else if (status != errSecItemNotFound) {
                lastErrStatus = status;
            }
        }

        // Also delete any matching items found via wildcard scan
        NSDictionary *scanQuery = @{
            (__bridge id)kSecClass: secClass,
            (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny,
            (__bridge id)kSecReturnAttributes: @YES,
            (__bridge id)kSecReturnPersistentRef: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll
        };
        CFTypeRef result = NULL;
        OSStatus scanStatus = SecItemCopyMatching((__bridge CFDictionaryRef)scanQuery, &result);
        if (scanStatus == errSecSuccess && result != NULL) {
            NSArray *items = CFBridgingRelease(result);
            for (NSDictionary *item in items) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSString *agrp = item[(__bridge id)kSecAttrAccessGroup];
                if (![self accessGroup:agrp matchesApp:app explicitGroups:explicitSet]) {
                    continue;
                }
                id persistRef = item[(__bridge id)kSecValuePersistentRef];
                if (persistRef) {
                    if (SecItemDelete((__bridge CFDictionaryRef)@{(__bridge id)kSecValuePersistentRef: persistRef}) == errSecSuccess) {
                        deleted++;
                        continue;
                    }
                }
                NSMutableDictionary *singleDelete = [NSMutableDictionary dictionary];
                singleDelete[(__bridge id)kSecClass] = secClass;
                singleDelete[(__bridge id)kSecAttrSynchronizable] = (__bridge id)kSecAttrSynchronizableAny;
                if (agrp) singleDelete[(__bridge id)kSecAttrAccessGroup] = agrp;
                if (item[(__bridge id)kSecAttrService]) singleDelete[(__bridge id)kSecAttrService] = item[(__bridge id)kSecAttrService];
                if (item[(__bridge id)kSecAttrAccount]) singleDelete[(__bridge id)kSecAttrAccount] = item[(__bridge id)kSecAttrAccount];
                if (SecItemDelete((__bridge CFDictionaryRef)singleDelete) == errSecSuccess) {
                    deleted++;
                }
            }
        } else {
            if (scanStatus != errSecSuccess && scanStatus != errSecItemNotFound) {
                lastErrStatus = scanStatus;
            }
            if (result != NULL) {
                CFRelease(result);
            }
        }
    }

    if (outCount) {
        *outCount = deleted;
    }
    if (deleted == 0 && lastErrStatus != errSecSuccess && lastErrStatus != errSecItemNotFound) {
        if (error) {
            *error = [NSError errorWithDomain:NSOSStatusErrorDomain
                                         code:lastErrStatus
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"SecItem wipe OSStatus=%d", (int)lastErrStatus]}];
        }
        return NO;
    }
    return YES;
}

+ (BOOL)restoreKeychainFromFile:(NSString *)plistPath
                         forApp:(TVAppModel *)app
               discoveredGroups:(nullable NSArray<NSString *> *)discoveredGroups
                  restoredCount:(nullable NSInteger *)outCount
                          error:(NSError **)error {
    if (![[NSFileManager defaultManager] fileExistsAtPath:plistPath]) {
        if (outCount) *outCount = 0;
        return YES;
    }

    NSData *data = [NSData dataWithContentsOfFile:plistPath options:0 error:error];
    if (!data) return NO;

    id parsed = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:error];
    if (![parsed isKindOfClass:[NSDictionary class]]) {
        if (error && !*error) {
            *error = [NSError errorWithDomain:@"TikVaultKeychain" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"Invalid keychain backup format"}];
        }
        return NO;
    }

    NSArray *items = parsed[@"items"];
    if (![items isKindOfClass:[NSArray class]]) {
        if (outCount) *outCount = 0;
        return YES;
    }

    // Wipe existing items for the target app first so stale tokens don't conflict
    @try {
        [self wipeKeychainForApp:app discoveredGroups:discoveredGroups deletedCount:NULL error:nil];
    } @catch (NSException *ex) {
    }

    NSInteger restored = 0;
    for (NSDictionary *entry in items) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        @try {
            NSString *secClass = [entry[@"__TVSecClass"] isKindOfClass:[NSString class]]
                ? entry[@"__TVSecClass"]
                : (__bridge NSString *)kSecClassGenericPassword;

            NSMutableDictionary *addDict = [NSMutableDictionary dictionary];
            [entry enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
                if (![key isKindOfClass:[NSString class]] || [obj isKindOfClass:[NSNull class]]) return;
                if ([key isEqualToString:@"__TVSecClass"] ||
                    [key isEqualToString:@"cdat"] ||
                    [key isEqualToString:@"mdat"] ||
                    [key isEqualToString:@"sha1"] ||
                    [key isEqualToString:@"tomb"] ||
                    [key isEqualToString:@"sync"]) {
                    return;
                }
                addDict[key] = obj;
            }];
            addDict[(__bridge id)kSecClass] = secClass;

            OSStatus status = SecItemAdd((__bridge CFDictionaryRef)addDict, NULL);
            if (status == errSecDuplicateItem) {
                NSMutableDictionary *queryDict = [NSMutableDictionary dictionary];
                queryDict[(__bridge id)kSecClass] = secClass;
                if (addDict[(__bridge id)kSecAttrAccessGroup]) queryDict[(__bridge id)kSecAttrAccessGroup] = addDict[(__bridge id)kSecAttrAccessGroup];
                if (addDict[(__bridge id)kSecAttrService]) queryDict[(__bridge id)kSecAttrService] = addDict[(__bridge id)kSecAttrService];
                if (addDict[(__bridge id)kSecAttrAccount]) queryDict[(__bridge id)kSecAttrAccount] = addDict[(__bridge id)kSecAttrAccount];

                NSMutableDictionary *updateDict = [addDict mutableCopy];
                [updateDict removeObjectForKey:(__bridge id)kSecClass];
                status = SecItemUpdate((__bridge CFDictionaryRef)queryDict, (__bridge CFDictionaryRef)updateDict);
            }

            if (status == errSecSuccess) {
                restored++;
            }
        } @catch (NSException *ex) {
        }
    }

    if (outCount) {
        *outCount = restored;
    }
    return YES;
}

@end
