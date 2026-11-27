#import <Foundation/Foundation.h>
#import "TVAppModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface TVKeychainManager : NSObject

+ (NSArray<NSString *> *)candidateAccessGroupsForApp:(TVAppModel *)app
                                   discoveredGroups:(nullable NSArray<NSString *> *)discoveredGroups;

+ (BOOL)exportKeychainForApp:(TVAppModel *)app
            discoveredGroups:(nullable NSArray<NSString *> *)discoveredGroups
                      toFile:(NSString *)plistPath
                   itemCount:(nullable NSInteger *)outCount
                       error:(NSError **)error;

+ (BOOL)restoreKeychainFromFile:(NSString *)plistPath
                         forApp:(TVAppModel *)app
               discoveredGroups:(nullable NSArray<NSString *> *)discoveredGroups
                  restoredCount:(nullable NSInteger *)outCount
                          error:(NSError **)error;

+ (BOOL)wipeKeychainForApp:(TVAppModel *)app
          discoveredGroups:(nullable NSArray<NSString *> *)discoveredGroups
              deletedCount:(nullable NSInteger *)outCount
                     error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
