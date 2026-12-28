#import "ATFloatingPanel.h"
#import "ATCommon.h"
#import "ATTranslator.h"
#import "ATSettingsViewController.h"
#import <objc/runtime.h>

static CGFloat const ATBallSize = 52.0;
static CGFloat const ATBallMargin = 12.0;

// 自定义 Window：只有悬浮球与展开面板区域接收触摸，其余区域穿透给宿主 App
@interface ATOverlayWindow : UIWindow
@property (nonatomic, weak) UIView *ballView;
@property (nonatomic, weak) UIView *panelContainer;
@end

@implementation ATOverlayWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) return nil;
    UIView *panel = self.panelContainer;
    if (panel && !panel.hidden) {
        CGPoint p = [self convertPoint:point toView:panel];
        if ([panel pointInside:p withEvent:event]) {
            return [panel hitTest:p withEvent:event];
        }
        return nil;
    }
    UIView *ball = self.ballView;
    if (ball && !ball.hidden) {
        CGPoint p = [self convertPoint:point toView:ball];
        if ([ball pointInside:p withEvent:event]) {
            return [ball hitTest:p withEvent:event];
        }
    }
    return nil;
}

@end

@interface ATFloatingPanel () <UIGestureRecognizerDelegate, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) ATOverlayWindow *window;
@property (nonatomic, strong) UIView *ballView;
@property (nonatomic, strong) UIView *panelContainer;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UILabel *subTitleLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, assign) BOOL didDragBall;
@property (nonatomic, assign) BOOL panelVisible;
@property (nonatomic, assign) BOOL built;
@end

static ATFloatingPanel *sPanel = nil;

@implementation ATFloatingPanel

+ (instancetype)shared {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sPanel = [[self alloc] init]; });
    return sPanel;
}

+ (void)install {
    ATFloatingPanel *panel = [self shared];
    [[NSNotificationCenter defaultCenter] addObserver:panel
                                             selector:@selector(ensureWindow)
                                                 name:UIApplicationDidFinishLaunchingNotification
                                               object:nil];
    if (@available(iOS 13.0, *)) {
        [[NSNotificationCenter defaultCenter] addObserver:panel
                                                 selector:@selector(ensureWindow)
                                                     name:UISceneDidActivateNotification
                                                   object:nil];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [panel ensureWindow];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [panel ensureWindow];
    });
}

+ (void)showPanel {
    [[self shared] openPanel];
}

+ (void)hidePanel {
    [[self shared] closePanel];
}

+ (void)syncVisibility {
    [[self shared] syncBallVisibility];
}

#pragma mark - Window & 一次性构建

- (UIWindowScene *)activeScene {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]] &&
                scene.activationState == UISceneActivationStateForegroundActive) {
                return (UIWindowScene *)scene;
            }
        }
    }
    return nil;
}

- (CGSize)overlaySize {
    return self.window ? self.window.bounds.size : [UIScreen mainScreen].bounds.size;
}

