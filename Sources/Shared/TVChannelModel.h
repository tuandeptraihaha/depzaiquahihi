#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVChannelModel : NSObject

@property (nonatomic, copy) NSString *channelID;
@property (nonatomic, copy) NSString *tiktokID;
@property (nonatomic, copy) NSString *tiktokPass;
@property (nonatomic, copy) NSString *mail;
@property (nonatomic, copy) NSString *mailPass;
@property (nonatomic, copy, nullable) NSString *lastOTP;
@property (nonatomic, copy, nullable) NSString *lastMailSubject;
@property (nonatomic, copy, nullable) NSString *note;

- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;
+ (NSArray<TVChannelModel *> *)parseBulkText:(NSString *)rawText;
+ (nullable NSString *)extractOTPFromSubject:(nullable NSString *)subject
                                       intro:(nullable NSString *)intro
                                        text:(nullable NSString *)text
                                        html:(nullable NSString *)html;

@end

NS_ASSUME_NONNULL_END
