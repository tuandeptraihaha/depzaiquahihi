#import "TVFloatingManager.h"
#import "../Shared/TVConstants.h"
#import "../Shared/TVAppModel.h"
#import "../Shared/TVBackupModel.h"
#import "../Shared/TVDeviceProfile.h"
#import "../Shared/TVChannelModel.h"
#import "../Shared/TVMailTMClient.h"
#import <spawn.h>
#import <sys/wait.h>
#import <unistd.h>
#import <objc/message.h>

extern char **environ;

@interface TVPassthroughWindow : UIWindow
@property (nonatomic, weak) UIView *floatingPill;
@property (nonatomic, weak) UIView *menuOverlay;
@end

@implementation TVPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (self.menuOverlay && !self.menuOverlay.hidden) {
        return hit;
    }
    if (hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}
@end

@interface TVFloatingManager () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>

@property (nonatomic, strong, nullable) TVPassthroughWindow *overlayWindow;
@property (nonatomic, strong) UIView *floatingPill;
@property (nonatomic, strong) UIView *menuContainer;
@property (nonatomic, strong) UIView *menuCard;
@property (nonatomic, weak, nullable) UIWindow *previousKeyWindow;

@property (nonatomic, strong) UILabel *appBadgeLabel;
@property (nonatomic, strong) UILabel *deviceSummaryLabel;
@property (nonatomic, strong) UISegmentedControl *tabControl;
@property (nonatomic, strong) UIView *contentContainer;

// Tab 0: Restore
@property (nonatomic, strong) UITableView *restoreTableView;
// Tab 1: Change Device
@property (nonatomic, strong) UIScrollView *deviceScrollView;
@property (nonatomic, strong) UIButton *modelPickerBtn;
@property (nonatomic, strong) UIButton *iosPickerBtn;
@property (nonatomic, strong) UITextField *modelNumField;
@property (nonatomic, strong) UITextField *serialField;
@property (nonatomic, strong) UITextField *imeiField;
@property (nonatomic, strong) UITextField *meidField;
@property (nonatomic, strong) UITextField *deviceNameField;
@property (nonatomic, strong) UISwitch *globalSpoofSwitch;
// Tab 2: Backup
@property (nonatomic, strong) UIScrollView *backupPaneView;
@property (nonatomic, strong) UITextField *backupNameField;
@property (nonatomic, strong) UISwitch *skipCacheSwitch;
@property (nonatomic, strong) UISwitch *autoChangeAfterBackupSwitch;
@property (nonatomic, strong) UILabel *backupDeviceNoteLabel;
// Tab 3: Kênh TikTok
@property (nonatomic, strong) UIView *channelsPaneView;
@property (nonatomic, strong) UITextField *channelCodeField;
@property (nonatomic, strong) UILabel *channelCodeHintLabel;
@property (nonatomic, strong) UITableView *channelsTableView;
@property (nonatomic, strong) UIView *channelImportOverlay;
@property (nonatomic, strong) UITextView *channelImportTextView;

@property (nonatomic, strong) UIView *busyOverlay;
@property (nonatomic, strong) UILabel *busyLabel;

@property (nonatomic, strong) NSArray<TVAppModel *> *apps;
@property (nonatomic, strong, nullable) TVAppModel *selectedApp;
@property (nonatomic, strong) NSArray<TVBackupModel *> *backups;
@property (nonatomic, strong) NSMutableArray<TVChannelModel *> *channels;
@property (nonatomic, strong) TVDeviceProfile *editingProfile;
@property (nonatomic, assign) NSInteger selectedPresetIndex;
@property (nonatomic, assign) NSInteger selectedIOSIndex;
@property (nonatomic, assign) BOOL installed;
@property (nonatomic, strong, nullable) NSDictionary *tweakActiveInfo;

@end

@implementation TVFloatingManager

+ (instancetype)sharedManager {
    static TVFloatingManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[TVFloatingManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _apps = @[];
        _backups = @[];
        _channels = [NSMutableArray array];
        _editingProfile = [TVDeviceProfile randomProfileWithPreset:nil iosVersion:nil];
    }
    return self;
}

#pragma mark - Helper Execution

- (nullable NSString *)findExecutableNamed:(NSString *)execName {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithObjects:
                                              [@"/var/jb/usr/libexec" stringByAppendingPathComponent:execName],
                                              [@"/usr/libexec" stringByAppendingPathComponent:execName],
                                              nil];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:kTVBundleContainerRoot error:nil];
    for (NSString *entry in items) {
        if ([entry hasPrefix:@".jbroot-"]) {
            [candidates insertObject:[[kTVBundleContainerRoot stringByAppendingPathComponent:entry]
                                      stringByAppendingPathComponent:[@"usr/libexec" stringByAppendingPathComponent:execName]]
                             atIndex:0];
        }
    }
    for (NSString *p in candidates) {
        if ([fm isExecutableFileAtPath:p]) return p;
    }
    return nil;
}

- (NSDictionary *)runTool:(NSString *)execName args:(NSArray<NSString *> *)args {
    NSString *helper = [self findExecutableNamed:execName];
    if (!helper) return @{@"ok": @NO, @"error": [NSString stringWithFormat:@"Không tìm thấy %@", execName]};

    int pipefd[2], errfd[2];
    if (pipe(pipefd) != 0) return @{@"ok": @NO, @"error": @"pipe failed"};
    if (pipe(errfd) != 0) {
        close(pipefd[0]);
        close(pipefd[1]);
        return @{@"ok": @NO, @"error": @"err pipe failed"};
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclose(&actions, pipefd[0]);
    posix_spawn_file_actions_addclose(&actions, errfd[0]);
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, errfd[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipefd[1]);
    posix_spawn_file_actions_addclose(&actions, errfd[1]);

    NSUInteger argc = args.count + 1;
    char **argv = calloc(argc + 1, sizeof(char *));
    argv[0] = strdup(helper.UTF8String);
    for (NSUInteger i = 0; i < args.count; i++) {
        argv[i + 1] = strdup(args[i].UTF8String);
    }
    argv[argc] = NULL;

    pid_t pid = 0;
    int rc = posix_spawn(&pid, helper.UTF8String, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(pipefd[1]);
    close(errfd[1]);
    for (NSUInteger i = 0; i < argc; i++) free(argv[i]);
    free(argv);

    if (rc != 0) {
        close(pipefd[0]);
        close(errfd[0]);
        return @{@"ok": @NO, @"error": [NSString stringWithFormat:@"spawn %@ error %d (%s)", execName, rc, strerror(rc)]};
    }

    NSMutableData *outData = [NSMutableData data];
    NSMutableData *errData = [NSMutableData data];
    char buf[4096];
    ssize_t n;
    while ((n = read(pipefd[0], buf, sizeof(buf))) > 0) {
        [outData appendBytes:buf length:(NSUInteger)n];
    }
    while ((n = read(errfd[0], buf, sizeof(buf))) > 0) {
        [errData appendBytes:buf length:(NSUInteger)n];
    }
    close(pipefd[0]);
    close(errfd[0]);

    int st = 0;
    waitpid(pid, &st, 0);

    if (outData.length > 0) {
        id json = [NSJSONSerialization JSONObjectWithData:outData options:0 error:nil];
        if ([json isKindOfClass:[NSDictionary class]]) return json;
    }
    NSString *errText = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
    if (errText.length > 0) {
        return @{@"ok": @NO, @"error": errText};
    }
    NSString *diag = WIFSIGNALED(st)
        ? [NSString stringWithFormat:@"%@ bị tín hiệu %d", execName, WTERMSIG(st)]
        : [NSString stringWithFormat:@"%@ lỗi (rc=%d, len=%lu)", execName, WEXITSTATUS(st), (unsigned long)outData.length];
    return @{@"ok": @NO, @"error": diag};
}

- (NSDictionary *)runHelper:(NSArray<NSString *> *)args {
    return [self runTool:@"tikvault-helper" args:args];
}

- (NSDictionary *)runKeychainCommand:(NSString *)cmd kcRequest:(id)kcRequest {
    if (![kcRequest isKindOfClass:[NSDictionary class]]) {
        return @{@"ok": @YES, @"count": @0};
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:kcRequest options:0 error:nil];
    if (!json) {
        return @{@"ok": @NO, @"error": @"Serialize kcRequest failed"};
    }
    NSString *b64 = [json base64EncodedStringWithOptions:0];
    return [self runTool:@"tikvault-kc" args:@[cmd, b64]];
}

- (void)launchBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return;
    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    if (wsClass && [wsClass respondsToSelector:@selector(defaultWorkspace)]) {
        id ws = [wsClass performSelector:@selector(defaultWorkspace)];
        SEL sel = @selector(openApplicationWithBundleID:);
        if (ws && [ws respondsToSelector:sel]) {
            BOOL (*fn)(id, SEL, NSString *) = (BOOL (*)(id, SEL, NSString *))objc_msgSend;
            fn(ws, sel, bundleID);
        }
    }
}

#pragma mark - Install Floating Window

- (void)installFloatingUI {
    if (self.installed) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self tryAttachWindowWithRetry:5];
    });
}