- (void)ensureWindow {
    @try {
        UIWindowScene *scene = [self activeScene];
        if (self.window && (!scene || self.window.windowScene == scene)) return;

        ATOverlayWindow *win = scene ? [[ATOverlayWindow alloc] initWithWindowScene:scene]
                                     : [[ATOverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        win.windowLevel = UIWindowLevelNormal + 100;
        win.backgroundColor = [UIColor clearColor];
        win.hidden = NO; // 不 makeKeyAndVisible，避免抢占宿主 App 的 keyWindow

        ATOverlayWindow *old = self.window;
        self.window = win;
        if (!self.built) {
            [self buildBall];
            [self buildPanel];
            self.built = YES;
        }
        win.ballView = self.ballView;
        win.panelContainer = self.panelContainer;
        [win addSubview:self.ballView];
        [win addSubview:self.panelContainer];
        [self layoutBall];
        [self layoutPanel];
        [self syncBallVisibility];
        if (old) old.hidden = YES;
    } @catch (NSException *exception) {
        NSLog(@"[太阳汉化] ensureWindow exception: %@", exception);
    }
}

#pragma mark - 悬浮球（🌞）

- (void)buildBall {
    UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(0, 0, ATBallSize, ATBallSize)];
    ball.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.35];
    ball.layer.cornerRadius = ATBallSize / 2.0;
    ball.clipsToBounds = NO;
    ball.layer.shadowColor = [UIColor blackColor].CGColor;
    ball.layer.shadowOpacity = 0.22;
    ball.layer.shadowRadius = 5;
    ball.layer.shadowOffset = CGSizeMake(0, 2);

    UIView *circular = [[UIView alloc] initWithFrame:ball.bounds];
    circular.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.90];
    circular.layer.cornerRadius = ATBallSize / 2.0;
    circular.clipsToBounds = YES;
    [ball addSubview:circular];

    UILabel *emoji = [[UILabel alloc] initWithFrame:ball.bounds];
    emoji.text = @"🌞";
    emoji.font = [UIFont systemFontOfSize:30];
    emoji.textAlignment = NSTextAlignmentCenter;
    [ball addSubview:emoji];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ballTapped)];
    tap.delegate = self;
    [ball addGestureRecognizer:tap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ballPanned:)];
    pan.delegate = self;
    [ball addGestureRecognizer:pan];

    self.ballView = ball;
}

- (void)syncBallVisibility {
    BOOL show = [ATPrefs boolForKey:ATPrefFloatingBall];
    self.ballView.hidden = !show;
    self.window.ballView = self.ballView;
    if (!show && self.panelVisible) [self closePanel];
}

- (void)layoutBall {
    CGSize size = [self overlaySize];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    CGFloat rx = [ud objectForKey:ATPrefBallX] ? [ud floatForKey:ATPrefBallX] : 1.0;
    CGFloat ry = [ud objectForKey:ATPrefBallY] ? [ud floatForKey:ATPrefBallY] : 0.32;
    CGFloat x = MIN(MAX(rx * size.width - ATBallSize / 2, ATBallMargin), size.width - ATBallSize - ATBallMargin);
    CGFloat y = MIN(MAX(ry * size.height - ATBallSize / 2, 60), size.height - ATBallSize - 90);
    self.ballView.frame = CGRectMake(x, y, ATBallSize, ATBallSize);
}

- (void)saveBallPosition {
    CGSize size = [self overlaySize];
    if (size.width <= 0 || size.height <= 0) return;
    CGRect f = self.ballView.frame;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setFloat:(f.origin.x + f.size.width / 2) / size.width forKey:ATPrefBallX];
    [ud setFloat:(f.origin.y + f.size.height / 2) / size.height forKey:ATPrefBallY];
    [ud synchronize];
}

- (void)ballTapped {
    @try {
        if (self.didDragBall) {
            self.didDragBall = NO;
            return;
        }
        if (self.panelVisible) [self closePanel];
        else [self openPanel];
    } @catch (NSException *exception) {
        NSLog(@"[太阳汉化] ballTapped exception: %@", exception);
    }
}

- (void)ballPanned:(UIPanGestureRecognizer *)pan {
    CGSize size = [self overlaySize];
    CGPoint delta = [pan translationInView:self.window];
    CGRect f = self.ballView.frame;
    f.origin.x = MIN(MAX(f.origin.x + delta.x, ATBallMargin), size.width - ATBallSize - ATBallMargin);
    f.origin.y = MIN(MAX(f.origin.y + delta.y, 60), size.height - ATBallSize - 90);
    self.ballView.frame = f;
    [pan setTranslation:CGPointZero inView:self.window];

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.didDragBall = NO;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        if (fabs(delta.x) > 1 || fabs(delta.y) > 1) self.didDragBall = YES;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        if (self.didDragBall) {
            BOOL left = f.origin.x + ATBallSize / 2 < size.width / 2;
            f.origin.x = left ? ATBallMargin : size.width - ATBallSize - ATBallMargin;
            self.ballView.frame = f;
            [self saveBallPosition];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                self.didDragBall = NO;
            });
        }
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

