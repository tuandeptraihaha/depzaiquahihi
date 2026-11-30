#import "TVMainViewController.h"
#import "TVAppPickerViewController.h"
#import "TVDeviceEditorViewController.h"
#import "TVChannelsViewController.h"
#import "TVAppScanner.h"
#import "TVBackupController.h"

@interface TVMainViewController () <UIDocumentPickerDelegate>

@property (nonatomic, strong, nullable) TVAppModel *selectedApp;
@property (nonatomic, strong, nullable) TVDeviceProfile *activeDeviceProfile;
@property (nonatomic, strong) NSArray<TVAppModel *> *detectedTikTokApps;
@property (nonatomic, strong) NSArray<TVBackupModel *> *backups;
@property (nonatomic, assign) BOOL showAllBackups;

@property (nonatomic, strong) UIView *loadingOverlay;
@property (nonatomic, strong) UILabel *loadingLabel;
@property (nonatomic, strong) UISwitch *autoChangeSwitch;

@end

@implementation TVMainViewController

- (instancetype)init {
    UITableViewStyle style = UITableViewStyleGrouped;
    if (@available(iOS 13.0, *)) {
        style = UITableViewStyleInsetGrouped;
    }
    return [super initWithStyle:style];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"AT - TEAM MASTER CHANGER IOS";

    UILabel *navTitle = [[UILabel alloc] init];
    navTitle.text = @"AT - TEAM MASTER CHANGER IOS";
    navTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    navTitle.adjustsFontSizeToFitWidth = YES;
    navTitle.minimumScaleFactor = 0.65;
    navTitle.textAlignment = NSTextAlignmentCenter;
    self.navigationItem.titleView = navTitle;

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Nhập file"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(importBackupTapped)];
    UIBarButtonItem *refreshBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                                                target:self
                                                                                action:@selector(refreshAll)];
    self.navigationItem.rightBarButtonItem = refreshBtn;

    UIRefreshControl *rc = [[UIRefreshControl alloc] init];
    [rc addTarget:self action:@selector(refreshAll) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = rc;

    [self setupLoadingOverlay];
    [self refreshAll];
}

#pragma mark - Loading UI

- (void)setupLoadingOverlay {
    self.loadingOverlay = [[UIView alloc] initWithFrame:self.view.bounds];
    self.loadingOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.loadingOverlay.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    self.loadingOverlay.hidden = YES;

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.layer.cornerRadius = 14;
    if (@available(iOS 13.0, *)) {
        card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    } else {
        card.backgroundColor = [UIColor whiteColor];
    }

    UIActivityIndicatorView *spinner;
    if (@available(iOS 13.0, *)) {
        spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    } else {
        spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    }
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [spinner startAnimating];

    self.loadingLabel = [[UILabel alloc] init];
    self.loadingLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    self.loadingLabel.textAlignment = NSTextAlignmentCenter;
    self.loadingLabel.numberOfLines = 2;
    self.loadingLabel.text = @"Đang xử lý...";

    [card addSubview:spinner];
    [card addSubview:self.loadingLabel];
    [self.loadingOverlay addSubview:card];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.loadingOverlay.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.loadingOverlay.centerYAnchor],
        [card.widthAnchor constraintGreaterThanOrEqualToConstant:190],
        [card.widthAnchor constraintLessThanOrEqualToConstant:280],

        [spinner.topAnchor constraintEqualToAnchor:card.topAnchor constant:20],
        [spinner.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],

        [self.loadingLabel.topAnchor constraintEqualToAnchor:spinner.bottomAnchor constant:12],
        [self.loadingLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [self.loadingLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [self.loadingLabel.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-20]
    ]];

    UIView *overlayHost = self.navigationController.view ?: self.view;
    [overlayHost addSubview:self.loadingOverlay];
}

- (void)setLoading:(BOOL)loading message:(nullable NSString *)message {
    if (loading) {
        self.loadingLabel.text = message ?: @"Đang xử lý...";
        UIView *overlayHost = self.navigationController.view ?: self.view;
        self.loadingOverlay.frame = overlayHost.bounds;
        self.loadingOverlay.hidden = NO;
    } else {
        self.loadingOverlay.hidden = YES;
    }
}

#pragma mark - Data Loading