- (void)tryAttachWindowWithRetry:(NSInteger)retriesLeft {
    if (self.installed) return;

    TVPassthroughWindow *win = nil;
    if (@available(iOS 13.0, *)) {
        UIWindowScene *activeScene = nil;
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
                activeScene = (UIWindowScene *)s;
                break;
            }
        }
        if (!activeScene) {
            for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
                if ([s isKindOfClass:[UIWindowScene class]]) {
                    activeScene = (UIWindowScene *)s;
                    break;
                }
            }
        }
        if (!activeScene && retriesLeft > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self tryAttachWindowWithRetry:retriesLeft - 1];
            });
            return;
        }
        if (activeScene) {
            win = [[TVPassthroughWindow alloc] initWithWindowScene:activeScene];
        }
    }
    if (!win) {
        win = [[TVPassthroughWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    self.installed = YES;
    win.windowLevel = UIWindowLevelAlert + 500;
    win.backgroundColor = [UIColor clearColor];

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.backgroundColor = [UIColor clearColor];
    win.rootViewController = rootVC;
    self.overlayWindow = win;

    [self buildFloatingPillInView:rootVC.view];
    [self buildMenuOverlayInView:rootVC.view];
    win.floatingPill = self.floatingPill;
    win.menuOverlay = self.menuContainer;
    win.hidden = NO;
}

- (void)buildFloatingPillInView:(UIView *)parent {
    CGRect bounds = [UIScreen mainScreen].bounds;
    CGFloat w = 44.0, h = 50.0;
    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(bounds.size.width - w - 4, bounds.size.height * 0.42, w, h)];
    pill.backgroundColor = [[UIColor colorWithRed:0.08 green:0.10 blue:0.16 alpha:0.92] colorWithAlphaComponent:0.92];
    pill.layer.cornerRadius = 14.0;
    pill.layer.borderWidth = 1.5;
    pill.layer.borderColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.85].CGColor;
    pill.layer.shadowColor = [UIColor blackColor].CGColor;
    pill.layer.shadowOpacity = 0.35;
    pill.layer.shadowRadius = 6.0;
    pill.layer.shadowOffset = CGSizeMake(0, 3);

    UILabel *lbl = [[UILabel alloc] initWithFrame:pill.bounds];
    lbl.text = @"AT";
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.font = [UIFont systemFontOfSize:16 weight:UIFontWeightHeavy];
    lbl.textColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    [pill addSubview:lbl];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePillPan:)];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openMenu)];
    [pill addGestureRecognizer:pan];
    [pill addGestureRecognizer:tap];

    [parent addSubview:pill];
    self.floatingPill = pill;
}

- (void)handlePillPan:(UIPanGestureRecognizer *)pan {
    UIView *parent = self.floatingPill.superview;
    CGPoint delta = [pan translationInView:parent];
    [pan setTranslation:CGPointZero inView:parent];

    CGPoint center = self.floatingPill.center;
    center.x += delta.x;
    center.y += delta.y;

    CGRect bounds = parent.bounds;
    CGFloat halfW = self.floatingPill.bounds.size.width / 2.0;
    CGFloat halfH = self.floatingPill.bounds.size.height / 2.0;
    center.x = MAX(halfW + 2, MIN(bounds.size.width - halfW - 2, center.x));
    center.y = MAX(60 + halfH, MIN(bounds.size.height - 80 - halfH, center.y));
    self.floatingPill.center = center;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        // Snap cleanly to left or right edge
        CGFloat targetX = (center.x < bounds.size.width / 2.0) ? (halfW + 4) : (bounds.size.width - halfW - 4);
        [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self.floatingPill.center = CGPointMake(targetX, center.y);
        } completion:nil];
    }
}

#pragma mark - Floating Menu UI

- (void)buildMenuOverlayInView:(UIView *)parent {
    UIView *backdrop = [[UIView alloc] initWithFrame:parent.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.55];
    backdrop.hidden = YES;

    UITapGestureRecognizer *bgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleBackdropTap:)];
    bgTap.cancelsTouchesInView = NO;
    [backdrop addGestureRecognizer:bgTap];

    CGFloat cardW = MIN(350.0, parent.bounds.size.width - 28.0);
    CGFloat cardH = MIN(520.0, parent.bounds.size.height - 110.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((parent.bounds.size.width - cardW) / 2.0,
                                                            (parent.bounds.size.height - cardH) / 2.0,
                                                            cardW,
                                                            cardH)];
    card.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.15 alpha:0.98];
    card.layer.cornerRadius = 18.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    card.clipsToBounds = YES;
    [backdrop addSubview:card];

    // Header
    UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, 12, cardW - 64, 24)];
    titleLbl.text = @"AT - TEAM MASTER CHANGER IOS";
    titleLbl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    titleLbl.adjustsFontSizeToFitWidth = YES;
    titleLbl.minimumScaleFactor = 0.7;
    titleLbl.textColor = [UIColor whiteColor];
    [card addSubview:titleLbl];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(cardW - 44, 8, 34, 34);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    [closeBtn setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];
    [closeBtn addTarget:self action:@selector(closeMenu) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:closeBtn];

    // App selector badge + Device status
    self.appBadgeLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 40, cardW - 110, 22)];
    self.appBadgeLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.appBadgeLabel.textColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    self.appBadgeLabel.text = @"Đang tải app...";
    [card addSubview:self.appBadgeLabel];

    UIButton *switchAppBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    switchAppBtn.frame = CGRectMake(cardW - 92, 38, 76, 26);
    [switchAppBtn setTitle:@"Đổi App" forState:UIControlStateNormal];
    switchAppBtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    switchAppBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.1];
    switchAppBtn.layer.cornerRadius = 8;
    [switchAppBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [switchAppBtn addTarget:self action:@selector(cycleSelectedApp) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:switchAppBtn];

    self.deviceSummaryLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 65, cardW - 32, 18)];
    self.deviceSummaryLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    self.deviceSummaryLabel.adjustsFontSizeToFitWidth = YES;
    self.deviceSummaryLabel.minimumScaleFactor = 0.72;
    self.deviceSummaryLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    [card addSubview:self.deviceSummaryLabel];

    // 4 Tabs: Restore | Device | Backup | Kênh
    self.tabControl = [[UISegmentedControl alloc] initWithItems:@[@"Restore", @"Device", @"Backup", @"Kênh"]];
    self.tabControl.frame = CGRectMake(14, 90, cardW - 28, 32);
    self.tabControl.selectedSegmentIndex = 0;
    [self.tabControl addTarget:self action:@selector(tabChanged:) forControlEvents:UIControlEventValueChanged];
    [card addSubview:self.tabControl];

    CGFloat contentY = 132;
    self.contentContainer = [[UIView alloc] initWithFrame:CGRectMake(0, contentY, cardW, cardH - contentY)];
    [card addSubview:self.contentContainer];

    [self buildRestoreTabInFrame:self.contentContainer.bounds];
    [self buildDeviceTabInFrame:self.contentContainer.bounds];
    [self buildBackupTabInFrame:self.contentContainer.bounds];
    [self buildChannelsTabInFrame:self.contentContainer.bounds];
    [self buildChannelImportOverlayInCard:card];

    // Busy overlay
    self.busyOverlay = [[UIView alloc] initWithFrame:card.bounds];
    self.busyOverlay.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.72];
    self.busyOverlay.hidden = YES;
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    spin.center = CGPointMake(cardW / 2.0, cardH / 2.0 - 16);
    [spin startAnimating];
    self.busyLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, cardH / 2.0 + 16, cardW - 40, 44)];
    self.busyLabel.textColor = [UIColor whiteColor];
    self.busyLabel.textAlignment = NSTextAlignmentCenter;
    self.busyLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    self.busyLabel.numberOfLines = 2;
    [self.busyOverlay addSubview:spin];
    [self.busyOverlay addSubview:self.busyLabel];
    [card addSubview:self.busyOverlay];

    [parent addSubview:backdrop];
    self.menuContainer = backdrop;
    self.menuCard = card;
    [self showActiveTab:0];
}

- (void)buildRestoreTabInFrame:(CGRect)frame {
    self.restoreTableView = [[UITableView alloc] initWithFrame:frame style:UITableViewStylePlain];
    self.restoreTableView.backgroundColor = [UIColor clearColor];
    self.restoreTableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.1];
    self.restoreTableView.dataSource = self;
    self.restoreTableView.delegate = self;
    [self.contentContainer addSubview:self.restoreTableView];
}

- (UITextField *)makeFieldWithFrame:(CGRect)frame placeholder:(NSString *)ph {
    UITextField *tf = [[UITextField alloc] initWithFrame:frame];
    tf.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    tf.textColor = [UIColor whiteColor];
    tf.font = [UIFont systemFontOfSize:13];
    tf.layer.cornerRadius = 8;
    tf.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 10)];
    tf.leftViewMode = UITextFieldViewModeAlways;
    tf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:ph
                                                               attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:0.55 alpha:1.0]}];
    tf.delegate = self;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    return tf;
}