#pragma mark - 面板（纯 frame + UITableView，无 Auto Layout）

- (void)buildPanel {
    UIView *container = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    container.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    container.hidden = YES;
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped)];
    tap.delegate = self;
    [container addGestureRecognizer:tap];

    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.backgroundColor = [UIColor systemBackgroundColor];
    card.layer.cornerRadius = 16;
    card.clipsToBounds = YES;
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                          | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [container addSubview:card];
    self.cardView = card;

    CGFloat w = MIN(340, [UIScreen mainScreen].bounds.size.width - 32);
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 82)];
    header.backgroundColor = [UIColor secondarySystemBackgroundColor];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, w - 60, 26)];
    title.text = @"🌞 太阳汉化";
    title.font = [UIFont boldSystemFontOfSize:19];
    title.textColor = [UIColor labelColor];
    [header addSubview:title];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(w - 44, 6, 38, 34);
    [close setTitle:@"✕" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    [close addTarget:self action:@selector(closePanel) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:close];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16, 38, w - 32, 16)];
    sub.font = [UIFont systemFontOfSize:11];
    sub.textColor = [UIColor secondaryLabelColor];
    [header addSubview:sub];
    self.subTitleLabel = sub;

    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(16, 56, w - 32, 22)];
    status.font = [UIFont systemFontOfSize:12];
    status.textColor = [UIColor colorWithRed:0.9 green:0.4 blue:0.1 alpha:1.0];
    status.numberOfLines = 2;
    status.text = @"点击引擎即时切换，向下滑动可设置语言与开关";
    [header addSubview:status];
    self.statusLabel = status;

    card.frame = CGRectMake(0, 0, w, 420);
    [card addSubview:header];

    UITableView *table = [[UITableView alloc] initWithFrame:CGRectMake(0, 82, w, 338)
                                                      style:UITableViewStylePlain];
    table.dataSource = self;
    table.delegate = self;
    table.rowHeight = 42;
    table.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    table.backgroundColor = [UIColor systemBackgroundColor];
    [card addSubview:table];
    self.tableView = table;

    self.panelContainer = container;
    self.window.panelContainer = container;
}

- (void)layoutPanel {
    CGSize size = [self overlaySize];
    self.panelContainer.frame = CGRectMake(0, 0, size.width, size.height);
    CGFloat w = MIN(340, size.width - 32);
    CGFloat h = MIN(460, size.height - 100);
    self.cardView.frame = CGRectMake((size.width - w) / 2, (size.height - h) / 2, w, h);
    self.tableView.frame = CGRectMake(0, 82, w, h - 82);
    self.subTitleLabel.frame = CGRectMake(16, 38, w - 32, 16);
    self.statusLabel.frame = CGRectMake(16, 56, w - 32, 22);
}

- (void)refreshHeader {
    NSString *lang = [self languageNameForCode:[ATPrefs targetLanguage]];
    self.subTitleLabel.text = [NSString stringWithFormat:@"已注入运行 · 引擎：%@ · 目标：%@",
                               ATDisplayNameForEngine([ATPrefs engine]), lang];
}

- (NSString *)languageNameForCode:(NSString *)code {
    for (NSArray *pair in ATLanguageOptions()) {
        if ([pair[0] isEqualToString:code]) return pair[1];
    }
    return code;
}

#pragma mark - 打开 / 关闭

- (void)openPanel {
    @try {
        [self ensureWindow];
        [self syncBallVisibility];
        [self refreshHeader];
        [self.tableView reloadData];
        [self layoutPanel];
        self.panelContainer.hidden = NO;
        self.panelVisible = YES;
        // 刻意不调用 makeKeyAndVisible：面板交互不需要键盘，避免宿主 App 生命周期异常
    } @catch (NSException *exception) {
        NSLog(@"[太阳汉化] openPanel exception: %@", exception);
        self.panelContainer.hidden = YES;
        self.panelVisible = NO;
    }
}

- (void)closePanel {
    self.panelVisible = NO;
    self.panelContainer.hidden = YES;
    [self.tableView endEditing:YES];
}

