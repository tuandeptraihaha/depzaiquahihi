#import "TVDeviceEditorViewController.h"
#import "TVBackupController.h"
#import "TVAppScanner.h"

@interface TVDeviceEditorViewController () <UITextFieldDelegate>
@property (nonatomic, strong) TVDeviceProfile *profile;
@property (nonatomic, strong) UITextField *modelNumberField;
@property (nonatomic, strong) UITextField *serialField;
@property (nonatomic, strong) UITextField *imeiField;
@property (nonatomic, strong) UITextField *meidField;
@property (nonatomic, strong) UITextField *deviceNameField;
@property (nonatomic, strong) UITextField *idfvField;
@property (nonatomic, strong) UITextField *idfaField;
@property (nonatomic, strong) UISwitch *globalSystemSwitch;
@end

@implementation TVDeviceEditorViewController

- (instancetype)init {
    UITableViewStyle style = UITableViewStyleGrouped;
    if (@available(iOS 13.0, *)) {
        style = UITableViewStyleInsetGrouped;
    }
    return [super initWithStyle:style];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Change Device";

    if (self.initialProfile) {
        self.profile = [TVDeviceProfile fromDictionary:[self.initialProfile toDictionary]];
    } else {
        self.profile = [TVDeviceProfile randomProfileWithPreset:nil iosVersion:nil];
        self.profile.spoofEnabled = NO;
    }

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                          target:self
                                                                                          action:@selector(closeModal)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Áp dụng"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(applyTapped)];

    self.modelNumberField = [self makeFieldPlaceholder:@"Kiểu máy (VD: MU793VN/A)"];
    self.serialField = [self makeFieldPlaceholder:@"Số Sê-ri"];
    self.imeiField = [self makeFieldPlaceholder:@"IMEI (15 số)"];
    self.meidField = [self makeFieldPlaceholder:@"MEID (14 ký tự)"];
    self.deviceNameField = [self makeFieldPlaceholder:@"Tên máy"];
    self.idfvField = [self makeFieldPlaceholder:@"IDFV UUID"];
    self.idfaField = [self makeFieldPlaceholder:@"IDFA UUID"];
    self.globalSystemSwitch = [[UISwitch alloc] init];
    self.globalSystemSwitch.on = self.profile.applyToGlobalSystem;
    [self syncFields];
}

- (UITextField *)makeFieldPlaceholder:(NSString *)ph {
    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 210, 32)];
    tf.placeholder = ph;
    tf.textAlignment = NSTextAlignmentRight;
    tf.font = [UIFont systemFontOfSize:14];
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.delegate = self;
    return tf;
}

- (void)syncFields {
    self.modelNumberField.text = self.profile.modelNumber;
    self.serialField.text = self.profile.serialNumber;
    self.imeiField.text = self.profile.imei;
    self.meidField.text = self.profile.meid;
    self.deviceNameField.text = self.profile.deviceName;
    self.idfvField.text = self.profile.idfv;
    self.idfaField.text = self.profile.idfa;
    self.globalSystemSwitch.on = self.profile.applyToGlobalSystem;
    [self.tableView reloadData];
}

- (void)closeModal {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)randomizeAll {
    self.profile = [TVDeviceProfile randomProfileWithPreset:nil iosVersion:nil];
    [self syncFields];
}

