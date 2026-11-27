#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVFloatingManager : NSObject

+ (instancetype)sharedManager;
- (void)installFloatingUI;

@end

NS_ASSUME_NONNULL_END