- (void)refreshAll {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *scanErr = nil;
        BOOL keepAllScan = (self.selectedApp != nil && !self.selectedApp.isTikTokVariant);
        NSArray<TVAppModel *> *apps = [TVAppScanner scanInstalledApps:keepAllScan error:&scanErr];

        TVAppModel *nextSelected = nil;
        NSString *wantBundle = self.selectedApp.bundleIdentifier ?: [TVBackupController loadSelectedBundleID];
        if (wantBundle.length > 0) {
            for (TVAppModel *a in apps) {
                if ([a.bundleIdentifier isEqualToString:wantBundle]) {
                    nextSelected = a;
                    break;
                }
            }
        }
        if (!nextSelected) {
            for (TVAppModel *a in apps) {
                if ([a.bundleIdentifier isEqualToString:@"com.zhiliaoapp.musically"]) {
                    nextSelected = a;
                    break;
                }
            }
        }
        if (!nextSelected) {
            nextSelected = apps.firstObject;
        }

        NSString *filterBundle = self.showAllBackups ? nil : nextSelected.bundleIdentifier;
        NSArray<TVBackupModel *> *backupList = [TVBackupController listBackupsForBundleID:filterBundle];
        TVDeviceProfile *activeDev = nextSelected ? [TVBackupController deviceProfileForApp:nextSelected] : nil;
        if (nextSelected) [TVBackupController saveSelectedBundleID:nextSelected.bundleIdentifier];

        dispatch_async(dispatch_get_main_queue(), ^{
            self.detectedTikTokApps = apps;
            self.selectedApp = nextSelected;
            self.activeDeviceProfile = activeDev;
            self.backups = backupList;
            [self.refreshControl endRefreshing];
            [self.tableView reloadData];
            if (scanErr && apps.count == 0) {
                [self showAlertTitle:@"Lỗi quét ứng dụng" message:scanErr.localizedDescription];
            }
        });
    });
}

- (void)reloadBackupsOnly {
    if (self.selectedApp) [TVBackupController saveSelectedBundleID:self.selectedApp.bundleIdentifier];
    self.activeDeviceProfile = self.selectedApp ? [TVBackupController deviceProfileForApp:self.selectedApp] : nil;
    NSString *filterBundle = self.showAllBackups ? nil : self.selectedApp.bundleIdentifier;
    self.backups = [TVBackupController listBackupsForBundleID:filterBundle];
    [self.tableView reloadData];
}

#pragma mark - Alerts & Helpers

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:message
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Actions

- (void)pickAppTapped {
    TVAppPickerViewController *picker = [[TVAppPickerViewController alloc] init];
    picker.selectedBundleID = self.selectedApp.bundleIdentifier;
    __weak typeof(self) weakSelf = self;
    picker.onSelectApp = ^(TVAppModel *app) {
        weakSelf.selectedApp = app;
        [weakSelf reloadBackupsOnly];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)createBackupTapped {
    if (!self.selectedApp) {
        [self showAlertTitle:@"Chưa chọn app" message:@"Hãy chọn một ứng dụng TikTok trước khi tạo bản sao lưu."];
        return;
    }

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Tạo bản sao lưu mới"
                                                                message:[NSString stringWithFormat:@"App: %@\n(%@)\n\nNhập tên gợi nhớ cho tài khoản/profile này:", self.selectedApp.displayName, self.selectedApp.bundleIdentifier]
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ví dụ: @shop_tiktok_01";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];

    [ac addAction:[UIAlertAction actionWithTitle:@"Sao lưu (Bỏ Cache - Nhanh)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = ac.textFields.firstObject.text ?: @"";
        [self performBackupWithName:name includeCaches:NO];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Sao lưu Đầy đủ (Gồm Cache)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = ac.textFields.firstObject.text ?: @"";
        [self performBackupWithName:name includeCaches:YES];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)autoChangeSwitchChanged:(UISwitch *)sender {
    [TVDeviceProfile setAutoChangeAfterBackupEnabled:sender.isOn];
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:1 inSection:1]]
                          withRowAnimation:UITableViewRowAnimationNone];
}

