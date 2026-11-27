#import <UIKit/UIKit.h>
#import "../Shared/TVAppModel.h"
#import "../Shared/TVDeviceProfile.h"

NS_ASSUME_NONNULL_BEGIN

@interface TVDeviceEditorViewController : UITableViewController

@property (nonatomic, strong) TVAppModel *targetApp;
@property (nonatomic, strong, nullable) TVDeviceProfile *initialProfile;
@property (nonatomic, copy, nullable) void (^onProfileUpdated)(void);

@end

NS_ASSUME_NONNULL_END
