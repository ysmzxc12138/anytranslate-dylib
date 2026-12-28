#import "ATFloatingPanel.h"
#import "ATCommon.h"
#import "ATTranslator.h"
#import "ATSettingsViewController.h"
#import <objc/runtime.h>
#import <execinfo.h>
#import <signal.h>
#import <unistd.h>
#import <fcntl.h>
#import <stdio.h>
#import <time.h>

static CGFloat const ATBallSize = 52.0;
static CGFloat const ATBallMargin = 12.0;

#pragma mark - 崩溃日志捕获（写入宿主 App Documents，便于定位）

static char gCrashPath[1024] = {0};
static NSUncaughtExceptionHandler *gPrevExceptionHandler = NULL;
static struct sigaction gPrevSig[4];
static int const gSigNums[4] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL};

static void ATAppendCrashLog(const char *tag, const char *msg) {
    if (gCrashPath[0] == '\0') return;
    int fd = open(gCrashPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0) return;
    time_t now = time(NULL);
    struct tm tmNow;
    localtime_r(&now, &tmNow);
    char ts[64];
    strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tmNow);
    dprintf(fd, "\n=== [%s] %s ===\n", ts, tag);
    if (msg) dprintf(fd, "%s\n", msg);
    void *frames[64];
    int count = backtrace(frames, 64);
    backtrace_symbols_fd(frames, count, fd);
    close(fd);
}

static void ATUncaughtExceptionHandler(NSException *exception) {
    NSString *desc = [NSString stringWithFormat:@"%@: %@\n%@",
                      exception.name, exception.reason,
                      [exception.callStackSymbols componentsJoinedByString:@"\n"]];
    ATAppendCrashLog("NSException", desc.UTF8String);
    if (gPrevExceptionHandler) gPrevExceptionHandler(exception);
}

static void ATSignalHandler(int sig) {
    const char *name = "SIG";
    if (sig == SIGABRT) name = "SIGABRT";
    else if (sig == SIGSEGV) name = "SIGSEGV";
    else if (sig == SIGBUS) name = "SIGBUS";
    else if (sig == SIGILL) name = "SIGILL";
    ATAppendCrashLog(name, "signal received");
    for (int i = 0; i < 4; i++) {
        if (gSigNums[i] != sig) continue;
        struct sigaction old = gPrevSig[i];
        if (old.sa_handler == SIG_DFL) {
            sigaction(sig, &old, NULL);
            raise(sig);
        } else if (old.sa_handler && old.sa_handler != SIG_IGN) {
            old.sa_handler(sig);
        }
        return;
    }
}

static void ATInstallCrashRecorder(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        if (!docs.length) docs = NSHomeDirectory();
        NSString *path = [docs stringByAppendingPathComponent:@"太阳汉化_crash.log"];
        snprintf(gCrashPath, sizeof(gCrashPath), "%s", path.UTF8String);
        gPrevExceptionHandler = NSGetUncaughtExceptionHandler();
        NSSetUncaughtExceptionHandler(&ATUncaughtExceptionHandler);
        for (int i = 0; i < 4; i++) {
            struct sigaction sa;
            memset(&sa, 0, sizeof(sa));
            sa.sa_handler = ATSignalHandler;
            sigemptyset(&sa.sa_mask);
            sa.sa_flags = SA_RESTART;
            sigaction(gSigNums[i], &sa, &gPrevSig[i]);
        }
    });
}

static NSString *ATReadCrashLog(void) {
    if (gCrashPath[0] == '\0') return @"";
    NSString *path = [NSString stringWithUTF8String:gCrashPath];
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
}

static void ATClearCrashLog(void) {
    if (gCrashPath[0] == '\0') return;
    unlink(gCrashPath);
}

#pragma mark - 透明覆盖层：只放行悬浮球与面板，其余触摸穿透给宿主 App

@interface ATOverlayView : UIView
@property (nonatomic, weak) UIView *ballView;
@property (nonatomic, weak) UIView *panelHost;
@end

@implementation ATOverlayView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) return nil;
    UIView *panel = self.panelHost;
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

#pragma mark - 主控制器