- (void)performBackupWithName:(NSString *)name includeCaches:(BOOL)includeCaches {
    TVAppModel *target = self.selectedApp;
    if (!target) return;

    BOOL autoChange = [TVDeviceProfile autoChangeAfterBackupEnabled];
    NSString *loadingMsg = autoChange
        ? @"Đang backup & tự động Change thiết bị mới..."
        : @"Đang tắt TikTok & sao lưu dữ liệu + Keychain...";
    [self setLoading:YES message:loadingMsg];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        TVBackupModel *created = [TVBackupController createBackupForApp:target
                                                            profileName:name
                                                          includeCaches:includeCaches
                                                                  error:&err];
        TVDeviceProfile *nextDev = nil;
        BOOL chgOk = NO;
        NSError *chgErr = nil;
        if (created && autoChange) {
            NSString *prevMachine = created.deviceProfile.hardwareMachine ?: self.activeDeviceProfile.hardwareMachine;
            nextDev = [TVBackupController generateUniqueDeviceAvoidingMachine:prevMachine];
            if (nextDev) {
                chgOk = [TVBackupController applyDeviceProfile:nextDev toApp:target error:&chgErr];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (created && autoChange && chgOk) {
                [UIPasteboard generalPasteboard].items = @[];
            }
            [self setLoading:NO message:nil];
            if (created) {
                [self reloadBackupsOnly];
                NSString *devDesc = created.deviceProfile ? [created.deviceProfile shortSummary] : @"Máy gốc";
                NSString *msg = [NSString stringWithFormat:@"Đã lưu '%@'\nDevice: %@\nDung lượng: %@\nApp Groups: %ld • Keychain: %ld mục",
                                 created.profileName,
                                 devDesc,
                                 [created formattedSize],
                                 (long)created.appGroupCount,
                                 (long)created.keychainItemCount];
                if (autoChange) {
                    if (chgOk && nextDev) {
                        msg = [msg stringByAppendingFormat:@"\n\n✅ Đã tự động Change thiết bị mới (không trùng) & xóa trắng TikTok/Safari/Keychain:\n%@", [nextDev shortSummary]];
                    } else {
                        msg = [msg stringByAppendingFormat:@"\n\n⚠️ Tự động Change lỗi: %@", chgErr.localizedDescription ?: @"Không thể đổi thiết bị"];
                    }
                }
                [self showAlertTitle:@"Sao lưu thành công" message:msg];
            } else {
                [self showAlertTitle:@"Sao lưu thất bại" message:err.localizedDescription ?: @"Lỗi không xác định."];
            }
        });
    });
}

- (void)openDeviceChangerTapped {
    if (!self.selectedApp) {
        [self showAlertTitle:@"Chưa chọn app" message:@"Hãy chọn một ứng dụng TikTok trước."];
        return;
    }
    TVDeviceEditorViewController *editor = [[TVDeviceEditorViewController alloc] init];
    editor.targetApp = self.selectedApp;
    editor.initialProfile = self.activeDeviceProfile;
    __weak typeof(self) weakSelf = self;
    editor.onProfileUpdated = ^{
        [weakSelf reloadBackupsOnly];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)launchSelectedAppTapped {
    if (!self.selectedApp) return;
    if (![TVAppScanner launchAppWithBundleIdentifier:self.selectedApp.bundleIdentifier]) {
        [self showAlertTitle:@"Không mở được app" message:@"Hãy mở TikTok trực tiếp từ màn hình chính."];
    }
}

- (void)clearSafariTapped {
    [self setLoading:YES message:@"Đang xóa Cookie & Cache Safari..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        BOOL ok = [TVBackupController clearSafariData:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setLoading:NO message:nil];
            if (ok) {
                [self showAlertTitle:@"Đã xóa dữ liệu Safari" message:@"Cookie, WebKit & Cache của Safari đã được dọn sạch."];
            } else {
                [self showAlertTitle:@"Lỗi" message:err.localizedDescription ?: @"Không thể xóa dữ liệu Safari."];
            }
        });
    });
}