- (void)backdropTapped {
    [self closePanel];
}

- (void)openDetailedSettings {
    [self closePanel];
    [ATSettingsViewController presentSettings];
}

- (void)testTranslate {
    NSString *engine = [ATPrefs engine];
    self.statusLabel.text = [NSString stringWithFormat:@"%@ 翻译中…", ATDisplayNameForEngine(engine)];
    [[ATTranslateManager sharedManager] translateText:@"Hello, 太阳汉化"
                                               engine:engine
                                                   to:[ATPrefs targetLanguage]
                                           completion:^(NSString * _Nullable result, NSError * _Nullable error) {
        if (result.length) {
            self.statusLabel.text = [NSString stringWithFormat:@"✓ %@", result];
        } else {
            self.statusLabel.text = error.localizedDescription ?: @"翻译失败，请检查网络或密钥";
        }
    }];
}

#pragma mark - UITableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"翻译引擎（点击即时切换）";
        case 1: return @"目标语言";
        case 2: return @"开关";
        case 3: return @"操作";
        default: return nil;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return ATAllEngines().count;
        case 1: return ATLanguageOptions().count;
        case 2: return 3;
        case 3: return 3;
        default: return 0;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ATPanelCell"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ATPanelCell"];
    cell.textLabel.font = [UIFont systemFontOfSize:14];
    cell.textLabel.textColor = [UIColor labelColor];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    if (indexPath.section == 0) {
        NSString *engine = ATAllEngines()[indexPath.row];
        cell.textLabel.text = ATDisplayNameForEngine(engine);
        if ([engine isEqualToString:[ATPrefs engine]]) {
            cell.textLabel.textColor = [UIColor colorWithRed:1.0 green:0.45 blue:0.12 alpha:1.0];
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
        }
    } else if (indexPath.section == 1) {
        NSArray *pair = ATLanguageOptions()[indexPath.row];
        cell.textLabel.text = pair[1];
        if ([pair[0] isEqualToString:[ATPrefs targetLanguage]]) {
            cell.textLabel.textColor = [UIColor colorWithRed:1.0 green:0.45 blue:0.12 alpha:1.0];
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
        }
    } else if (indexPath.section == 2) {
        NSArray *items = @[@[@"启用选词翻译", ATPrefEnabled],
                           @[@"显示悬浮球", ATPrefFloatingBall],
                           @[@"结果页显示原文", ATPrefShowOriginal]];
        cell.textLabel.text = items[indexPath.row][0];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
        sw.on = [ATPrefs boolForKey:items[indexPath.row][1]];
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        objc_setAssociatedObject(sw, "ATKey", items[indexPath.row][1], OBJC_ASSOCIATION_COPY_NONATOMIC);
        cell.accessoryView = sw;
    } else {
        NSArray *items = @[@"测试翻译（Hello, 太阳汉化）", @"详细设置（密钥 / 配置导入导出）", @"关闭面板"];
        cell.textLabel.text = items[indexPath.row];
        cell.textLabel.textColor = [UIColor systemBlueColor];
    }
    return cell;
}

- (void)switchChanged:(UISwitch *)sw {
    NSString *key = objc_getAssociatedObject(sw, "ATKey");
    if (!key) return;
    [ATPrefs setBool:sw.on forKey:key];
    if ([key isEqualToString:ATPrefFloatingBall]) {
        [self syncBallVisibility];
    }
    [self refreshHeader];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        [ATPrefs setString:ATAllEngines()[indexPath.row] forKey:ATPrefEngine];
        [self refreshHeader];
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    } else if (indexPath.section == 1) {
        [ATPrefs setString:ATLanguageOptions()[indexPath.row][0] forKey:ATPrefTargetLanguage];
        [self refreshHeader];
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
    } else if (indexPath.section == 3) {
        if (indexPath.row == 0) [self testTranslate];
        else if (indexPath.row == 1) [self openDetailedSettings];
        else [self closePanel];
    }
}

@end
