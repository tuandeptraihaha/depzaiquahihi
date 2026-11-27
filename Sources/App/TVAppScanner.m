#import "TVAppScanner.h"
#import "TVBackupController.h"
#import <objc/runtime.h>
#import <objc/message.h>

@interface TVPrivateWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray *)allApplications;
- (BOOL)openApplicationWithBundleID:(NSString *)bundleID;
@end

@interface TVPrivateAppProxy : NSObject
- (NSString *)applicationIdentifier;
- (NSString *)localizedName;
- (NSDictionary *)groupContainerURLs;
- (NSURL *)dataContainerURL;
- (NSURL *)bundleURL;
- (NSDictionary *)entitlements;
@end

@interface UIImage (TVPrivateIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

@implementation TVAppScanner

+ (NSArray<TVAppModel *> *)scanInstalledApps:(BOOL)includeNonTikTokApps error:(NSError **)error {
    NSDictionary *res = [TVBackupController runHelperWithArguments:@[@"scan"] error:error];
    if (!res || ![res[@"ok"] boolValue]) {
        return @[];
    }

    NSArray *rawApps = res[@"apps"];
    if (![rawApps isKindOfClass:[NSArray class]]) {
        return @[];
    }

    // Also inspect LSApplicationWorkspace to enrich any missing App Groups / container URLs
    NSMutableDictionary<NSString *, id> *proxyMap = [NSMutableDictionary dictionary];
    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    if (wsClass && [wsClass respondsToSelector:@selector(defaultWorkspace)]) {
        id ws = [wsClass performSelector:@selector(defaultWorkspace)];
        if (ws && [ws respondsToSelector:@selector(allApplications)]) {
            NSArray *proxies = [ws performSelector:@selector(allApplications)];
            for (id proxy in proxies) {
                if ([proxy respondsToSelector:@selector(applicationIdentifier)]) {
                    NSString *bid = [proxy performSelector:@selector(applicationIdentifier)];
                    if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
                        proxyMap[bid] = proxy;
                    }
                }
            }
        }
    }

    NSMutableArray<TVAppModel *> *apps = [NSMutableArray array];
    for (NSDictionary *dict in rawApps) {
        TVAppModel *model = [TVAppModel fromDictionary:dict];
        if (!model) continue;

        id proxy = proxyMap[model.bundleIdentifier];
        if (proxy) {
            if ([proxy respondsToSelector:@selector(localizedName)]) {
                NSString *locName = [proxy performSelector:@selector(localizedName)];
                if ([locName isKindOfClass:[NSString class]] && locName.length > 0) {
                    model.displayName = locName;
                }
            }
            if (model.appGroups.count == 0 && [proxy respondsToSelector:@selector(groupContainerURLs)]) {
                NSDictionary *urls = [proxy performSelector:@selector(groupContainerURLs)];
                if ([urls isKindOfClass:[NSDictionary class]] && urls.count > 0) {
                    NSMutableArray<TVAppGroupInfo *> *enriched = [NSMutableArray array];
                    [urls enumerateKeysAndObjectsUsingBlock:^(NSString *gid, NSURL *url, BOOL *stop) {
                        if ([gid isKindOfClass:[NSString class]] && [url isKindOfClass:[NSURL class]]) {
                            TVAppGroupInfo *info = [[TVAppGroupInfo alloc] init];
                            info.groupIdentifier = gid;
                            info.containerPath = url.path;
                            info.containerUUID = url.path.lastPathComponent ?: @"";
                            [enriched addObject:info];
                        }
                    }];
                    model.appGroups = enriched;
                }
            }
        }

        if (includeNonTikTokApps || model.isTikTokVariant) {
            [apps addObject:model];
        }
    }

    [apps sortUsingComparator:^NSComparisonResult(TVAppModel *a, TVAppModel *b) {
        if (a.isTikTokVariant != b.isTikTokVariant) {
            return a.isTikTokVariant ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    return apps;
}

+ (nullable UIImage *)iconForApp:(TVAppModel *)app {
    if (app.bundleIdentifier.length > 0 &&
        [UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        UIImage *img = [UIImage _applicationIconImageForBundleIdentifier:app.bundleIdentifier
                                                                  format:2
                                                                   scale:[UIScreen mainScreen].scale];
        if (img) return img;
    }

    if (app.bundlePath.length > 0) {
        NSArray<NSString *> *candidates = @[
            @"AppIcon60x60@3x.png",
            @"AppIcon60x60@2x.png",
            @"Icon-60@3x.png",
            @"Icon-60@2x.png",
            @"Icon.png"
        ];
        for (NSString *name in candidates) {
            NSString *full = [app.bundlePath stringByAppendingPathComponent:name];
            UIImage *img = [UIImage imageWithContentsOfFile:full];
            if (img) return img;
        }
    }
    return nil;
}

+ (BOOL)launchAppWithBundleIdentifier:(NSString *)bundleIdentifier {
    if (bundleIdentifier.length == 0) return NO;
    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    if (wsClass && [wsClass respondsToSelector:@selector(defaultWorkspace)]) {
        id ws = [wsClass performSelector:@selector(defaultWorkspace)];
        SEL openSel = @selector(openApplicationWithBundleID:);
        if (ws && [ws respondsToSelector:openSel]) {
            BOOL (*msgSend)(id, SEL, NSString *) = (BOOL (*)(id, SEL, NSString *))objc_msgSend;
            return msgSend(ws, openSel, bundleIdentifier);
        }
    }
    return NO;
}

@end
