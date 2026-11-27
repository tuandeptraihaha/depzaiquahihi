#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "../Shared/TVAppModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface TVAppScanner : NSObject

+ (NSArray<TVAppModel *> *)scanInstalledApps:(BOOL)includeNonTikTokApps error:(NSError **)error;
+ (nullable UIImage *)iconForApp:(TVAppModel *)app;
+ (BOOL)launchAppWithBundleIdentifier:(NSString *)bundleIdentifier;

@end

NS_ASSUME_NONNULL_END
