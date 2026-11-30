#import <Foundation/Foundation.h>
#import "../Shared/TVAppModel.h"
#import "../Shared/TVBackupModel.h"
#import "../Shared/TVDeviceProfile.h"
#import "../Shared/TVChannelModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface TVBackupController : NSObject

+ (nullable NSString *)helperExecutablePath;
+ (nullable NSDictionary *)runHelperWithArguments:(NSArray<NSString *> *)arguments error:(NSError **)error;

+ (void)saveSelectedBundleID:(NSString *)bundleID;
+ (nullable NSString *)loadSelectedBundleID;

+ (nullable TVDeviceProfile *)deviceProfileForApp:(TVAppModel *)app;
+ (TVDeviceProfile *)generateUniqueDeviceAvoidingMachine:(nullable NSString *)prevMachine;
+ (BOOL)applyDeviceProfile:(TVDeviceProfile *)profile toApp:(TVAppModel *)app error:(NSError **)error;
+ (BOOL)clearDeviceProfileForApp:(TVAppModel *)app error:(NSError **)error;

+ (NSArray<TVBackupModel *> *)listBackupsForBundleID:(nullable NSString *)bundleIdentifier;
+ (nullable TVBackupModel *)createBackupForApp:(TVAppModel *)app
                                   profileName:(NSString *)profileName
                                 includeCaches:(BOOL)includeCaches
                                         error:(NSError **)error;

+ (BOOL)restoreBackup:(TVBackupModel *)backup
                toApp:(TVAppModel *)app
                error:(NSError **)error;

+ (BOOL)wipeAppData:(TVAppModel *)app error:(NSError **)error;
+ (BOOL)clearSafariData:(NSError **)error;
+ (BOOL)deleteBackup:(TVBackupModel *)backup error:(NSError **)error;
+ (BOOL)renameBackup:(TVBackupModel *)backup newName:(NSString *)newName error:(NSError **)error;

+ (nullable NSURL *)exportBackupToShareableFile:(TVBackupModel *)backup error:(NSError **)error;
+ (nullable TVBackupModel *)importBackupFromFileURL:(NSURL *)fileURL error:(NSError **)error;

+ (NSArray<TVChannelModel *> *)loadChannels;
+ (BOOL)saveChannels:(NSArray<TVChannelModel *> *)channels error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