@interface ATFloatingPanel () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) ATOverlayView *overlay;
@property (nonatomic, strong) UIView *ballView;
@property (nonatomic, strong) UIView *panelHost;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UILabel *subTitleLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UITapGestureRecognizer *backdropTap;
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
    ATInstallCrashRecorder();
    // 若上次发生过崩溃，启动时自动把崩溃堆栈复制到剪贴板（同一份日志只复制一次）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *log = ATReadCrashLog();
        if (log.length) {
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            if (![[ud stringForKey:@"ATCopiedCrashLog"] isEqualToString:log]) {
                [[UIPasteboard generalPasteboard] setString:log];
                [ud setObject:log forKey:@"ATCopiedCrashLog"];
                [ud synchronize];
            }
        }
    });
    ATFloatingPanel *panel = [self shared];
    [[NSNotificationCenter defaultCenter] addObserver:panel
                                             selector:@selector(onAppNotification:)
                                                 name:UIApplicationDidFinishLaunchingNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:panel
                                             selector:@selector(onAppNotification:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:panel
                                             selector:@selector(onAppNotification:)
                                                 name:UIWindowDidBecomeKeyNotification
                                               object:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
        [panel mountOverlay];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [panel mountOverlay];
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

- (void)onAppNotification:(NSNotification *)note {
    [self mountOverlay];
}

#pragma mark - 挂载到宿主 keyWindow（不新建 UIWindow）

- (UIWindow *)hostWindow {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow && w != self.overlay) return w;
            }
        }
    }
    UIWindow *key = [UIApplication sharedApplication].keyWindow;
    if (key && key != self.overlay) return key;
    return nil;
}

- (CGSize)overlaySize {
    if (self.overlay && self.overlay.bounds.size.width > 0) return self.overlay.bounds.size;
    return [UIScreen mainScreen].bounds.size;
}

- (void)mountOverlay {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self mountOverlay]; });
        return;
    }
    UIWindow *host = [self hostWindow];
    if (!host) return;
    if (!self.built) {
        [self buildBall];
        [self buildPanel];
        self.built = YES;
    }
    ATOverlayView *ov = self.overlay;
    if (!ov) {
        ov = [[ATOverlayView alloc] initWithFrame:host.bounds];
        ov.backgroundColor = [UIColor clearColor];
        ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        ov.ballView = self.ballView;
        ov.panelHost = self.panelHost;
        self.overlay = ov;
    }
    if (ov.superview != host) {
        [host addSubview:ov];
    }
    [host bringSubviewToFront:ov];
    ov.frame = host.bounds;
    [self layoutBall];
    [self layoutPanel];
    [self syncBallVisibility];
}

#pragma mark - 悬浮球（🌞 emoji）

- (void)buildBall {
    UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(0, 0, ATBallSize, ATBallSize)];
    ball.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.92];
    ball.layer.cornerRadius = ATBallSize / 2.0;
    ball.clipsToBounds = YES;
    ball.layer.shadowColor = [UIColor blackColor].CGColor;
    ball.layer.shadowOpacity = 0.25;
    ball.layer.shadowRadius = 5;
    ball.layer.shadowOffset = CGSizeMake(0, 2);

    UILabel *emoji = [[UILabel alloc] initWithFrame:ball.bounds];
    emoji.text = @"🌞";
    emoji.font = [UIFont systemFontOfSize:30];
    emoji.textAlignment = NSTextAlignmentCenter;
    emoji.backgroundColor = [UIColor clearColor];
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
    self.overlay.ballView = self.ballView;
    if (!show && self.panelVisible) [self closePanel];
}

- (void)layoutBall {
    CGSize size = [self overlaySize];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    CGFloat rx = [ud objectForKey:ATPrefBallX] ? [ud floatForKey:ATPrefBallX] : 1.0;
    CGFloat ry = [ud objectForKey:ATPrefBallY] ? [ud floatForKey:ATPrefBallY] : 0.32;
    CGFloat maxX = MAX(ATBallMargin, size.width - ATBallSize - ATBallMargin);
    CGFloat maxY = MAX(60, size.height - ATBallSize - 90);
    CGFloat x = MIN(MAX(rx * size.width - ATBallSize / 2, ATBallMargin), maxX);
    CGFloat y = MIN(MAX(ry * size.height - ATBallSize / 2, 60), maxY);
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
    if (self.panelVisible) [self closePanel];
    else [self openPanel];
}

