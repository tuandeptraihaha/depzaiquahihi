#import "TVChannelsViewController.h"
#import "TVBackupController.h"
#import "../Shared/TVChannelModel.h"
#import "../Shared/TVMailTMClient.h"

@interface TVChannelsViewController ()

@property (nonatomic, strong) NSMutableArray<TVChannelModel *> *channels;
@property (nonatomic, strong) UITextField *codeField;
@property (nonatomic, strong) UILabel *codeHintLabel;

@end

@implementation TVChannelsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Quản lý Kênh TikTok";
    self.channels = [[TVBackupController loadChannels] mutableCopy];

    UIBarButtonItem *addBtn = [[UIBarButtonItem alloc] initWithTitle:@"+ Nhập"
                                                               style:UIBarButtonItemStyleDone
                                                              target:self
                                                              action:@selector(importTapped)];
    UIBarButtonItem *clearBtn = [[UIBarButtonItem alloc] initWithTitle:@"Xóa hết"
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self
                                                                action:@selector(clearAllTapped)];
    self.navigationItem.rightBarButtonItems = @[addBtn, clearBtn];

    [self buildHeaderCodeBox];
}

- (void)buildHeaderCodeBox {
    CGFloat w = [UIScreen mainScreen].bounds.size.width;
    UIView *hdr = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 92)];
    hdr.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 10, w - 32, 74)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    if (@available(iOS 13.0, *)) {
        card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        card.backgroundColor = [UIColor whiteColor];
    }
    card.layer.cornerRadius = 12;

    self.codeField = [[UITextField alloc] initWithFrame:CGRectMake(12, 10, card.bounds.size.width - 116, 34)];
    self.codeField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.codeField.placeholder = @"Mã mail.tm sẽ hiện ở đây";
    self.codeField.font = [UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightBold];
    self.codeField.borderStyle = UITextBorderStyleRoundedRect;
    [card addSubview:self.codeField];

    UIButton *copyCodeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    copyCodeBtn.frame = CGRectMake(card.bounds.size.width - 96, 10, 84, 34);
    copyCodeBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    copyCodeBtn.backgroundColor = [UIColor systemBlueColor];
    copyCodeBtn.layer.cornerRadius = 8;
    [copyCodeBtn setTitle:@"Copy Mã" forState:UIControlStateNormal];
    [copyCodeBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    copyCodeBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    [copyCodeBtn addTarget:self action:@selector(copyActiveCodeTapped) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:copyCodeBtn];

    self.codeHintLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 48, card.bounds.size.width - 24, 18)];
    self.codeHintLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.codeHintLabel.font = [UIFont systemFontOfSize:11];
    if (@available(iOS 13.0, *)) {
        self.codeHintLabel.textColor = [UIColor secondaryLabelColor];
    } else {
        self.codeHintLabel.textColor = [UIColor grayColor];
    }
    self.codeHintLabel.text = @"Định dạng nhập: id|pass|mail|passmail (hoặc cách bằng khoảng trắng)";
    [card addSubview:self.codeHintLabel];

    [hdr addSubview:card];
    self.tableView.tableHeaderView = hdr;
}

- (void)copyActiveCodeTapped {
    if (self.codeField.text.length == 0) {
        [self showToastAlert:@"Chưa có mã" message:@"Hãy bấm Lấy mã trên một kênh trước."];
        return;
    }
    [UIPasteboard generalPasteboard].string = self.codeField.text;
    [self showToastAlert:@"Đã copy mã" message:self.codeField.text];
}

- (void)saveChannelsList {
    [TVBackupController saveChannels:self.channels error:nil];
}

- (void)importTapped {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Nhập danh sách kênh"
                                                                message:@"Mỗi dòng theo dạng:\nid|pass|mail|passmail\nhoặc id pass mail passmail"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"id|pass|mail|passmail";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Dán Clipboard & Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
        [self appendBulkText:clip];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Thêm từ ô nhập" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self appendBulkText:ac.textFields.firstObject.text ?: @""];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)appendBulkText:(NSString *)rawText {
    NSArray<TVChannelModel *> *parsed = [TVChannelModel parseBulkText:rawText];
    if (parsed.count == 0) {
        [self showToastAlert:@"Không đọc được" message:@"Định dạng hợp lệ: id|pass|mail|passmail hoặc id pass mail passmail"];
        return;
    }
    [self.channels addObjectsFromArray:parsed];
    [self saveChannelsList];
    [self.tableView reloadData];
    [self showToastAlert:@"Đã thêm kênh" message:[NSString stringWithFormat:@"Đã thêm %lu kênh.", (unsigned long)parsed.count]];
}