- (void)buildDeviceTabInFrame:(CGRect)frame {
    UIScrollView *sv = [[UIScrollView alloc] initWithFrame:frame];
    CGFloat w = frame.size.width;
    CGFloat y = 8;

    UIButton *randAllBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    randAllBtn.frame = CGRectMake(14, y, w - 28, 36);
    randAllBtn.backgroundColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.18];
    randAllBtn.layer.cornerRadius = 10;
    randAllBtn.layer.borderWidth = 1;
    randAllBtn.layer.borderColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.6].CGColor;
    [randAllBtn setTitle:@"⚡ Random Full Thiết Bị (Đổi tất cả)" forState:UIControlStateNormal];
    [randAllBtn setTitleColor:[UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0] forState:UIControlStateNormal];
    randAllBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    [randAllBtn addTarget:self action:@selector(randomizeFullDevice) forControlEvents:UIControlEventTouchUpInside];
    [sv addSubview:randAllBtn];
    y += 44;

    // Model picker button
    self.modelPickerBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.modelPickerBtn.frame = CGRectMake(14, y, w - 28, 36);
    self.modelPickerBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.modelPickerBtn.layer.cornerRadius = 8;
    self.modelPickerBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    self.modelPickerBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
    [self.modelPickerBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.modelPickerBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    [self.modelPickerBtn addTarget:self action:@selector(cycleDeviceModel) forControlEvents:UIControlEventTouchUpInside];
    [sv addSubview:self.modelPickerBtn];
    y += 42;

    // iOS Version picker button
    self.iosPickerBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.iosPickerBtn.frame = CGRectMake(14, y, w - 28, 36);
    self.iosPickerBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.iosPickerBtn.layer.cornerRadius = 8;
    self.iosPickerBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    self.iosPickerBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
    [self.iosPickerBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.iosPickerBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    [self.iosPickerBtn addTarget:self action:@selector(cycleIOSVersion) forControlEvents:UIControlEventTouchUpInside];
    [sv addSubview:self.iosPickerBtn];
    y += 44;

    // Model Number + Random
    self.modelNumField = [self makeFieldWithFrame:CGRectMake(14, y, w - 72, 34) placeholder:@"Kiểu máy (VD: MU793VN/A)"];
    UIButton *rModel = [self makeMiniRandomBtnFrame:CGRectMake(w - 52, y, 38, 34) action:@selector(randomModelNum)];
    [sv addSubview:self.modelNumField];
    [sv addSubview:rModel];
    y += 40;

    // Serial Number + Random
    self.serialField = [self makeFieldWithFrame:CGRectMake(14, y, w - 72, 34) placeholder:@"Số Sê-ri (Serial Number)"];
    UIButton *rSerial = [self makeMiniRandomBtnFrame:CGRectMake(w - 52, y, 38, 34) action:@selector(randomSerial)];
    [sv addSubview:self.serialField];
    [sv addSubview:rSerial];
    y += 40;

    // IMEI + Random
    self.imeiField = [self makeFieldWithFrame:CGRectMake(14, y, w - 72, 34) placeholder:@"IMEI (15 số)"];
    UIButton *rIMEI = [self makeMiniRandomBtnFrame:CGRectMake(w - 52, y, 38, 34) action:@selector(randomIMEI)];
    [sv addSubview:self.imeiField];
    [sv addSubview:rIMEI];
    y += 40;

    // MEID
    self.meidField = [self makeFieldWithFrame:CGRectMake(14, y, w - 28, 34) placeholder:@"MEID (14 ký tự)"];
    [sv addSubview:self.meidField];
    y += 40;

    // Device Name
    self.deviceNameField = [self makeFieldWithFrame:CGRectMake(14, y, w - 28, 34) placeholder:@"Tên thiết bị (VD: iPhone)"];
    [sv addSubview:self.deviceNameField];
    y += 40;

    // Global Safari + Settings About toggle
    UILabel *gLbl = [[UILabel alloc] initWithFrame:CGRectMake(14, y + 4, w - 85, 24)];
    gLbl.text = @"Đổi cả Safari & Cài đặt (Giới thiệu)";
    gLbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    gLbl.textColor = [UIColor whiteColor];
    [sv addSubview:gLbl];
    self.globalSpoofSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(w - 65, y, 51, 31)];
    self.globalSpoofSwitch.on = YES;
    [sv addSubview:self.globalSpoofSwitch];
    y += 40;

    UIButton *applyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    applyBtn.frame = CGRectMake(14, y, w - 28, 40);
    applyBtn.backgroundColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    applyBtn.layer.cornerRadius = 10;
    [applyBtn setTitle:@"Áp dụng Device & Xóa sạch TikTok + Safari" forState:UIControlStateNormal];
    [applyBtn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    applyBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    [applyBtn addTarget:self action:@selector(applyEditedDevice) forControlEvents:UIControlEventTouchUpInside];
    [sv addSubview:applyBtn];
    y += 46;

    UIButton *resetRealBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    resetRealBtn.frame = CGRectMake(14, y, w - 28, 34);
    [resetRealBtn setTitle:@"Tắt Fake (Dùng lại thông số máy gốc)" forState:UIControlStateNormal];
    [resetRealBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.35 blue:0.42 alpha:1.0] forState:UIControlStateNormal];
    resetRealBtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    [resetRealBtn addTarget:self action:@selector(clearSpoofDevice) forControlEvents:UIControlEventTouchUpInside];
    [sv addSubview:resetRealBtn];
    y += 44;

    sv.contentSize = CGSizeMake(w, y);
    [self.contentContainer addSubview:sv];
    self.deviceScrollView = sv;
    [self syncDeviceFieldsFromProfile];
}

- (UIButton *)makeMiniRandomBtnFrame:(CGRect)frame action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = frame;
    b.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.1];
    b.layer.cornerRadius = 8;
    [b setTitle:@"↻" forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)buildBackupTabInFrame:(CGRect)frame {
    UIScrollView *v = [[UIScrollView alloc] initWithFrame:frame];
    v.alwaysBounceVertical = YES;
    CGFloat w = frame.size.width;

    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, w - 28, 20)];
    lbl.text = @"Tên bản Backup (kèm dữ liệu + device hiện tại):";
    lbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    lbl.textColor = [UIColor colorWithWhite:0.8 alpha:1.0];
    [v addSubview:lbl];

    self.backupNameField = [self makeFieldWithFrame:CGRectMake(14, 36, w - 28, 40) placeholder:@"Ví dụ: @acc_tiktok_01"];
    [v addSubview:self.backupNameField];

    UILabel *cacheLbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 90, w - 85, 24)];
    cacheLbl.text = @"Bỏ qua Cache (Nhẹ & Nhanh)";
    cacheLbl.font = [UIFont systemFontOfSize:13];
    cacheLbl.textColor = [UIColor whiteColor];
    [v addSubview:cacheLbl];

    self.skipCacheSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(w - 65, 86, 51, 31)];
    self.skipCacheSwitch.on = YES;
    [v addSubview:self.skipCacheSwitch];

    UILabel *autoChgLbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 126, w - 85, 24)];
    autoChgLbl.text = @"Tự động Change máy mới sau Backup";
    autoChgLbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    autoChgLbl.textColor = [UIColor colorWithRed:0.30 green:0.95 blue:0.65 alpha:1.0];
    autoChgLbl.adjustsFontSizeToFitWidth = YES;
    autoChgLbl.minimumScaleFactor = 0.8;
    [v addSubview:autoChgLbl];

    self.autoChangeAfterBackupSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(w - 65, 122, 51, 31)];
    self.autoChangeAfterBackupSwitch.onTintColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    self.autoChangeAfterBackupSwitch.on = [TVDeviceProfile autoChangeAfterBackupEnabled];
    [self.autoChangeAfterBackupSwitch addTarget:self action:@selector(autoChangeSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [v addSubview:self.autoChangeAfterBackupSwitch];

    self.backupDeviceNoteLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, 160, w - 28, 42)];
    self.backupDeviceNoteLabel.font = [UIFont systemFontOfSize:12];
    self.backupDeviceNoteLabel.textColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.9];
    self.backupDeviceNoteLabel.numberOfLines = 2;
    [v addSubview:self.backupDeviceNoteLabel];

    UIButton *backupBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    backupBtn.frame = CGRectMake(14, 210, w - 28, 44);
    backupBtn.backgroundColor = [UIColor colorWithRed:0.99 green:0.17 blue:0.33 alpha:1.0];
    backupBtn.layer.cornerRadius = 12;
    [backupBtn setTitle:@"💾 Backup Phone & Dữ Liệu Ngay" forState:UIControlStateNormal];
    [backupBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    backupBtn.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    [backupBtn addTarget:self action:@selector(performQuickBackup) forControlEvents:UIControlEventTouchUpInside];
    [v addSubview:backupBtn];

    UIButton *wipeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    wipeBtn.frame = CGRectMake(14, 264, w - 28, 36);
    wipeBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    wipeBtn.layer.cornerRadius = 10;
    [wipeBtn setTitle:@"🗑 Xóa trắng TikTok (Wipe để login acc mới)" forState:UIControlStateNormal];
    [wipeBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.45 blue:0.45 alpha:1.0] forState:UIControlStateNormal];
    wipeBtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    [wipeBtn addTarget:self action:@selector(performQuickWipe) forControlEvents:UIControlEventTouchUpInside];
    [v addSubview:wipeBtn];

    UIButton *safariBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    safariBtn.frame = CGRectMake(14, 308, w - 28, 34);
    safariBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    safariBtn.layer.cornerRadius = 10;
    [safariBtn setTitle:@"🌐 Xóa Cookie & WebKit Safari" forState:UIControlStateNormal];
    [safariBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.75 blue:0.25 alpha:1.0] forState:UIControlStateNormal];
    safariBtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    [safariBtn addTarget:self action:@selector(performClearSafari) forControlEvents:UIControlEventTouchUpInside];
    [v addSubview:safariBtn];

    v.contentSize = CGSizeMake(w, 354);
    [self.contentContainer addSubview:v];
    self.backupPaneView = v;
}

