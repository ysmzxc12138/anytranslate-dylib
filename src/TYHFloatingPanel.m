#import "TYHFloatingPanel.h"
#import "ATCommon.h"
#import "ATTranslator.h"
#import "ATSettingsViewController.h"
#import "ATSwizzle.h"
#import "TYHCrashLog.h"
#import "TYHOCR.h"
#import "TYHUnityHook.h"
#import "TYHScreenCapture.h"
#import <objc/runtime.h>

static CGFloat const TYHBallSize = 52.0;
static CGFloat const TYHBallMargin = 12.0;

#pragma mark - 主控制器
// 不创建独立 UIWindow、不覆写 hitTest、不 Swizzle 任何系统方法：
// 直接把球和面板挂到宿主 keyWindow 上，最大程度避免与其他修改插件冲突

@interface TYHFloatingPanel () <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIWindow *hostWindow;
@property (nonatomic, strong) UIView *ballView;
@property (nonatomic, strong) UIView *panelHost;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) UILabel *subTitleLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UITapGestureRecognizer *backdropTap;
@property (nonatomic, copy) NSString *lastTranslation;
@property (nonatomic, assign) BOOL panelVisible;
@property (nonatomic, assign) BOOL built;
@end

static TYHFloatingPanel *sPanel = nil;

@implementation TYHFloatingPanel

+ (instancetype)shared {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sPanel = [[self alloc] init]; });
    return sPanel;
}

+ (void)install {
    TYHFloatingPanel *panel = [self shared];
    [[NSNotificationCenter defaultCenter] addObserver:panel
                                             selector:@selector(onAppNotification:)
                                                 name:UIApplicationDidFinishLaunchingNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:panel
                                             selector:@selector(onAppNotification:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
    if (@available(iOS 13.0, *)) {
        [[NSNotificationCenter defaultCenter] addObserver:panel
                                                 selector:@selector(onAppNotification:)
                                                     name:UISceneDidActivateNotification
                                                   object:nil];
    }
    [[NSNotificationCenter defaultCenter] addObserver:panel
                                             selector:@selector(onOCRStatus:)
                                                 name:TYHOCRStatusNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:panel
                                             selector:@selector(onOCROverlayAttached:)
                                                 name:TYHOCROverlayAttachedNotification
                                               object:nil];
    [TYHOCR install];
    for (int delay = 1; delay <= 8; delay += 2) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [TYHUnityHook tryInstall];
        });
    }
    [panel mountOverlay];
    static NSTimer *sMaintainTimer = nil;
    if (!sMaintainTimer) {
        sMaintainTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                          target:panel
                                                        selector:@selector(maintainViews)
                                                        userInfo:nil
                                                         repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:sMaintainTimer forMode:NSRunLoopCommonModes];
    }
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
    [TYHOCR retainOverlay];
}

- (void)onOCRStatus:(NSNotification *)note {
    NSString *status = note.userInfo[@"status"];
    if (status.length) self.statusLabel.text = status;
}

- (void)onOCROverlayAttached:(NSNotification *)note {
    UIWindow *win = [self hostWindow];
    if (win && self.panelVisible) [self attachView:self.panelHost toWindow:win];
    if (win && [ATPrefs boolForKey:ATPrefFloatingBall]) [self attachView:self.ballView toWindow:win];
}

#pragma mark - 独立 Window 常驻显示

- (UIWindow *)hostWindow {
    UIApplication *app = [UIApplication sharedApplication];
    if (@available(iOS 13.0, *)) {
        UIWindowScene *activeScene = nil;
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            if (scene.activationState == UISceneActivationStateForegroundActive) {
                activeScene = (UIWindowScene *)scene;
                break;
            }
        }
        if (activeScene) {
            for (UIWindow *w in activeScene.windows) {
                if (w.isKeyWindow && !w.hidden && w.bounds.size.width > 0) return w;
            }
            for (UIWindow *w in activeScene.windows) {
                if (!w.hidden && w.bounds.size.width > 0) return w;
            }
        }
    }
    for (UIWindow *w in app.windows) {
        if (w.isKeyWindow && !w.hidden && w.bounds.size.width > 0) return w;
    }
    for (UIWindow *w in app.windows) {
        if (!w.hidden && w.bounds.size.width > 0) return w;
    }
    return app.windows.firstObject;
}