- (void)clearAllTapped {
    if (self.channels.count == 0) return;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Xóa tất cả kênh?"
                                                                message:nil
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xóa hết" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self.channels removeAllObjects];
        [self saveChannelsList];
        [self.tableView reloadData];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)showToastAlert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, (NSInteger)self.channels.count);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.channels.count == 0 ? 64.0 : 94.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.channels.count == 0) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        empty.textLabel.text = @"Chưa có kênh nào (nhấn + Nhập để dán id|pass|mail|passmail)";
        empty.textLabel.numberOfLines = 2;
        empty.textLabel.textAlignment = NSTextAlignmentCenter;
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }

    static NSString *cid = @"TVAppChannelCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    for (UIView *sub in cell.contentView.subviews) {
        [sub removeFromSuperview];
    }

    TVChannelModel *ch = self.channels[indexPath.row];
    CGFloat w = tableView.bounds.size.width;

    UILabel *idLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, w - 32, 20)];
    idLbl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    idLbl.text = [NSString stringWithFormat:@"ID: %@", ch.tiktokID.length ? ch.tiktokID : @"-"];
    [cell.contentView addSubview:idLbl];

    UILabel *mailLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, 29, w - 32, 18)];
    mailLbl.font = [UIFont systemFontOfSize:12];
    if (@available(iOS 13.0, *)) {
        mailLbl.textColor = [UIColor secondaryLabelColor];
    } else {
        mailLbl.textColor = [UIColor grayColor];
    }
    mailLbl.text = ch.lastOTP.length > 0
        ? [NSString stringWithFormat:@"Mail: %@  •  Mã gần nhất: %@", ch.mail, ch.lastOTP]
        : [NSString stringWithFormat:@"Mail: %@", ch.mail.length ? ch.mail : @"-"];
    [cell.contentView addSubview:mailLbl];

    CGFloat btnW = floor((w - 32 - 18) / 4.0);
    NSArray *titles = @[@"Copy ID", @"Copy Pass", @"Copy Mail", @"Lấy mã"];
    for (NSInteger i = 0; i < 4; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.frame = CGRectMake(16 + i * (btnW + 6), 54, btnW, 30);
        btn.layer.cornerRadius = 7;
        btn.tag = indexPath.row * 10 + i;
        [btn setTitle:titles[i] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
        if (i == 3) {
            btn.backgroundColor = [UIColor systemTealColor];
            [btn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
        } else {
            btn.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.15];
        }
        [btn addTarget:self action:@selector(cellActionTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:btn];
    }
    return cell;
}

- (void)cellActionTapped:(UIButton *)sender {
    NSInteger row = sender.tag / 10;
    NSInteger act = sender.tag % 10;
    if (row < 0 || row >= (NSInteger)self.channels.count) return;
    TVChannelModel *ch = self.channels[row];

    if (act == 0) {
        [UIPasteboard generalPasteboard].string = ch.tiktokID ?: @"";
        self.codeHintLabel.text = [NSString stringWithFormat:@"Đã copy ID: %@", ch.tiktokID ?: @""];
    } else if (act == 1) {
        [UIPasteboard generalPasteboard].string = ch.tiktokPass ?: @"";
        self.codeHintLabel.text = [NSString stringWithFormat:@"Đã copy Pass của %@", ch.tiktokID ?: @""];
    } else if (act == 2) {
        [UIPasteboard generalPasteboard].string = ch.mail ?: @"";
        self.codeHintLabel.text = [NSString stringWithFormat:@"Đã copy Mail: %@", ch.mail ?: @""];
    } else if (act == 3) {
        self.codeHintLabel.text = [NSString stringWithFormat:@"Đang lấy mã mail.tm cho %@...", ch.mail];
        [TVMailTMClient fetchLatestCodeForEmail:ch.mail password:ch.mailPass completion:^(NSString *code, NSString *subject, NSString *preview, NSString *errorMsg) {
            if (code.length > 0) {
                ch.lastOTP = code;
                ch.lastMailSubject = subject;
                [self saveChannelsList];
                self.codeField.text = code;
                [UIPasteboard generalPasteboard].string = code;
                self.codeHintLabel.text = [NSString stringWithFormat:@"Đã copy mã %@ • %@", code, subject ?: ch.mail];
                [self.tableView reloadData];
            } else {
                self.codeHintLabel.text = errorMsg ?: @"Không lấy được mã";
                [self showToastAlert:@"Lỗi mail.tm" message:errorMsg ?: @"Không lấy được mã"];
            }
        }];
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.channels.count > 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.row < (NSInteger)self.channels.count) {
        [self.channels removeObjectAtIndex:indexPath.row];
        [self saveChannelsList];
        [self.tableView reloadData];
    }
}

@end