- (void)wipeSelectedAppTapped {
    if (!self.selectedApp) return;

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Xóa trắng dữ liệu TikTok?"
                                                                message:[NSString stringWithFormat:@"Thao tác này sẽ xóa toàn bộ dữ liệu, App Group và Keychain hiện tại của %@ (%@) để đăng nhập tài khoản mới.\n\nCác bản backup đã lưu KHÔNG bị ảnh hưởng.", self.selectedApp.displayName, self.selectedApp.bundleIdentifier]
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xóa trắng" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self setLoading:YES message:@"Đang xóa dữ liệu & Keychain..."];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSError *err = nil;
            BOOL ok = [TVBackupController wipeAppData:self.selectedApp error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self setLoading:NO message:nil];
                if (ok) {
                    [self showAlertTitle:@"Đã xóa trắng" message:@"Bạn có thể mở TikTok để đăng nhập tài khoản mới."];
                } else {
                    [self showAlertTitle:@"Lỗi xóa dữ liệu" message:err.localizedDescription ?: @"Không thể xóa."];
                }
            });
        });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)restoreBackup:(TVBackupModel *)backup {
    TVAppModel *target = self.selectedApp;
    if (!target) {
        [self showAlertTitle:@"Chưa chọn app" message:@"Vui lòng chọn app TikTok đích để khôi phục."];
        return;
    }

    NSString *warning = [backup.bundleIdentifier isEqualToString:target.bundleIdentifier]
        ? [NSString stringWithFormat:@"Khôi phục bản '%@' vào %@?\nDữ liệu hiện tại của app sẽ bị thay thế.", backup.profileName, target.displayName]
        : [NSString stringWithFormat:@"Cảnh báo: Bản backup này thuộc Bundle ID '%@', bạn đang khôi phục vào '%@'. Tiếp tục?", backup.bundleIdentifier, target.bundleIdentifier];

    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Xác nhận Restore"
                                                                     message:warning
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Khôi phục ngay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self setLoading:YES message:@"Đang khôi phục Data, App Group & Keychain..."];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSError *err = nil;
            BOOL ok = [TVBackupController restoreBackup:backup toApp:target error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self setLoading:NO message:nil];
                if (ok) {
                    [self reloadBackupsOnly];
                    NSString *devDesc = backup.deviceProfile ? [backup.deviceProfile shortSummary] : @"Máy gốc";
                    UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Khôi phục thành công"
                                                                                message:[NSString stringWithFormat:@"Đã khôi phục '%@' cho %@.\nDevice: %@", backup.profileName, target.displayName, devDesc]
                                                                         preferredStyle:UIAlertControllerStyleAlert];
                    [done addAction:[UIAlertAction actionWithTitle:@"Mở TikTok ngay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                        [TVAppScanner launchAppWithBundleIdentifier:target.bundleIdentifier];
                    }]];
                    [done addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
                    [self presentViewController:done animated:YES completion:nil];
                } else {
                    [self showAlertTitle:@"Khôi phục thất bại" message:err.localizedDescription ?: @"Lỗi không xác định."];
                }
            });
        });
    }]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)renameBackup:(TVBackupModel *)backup {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đổi tên bản sao lưu"
                                                                message:nil
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = backup.profileName;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSError *err = nil;
        if ([TVBackupController renameBackup:backup newName:ac.textFields.firstObject.text ?: @"" error:&err]) {
            [self reloadBackupsOnly];
        } else {
            [self showAlertTitle:@"Lỗi" message:err.localizedDescription ?: @"Không thể đổi tên."];
        }
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)exportBackup:(TVBackupModel *)backup sourceIndexPath:(NSIndexPath *)indexPath {
    [self setLoading:YES message:@"Đang đóng gói file .tvbak..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        NSURL *fileURL = [TVBackupController exportBackupToShareableFile:backup error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setLoading:NO message:nil];
            if (!fileURL) {
                [self showAlertTitle:@"Xuất file thất bại" message:err.localizedDescription ?: @"Không thể đóng gói."];
                return;
            }
            UIActivityViewController *shareVC = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL] applicationActivities:nil];
            if (shareVC.popoverPresentationController) {
                UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
                shareVC.popoverPresentationController.sourceView = cell ?: self.view;
                shareVC.popoverPresentationController.sourceRect = cell ? cell.bounds : CGRectMake(self.view.bounds.size.width / 2, 100, 1, 1);
            }
            [self presentViewController:shareVC animated:YES completion:nil];
        });
    });
}

- (void)importBackupTapped {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.data", @"public.item"]
                                                                                                  inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;

    [self setLoading:YES message:@"Đang nhập file backup..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        TVBackupModel *imported = [TVBackupController importBackupFromFileURL:url error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setLoading:NO message:nil];
            if (imported) {
                [self reloadBackupsOnly];
                [self showAlertTitle:@"Nhập thành công" message:[NSString stringWithFormat:@"Đã thêm profile '%@' (%@).", imported.profileName, imported.bundleIdentifier]];
            } else {
                [self showAlertTitle:@"Nhập thất bại" message:err.localizedDescription ?: @"File không hợp lệ."];
            }
        });
    });
}

