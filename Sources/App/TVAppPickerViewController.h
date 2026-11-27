#import <UIKit/UIKit.h>
#import "../Shared/TVAppModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface TVAppPickerViewController : UITableViewController

@property (nonatomic, copy) void (^onSelectApp)(TVAppModel *app);
@property (nonatomic, copy, nullable) NSString *selectedBundleID;

@end

NS_ASSUME_NONNULL_END
