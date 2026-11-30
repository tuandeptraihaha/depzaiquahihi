#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVDevicePreset : NSObject
@property (nonatomic, copy) NSString *marketingName;
@property (nonatomic, copy) NSString *hardwareMachine;
@property (nonatomic, copy) NSString *hardwareModel;
@property (nonatomic, copy) NSString *modelPrefix;
@end

@interface TVIOSVersionPreset : NSObject
@property (nonatomic, copy) NSString *systemVersion;
@property (nonatomic, copy) NSString *buildVersion;
@end

@interface TVDeviceProfile : NSObject

@property (nonatomic, assign) BOOL spoofEnabled;
@property (nonatomic, assign) BOOL applyToGlobalSystem;
@property (nonatomic, copy) NSString *marketingName;
@property (nonatomic, copy) NSString *hardwareMachine;
@property (nonatomic, copy) NSString *hardwareModel;
@property (nonatomic, copy) NSString *deviceName;
@property (nonatomic, copy) NSString *systemVersion;
@property (nonatomic, copy) NSString *buildVersion;
@property (nonatomic, copy) NSString *modelNumber;
@property (nonatomic, copy) NSString *serialNumber;
@property (nonatomic, copy) NSString *imei;
@property (nonatomic, copy) NSString *meid;
@property (nonatomic, copy) NSString *idfv;
@property (nonatomic, copy) NSString *idfa;

+ (NSArray<TVDevicePreset *> *)allDevicePresets;
+ (NSArray<TVIOSVersionPreset *> *)allIOSVersionPresets;

+ (instancetype)randomProfileWithPreset:(nullable TVDevicePreset *)preset
                             iosVersion:(nullable TVIOSVersionPreset *)iosPreset;
+ (instancetype)uniqueRandomProfileAvoidingRecords:(nullable NSArray<NSDictionary *> *)records
                                   previousMachine:(nullable NSString *)prevMachine;

+ (BOOL)autoChangeAfterBackupEnabled;
+ (void)setAutoChangeAfterBackupEnabled:(BOOL)enabled;

+ (NSString *)generateRandomSerialNumber;
+ (NSString *)generateRandomModelNumberWithPrefix:(nullable NSString *)prefix;
+ (NSString *)generateRandomIMEI;

- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;

- (NSString *)shortSummary;

@end

NS_ASSUME_NONNULL_END
