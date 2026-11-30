#import <Foundation/Foundation.h>
#import "TVDeviceProfile.h"

NS_ASSUME_NONNULL_BEGIN

@interface TVBackupModel : NSObject

@property (nonatomic, copy) NSString *backupID;
@property (nonatomic, copy) NSString *profileName;
@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, copy) NSString *appVersion;
@property (nonatomic, copy) NSString *createdAtISO;
@property (nonatomic, assign) NSTimeInterval createdTimestamp;
@property (nonatomic, assign) unsigned long long sizeBytes;
@property (nonatomic, assign) BOOL includeCaches;
@property (nonatomic, assign) NSInteger appGroupCount;
@property (nonatomic, assign) NSInteger keychainItemCount;
@property (nonatomic, assign) NSInteger restoreCount;
@property (nonatomic, assign) NSTimeInterval lastRestoredTimestamp;
@property (nonatomic, copy, nullable) NSString *lastRestoredAtISO;
@property (nonatomic, copy) NSArray<NSString *> *appGroupIdentifiers;
@property (nonatomic, copy) NSString *directoryPath;
@property (nonatomic, strong, nullable) TVDeviceProfile *deviceProfile;

- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict directoryPath:(NSString *)dirPath;
- (NSString *)formattedSize;
- (NSString *)formattedDate;
- (NSString *)formattedLastRestoredDate;
- (NSString *)formattedRestoreSummary;

@end

NS_ASSUME_NONNULL_END