- (void)filterChanged:(UISegmentedControl *)seg {
    self.showAllBackups = (seg.selectedSegmentIndex == 1);
    [self reloadBackupsOnly];
}

#pragma mark - UITableViewDataSource & Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3; // 0: Target App, 1: Actions, 2: Backups List
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 7;
    return MAX(1, (NSInteger)self.backups.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"Ứng dụng mục tiêu";
    if (section == 1) return @"Thao tác nhanh";
    return [NSString stringWithFormat:@"Danh sách Backup (%lu)", (unsigned long)self.backups.count];
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    if (section != 2) return nil;
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 54)];
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"App đang chọn", @"Tất cả Backup"]];
    seg.selectedSegmentIndex = self.showAllBackups ? 1 : 0;
    [seg addTarget:self action:@selector(filterChanged:) forControlEvents:UIControlEventValueChanged];
    seg.translatesAutoresizingMaskIntoConstraints = NO;
    [footer addSubview:seg];
    [NSLayoutConstraint activateConstraints:@[
        [seg.topAnchor constraintEqualToAnchor:footer.topAnchor constant:10],
        [seg.centerXAnchor constraintEqualToAnchor:footer.centerXAnchor]
    ]];
    return footer;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return section == 2 ? 54.0 : 0.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if (self.selectedApp) {
            cell.textLabel.text = [NSString stringWithFormat:@"%@%@",
                                   self.selectedApp.displayName,
                                   self.selectedApp.version.length ? [NSString stringWithFormat:@" (v%@)", self.selectedApp.version] : @""];
            cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
            NSString *status = self.selectedApp.dataContainerPath.length ? @"Sẵn sàng" : @"Chưa mở lần đầu";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@ • %lu App Group",
                                         self.selectedApp.bundleIdentifier,
                                         status,
                                         (unsigned long)self.selectedApp.appGroups.count];
            cell.detailTextLabel.numberOfLines = 2;
            UIImage *icon = [TVAppScanner iconForApp:self.selectedApp];
            if (icon) {
                UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0);
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 44) cornerRadius:10] addClip];
                [icon drawInRect:CGRectMake(0, 0, 44, 44)];
                cell.imageView.image = UIGraphicsGetImageFromCurrentImageContext();
                UIGraphicsEndImageContext();
            }
        } else {
            cell.textLabel.text = @"Không tìm thấy TikTok";
            cell.detailTextLabel.text = @"Nhấn để chọn app thủ công hoặc cài TikTok";
        }
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        if (indexPath.row == 0) {
            cell.textLabel.text = @"+ Tạo bản Backup mới";
            cell.textLabel.textColor = [UIColor systemBlueColor];
        } else if (indexPath.row == 1) {
            if (!self.autoChangeSwitch) {
                self.autoChangeSwitch = [[UISwitch alloc] init];
                [self.autoChangeSwitch addTarget:self action:@selector(autoChangeSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            }
            BOOL enabled = [TVDeviceProfile autoChangeAfterBackupEnabled];
            self.autoChangeSwitch.on = enabled;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"Tự động Change sau Backup";
            cell.detailTextLabel.text = enabled
                ? @"BẬT: Xong tự đổi máy mới không trùng & xóa sạch"
                : @"TẮT: Giữ nguyên thiết bị hiện tại";
            if (@available(iOS 13.0, *)) {
                cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            } else {
                cell.detailTextLabel.textColor = [UIColor grayColor];
            }
            cell.accessoryView = self.autoChangeSwitch;
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"Change Device (Đổi dòng máy / IMEI / Sê-ri)";
            cell.textLabel.textColor = [UIColor systemPurpleColor];
            cell.detailTextLabel.text = self.activeDeviceProfile ? [self.activeDeviceProfile shortSummary] : @"Đang dùng thông số máy gốc";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (indexPath.row == 3) {
            cell.textLabel.text = @"Quản lý Kênh TikTok (mail.tm)";
            cell.textLabel.textColor = [UIColor systemTealColor];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (indexPath.row == 4) {
            cell.textLabel.text = @"Mở TikTok";
            cell.textLabel.textColor = [UIColor systemGreenColor];
        } else if (indexPath.row == 5) {
            cell.textLabel.text = @"Xóa Cookie & WebKit Safari";
            cell.textLabel.textColor = [UIColor systemOrangeColor];
        } else {
            cell.textLabel.text = @"Xóa trắng dữ liệu app (Wipe)";
            cell.textLabel.textColor = [UIColor systemRedColor];
        }
        return cell;
    }

    // Section 2: Backups list
    if (self.backups.count == 0) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        empty.textLabel.text = @"Chưa có bản backup nào";
        empty.detailTextLabel.text = @"Nhấn '+ Tạo bản Backup mới' hoặc 'Nhập file' ở góc trên.";
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }

    static NSString *backupCellID = @"TVBackupCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:backupCellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:backupCellID];
    }
    TVBackupModel *b = self.backups[indexPath.row];
    cell.textLabel.text = b.profileName;
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];

    NSString *devDesc = b.deviceProfile ? [b.deviceProfile shortSummary] : @"Máy gốc";
    NSString *sub = [NSString stringWithFormat:@"%@\nLưu: %@ • %@ • %ld Keychain\n%@",
                     devDesc,
                     [b formattedDate],
                     [b formattedSize],
                     (long)b.keychainItemCount,
                     [b formattedRestoreSummary]];
    if (self.showAllBackups) {
        sub = [NSString stringWithFormat:@"%@ • %@", b.bundleIdentifier, sub];
    }
    cell.detailTextLabel.text = sub;
    cell.detailTextLabel.numberOfLines = 3;
    if (@available(iOS 13.0, *)) {
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    } else {
        cell.detailTextLabel.textColor = [UIColor grayColor];
    }
    cell.accessoryType = UITableViewCellAccessoryDetailButton;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section == 0) {
        [self pickAppTapped];
    } else if (indexPath.section == 1) {
        if (indexPath.row == 0) [self createBackupTapped];
        else if (indexPath.row == 1) return;
        else if (indexPath.row == 2) [self openDeviceChangerTapped];
        else if (indexPath.row == 3) {
            TVChannelsViewController *vc = [[TVChannelsViewController alloc] init];
            [self.navigationController pushViewController:vc animated:YES];
        }
        else if (indexPath.row == 4) [self launchSelectedAppTapped];
        else if (indexPath.row == 5) [self clearSafariTapped];
        else [self wipeSelectedAppTapped];
    } else if (indexPath.section == 2 && self.backups.count > 0) {
        [self presentBackupActionsForIndexPath:indexPath];
    }
}