- (void)ballPanned:(UIPanGestureRecognizer *)pan {
    CGSize size = [self overlaySize];
    CGPoint delta = [pan translationInView:self.overlay];
    CGRect f = self.ballView.frame;
    CGFloat maxX = MAX(ATBallMargin, size.width - ATBallSize - ATBallMargin);
    CGFloat maxY = MAX(60, size.height - ATBallSize - 90);
    f.origin.x = MIN(MAX(f.origin.x + delta.x, ATBallMargin), maxX);
    f.origin.y = MIN(MAX(f.origin.y + delta.y, 60), maxY);
    self.ballView.frame = f;
    [pan setTranslation:CGPointZero inView:self.overlay];

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        BOOL left = f.origin.x + ATBallSize / 2 < size.width / 2;
        f.origin.x = left ? ATBallMargin : maxX;
        self.ballView.frame = f;
        [self saveBallPosition];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    // tap 与 pan 互斥，避免拖动后误触发点击
    return NO;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.backdropTap) {
        CGPoint p = [gestureRecognizer locationInView:self.panelHost];
        return !CGRectContainsPoint(self.cardView.frame, p);
    }
    return YES;
}

#pragma mark - 面板（纯 frame + UIButton，无 UITableView / Auto Layout）

- (void)buildPanel {
    UIView *host = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    host.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    host.hidden = YES;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped)];
    tap.delegate = self;
    [host addGestureRecognizer:tap];
    self.backdropTap = tap;

    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.backgroundColor = [UIColor systemBackgroundColor];
    card.layer.cornerRadius = 16;
    card.clipsToBounds = YES;
    [host addSubview:card];
    self.cardView = card;

    CGFloat w = [UIScreen mainScreen].bounds.size.width - 32;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 84)];
    header.backgroundColor = [UIColor secondarySystemBackgroundColor];
    [card addSubview:header];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, w - 60, 26)];
    title.text = @"🌞 太阳汉化";
    title.font = [UIFont boldSystemFontOfSize:19];
    title.textColor = [UIColor labelColor];
    [header addSubview:title];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(w - 44, 4, 38, 34);
    [close setTitle:@"✕" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    [close addTarget:self action:@selector(closePanel) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:close];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16, 36, w - 32, 16)];
    sub.font = [UIFont systemFontOfSize:11];
    sub.textColor = [UIColor secondaryLabelColor];
    [header addSubview:sub];
    self.subTitleLabel = sub;

    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(16, 54, w - 32, 26)];
    status.font = [UIFont systemFontOfSize:11];
    status.textColor = [UIColor colorWithRed:0.9 green:0.4 blue:0.1 alpha:1.0];
    status.numberOfLines = 2;
    status.text = @"点击引擎即时切换";
    [header addSubview:status];
    self.statusLabel = status;

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 84, w, 300)];
    scroll.backgroundColor = [UIColor systemBackgroundColor];
    scroll.alwaysBounceVertical = YES;
    [card addSubview:scroll];
    self.scrollView = scroll;

    self.panelHost = host;
    self.overlay.panelHost = host;
}

- (void)layoutPanel {
    CGSize size = [self overlaySize];
    self.overlay.frame = CGRectMake(0, 0, size.width, size.height);
    self.panelHost.frame = CGRectMake(0, 0, size.width, size.height);
    CGFloat w = MIN(340, size.width - 24);
    CGFloat h = MIN(480, size.height - 100);
    self.cardView.frame = CGRectMake((size.width - w) / 2, (size.height - h) / 2, w, h);
    self.subTitleLabel.frame = CGRectMake(16, 36, w - 32, 16);
    self.statusLabel.frame = CGRectMake(16, 54, w - 32, 26);
    UIView *header = self.cardView.subviews.firstObject;
    header.frame = CGRectMake(0, 0, w, 84);
    self.scrollView.frame = CGRectMake(0, 84, w, h - 84);
    [self renderRows];
}