- (CGSize)overlaySize {
    UIWindow *win = self.hostWindow;
    if (win && win.bounds.size.width > 0) return win.bounds.size;
    return [UIScreen mainScreen].bounds.size;
}

- (void)attachView:(UIView *)view toWindow:(UIWindow *)win {
    if (!view || !win) return;
    @try {
        if (view.superview != win) {
            [win addSubview:view];
        }
        [win bringSubviewToFront:view];
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"attach failed: %@", e.reason]];
    }
}

- (void)mountOverlay {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self mountOverlay]; });
        return;
    }
    @try {
        if (!self.built) {
            [self buildBall];
            [self buildPanel];
            self.built = YES;
            [TYHCrashLog trace:@"views built"];
        }
        UIWindow *win = [self hostWindow];
        if (!win) {
            [TYHCrashLog trace:@"no host window"];
            return;
        }
        self.hostWindow = win;
        if ([ATPrefs boolForKey:ATPrefFloatingBall]) {
            [self attachView:self.ballView toWindow:win];
        } else if (self.ballView.superview) {
            [self.ballView removeFromSuperview];
        }
        if (self.panelVisible) {
            [self attachView:self.panelHost toWindow:win];
        }
        [self layoutBall];
        [self layoutPanel];
        [self syncBallVisibility];
        [TYHCrashLog trace:@"host window attached"];
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"mountOverlay exception: %@", e.reason]];
    }
}

// 宿主可能切换/重建 keyWindow，或被其他插件把视图移走，每秒自检恢复
- (void)maintainViews {
    if (![NSThread isMainThread]) return;
    @try {
    UIWindow *win = [self hostWindow];
    if (!win) return;
    BOOL showBall = [ATPrefs boolForKey:ATPrefFloatingBall];
    if (showBall && (self.ballView.superview != win || self.ballView.hidden)) {
        self.ballView.hidden = NO;
        [self attachView:self.ballView toWindow:win];
        [self layoutBall];
        [TYHCrashLog trace:@"ball reattached"];
    } else if (!showBall && self.ballView.superview) {
        [self.ballView removeFromSuperview];
    }
    if (self.panelVisible) {
        if (self.panelHost.superview != win) {
            [self attachView:self.panelHost toWindow:win];
            [self layoutPanel];
            [TYHCrashLog trace:@"panel reattached"];
        } else {
            [win bringSubviewToFront:self.panelHost];
        }
    }
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"maintainViews exception: %@", e.reason]];
    }
}

#pragma mark - 悬浮球（🌞 emoji）

- (void)buildBall {
    UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(0, 0, TYHBallSize, TYHBallSize)];
    ball.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.92];
    ball.layer.cornerRadius = TYHBallSize / 2.0;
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

    // 单击：抓屏翻译 / 再单击还原；长按：打开设置面板
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ballTapped)];
    tap.delegate = self;
    [ball addGestureRecognizer:tap];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(ballLongPressed:)];
    longPress.minimumPressDuration = 0.45;
    longPress.delegate = self;
    [ball addGestureRecognizer:longPress];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ballPanned:)];
    pan.delegate = self;
    [ball addGestureRecognizer:pan];

    self.ballView = ball;
}

- (void)syncBallVisibility {
    BOOL show = [ATPrefs boolForKey:ATPrefFloatingBall];
    self.ballView.hidden = !show;
    if (show) {
        [self attachView:self.ballView toWindow:[self hostWindow]];
    } else {
        [self.ballView removeFromSuperview];
        if (self.panelVisible) [self closePanel];
    }
}