- (void)buildChannelsTabInFrame:(CGRect)frame {
    UIView *v = [[UIView alloc] initWithFrame:frame];
    CGFloat w = frame.size.width;
    CGFloat h = frame.size.height;

    UIButton *importBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    importBtn.frame = CGRectMake(14, 4, w - 184, 32);
    importBtn.backgroundColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.20];
    importBtn.layer.cornerRadius = 8;
    [importBtn setTitle:@"+ Nhập Kênh" forState:UIControlStateNormal];
    [importBtn setTitleColor:[UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0] forState:UIControlStateNormal];
    importBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
    importBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    [importBtn addTarget:self action:@selector(openChannelImportOverlay) forControlEvents:UIControlEventTouchUpInside];
    [v addSubview:importBtn];

    UIButton *newMailBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    newMailBtn.frame = CGRectMake(w - 164, 4, 78, 32);
    newMailBtn.backgroundColor = [UIColor colorWithRed:0.20 green:0.70 blue:1.0 alpha:0.22];
    newMailBtn.layer.cornerRadius = 8;
    [newMailBtn setTitle:@"+ Mail.tm" forState:UIControlStateNormal];
    [newMailBtn setTitleColor:[UIColor colorWithRed:0.45 green:0.85 blue:1.0 alpha:1.0] forState:UIControlStateNormal];
    newMailBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
    [newMailBtn addTarget:self action:@selector(createFreshMailTMChannel) forControlEvents:UIControlEventTouchUpInside];
    [v addSubview:newMailBtn];

    UIButton *clearAllBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    clearAllBtn.frame = CGRectMake(w - 80, 4, 66, 32);
    clearAllBtn.backgroundColor = [UIColor colorWithRed:1.0 green:0.25 blue:0.35 alpha:0.18];
    clearAllBtn.layer.cornerRadius = 8;
    [clearAllBtn setTitle:@"Xóa hết" forState:UIControlStateNormal];
    [clearAllBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.45 blue:0.48 alpha:1.0] forState:UIControlStateNormal];
    clearAllBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    [clearAllBtn addTarget:self action:@selector(clearAllChannels) forControlEvents:UIControlEventTouchUpInside];
    [v addSubview:clearAllBtn];

    // Dedicated OTP Code + Copy Code box (mail.tm)
    UIView *codeBox = [[UIView alloc] initWithFrame:CGRectMake(14, 42, w - 28, 56)];
    codeBox.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
    codeBox.layer.cornerRadius = 10;
    codeBox.layer.borderWidth = 1.0;
    codeBox.layer.borderColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.45].CGColor;

    self.channelCodeField = [self makeFieldWithFrame:CGRectMake(8, 6, codeBox.bounds.size.width - 94, 28) placeholder:@"Mã mail.tm hiện tại..."];
    self.channelCodeField.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightBold];
    self.channelCodeField.textColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    [codeBox addSubview:self.channelCodeField];

    UIButton *copyCodeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    copyCodeBtn.frame = CGRectMake(codeBox.bounds.size.width - 80, 6, 72, 28);
    copyCodeBtn.backgroundColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    copyCodeBtn.layer.cornerRadius = 7;
    [copyCodeBtn setTitle:@"Copy Mã" forState:UIControlStateNormal];
    [copyCodeBtn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    copyCodeBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
    [copyCodeBtn addTarget:self action:@selector(copyActiveChannelCode) forControlEvents:UIControlEventTouchUpInside];
    [codeBox addSubview:copyCodeBtn];

    self.channelCodeHintLabel = [[UILabel alloc] initWithFrame:CGRectMake(8, 37, codeBox.bounds.size.width - 16, 15)];
    self.channelCodeHintLabel.font = [UIFont systemFontOfSize:10.5];
    self.channelCodeHintLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    self.channelCodeHintLabel.text = @"Bấm Lấy mã trên kênh để nhận OTP từ mail.tm";
    [codeBox addSubview:self.channelCodeHintLabel];
    [v addSubview:codeBox];

    self.channelsTableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 104, w, h - 104) style:UITableViewStylePlain];
    self.channelsTableView.backgroundColor = [UIColor clearColor];
    self.channelsTableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.1];
    self.channelsTableView.dataSource = self;
    self.channelsTableView.delegate = self;
    [v addSubview:self.channelsTableView];

    [self.contentContainer addSubview:v];
    self.channelsPaneView = v;
}

- (void)buildChannelImportOverlayInCard:(UIView *)card {
    UIView *ov = [[UIView alloc] initWithFrame:card.bounds];
    ov.backgroundColor = [[UIColor colorWithRed:0.07 green:0.08 blue:0.12 alpha:1.0] colorWithAlphaComponent:0.98];
    ov.hidden = YES;
    CGFloat w = card.bounds.size.width;
    CGFloat h = card.bounds.size.height;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, 14, w - 28, 22)];
    title.text = @"Nhập list kênh (1 dòng / kênh)";
    title.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    title.textColor = [UIColor whiteColor];
    [ov addSubview:title];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(14, 38, w - 28, 30)];
    sub.text = @"Định dạng: id|pass|mail|passmail\nhoặc id pass mail passmail";
    sub.numberOfLines = 2;
    sub.font = [UIFont systemFontOfSize:11];
    sub.textColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.9];
    [ov addSubview:sub];

    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(14, 74, w - 28, h - 134)];
    tv.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    tv.textColor = [UIColor whiteColor];
    tv.font = [UIFont systemFontOfSize:12];
    tv.layer.cornerRadius = 10;
    tv.autocorrectionType = UITextAutocorrectionTypeNo;
    tv.autocapitalizationType = UITextAutocapitalizationTypeNone;
    [ov addSubview:tv];
    self.channelImportTextView = tv;

    CGFloat btnY = h - 48;
    CGFloat bw = floor((w - 40) / 3.0);

    UIButton *pasteBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    pasteBtn.frame = CGRectMake(14, btnY, bw, 36);
    pasteBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    pasteBtn.layer.cornerRadius = 8;
    [pasteBtn setTitle:@"Dán" forState:UIControlStateNormal];
    [pasteBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    pasteBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [pasteBtn addTarget:self action:@selector(pasteIntoImportBox) forControlEvents:UIControlEventTouchUpInside];
    [ov addSubview:pasteBtn];

    UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    saveBtn.frame = CGRectMake(20 + bw, btnY, bw, 36);
    saveBtn.backgroundColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    saveBtn.layer.cornerRadius = 8;
    [saveBtn setTitle:@"Lưu List" forState:UIControlStateNormal];
    [saveBtn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    saveBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    [saveBtn addTarget:self action:@selector(confirmChannelImport) forControlEvents:UIControlEventTouchUpInside];
    [ov addSubview:saveBtn];

    UIButton *cancelBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    cancelBtn.frame = CGRectMake(26 + bw * 2, btnY, bw, 36);
    cancelBtn.backgroundColor = [UIColor colorWithRed:1.0 green:0.25 blue:0.35 alpha:0.22];
    cancelBtn.layer.cornerRadius = 8;
    [cancelBtn setTitle:@"Đóng" forState:UIControlStateNormal];
    [cancelBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.45 blue:0.48 alpha:1.0] forState:UIControlStateNormal];
    cancelBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [cancelBtn addTarget:self action:@selector(closeChannelImportOverlay) forControlEvents:UIControlEventTouchUpInside];
    [ov addSubview:cancelBtn];

    [card addSubview:ov];
    self.channelImportOverlay = ov;
}

#pragma mark - Menu Lifecycle & State

- (void)openMenu {
    self.previousKeyWindow = [UIApplication sharedApplication].keyWindow;
    [self.overlayWindow makeKeyAndVisible];
    self.menuContainer.hidden = NO;
    self.floatingPill.hidden = YES;
    [self reloadMenuData];
}

- (void)closeMenu {
    [self.overlayWindow endEditing:YES];
    self.channelImportOverlay.hidden = YES;
    self.menuContainer.hidden = YES;
    self.floatingPill.hidden = NO;
    [self.overlayWindow resignKeyWindow];
    if (self.previousKeyWindow) {
        [self.previousKeyWindow makeKeyWindow];
    }
}

- (void)handleBackdropTap:(UITapGestureRecognizer *)tap {
    CGPoint pt = [tap locationInView:self.menuContainer];
    if (!CGRectContainsPoint(self.menuCard.frame, pt)) {
        [self closeMenu];
    } else {
        [self.menuCard endEditing:YES];
    }
}

- (void)commitFieldsToEditingProfile {
    if (!self.modelNumField) return;
    self.editingProfile.applyToGlobalSystem = self.globalSpoofSwitch.isOn;
    if (self.modelNumField.text.length > 0) self.editingProfile.modelNumber = self.modelNumField.text;
    if (self.serialField.text.length > 0) self.editingProfile.serialNumber = self.serialField.text;
    if (self.imeiField.text.length > 0) self.editingProfile.imei = self.imeiField.text;
    if (self.meidField.text.length > 0) self.editingProfile.meid = self.meidField.text;
    if (self.deviceNameField.text.length > 0) self.editingProfile.deviceName = self.deviceNameField.text;
}

- (void)tabChanged:(UISegmentedControl *)seg {
    [self.menuCard endEditing:YES];
    [self commitFieldsToEditingProfile];
    [self updateHeaderAndFields];
    [self showActiveTab:seg.selectedSegmentIndex];
}

- (void)showActiveTab:(NSInteger)idx {
    self.restoreTableView.hidden = (idx != 0);
    self.deviceScrollView.hidden = (idx != 1);
    self.backupPaneView.hidden = (idx != 2);
    self.channelsPaneView.hidden = (idx != 3);
}

- (void)setBusy:(BOOL)busy text:(nullable NSString *)text {
    self.busyLabel.text = text ?: @"Đang xử lý...";
    self.busyOverlay.hidden = !busy;
}

- (void)showToast:(NSString *)msg {
    CGFloat maxW = self.menuCard.bounds.size.width - 32.0;
    UIView *box = [[UIView alloc] initWithFrame:CGRectZero];
    box.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.92];
    box.layer.cornerRadius = 10;
    box.layer.borderWidth = 1.0;
    box.layer.borderColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.5].CGColor;
    box.clipsToBounds = YES;

    UILabel *toast = [[UILabel alloc] initWithFrame:CGRectZero];
    toast.textColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    toast.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.numberOfLines = 0;
    toast.text = msg;

    CGSize fit = [toast sizeThatFits:CGSizeMake(maxW - 24.0, 220.0)];
    CGFloat boxH = MAX(38.0, fit.height + 16.0);
    box.frame = CGRectMake(16.0, self.menuCard.bounds.size.height - boxH - 14.0, maxW, boxH);
    toast.frame = CGRectMake(12.0, 8.0, maxW - 24.0, boxH - 16.0);
    [box addSubview:toast];
    [self.menuCard addSubview:box];
    NSTimeInterval dur = msg.length > 60 ? 3.8 : 2.4;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(dur * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [box removeFromSuperview];
    });
}

- (void)showErrorPopup:(NSString *)title message:(NSString *)msg {
    UIViewController *vc = self.overlayWindow.rootViewController;
    if (vc) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleDefault handler:nil]];
        [vc presentViewController:ac animated:YES completion:nil];
    } else {
        [self showToast:msg];
    }
}