- (UILabel *)sectionLabelAtY:(CGFloat *)y width:(CGFloat)w text:(NSString *)text {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(16, *y, w - 32, 22)];
    label.text = text;
    label.font = [UIFont boldSystemFontOfSize:12];
    label.textColor = [UIColor secondaryLabelColor];
    *y += 26;
    return label;
}

- (UIButton *)rowButtonAtY:(CGFloat *)y width:(CGFloat)w title:(NSString *)title
                    selected:(BOOL)selected tag:(NSInteger)tag action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(16, *y, w - 32, 38);
    btn.tag = tag;
    btn.layer.cornerRadius = 8;
    btn.layer.borderWidth = selected ? 1.5 : 0.5;
    btn.layer.borderColor = selected ? [UIColor colorWithRed:1.0 green:0.45 blue:0.12 alpha:1.0].CGColor
                                     : [UIColor separatorColor].CGColor;
    btn.backgroundColor = selected ? [[UIColor orangeColor] colorWithAlphaComponent:0.12]
                                   : [UIColor secondarySystemBackgroundColor];
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:14];
    [btn setTitleColor:selected ? [UIColor colorWithRed:0.9 green:0.35 blue:0.05 alpha:1.0]
                                : [UIColor labelColor]
               forState:UIControlStateNormal];
    btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    btn.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    *y += 42;
    return btn;
}

- (void)renderRows {
    UIScrollView *scroll = self.scrollView;
    for (UIView *v in [scroll.subviews copy]) [v removeFromSuperview];

    CGFloat w = scroll.bounds.size.width;
    CGFloat y = 10;

    [scroll addSubview:[self sectionLabelAtY:&y width:w text:@"翻译引擎（点击即时切换）"]];
    NSString *currentEngine = [ATPrefs engine];
    NSArray *engines = ATAllEngines();
    for (NSInteger i = 0; i < engines.count; i++) {
        NSString *name = ATDisplayNameForEngine(engines[i]);
        if ([engines[i] isEqualToString:currentEngine]) name = [name stringByAppendingString:@"  ✓"];
        [scroll addSubview:[self rowButtonAtY:&y width:w title:name
                                     selected:[engines[i] isEqualToString:currentEngine]
                                          tag:i action:@selector(engineTapped:)]];
    }

    y += 6;
    [scroll addSubview:[self sectionLabelAtY:&y width:w text:@"目标语言"]];
    NSString *currentLang = [ATPrefs targetLanguage];
    NSArray *langs = ATLanguageOptions();
    for (NSInteger i = 0; i < langs.count; i++) {
        NSString *name = langs[i][1];
        if ([langs[i][0] isEqualToString:currentLang]) name = [name stringByAppendingString:@"  ✓"];
        [scroll addSubview:[self rowButtonAtY:&y width:w title:name
                                     selected:[langs[i][0] isEqualToString:currentLang]
                                          tag:i action:@selector(languageTapped:)]];
    }

    y += 6;
    [scroll addSubview:[self sectionLabelAtY:&y width:w text:@"开关"]];
    NSArray *switches = @[@[@"启用选词翻译", ATPrefEnabled],
                          @[@"显示悬浮球", ATPrefFloatingBall],
                          @[@"结果页显示原文", ATPrefShowOriginal]];
    for (NSInteger i = 0; i < switches.count; i++) {
        UIView *row = [[UIView alloc] initWithFrame:CGRectMake(16, y, w - 32, 38)];
        row.backgroundColor = [UIColor secondarySystemBackgroundColor];
        row.layer.cornerRadius = 8;
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, w - 110, 38)];
        label.text = switches[i][0];
        label.font = [UIFont systemFontOfSize:14];
        label.textColor = [UIColor labelColor];
        [row addSubview:label];
        UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(w - 84, 4, 51, 31)];
        sw.on = [ATPrefs boolForKey:switches[i][1]];
        sw.tag = i;
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        [row addSubview:sw];
        [scroll addSubview:row];
        y += 42;
    }

    y += 6;
    [scroll addSubview:[self sectionLabelAtY:&y width:w text:@"操作"]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"测试翻译（Hello, 太阳汉化）"
                                 selected:NO tag:0 action:@selector(testTranslate)]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"详细设置（密钥 / 配置导入导出）"
                                 selected:NO tag:0 action:@selector(openDetailedSettings)]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"查看 / 复制崩溃日志"
                                 selected:NO tag:0 action:@selector(showCrashLog)]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"关闭面板"
                                 selected:NO tag:0 action:@selector(closePanel)]];

    scroll.contentSize = CGSizeMake(w, y + 16);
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