- (void)layoutBall {
    CGSize size = [self overlaySize];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    CGFloat rx = [ud objectForKey:ATPrefBallX] ? [ud floatForKey:ATPrefBallX] : 1.0;
    CGFloat ry = [ud objectForKey:ATPrefBallY] ? [ud floatForKey:ATPrefBallY] : 0.32;
    CGFloat maxX = MAX(TYHBallMargin, size.width - TYHBallSize - TYHBallMargin);
    CGFloat maxY = MAX(60, size.height - TYHBallSize - 90);
    CGFloat x = MIN(MAX(rx * size.width - TYHBallSize / 2, TYHBallMargin), maxX);
    CGFloat y = MIN(MAX(ry * size.height - TYHBallSize / 2, 60), maxY);
    self.ballView.frame = CGRectMake(x, y, TYHBallSize, TYHBallSize);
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
    [TYHCrashLog trace:@"ball tapped"];
    if ([TYHOCR hasOverlay]) {
        [TYHOCR clearOverlay];
        self.statusLabel.text = @"已恢复原始界面";
        [TYHCrashLog trace:@"OCR overlay cleared by tap"];
        return;
    }
    self.statusLabel.text = @"正在抓取画面并翻译…";
    [TYHScreenCapture captureWithCompletion:^(UIImage * _Nullable image) {
        if (image) {
            [TYHOCR recognizeImage:image];
        } else {
            [TYHOCR recognizePasteboardImage];
        }
    }];
}

- (void)ballLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [TYHCrashLog trace:@"ball long pressed"];
    if (self.panelVisible) [self closePanel];
    else [self openPanel];
}

- (void)ballPanned:(UIPanGestureRecognizer *)pan {
    CGSize size = [self overlaySize];
    CGPoint delta = [pan translationInView:self.ballView.superview];
    CGRect f = self.ballView.frame;
    CGFloat maxX = MAX(TYHBallMargin, size.width - TYHBallSize - TYHBallMargin);
    CGFloat maxY = MAX(60, size.height - TYHBallSize - 90);
    f.origin.x = MIN(MAX(f.origin.x + delta.x, TYHBallMargin), maxX);
    f.origin.y = MIN(MAX(f.origin.y + delta.y, 60), maxY);
    self.ballView.frame = f;
    [pan setTranslation:CGPointZero inView:self.ballView.superview];

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        BOOL left = f.origin.x + TYHBallSize / 2 < size.width / 2;
        f.origin.x = left ? TYHBallMargin : maxX;
        self.ballView.frame = f;
        [self saveBallPosition];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == self.backdropTap) {
        if (!self.cardView) return YES;
        CGPoint p = [gestureRecognizer locationInView:self.panelHost];
        return !CGRectContainsPoint(self.cardView.frame, p);
    }
    return YES;
}

#pragma mark - 面板（纯 frame + UIButton）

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
    self.headerView = header;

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
    status.text = @"游戏汉化：截屏 OCR 通用 / Unity 实时 Hook 可选";
    [header addSubview:status];
    self.statusLabel = status;

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 84, w, 300)];
    scroll.backgroundColor = [UIColor systemBackgroundColor];
    scroll.alwaysBounceVertical = YES;
    [card addSubview:scroll];
    self.scrollView = scroll;

    self.panelHost = host;
}