- (void)pickDeviceModel {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Chọn dòng iPhone"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (TVDevicePreset *preset in [TVDeviceProfile allDevicePresets]) {
        NSString *title = [NSString stringWithFormat:@"%@ (%@)", preset.marketingName, preset.hardwareMachine];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            self.profile.spoofEnabled = YES;
            self.profile.marketingName = preset.marketingName;
            self.profile.hardwareMachine = preset.hardwareMachine;
            self.profile.hardwareModel = preset.hardwareModel;
            self.profile.modelNumber = [TVDeviceProfile generateRandomModelNumberWithPrefix:preset.modelPrefix];
            [self syncFields];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, 160, 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)pickIOSVersion {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Chọn phiên bản iOS"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (TVIOSVersionPreset *v in [TVDeviceProfile allIOSVersionPresets]) {
        NSString *title = [NSString stringWithFormat:@"iOS %@ (Build %@)", v.systemVersion, v.buildVersion];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            self.profile.spoofEnabled = YES;
            self.profile.systemVersion = v.systemVersion;
            self.profile.buildVersion = v.buildVersion;
            [self syncFields];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, 200, 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)applyTapped {
    [self.view endEditing:YES];
    self.profile.spoofEnabled = YES;
    self.profile.applyToGlobalSystem = self.globalSystemSwitch.isOn;
    self.profile.modelNumber = self.modelNumberField.text ?: @"";
    self.profile.serialNumber = self.serialField.text ?: @"";
    self.profile.imei = self.imeiField.text ?: @"";
    self.profile.meid = self.meidField.text.length ? self.meidField.text : (self.profile.imei.length >= 14 ? [self.profile.imei substringToIndex:14] : self.profile.imei);
    self.profile.deviceName = self.deviceNameField.text.length ? self.deviceNameField.text : @"iPhone";
    self.profile.idfv = self.idfvField.text.length ? self.idfvField.text : [[NSUUID UUID] UUIDString];
    self.profile.idfa = self.idfaField.text.length ? self.idfaField.text : [[NSUUID UUID] UUIDString];

    NSError *err = nil;
    if ([TVBackupController applyDeviceProfile:self.profile toApp:self.targetApp error:&err]) {
        if (self.onProfileUpdated) self.onProfileUpdated();
        UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Đã đổi thiết bị"
                                                                    message:[NSString stringWithFormat:@"%@ sẽ dùng thông số %@ (iOS %@) khi mở lại.",
                                                                             self.targetApp.displayName,
                                                                             self.profile.marketingName,
                                                                             self.profile.systemVersion]
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [done addAction:[UIAlertAction actionWithTitle:@"Mở TikTok ngay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self dismissViewControllerAnimated:YES completion:^{
                [TVAppScanner launchAppWithBundleIdentifier:self.targetApp.bundleIdentifier];
            }];
        }]];
        [done addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            [self dismissViewControllerAnimated:YES completion:nil];
        }]];
        [self presentViewController:done animated:YES completion:nil];
    } else {
        UIAlertController *fail = [UIAlertController alertControllerWithTitle:@"Lỗi"
                                                                    message:err.localizedDescription ?: @"Không thể lưu thông số."
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [fail addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:fail animated:YES completion:nil];
    }
}

- (void)clearTapped {
    NSError *err = nil;
    if ([TVBackupController clearDeviceProfileForApp:self.targetApp error:&err]) {
        if (self.onProfileUpdated) self.onProfileUpdated();
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

#pragma mark - TableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 3;
    if (section == 2) return 7;
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"Tạo nhanh";
    if (section == 1) return @"Dòng máy & Hệ điều hành";
    if (section == 2) return @"Thông số phần cứng & định danh";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    if (indexPath.section == 0) {
        cell.textLabel.text = @"⚡ Random Full thông số mới";
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        return cell;
    }
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.textLabel.text = @"Dòng iPhone";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ (%@)", self.profile.marketingName, self.profile.hardwareMachine];
        } else if (indexPath.row == 1) {
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.textLabel.text = @"Phiên bản iOS";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ (%@)", self.profile.systemVersion, self.profile.buildVersion];
        } else {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"Áp dụng cả Safari & Giới thiệu";
            cell.accessoryView = self.globalSystemSwitch;
        }
        return cell;
    }
    if (indexPath.section == 2) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        NSArray *titles = @[@"Kiểu máy", @"Số Sê-ri", @"IMEI", @"MEID", @"Tên máy", @"IDFV", @"IDFA"];
        NSArray *fields = @[self.modelNumberField, self.serialField, self.imeiField, self.meidField, self.deviceNameField, self.idfvField, self.idfaField];
        cell.textLabel.text = titles[indexPath.row];
        cell.accessoryView = fields[indexPath.row];
        return cell;
    }
    cell.textLabel.text = @"Tắt Fake (Dùng lại máy gốc)";
    cell.textLabel.textColor = [UIColor systemRedColor];
    cell.textLabel.textAlignment = NSTextAlignmentCenter;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        [self randomizeAll];
    } else if (indexPath.section == 1) {
        if (indexPath.row == 0) [self pickDeviceModel];
        else if (indexPath.row == 1) [self pickIOSVersion];
    } else if (indexPath.section == 3) {
        [self clearTapped];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

@end