#pragma mark - 交互

- (void)openPanel {
    [self mountOverlay];
    [self syncBallVisibility];
    [self refreshHeader];
    self.panelHost.hidden = NO;
    self.panelVisible = YES;
    [self layoutPanel];
}

- (void)closePanel {
    self.panelVisible = NO;
    self.panelHost.hidden = YES;
}

- (void)backdropTapped {
    [self closePanel];
}

- (void)engineTapped:(UIButton *)sender {
    NSArray *engines = ATAllEngines();
    if (sender.tag >= 0 && sender.tag < engines.count) {
        [ATPrefs setString:engines[sender.tag] forKey:ATPrefEngine];
        [self refreshHeader];
        [self renderRows];
    }
}

- (void)languageTapped:(UIButton *)sender {
    NSArray *langs = ATLanguageOptions();
    if (sender.tag >= 0 && sender.tag < langs.count) {
        [ATPrefs setString:langs[sender.tag][0] forKey:ATPrefTargetLanguage];
        [self refreshHeader];
        [self renderRows];
    }
}

- (void)switchChanged:(UISwitch *)sw {
    NSArray *keys = @[ATPrefEnabled, ATPrefFloatingBall, ATPrefShowOriginal];
    if (sw.tag < 0 || sw.tag >= keys.count) return;
    [ATPrefs setBool:sw.on forKey:keys[sw.tag]];
    if ([keys[sw.tag] isEqualToString:ATPrefFloatingBall]) [self syncBallVisibility];
    [self refreshHeader];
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
        dispatch_async(dispatch_get_main_queue(), ^{
            if (result.length) {
                self.statusLabel.text = [NSString stringWithFormat:@"✓ %@", result];
            } else {
                self.statusLabel.text = error.localizedDescription ?: @"翻译失败，请检查网络或密钥";
            }
        });
    }];
}

- (void)showCrashLog {
    NSString *log = ATReadCrashLog();
    if (!log.length) {
        self.statusLabel.text = @"暂无崩溃日志";
        return;
    }
    [[UIPasteboard generalPasteboard] setString:log];
    NSString *firstLine = [log componentsSeparatedByString:@"\n"].firstObject ?: @"";
    self.statusLabel.text = [NSString stringWithFormat:@"日志已复制：%@", firstLine];
    // 在面板内直接显示日志内容，无需依赖宿主 ViewController
    CGFloat w = self.scrollView.bounds.size.width;
    CGFloat y = self.scrollView.contentSize.height + 8;
    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(16, y, w - 32, 160)];
    tv.text = log;
    tv.font = [UIFont systemFontOfSize:10];
    tv.backgroundColor = [UIColor secondarySystemBackgroundColor];
    tv.textColor = [UIColor labelColor];
    tv.editable = NO;
    tv.layer.cornerRadius = 8;
    [self.scrollView addSubview:tv];
    self.scrollView.contentSize = CGSizeMake(w, y + 176);

    UIButton *clear = [UIButton buttonWithType:UIButtonTypeSystem];
    clear.frame = CGRectMake(16, y + 168, w - 32, 36);
    [clear setTitle:@"清除崩溃日志" forState:UIControlStateNormal];
    [clear addTarget:self action:@selector(clearCrashLogTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:clear];
    self.scrollView.contentSize = CGSizeMake(w, y + 212);
    [self.scrollView scrollRectToVisible:CGRectMake(0, y - 40, w, 200) animated:YES];
}

- (void)clearCrashLogTapped {
    ATClearCrashLog();
    [self renderRows];
    self.statusLabel.text = @"已清除崩溃日志";
}

@end