- (void)reloadMenuData {
    [self setBusy:YES text:@"Đang tải danh sách app & backup..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDictionary *scanRes = [self runHelper:@[@"scan"]];
        NSMutableArray<TVAppModel *> *tikApps = [NSMutableArray array];
        if ([scanRes[@"ok"] boolValue] && [scanRes[@"apps"] isKindOfClass:[NSArray class]]) {
            for (NSDictionary *d in scanRes[@"apps"]) {
                TVAppModel *m = [TVAppModel fromDictionary:d];
                if (m && m.isTikTokVariant) [tikApps addObject:m];
            }
            if (tikApps.count == 0) {
                for (NSDictionary *d in scanRes[@"apps"]) {
                    TVAppModel *m = [TVAppModel fromDictionary:d];
                    if (m) [tikApps addObject:m];
                }
            }
        }

        NSString *savedBid = nil;
        NSData *selData = [NSData dataWithContentsOfFile:kTVSelectedBundlePrefFile];
        if (selData) {
            NSDictionary *selJson = [NSJSONSerialization JSONObjectWithData:selData options:0 error:nil];
            savedBid = selJson[@"bundleIdentifier"];
        }

        TVAppModel *chosen = nil;
        for (TVAppModel *a in tikApps) {
            if ([a.bundleIdentifier isEqualToString:self.selectedApp.bundleIdentifier ?: savedBid]) {
                chosen = a;
                break;
            }
        }
        if (!chosen) chosen = tikApps.firstObject;

        NSMutableArray<TVBackupModel *> *bakList = [NSMutableArray array];
        NSDictionary *bakRes = [self runHelper:@[@"list-backups", chosen.bundleIdentifier ?: @""]];
        if ([bakRes[@"ok"] boolValue] && [bakRes[@"backups"] isKindOfClass:[NSArray class]]) {
            for (NSDictionary *bd in bakRes[@"backups"]) {
                TVBackupModel *bm = [TVBackupModel fromDictionary:bd directoryPath:[kTVBackupsRootDir stringByAppendingPathComponent:bd[@"backupID"] ?: @""]];
                if (bm) [bakList addObject:bm];
            }
        }

        TVDeviceProfile *activeDev = nil;
        NSDictionary *tweakActive = nil;
        if (chosen.dataContainerPath.length > 0) {
            NSDictionary *devRes = [self runHelper:@[@"get-device", chosen.dataContainerPath]];
            if ([devRes[@"ok"] boolValue] && [devRes[@"profile"] isKindOfClass:[NSDictionary class]]) {
                activeDev = [TVDeviceProfile fromDictionary:devRes[@"profile"]];
            }
            if ([devRes[@"tweakActive"] isKindOfClass:[NSDictionary class]]) {
                tweakActive = devRes[@"tweakActive"];
            }
        }

        NSMutableArray<TVChannelModel *> *chanList = [NSMutableArray array];
        NSDictionary *chanRes = [self runHelper:@[@"get-channels"]];
        if ([chanRes[@"ok"] boolValue] && [chanRes[@"channels"] isKindOfClass:[NSArray class]]) {
            for (NSDictionary *cd in chanRes[@"channels"]) {
                TVChannelModel *cm = [TVChannelModel fromDictionary:cd];
                if (cm) [chanList addObject:cm];
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO text:nil];
            self.apps = tikApps;
            self.selectedApp = chosen;
            self.backups = bakList;
            self.channels = chanList;
            self.tweakActiveInfo = tweakActive;
            if (activeDev) {
                self.editingProfile = activeDev;
            } else {
                self.editingProfile.spoofEnabled = NO;
            }
            [self updateHeaderAndFields];
            [self.restoreTableView reloadData];
            [self.channelsTableView reloadData];
        });
    });
}

- (void)updateHeaderAndFields {
    if (self.selectedApp) {
        self.appBadgeLabel.text = [NSString stringWithFormat:@"%@ (%@)", self.selectedApp.displayName, self.selectedApp.bundleIdentifier];
    } else {
        self.appBadgeLabel.text = @"Không tìm thấy app TikTok";
    }
    NSString *baseSummary = [self.editingProfile shortSummary];
    if (self.editingProfile.spoofEnabled) {
        if (self.tweakActiveInfo && [self.tweakActiveInfo[@"spoofActive"] boolValue]) {
            self.deviceSummaryLabel.text = [NSString stringWithFormat:@"✅ Tweak ON • %@", baseSummary];
            self.deviceSummaryLabel.textColor = [UIColor colorWithRed:0.30 green:0.95 blue:0.65 alpha:1.0];
        } else if (self.tweakActiveInfo && [self.tweakActiveInfo[@"loaded"] boolValue]) {
            self.deviceSummaryLabel.text = [NSString stringWithFormat:@"⚠️ Chưa Áp dụng • %@", baseSummary];
            self.deviceSummaryLabel.textColor = [UIColor colorWithRed:1.0 green:0.75 blue:0.25 alpha:1.0];
        } else {
            self.deviceSummaryLabel.text = [NSString stringWithFormat:@"❌ Chưa inject TikTok • %@", baseSummary];
            self.deviceSummaryLabel.textColor = [UIColor colorWithRed:1.0 green:0.45 blue:0.45 alpha:1.0];
        }
    } else {
        self.deviceSummaryLabel.text = baseSummary;
        self.deviceSummaryLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    }
    self.backupDeviceNoteLabel.text = [NSString stringWithFormat:@"Device sẽ lưu kèm: %@", [self.editingProfile shortSummary]];
    self.autoChangeAfterBackupSwitch.on = [TVDeviceProfile autoChangeAfterBackupEnabled];
    [self syncDeviceFieldsFromProfile];
}

- (void)cycleSelectedApp {
    if (self.apps.count <= 1) return;
    NSUInteger idx = [self.apps indexOfObjectPassingTest:^BOOL(TVAppModel *obj, NSUInteger i, BOOL *stop) {
        return [obj.bundleIdentifier isEqualToString:self.selectedApp.bundleIdentifier];
    }];
    NSUInteger next = (idx == NSNotFound) ? 0 : ((idx + 1) % self.apps.count);
    self.selectedApp = self.apps[next];
    [self reloadMenuData];
}

#pragma mark - Device Editor Actions

- (void)syncDeviceFieldsFromProfile {
    [self.modelPickerBtn setTitle:[NSString stringWithFormat:@"📱 Dòng máy: %@ (%@)  ▾",
                                   self.editingProfile.marketingName.length ? self.editingProfile.marketingName : @"Chọn dòng iPhone",
                                   self.editingProfile.hardwareMachine]
                         forState:UIControlStateNormal];
    [self.iosPickerBtn setTitle:[NSString stringWithFormat:@"⚙️ iOS: %@ (%@)  ▾",
                                 self.editingProfile.systemVersion,
                                 self.editingProfile.buildVersion]
                       forState:UIControlStateNormal];
    self.modelNumField.text = self.editingProfile.modelNumber;
    self.serialField.text = self.editingProfile.serialNumber;
    self.imeiField.text = self.editingProfile.imei;
    self.meidField.text = self.editingProfile.meid;
    self.deviceNameField.text = self.editingProfile.deviceName;
    self.globalSpoofSwitch.on = self.editingProfile.applyToGlobalSystem;
}

- (void)randomizeFullDevice {
    NSString *prevMachine = self.editingProfile.hardwareMachine;
    NSMutableArray<NSDictionary *> *fallbackRecords = [NSMutableArray array];
    for (TVBackupModel *b in self.backups) {
        if (b.deviceProfile) [fallbackRecords addObject:[b.deviceProfile toDictionary]];
    }
    if (self.editingProfile) [fallbackRecords addObject:[self.editingProfile toDictionary]];

    [self setBusy:YES text:@"Đang tạo thông số mới không trùng..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSArray<NSString *> *args = prevMachine.length > 0 ? @[@"unique-device", prevMachine] : @[@"unique-device"];
        NSDictionary *res = [self runHelper:args];
        TVDeviceProfile *nextProf = ([res[@"ok"] boolValue] && [res[@"profile"] isKindOfClass:[NSDictionary class]])
            ? [TVDeviceProfile fromDictionary:res[@"profile"]]
            : nil;
        if (!nextProf) {
            nextProf = [TVDeviceProfile uniqueRandomProfileAvoidingRecords:fallbackRecords previousMachine:prevMachine];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO text:nil];
            self.editingProfile = nextProf;
            NSArray<TVDevicePreset *> *devices = [TVDeviceProfile allDevicePresets];
            NSArray<TVIOSVersionPreset *> *versions = [TVDeviceProfile allIOSVersionPresets];
            for (NSUInteger i = 0; i < devices.count; i++) {
                if ([devices[i].hardwareMachine isEqualToString:nextProf.hardwareMachine]) {
                    self.selectedPresetIndex = (NSInteger)i;
                    break;
                }
            }
            for (NSUInteger i = 0; i < versions.count; i++) {
                if ([versions[i].systemVersion isEqualToString:nextProf.systemVersion]) {
                    self.selectedIOSIndex = (NSInteger)i;
                    break;
                }
            }
            [self updateHeaderAndFields];
            [self showToast:@"Đã random thông số mới (không trùng)! Bấm Áp dụng để lưu."];
        });
    });
}

- (void)cycleDeviceModel {
    NSArray<TVDevicePreset *> *devices = [TVDeviceProfile allDevicePresets];
    self.selectedPresetIndex = (self.selectedPresetIndex + 1) % (NSInteger)devices.count;
    TVDevicePreset *p = devices[self.selectedPresetIndex];
    self.editingProfile.spoofEnabled = YES;
    self.editingProfile.marketingName = p.marketingName;
    self.editingProfile.hardwareMachine = p.hardwareMachine;
    self.editingProfile.hardwareModel = p.hardwareModel;
    self.editingProfile.modelNumber = [TVDeviceProfile generateRandomModelNumberWithPrefix:p.modelPrefix];
    self.editingProfile.idfv = [[NSUUID UUID] UUIDString];
    self.editingProfile.idfa = [[NSUUID UUID] UUIDString];
    [self updateHeaderAndFields];
}

- (void)cycleIOSVersion {
    NSArray<TVIOSVersionPreset *> *versions = [TVDeviceProfile allIOSVersionPresets];
    self.selectedIOSIndex = (self.selectedIOSIndex + 1) % (NSInteger)versions.count;
    TVIOSVersionPreset *v = versions[self.selectedIOSIndex];
    self.editingProfile.spoofEnabled = YES;
    self.editingProfile.systemVersion = v.systemVersion;
    self.editingProfile.buildVersion = v.buildVersion;
    [self updateHeaderAndFields];
}