- (void)layoutPanel {
    CGSize size = [self overlaySize];
    self.panelHost.frame = CGRectMake(0, 0, size.width, size.height);
    CGFloat w = MIN(340, size.width - 24);
    CGFloat h = MIN(480, size.height - 100);
    self.cardView.frame = CGRectMake((size.width - w) / 2, (size.height - h) / 2, w, h);
    self.subTitleLabel.frame = CGRectMake(16, 36, w - 32, 16);
    self.statusLabel.frame = CGRectMake(16, 54, w - 32, 26);
    self.headerView.frame = CGRectMake(0, 0, w, 84);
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
    NSArray *switches = @[@[@"启用翻译", ATPrefEnabled],
                          @[@"显示悬浮球", ATPrefFloatingBall],
                          @[@"结果页显示原文", ATPrefShowOriginal],
                          @[@"截屏自动 OCR 汉化（通用）", ATPrefOCRAuto],
                          @[@"Unity 实时 Hook（字体缺字会显示方框）", ATPrefUnityHook],
                          @[@"长按菜单翻译（可选，可能与其他插件冲突）", ATPrefMenuHook]];
    for (NSInteger i = 0; i < switches.count; i++) {
        UIView *row = [[UIView alloc] initWithFrame:CGRectMake(16, y, w - 32, 38)];
        row.backgroundColor = [UIColor secondarySystemBackgroundColor];
        row.layer.cornerRadius = 8;
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, w - 110, 38)];
        label.text = switches[i][0];
        label.font = [UIFont systemFontOfSize:13];
        label.textColor = [UIColor labelColor];
        label.numberOfLines = 2;
        [row addSubview:label];
        UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(w - 84, 4, 51, 31)];
        sw.on = [ATPrefs boolForKey:switches[i][1]];
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        objc_setAssociatedObject(sw, "TYHKey", switches[i][1], OBJC_ASSOCIATION_COPY_NONATOMIC);
        [row addSubview:sw];
        [scroll addSubview:row];
        y += 42;
    }

    y += 6;
    [scroll addSubview:[self sectionLabelAtY:&y width:w text:@"操作"]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"翻译剪贴板内容（无需 Hook，推荐）"
                                 selected:NO tag:0 action:@selector(translateClipboard)]];
    if (self.lastTranslation.length) {
        [scroll addSubview:[self rowButtonAtY:&y width:w title:@"复制上次译文"
                                     selected:NO tag:0 action:@selector(copyLastTranslation)]];
    }
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"识别剪贴板截图（截屏后点复制）"
                                 selected:NO tag:0 action:@selector(recognizeScreenshot)]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"清除 OCR 中文覆盖"
                                 selected:NO tag:0 action:@selector(clearOCROverlay)]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"测试翻译（Hello, 太阳汉化）"
                                 selected:NO tag:0 action:@selector(testTranslate)]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"详细设置（密钥 / 配置导入导出）"
                                 selected:NO tag:0 action:@selector(openDetailedSettings)]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"查看 / 复制崩溃与运行日志"
                                 selected:NO tag:0 action:@selector(showCrashLog)]];
    [scroll addSubview:[self rowButtonAtY:&y width:w title:@"关闭面板"
                                 selected:NO tag:0 action:@selector(closePanel)]];

    scroll.contentSize = CGSizeMake(w, y + 16);
}

- (void)refreshHeader {
    NSString *lang = [self languageNameForCode:[ATPrefs targetLanguage]];
    self.subTitleLabel.text = [NSString stringWithFormat:@"引擎：%@ · 目标：%@ · Unity:%@",
                               ATDisplayNameForEngine([ATPrefs engine]), lang,
                               [TYHUnityHook isInstalled] ? @"已启用" : @"未启用"];
}

- (NSString *)languageNameForCode:(NSString *)code {
    for (NSArray *pair in ATLanguageOptions()) {
        if ([pair[0] isEqualToString:code]) return pair[1];
    }
    return code;
}

#pragma mark - 交互

- (void)openPanel {
    [TYHCrashLog trace:@"openPanel begin"];
    @try {
        [self mountOverlay];
        [TYHCrashLog trace:@"openPanel mounted"];
        [self syncBallVisibility];
        [self refreshHeader];
        [self layoutPanel];
        [TYHCrashLog trace:@"openPanel laid out"];
        self.panelVisible = YES;
        self.panelHost.hidden = NO;
        [self attachView:self.panelHost toWindow:[self hostWindow]];
        [TYHCrashLog trace:@"openPanel done"];
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"openPanel exception: %@", e.reason]];
    }
}

