#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVMailTMClient : NSObject

+ (void)fetchLatestCodeForEmail:(NSString *)email
                       password:(NSString *)password
                     completion:(void (^)(NSString * _Nullable code,
                                          NSString * _Nullable subject,
                                          NSString * _Nullable preview,
                                          NSString * _Nullable errorMsg))completion;

+ (void)createFreshAccountWithCompletion:(void (^)(NSString * _Nullable email,
                                                   NSString * _Nullable password,
                                                   NSString * _Nullable errorMsg))completion;

@end

NS_ASSUME_NONNULL_END