- (void)randomModelNum {
    NSArray<TVDevicePreset *> *devices = [TVDeviceProfile allDevicePresets];
    TVDevicePreset *p = devices[self.selectedPresetIndex % (NSInteger)devices.count];
    self.editingProfile.modelNumber = [TVDeviceProfile generateRandomModelNumberWithPrefix:p.modelPrefix];
    self.modelNumField.text = self.editingProfile.modelNumber;
}

- (void)randomSerial {
    self.editingProfile.serialNumber = [TVDeviceProfile generateRandomSerialNumber];
    self.serialField.text = self.editingProfile.serialNumber;
}

- (void)randomIMEI {
    self.editingProfile.imei = [TVDeviceProfile generateRandomIMEI];
    self.editingProfile.meid = self.editingProfile.imei.length >= 14 ? [self.editingProfile.imei substringToIndex:14] : self.editingProfile.imei;
    self.imeiField.text = self.editingProfile.imei;
    self.meidField.text = self.editingProfile.meid;
}

- (void)applyEditedDevice {
    if (!self.selectedApp || self.selectedApp.dataContainerPath.length == 0) {
        [self showToast:@"Hãy mở TikTok 1 lần trước!"];
        return;
    }
    [self.menuCard endEditing:YES];
    self.editingProfile.spoofEnabled = YES;
    self.editingProfile.applyToGlobalSystem = self.globalSpoofSwitch.isOn;
    self.editingProfile.modelNumber = self.modelNumField.text ?: @"";
    self.editingProfile.serialNumber = self.serialField.text ?: @"";
    self.editingProfile.imei = self.imeiField.text ?: @"";
    self.editingProfile.meid = self.meidField.text.length ? self.meidField.text : (self.editingProfile.imei.length >= 14 ? [self.editingProfile.imei substringToIndex:14] : self.editingProfile.imei);
    self.editingProfile.deviceName = self.deviceNameField.text.length ? self.deviceNameField.text : @"iPhone";
    if (self.editingProfile.idfv.length == 0) self.editingProfile.idfv = [[NSUUID UUID] UUIDString];
    if (self.editingProfile.idfa.length == 0) self.editingProfile.idfa = [[NSUUID UUID] UUIDString];

    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:[self.editingProfile toDictionary] options:NSJSONWritingPrettyPrinted error:nil];
    NSString *b64 = [jsonData base64EncodedStringWithOptions:0];

    [UIPasteboard generalPasteboard].items = @[];
    [self setBusy:YES text:@"Đang đổi thiết bị & xóa trắng TikTok + Safari..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDictionary *res = [self runHelper:@[@"set-device", self.selectedApp.dataContainerPath, self.selectedApp.bundlePath ?: @"", b64, @"1"]];
        NSDictionary *kcRes = nil;
        NSDictionary *dbWipeRes = nil;
        if ([res[@"ok"] boolValue] && [res[@"kcRequest"] isKindOfClass:[NSDictionary class]]) {
            kcRes = [self runKeychainCommand:@"wipe" kcRequest:res[@"kcRequest"]];
            NSData *kcJson = [NSJSONSerialization dataWithJSONObject:res[@"kcRequest"] options:0 error:nil];
            if (kcJson) {
                dbWipeRes = [self runHelper:@[@"wipe-kc-db", [kcJson base64EncodedStringWithOptions:0]]];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO text:nil];
            BOOL dbOk = dbWipeRes && [dbWipeRes[@"ok"] boolValue];
            BOOL kcOk = !kcRes || [kcRes[@"ok"] boolValue] || dbOk;
            if ([res[@"ok"] boolValue] && kcOk) {
                self.tweakActiveInfo = nil;
                [self updateHeaderAndFields];
                [self showToast:@"Đã đổi thiết bị & xóa sạch TikTok + Safari + Keychain! Tự mở TikTok nhé."];
            } else if ([res[@"ok"] boolValue] && !kcOk) {
                self.tweakActiveInfo = nil;
                [self updateHeaderAndFields];
                [self showErrorPopup:@"Cảnh báo xóa Keychain" message:kcRes[@"error"] ?: @"Keychain wipe lỗi"];
            } else {
                [self showErrorPopup:@"Lỗi đổi thiết bị" message:res[@"error"] ?: @"Lỗi áp dụng device"];
            }
        });
    });
}

- (void)clearSpoofDevice {
    if (!self.selectedApp || self.selectedApp.dataContainerPath.length == 0) return;
    [self setBusy:YES text:@"Đang khôi phục thiết bị gốc..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDictionary *res = [self runHelper:@[@"clear-device", self.selectedApp.dataContainerPath, self.selectedApp.bundlePath ?: @""]];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO text:nil];
            if ([res[@"ok"] boolValue]) {
                self.editingProfile.spoofEnabled = NO;
                [self updateHeaderAndFields];
                [self showToast:@"Đã tắt fake device!"];
            }
        });
    });
}

#pragma mark - Backup & Wipe Actions

- (void)autoChangeSwitchChanged:(UISwitch *)sender {
    [TVDeviceProfile setAutoChangeAfterBackupEnabled:sender.isOn];
    [self showToast:sender.isOn
        ? @"Đã BẬT tự động Change máy mới (không trùng) sau Backup!"
        : @"Đã TẮT tự động Change sau Backup."];
}

- (void)performQuickBackup {
    if (!self.selectedApp) {
        [self showToast:@"Chưa có app TikTok"];
        return;
    }
    [self.menuCard endEditing:YES];
    NSString *name = self.backupNameField.text.length ? self.backupNameField.text : @"TikTok Profile";
    NSString *incCache = self.skipCacheSwitch.isOn ? @"0" : @"1";
    NSString *bundleID = self.selectedApp.bundleIdentifier;
    BOOL autoChange = self.autoChangeAfterBackupSwitch
        ? self.autoChangeAfterBackupSwitch.isOn
        : [TVDeviceProfile autoChangeAfterBackupEnabled];
    NSString *dataPath = self.selectedApp.dataContainerPath ?: @"";
    NSString *bundlePath = self.selectedApp.bundlePath ?: @"";
    NSString *fallbackMachine = self.editingProfile.hardwareMachine;

    NSString *optDevB64 = @"";
    if (self.editingProfile.spoofEnabled) {
        NSData *devJson = [NSJSONSerialization dataWithJSONObject:[self.editingProfile toDictionary] options:0 error:nil];
        if (devJson) optDevB64 = [devJson base64EncodedStringWithOptions:0];
    }

    NSString *busyMsg = autoChange
        ? @"Đang backup & tự động Change máy mới..."
        : @"Đang backup Data + Keychain + Device...";
    [self setBusy:YES text:busyMsg];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDictionary *res = [self runHelper:@[@"quick-backup", bundleID, name, incCache, optDevB64]];
        NSDictionary *kcRes = nil;
        if ([res[@"ok"] boolValue] && [res[@"kcRequest"] isKindOfClass:[NSDictionary class]]) {
            kcRes = [self runKeychainCommand:@"export" kcRequest:res[@"kcRequest"]];
        }

        TVDeviceProfile *nextDev = nil;
        NSDictionary *chgRes = nil;
        NSDictionary *chgKcRes = nil;
        NSDictionary *chgDbWipeRes = nil;
        BOOL shouldAutoChange = ([res[@"ok"] boolValue] && (!kcRes || [kcRes[@"ok"] boolValue]) && autoChange && dataPath.length > 0);
        if (shouldAutoChange) {
            TVDeviceProfile *snapDev = [res[@"backup"][@"deviceProfile"] isKindOfClass:[NSDictionary class]]
                ? [TVDeviceProfile fromDictionary:res[@"backup"][@"deviceProfile"]]
                : nil;
            NSString *prevMachine = snapDev.hardwareMachine.length > 0 ? snapDev.hardwareMachine : fallbackMachine;
            NSArray<NSString *> *uArgs = prevMachine.length > 0 ? @[@"unique-device", prevMachine] : @[@"unique-device"];
            NSDictionary *uRes = [self runHelper:uArgs];
            if ([uRes[@"ok"] boolValue] && [uRes[@"profile"] isKindOfClass:[NSDictionary class]]) {
                nextDev = [TVDeviceProfile fromDictionary:uRes[@"profile"]];
            }
            if (!nextDev) {
                nextDev = [TVDeviceProfile uniqueRandomProfileAvoidingRecords:nil previousMachine:prevMachine];
            }
            NSData *nextJson = [NSJSONSerialization dataWithJSONObject:[nextDev toDictionary] options:NSJSONWritingPrettyPrinted error:nil];
            NSString *nextB64 = nextJson ? [nextJson base64EncodedStringWithOptions:0] : @"";
            if (nextB64.length > 0) {
                chgRes = [self runHelper:@[@"set-device", dataPath, bundlePath, nextB64, @"1"]];
                if ([chgRes[@"ok"] boolValue] && [chgRes[@"kcRequest"] isKindOfClass:[NSDictionary class]]) {
                    chgKcRes = [self runKeychainCommand:@"wipe" kcRequest:chgRes[@"kcRequest"]];
                    NSData *chgKcJson = [NSJSONSerialization dataWithJSONObject:chgRes[@"kcRequest"] options:0 error:nil];
                    if (chgKcJson) {
                        chgDbWipeRes = [self runHelper:@[@"wipe-kc-db", [chgKcJson base64EncodedStringWithOptions:0]]];
                    }
                }
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO text:nil];
            if ([res[@"ok"] boolValue]) {
                self.backupNameField.text = @"";
                if (kcRes && ![kcRes[@"ok"] boolValue]) {
                    [self showErrorPopup:@"Backup xong nhưng Keychain lỗi" message:kcRes[@"error"] ?: @"Keychain export lỗi"];
                } else if (shouldAutoChange) {
                    BOOL dbOk = chgDbWipeRes && [chgDbWipeRes[@"ok"] boolValue];
                    BOOL kcOk = !chgKcRes || [chgKcRes[@"ok"] boolValue] || dbOk;
                    NSInteger kcCount = kcRes ? [kcRes[@"count"] integerValue] : 0;
                    if ([chgRes[@"ok"] boolValue] && kcOk && nextDev) {
                        [UIPasteboard generalPasteboard].items = @[];
                        self.editingProfile = nextDev;
                        self.tweakActiveInfo = nil;
                        [self showToast:[NSString stringWithFormat:@"Backup (%ld KC) & Tự động Change!\nMáy mới: %@", (long)kcCount, [nextDev shortSummary]]];
                    } else {
                        [self showErrorPopup:@"Backup xong nhưng Auto-Change lỗi"
                                     message:chgRes[@"error"] ?: (chgKcRes[@"error"] ?: @"Không thể Change thiết bị mới")];
                    }
                } else {
                    NSInteger kcCount = kcRes ? [kcRes[@"count"] integerValue] : 0;
                    TVDeviceProfile *snapDev = [res[@"backup"][@"deviceProfile"] isKindOfClass:[NSDictionary class]]
                        ? [TVDeviceProfile fromDictionary:res[@"backup"][@"deviceProfile"]]
                        : nil;
                    NSString *devDesc = snapDev ? [snapDev shortSummary] : [self.editingProfile shortSummary];
                    [self showToast:[NSString stringWithFormat:@"Backup thành công! (%ld Keychain)\n%@", (long)kcCount, devDesc]];
                }
                self.tabControl.selectedSegmentIndex = 0;
                [self showActiveTab:0];
                [self reloadMenuData];
            } else {
                [self showErrorPopup:@"Backup thất bại" message:res[@"error"] ?: @"Backup thất bại"];
            }
        });
    });
}