- (void)tableView:(UITableView *)tableView accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 2 && self.backups.count > 0) {
        [self presentBackupActionsForIndexPath:indexPath];
    }
}

- (void)presentBackupActionsForIndexPath:(NSIndexPath *)indexPath {
    TVBackupModel *backup = self.backups[indexPath.row];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:backup.profileName
                                                                   message:[NSString stringWithFormat:@"%@ (%@)\n%@", backup.bundleIdentifier, [backup formattedSize], [backup formattedRestoreSummary]]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Khôi phục (Restore)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self restoreBackup:backup];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Đổi tên" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self renameBackup:backup];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Xuất file .tvbak (Chia sẻ)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self exportBackup:backup sourceIndexPath:indexPath];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Xóa bản sao lưu" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        NSError *err = nil;
        if ([TVBackupController deleteBackup:backup error:&err]) {
            [self reloadBackupsOnly];
        } else {
            [self showAlertTitle:@"Lỗi xóa" message:err.localizedDescription ?: @"Không thể xóa."];
        }
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
        sheet.popoverPresentationController.sourceView = cell ?: self.view;
        sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : CGRectMake(self.view.bounds.size.width / 2, 200, 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return (indexPath.section == 2 && self.backups.count > 0);
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.section == 2 && indexPath.row < (NSInteger)self.backups.count) {
        TVBackupModel *backup = self.backups[indexPath.row];
        NSError *err = nil;
        if ([TVBackupController deleteBackup:backup error:&err]) {
            [self reloadBackupsOnly];
        } else {
            [self showAlertTitle:@"Lỗi xóa" message:err.localizedDescription ?: @"Không thể xóa."];
        }
    }
}

@end