- (void)closePanel {
    self.panelVisible = NO;
    self.panelHost.hidden = YES;
    [self.panelHost removeFromSuperview];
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
    NSString *key = objc_getAssociatedObject(sw, "TYHKey");
    if (!key) return;
    [ATPrefs setBool:sw.on forKey:key];
    if ([key isEqualToString:ATPrefFloatingBall]) [self syncBallVisibility];
    if ([key isEqualToString:ATPrefMenuHook]) [ATInjector setMenuHookEnabled:sw.on];
    if ([key isEqualToString:ATPrefUnityHook] && sw.on) [TYHUnityHook tryInstall];
    if ([key isEqualToString:ATPrefOCRAuto]) {
        self.statusLabel.text = sw.on ? @"已开启：截屏后点「复制」即自动叠加中文" : @"已关闭截屏自动 OCR";
    }
    [self refreshHeader];
    [self renderRows];
}

- (void)recognizeScreenshot {
    [self closePanel];
    [TYHOCR recognizePasteboardImage];
}

- (void)clearOCROverlay {
    [TYHOCR clearOverlay];
}

- (void)openDetailedSettings {
    [self closePanel];
    [ATSettingsViewController presentSettings];
}

- (void)translateClipboard {
    NSString *text = [[UIPasteboard generalPasteboard] string];
    if (!text.length) {
        self.statusLabel.text = @"剪贴板为空，请先复制要翻译的文本";
        return;
    }
    [self translateText:text];
}

- (void)testTranslate {
    [self translateText:@"Hello, 太阳汉化"];
}

- (void)translateText:(NSString *)text {
    NSString *engine = [ATPrefs engine];
    [TYHCrashLog trace:[NSString stringWithFormat:@"translate start engine=%@", engine]];
    self.statusLabel.text = [NSString stringWithFormat:@"%@ 翻译中…", ATDisplayNameForEngine(engine)];
    [[ATTranslateManager sharedManager] translateText:text
                                               engine:engine
                                                   to:[ATPrefs targetLanguage]
                                           completion:^(NSString * _Nullable result, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (result.length) {
                self.lastTranslation = result;
                self.statusLabel.text = [NSString stringWithFormat:@"✓ %@", result];
                [self renderRows];
                [TYHCrashLog trace:@"translate success"];
            } else {
                self.statusLabel.text = error.localizedDescription ?: @"翻译失败，请检查网络或密钥";
                [TYHCrashLog trace:[NSString stringWithFormat:@"translate failed: %@", error.localizedDescription]];
            }
        });
    }];
}

- (void)copyLastTranslation {
    if (self.lastTranslation.length) {
        [[UIPasteboard generalPasteboard] setString:self.lastTranslation];
        self.statusLabel.text = @"译文已复制到剪贴板";
    }
}

- (void)showCrashLog {
    NSString *log = [TYHCrashLog crashLog];
    NSString *trace = [TYHCrashLog traceLog];
    NSString *combined = [NSString stringWithFormat:@"=== CRASH ===\n%@\n=== TRACE ===\n%@", log, trace];
    [[UIPasteboard generalPasteboard] setString:combined];
    self.statusLabel.text = log.length ? @"崩溃与运行日志已复制" : @"暂无崩溃日志，运行日志已复制";
    CGFloat w = self.scrollView.bounds.size.width;
    CGFloat y = self.scrollView.contentSize.height + 8;
    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(16, y, w - 32, 160)];
    tv.text = combined;
    tv.font = [UIFont systemFontOfSize:10];
    tv.backgroundColor = [UIColor secondarySystemBackgroundColor];
    tv.textColor = [UIColor labelColor];
    tv.editable = NO;
    tv.layer.cornerRadius = 8;
    [self.scrollView addSubview:tv];
    UIButton *clear = [UIButton buttonWithType:UIButtonTypeSystem];
    clear.frame = CGRectMake(16, y + 168, w - 32, 36);
    [clear setTitle:@"清除崩溃日志" forState:UIControlStateNormal];
    [clear addTarget:self action:@selector(clearCrashLogTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:clear];
    self.scrollView.contentSize = CGSizeMake(w, y + 212);
    [self.scrollView scrollRectToVisible:CGRectMake(0, y - 40, w, 200) animated:YES];
}

- (void)clearCrashLogTapped {
    [TYHCrashLog clearCrashLog];
    [self renderRows];
    self.statusLabel.text = @"已清除崩溃日志";
}

@end