- (void)performQuickWipe {
    if (!self.selectedApp) return;
    NSString *bundleID = self.selectedApp.bundleIdentifier;
    [UIPasteboard generalPasteboard].items = @[];
    [self setBusy:YES text:@"Đang xóa trắng dữ liệu & Keychain..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDictionary *res = [self runHelper:@[@"quick-wipe", bundleID]];
        NSDictionary *kcRes = nil;
        NSDictionary *dbWipeRes = nil;
        if ([res[@"ok"] boolValue] && [res[@"kcRequest"] isKindOfClass:[NSDictionary class]]) {
            kcRes = [self runKeychainCommand:@"wipe" kcRequest:res[@"kcRequest"]];
            NSData *kcJson = [NSJSONSerialization dataWithJSONObject:res[@"kcRequest"] options:0 error:nil];
            if (kcJson) {
                dbWipeRes = [self runHelper:@[@"wipe-kc-db", [kcJson base64EncodedStringWithOptions:0]]];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO text:nil];
            BOOL dbOk = dbWipeRes && [dbWipeRes[@"ok"] boolValue];
            BOOL kcOk = !kcRes || [kcRes[@"ok"] boolValue] || dbOk;
            if ([res[@"ok"] boolValue] && kcOk) {
                [self showToast:@"Đã xóa trắng toàn bộ! Tự mở TikTok để kiểm tra."];
            } else if ([res[@"ok"] boolValue] && !kcOk) {
                [self showErrorPopup:@"Wipe Data xong nhưng Keychain lỗi" message:kcRes[@"error"] ?: @"Keychain wipe lỗi"];
            } else {
                [self showErrorPopup:@"Wipe thất bại" message:res[@"error"] ?: @"Wipe thất bại"];
            }
        });
    });
}

- (void)performClearSafari {
    [self setBusy:YES text:@"Đang xóa Cookie & Cache Safari..."];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDictionary *res = [self runHelper:@[@"clear-safari"]];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO text:nil];
            if ([res[@"ok"] boolValue]) {
                [self showToast:@"Đã xóa Cookie & WebKit Safari!"];
            } else {
                [self showToast:res[@"error"] ?: @"Lỗi xóa Safari"];
            }
        });
    });
}

#pragma mark - Channels (mail.tm) Actions

- (void)saveChannelsToDisk {
    NSMutableArray<NSDictionary *> *dicts = [NSMutableArray arrayWithCapacity:self.channels.count];
    for (TVChannelModel *m in self.channels) {
        [dicts addObject:[m toDictionary]];
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:dicts options:0 error:nil];
    if (!json) return;
    NSString *b64 = [json base64EncodedStringWithOptions:0];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [self runHelper:@[@"save-channels", b64]];
    });
}

- (void)openChannelImportOverlay {
    self.channelImportTextView.text = @"";
    self.channelImportOverlay.hidden = NO;
    [self.channelImportTextView becomeFirstResponder];
}

- (void)closeChannelImportOverlay {
    [self.channelImportTextView resignFirstResponder];
    self.channelImportOverlay.hidden = YES;
}

- (void)pasteIntoImportBox {
    NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
    if (clip.length > 0) {
        self.channelImportTextView.text = clip;
    } else {
        [self showToast:@"Clipboard trống"];
    }
}

- (void)confirmChannelImport {
    NSArray<TVChannelModel *> *parsed = [TVChannelModel parseBulkText:self.channelImportTextView.text ?: @""];
    if (parsed.count == 0) {
        [self showToast:@"Định dạng: id|pass|mail|passmail"];
        return;
    }
    [self.channels addObjectsFromArray:parsed];
    [self saveChannelsToDisk];
    [self.channelsTableView reloadData];
    [self closeChannelImportOverlay];
    [self showToast:[NSString stringWithFormat:@"Đã thêm %lu kênh!", (unsigned long)parsed.count]];
}

- (void)createFreshMailTMChannel {
    [self setBusy:YES text:@"Đang tạo hộp thư mail.tm mới..."];
    [TVMailTMClient createFreshAccountWithCompletion:^(NSString *email, NSString *password, NSString *errorMsg) {
        [self setBusy:NO text:nil];
        if (email.length > 0 && password.length > 0) {
            TVChannelModel *m = [[TVChannelModel alloc] init];
            m.tiktokID = email;
            m.mail = email;
            m.mailPass = password;
            m.note = @"Mail.tm mới tạo";
            [self.channels insertObject:m atIndex:0];
            [self saveChannelsToDisk];
            [self.channelsTableView reloadData];
            [UIPasteboard generalPasteboard].string = email;
            self.channelCodeHintLabel.text = [NSString stringWithFormat:@"Đã tạo & copy: %@", email];
            [self showToast:[NSString stringWithFormat:@"Đã tạo Mail.tm mới & copy!\n%@", email]];
        } else {
            [self showErrorPopup:@"Tạo Mail.tm thất bại" message:errorMsg ?: @"Không tạo được mail.tm"];
        }
    }];
}

- (void)clearAllChannels {
    if (self.channels.count == 0) return;
    [self.channels removeAllObjects];
    [self saveChannelsToDisk];
    [self.channelsTableView reloadData];
    [self showToast:@"Đã xóa toàn bộ danh sách kênh"];
}

- (void)copyActiveChannelCode {
    if (self.channelCodeField.text.length == 0) {
        [self showToast:@"Chưa có mã để copy"];
        return;
    }
    [UIPasteboard generalPasteboard].string = self.channelCodeField.text;
    [self showToast:[NSString stringWithFormat:@"Đã copy mã: %@", self.channelCodeField.text]];
}

- (void)channelCellActionTapped:(UIButton *)sender {
    NSInteger row = sender.tag / 10;
    NSInteger act = sender.tag % 10;
    if (row < 0 || row >= (NSInteger)self.channels.count) return;
    TVChannelModel *ch = self.channels[row];

    if (act == 0) {
        [UIPasteboard generalPasteboard].string = ch.tiktokID ?: @"";
        [self showToast:[NSString stringWithFormat:@"Đã copy ID: %@", ch.tiktokID ?: @""]];
    } else if (act == 1) {
        [UIPasteboard generalPasteboard].string = ch.tiktokPass ?: @"";
        [self showToast:[NSString stringWithFormat:@"Đã copy Pass của %@", ch.tiktokID ?: @""]];
    } else if (act == 2) {
        [UIPasteboard generalPasteboard].string = ch.mail ?: @"";
        [self showToast:[NSString stringWithFormat:@"Đã copy Mail: %@", ch.mail ?: @""]];
    } else if (act == 3) {
        self.channelCodeHintLabel.text = [NSString stringWithFormat:@"Đang lấy mã mail.tm cho %@...", ch.mail];
        [self setBusy:YES text:[NSString stringWithFormat:@"Đang lấy mã mail.tm\n%@...", ch.mail]];
        [TVMailTMClient fetchLatestCodeForEmail:ch.mail password:ch.mailPass completion:^(NSString *code, NSString *subject, NSString *preview, NSString *errorMsg) {
            [self setBusy:NO text:nil];
            if (code.length > 0) {
                ch.lastOTP = code;
                ch.lastMailSubject = subject;
                [self saveChannelsToDisk];
                self.channelCodeField.text = code;
                self.channelCodeHintLabel.text = [NSString stringWithFormat:@"%@ • %@", ch.tiktokID, subject ?: ch.mail];
                [UIPasteboard generalPasteboard].string = code;
                [self.channelsTableView reloadData];
                [self showToast:[NSString stringWithFormat:@"Đã lấy & copy mã: %@", code]];
            } else {
                self.channelCodeHintLabel.text = errorMsg ?: @"Lỗi lấy mã";
                UIViewController *vc = self.overlayWindow.rootViewController;
                if (vc) {
                    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lấy mã mail.tm thất bại"
                                                                               message:errorMsg ?: @"Không tìm thấy mã"
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                    [ac addAction:[UIAlertAction actionWithTitle:@"Mở mail.tm Web" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                        [self closeMenu];
                        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://mail.tm/en/"] options:@{} completionHandler:nil];
                    }]];
                    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
                    [vc presentViewController:ac animated:YES completion:nil];
                } else {
                    [self showToast:errorMsg ?: @"Không tìm thấy mã"];
                }
            }
        }];
    } else if (act == 4) {
        [self.channels removeObjectAtIndex:row];
        [self saveChannelsToDisk];
        [self.channelsTableView reloadData];
    } else if (act == 5) {
        [self editNoteForChannelAtIndex:row];
    }
}

