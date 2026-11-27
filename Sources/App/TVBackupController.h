#import <Foundation/Foundation.h>
#import "../Shared/TVAppModel.h"
#import "../Shared/TVBackupModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface TVBackupController : NSObject

+ (nullable NSString *)helperExecutablePath;
+ (nullable NSDictionary *)runHelperWithArguments:(NSArray<NSString *> *)arguments error:(NSError **)error;

+ (NSArray<TVBackupModel *> *)listBackupsForBundleID:(nullable NSString *)bundleIdentifier;
+ (nullable TVBackupModel *)createBackupForApp:(TVAppModel *)app
                                   profileName:(NSString *)profileName
                                 includeCaches:(BOOL)includeCaches
                                         error:(NSError **)error;

+ (BOOL)restoreBackup:(TVBackupModel *)backup
                toApp:(TVAppModel *)app
                error:(NSError **)error;

+ (BOOL)wipeAppData:(TVAppModel *)app error:(NSError **)error;
+ (BOOL)deleteBackup:(TVBackupModel *)backup error:(NSError **)error;
+ (BOOL)renameBackup:(TVBackupModel *)backup newName:(NSString *)newName error:(NSError **)error;

+ (nullable NSURL *)exportBackupToShareableFile:(TVBackupModel *)backup error:(NSError **)error;
+ (nullable TVBackupModel *)importBackupFromFileURL:(NSURL *)fileURL error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
