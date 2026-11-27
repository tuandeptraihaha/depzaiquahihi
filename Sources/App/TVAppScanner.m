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
    NSDictionary *res = [TVBackupController runHelperWithArguments:@[@"scan", includeNonTikTokApps ? @"1" : @"0"] error:error];
    if (!res || ![res[@"ok"] boolValue]) {
        return @[];
    }

    NSArray *rawApps = res[@"apps"];
    if (![rawApps isKindOfClass:[NSArray class]]) {
        return @[];
    }

    NSMutableArray<TVAppModel *> *apps = [NSMutableArray array];
    for (NSDictionary *dict in rawApps) {
        TVAppModel *model = [TVAppModel fromDictionary:dict];
        if (!model) continue;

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
