#import "TVAppPickerViewController.h"
#import "TVAppScanner.h"

@interface TVAppPickerViewController ()
@property (nonatomic, strong) NSArray<TVAppModel *> *apps;
@property (nonatomic, assign) BOOL showAllApps;
@property (nonatomic, strong) UISwitch *allAppsSwitch;
@end

@implementation TVAppPickerViewController

- (instancetype)init {
    UITableViewStyle style = UITableViewStyleGrouped;
    if (@available(iOS 13.0, *)) {
        style = UITableViewStyleInsetGrouped;
    }
    return [super initWithStyle:style];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chọn ứng dụng TikTok";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                          target:self
                                                                                          action:@selector(closeModal)];

    self.allAppsSwitch = [[UISwitch alloc] init];
    self.allAppsSwitch.on = NO;
    [self.allAppsSwitch addTarget:self action:@selector(toggleShowAllApps:) forControlEvents:UIControlEventValueChanged];

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 52)];
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = @"Hiện tất cả app (nếu bản clone đổi tên)";
    lbl.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    if (@available(iOS 13.0, *)) {
        lbl.textColor = [UIColor secondaryLabelColor];
    } else {
        lbl.textColor = [UIColor grayColor];
    }
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    self.allAppsSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:lbl];
    [header addSubview:self.allAppsSwitch];

    [NSLayoutConstraint activateConstraints:@[
        [lbl.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [lbl.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [self.allAppsSwitch.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [self.allAppsSwitch.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [lbl.trailingAnchor constraintLessThanOrEqualToAnchor:self.allAppsSwitch.leadingAnchor constant:-12]
    ]];
    self.tableView.tableHeaderView = header;

    [self reloadApps];
}

- (void)closeModal {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)toggleShowAllApps:(UISwitch *)sender {
    self.showAllApps = sender.isOn;
    [self reloadApps];
}

- (void)reloadApps {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        NSArray<TVAppModel *> *list = [TVAppScanner scanInstalledApps:self.showAllApps error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.apps = list;
            [self.tableView reloadData];
        });
    });
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, (NSInteger)self.apps.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.apps.count == 0) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        empty.textLabel.text = @"Không tìm thấy ứng dụng TikTok";
        empty.detailTextLabel.text = @"Bật 'Hiện tất cả app' ở trên nếu bạn dùng bản clone đổi Bundle ID.";
        empty.detailTextLabel.numberOfLines = 2;
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }

    static NSString *cellID = @"TVAppPickerCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
    }

    TVAppModel *app = self.apps[indexPath.row];
    cell.textLabel.text = [NSString stringWithFormat:@"%@%@", app.displayName, app.version.length ? [NSString stringWithFormat:@" (v%@)", app.version] : @""];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ • %lu App Group", app.bundleIdentifier, (unsigned long)app.appGroups.count];
    if (@available(iOS 13.0, *)) {
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    } else {
        cell.detailTextLabel.textColor = [UIColor grayColor];
    }

    UIImage *icon = [TVAppScanner iconForApp:app];
    if (icon) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0);
        UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 40, 40) cornerRadius:9];
        [clip addClip];
        [icon drawInRect:CGRectMake(0, 0, 40, 40)];
        UIImage *rounded = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        cell.imageView.image = rounded;
    } else {
        cell.imageView.image = nil;
    }

    cell.accessoryType = [app.bundleIdentifier isEqualToString:self.selectedBundleID] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.apps.count == 0) return;

    TVAppModel *chosen = self.apps[indexPath.row];
    if (self.onSelectApp) {
        self.onSelectApp(chosen);
    }
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
