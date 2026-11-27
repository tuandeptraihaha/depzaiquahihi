#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVAppGroupInfo : NSObject

@property (nonatomic, copy) NSString *groupIdentifier;
@property (nonatomic, copy) NSString *containerUUID;
@property (nonatomic, copy) NSString *containerPath;

- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;

@end

@interface TVAppModel : NSObject

@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *executableName;
@property (nonatomic, copy) NSString *bundlePath;
@property (nonatomic, copy, nullable) NSString *dataUUID;
@property (nonatomic, copy, nullable) NSString *dataContainerPath;
@property (nonatomic, copy, nullable) NSString *applicationIdentifier;
@property (nonatomic, copy) NSArray<TVAppGroupInfo *> *appGroups;
@property (nonatomic, copy) NSArray<NSString *> *keychainAccessGroups;
@property (nonatomic, assign) BOOL isTikTokVariant;

- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;

@end

NS_ASSUME_NONNULL_END