- (void)editNoteForChannelAtIndex:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.channels.count) return;
    TVChannelModel *ch = self.channels[row];
    UIViewController *vc = self.overlayWindow.rootViewController;
    if (!vc) return;

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Ghi chú: %@", ch.tiktokID.length ? ch.tiktokID : ch.mail]
                                                                message:@"Nhập ghi chú cho tài khoản này"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = ch.note ?: @"";
        tf.placeholder = @"Ví dụ: Đã reg, 1k follow, lỗi 2fa...";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *txt = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        ch.note = txt.length > 0 ? txt : nil;
        [self saveChannelsToDisk];
        [self.channelsTableView reloadData];
        [self showToast:txt.length > 0 ? @"Đã lưu ghi chú!" : @"Đã xóa ghi chú"];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xóa ghi chú" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        ch.note = nil;
        [self saveChannelsToDisk];
        [self.channelsTableView reloadData];
        [self showToast:@"Đã xóa ghi chú"];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Tables (Restore & Channels)

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == self.channelsTableView) {
        return MAX(1, (NSInteger)self.channels.count);
    }
    return MAX(1, (NSInteger)self.backups.count);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.channelsTableView) {
        return self.channels.count == 0 ? 64.0 : 104.0;
    }
    return self.backups.count == 0 ? 60.0 : 80.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.channelsTableView) {
        if (self.channels.count == 0) {
            UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            empty.backgroundColor = [UIColor clearColor];
            empty.textLabel.text = @"Chưa có kênh nào (bấm + Nhập Kênh ở trên)";
            empty.textLabel.textColor = [UIColor colorWithWhite:0.6 alpha:1.0];
            empty.textLabel.font = [UIFont systemFontOfSize:12.5];
            empty.textLabel.textAlignment = NSTextAlignmentCenter;
            empty.selectionStyle = UITableViewCellSelectionStyleNone;
            return empty;
        }

        static NSString *chCid = @"TVFloatingChannelCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:chCid];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:chCid];
            cell.backgroundColor = [UIColor clearColor];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        for (UIView *sub in cell.contentView.subviews) {
            [sub removeFromSuperview];
        }

        TVChannelModel *ch = self.channels[indexPath.row];
        CGFloat w = tableView.bounds.size.width;

        UILabel *idLbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 6, w - 118, 18)];
        idLbl.text = [NSString stringWithFormat:@"ID: %@%@",
                      ch.tiktokID.length ? ch.tiktokID : @"-",
                      ch.lastOTP.length ? [NSString stringWithFormat:@"  [Mã: %@]", ch.lastOTP] : @""];
        idLbl.textColor = [UIColor whiteColor];
        idLbl.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [cell.contentView addSubview:idLbl];

        UIButton *noteBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        noteBtn.frame = CGRectMake(w - 102, 4, 62, 22);
        noteBtn.tag = indexPath.row * 10 + 5;
        noteBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        noteBtn.layer.cornerRadius = 6;
        [noteBtn setTitle:@"📝 Note" forState:UIControlStateNormal];
        [noteBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.84 blue:0.35 alpha:1.0] forState:UIControlStateNormal];
        noteBtn.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
        [noteBtn addTarget:self action:@selector(channelCellActionTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:noteBtn];

        UIButton *delBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        delBtn.frame = CGRectMake(w - 36, 4, 24, 24);
        delBtn.tag = indexPath.row * 10 + 4;
        [delBtn setTitle:@"✕" forState:UIControlStateNormal];
        [delBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.45 blue:0.48 alpha:0.9] forState:UIControlStateNormal];
        delBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [delBtn addTarget:self action:@selector(channelCellActionTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:delBtn];

        UILabel *mailLbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 26, w - 28, 15)];
        mailLbl.text = [NSString stringWithFormat:@"Mail: %@", ch.mail.length ? ch.mail : @"-"];
        mailLbl.textColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.85];
        mailLbl.font = [UIFont systemFontOfSize:11];
        [cell.contentView addSubview:mailLbl];

        UILabel *noteLbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 43, w - 28, 15)];
        noteLbl.text = ch.note.length > 0
            ? [NSString stringWithFormat:@"📝 %@", ch.note]
            : @"📝 Chưa có ghi chú (bấm 📝 Note để thêm)";
        noteLbl.textColor = ch.note.length > 0
            ? [UIColor colorWithRed:1.0 green:0.86 blue:0.42 alpha:0.95]
            : [UIColor colorWithWhite:0.45 alpha:1.0];
        noteLbl.font = [UIFont systemFontOfSize:11];
        [cell.contentView addSubview:noteLbl];

        CGFloat btnW = floor((w - 28 - 18) / 4.0);
        NSArray *titles = @[@"Copy ID", @"Copy Pass", @"Copy Mail", @"Lấy mã"];
        for (NSInteger i = 0; i < 4; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.frame = CGRectMake(14 + i * (btnW + 6), 64, btnW, 30);
            b.layer.cornerRadius = 7;
            b.tag = indexPath.row * 10 + i;
            [b setTitle:titles[i] forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
            b.titleLabel.adjustsFontSizeToFitWidth = YES;
            if (i == 3) {
                b.backgroundColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
                [b setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
            } else {
                b.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
                [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            }
            [b addTarget:self action:@selector(channelCellActionTapped:) forControlEvents:UIControlEventTouchUpInside];
            [cell.contentView addSubview:b];
        }
        return cell;
    }

    if (self.backups.count == 0) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        empty.backgroundColor = [UIColor clearColor];
        empty.textLabel.text = @"Chưa có bản backup nào (chọn tab Backup để tạo)";
        empty.textLabel.textColor = [UIColor colorWithWhite:0.6 alpha:1.0];
        empty.textLabel.font = [UIFont systemFontOfSize:13];
        empty.textLabel.textAlignment = NSTextAlignmentCenter;
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }

    static NSString *cid = @"TVQuickRestoreCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.backgroundColor = [UIColor clearColor];
    }
    TVBackupModel *b = self.backups[indexPath.row];
    cell.textLabel.text = [NSString stringWithFormat:@"%@  (%@)", b.profileName, [b formattedSize]];
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.textLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];

    NSString *devLine = b.deviceProfile ? [b.deviceProfile shortSummary] : @"Máy gốc";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\nLưu: %@ • %ld Keychain\n%@",
                                 devLine,
                                 [b formattedDate],
                                 (long)b.keychainItemCount,
                                 [b formattedRestoreSummary]];
    cell.detailTextLabel.numberOfLines = 3;
    cell.detailTextLabel.textColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:0.85];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11];

    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 64, 26)];
    badge.text = @"Restore";
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    badge.textColor = [UIColor blackColor];
    badge.backgroundColor = [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1.0];
    badge.layer.cornerRadius = 8;
    badge.clipsToBounds = YES;
    cell.accessoryView = badge;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (tableView == self.channelsTableView) {
        if (self.channels.count > 0 && indexPath.row < (NSInteger)self.channels.count) {
            [self editNoteForChannelAtIndex:indexPath.row];
        }
        return;
    }
    if (self.backups.count == 0) return;

    TVBackupModel *b = self.backups[indexPath.row];
    NSString *targetBundle = self.selectedApp ? self.selectedApp.bundleIdentifier : b.bundleIdentifier;
    [self setBusy:YES text:[NSString stringWithFormat:@"Đang restore '%@' (Data + Device)...", b.profileName]];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDictionary *res = [self runHelper:@[@"quick-restore", b.backupID, targetBundle ?: @""]];
        NSDictionary *kcRes = nil;
        if ([res[@"ok"] boolValue] && [res[@"kcRequest"] isKindOfClass:[NSDictionary class]]) {
            kcRes = [self runKeychainCommand:@"restore" kcRequest:res[@"kcRequest"]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO text:nil];
            if ([res[@"ok"] boolValue] && (!kcRes || [kcRes[@"ok"] boolValue])) {
                if ([res[@"restoreCount"] respondsToSelector:@selector(integerValue)]) {
                    b.restoreCount = [res[@"restoreCount"] integerValue];
                } else {
                    b.restoreCount += 1;
                }
                if ([res[@"lastRestoredTimestamp"] respondsToSelector:@selector(doubleValue)]) {
                    b.lastRestoredTimestamp = [res[@"lastRestoredTimestamp"] doubleValue];
                } else {
                    b.lastRestoredTimestamp = [[NSDate date] timeIntervalSince1970];
                }
                if ([res[@"lastRestoredAtISO"] isKindOfClass:[NSString class]]) {
                    b.lastRestoredAtISO = res[@"lastRestoredAtISO"];
                }
                [self.restoreTableView reloadData];

                TVDeviceProfile *restoredProf = [res[@"restoredProfile"] isKindOfClass:[NSDictionary class]]
                    ? [TVDeviceProfile fromDictionary:res[@"restoredProfile"]]
                    : nil;
                if (restoredProf) {
                    self.editingProfile = restoredProf;
                } else {
                    self.editingProfile.spoofEnabled = NO;
                }
                self.tweakActiveInfo = nil;
                [self updateHeaderAndFields];
                [self showToast:[NSString stringWithFormat:@"Restore thành công! (Lần %ld)\nDevice: %@", (long)b.restoreCount, [self.editingProfile shortSummary]]];
                [self closeMenu];
                [self launchBundleID:targetBundle];
            } else if ([res[@"ok"] boolValue] && kcRes && ![kcRes[@"ok"] boolValue]) {
                [self showErrorPopup:@"Restore Data xong nhưng Keychain lỗi" message:kcRes[@"error"] ?: @"Keychain restore lỗi"];
            } else {
                [self showErrorPopup:@"Restore thất bại" message:res[@"error"] ?: @"Restore thất bại"];
            }
        });
    });
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

@end
