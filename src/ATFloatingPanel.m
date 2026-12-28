#import "ATFloatingPanel.h"
#import "ATCommon.h"
#import "ATTranslator.h"
#import "ATSettingsViewController.h"
#import <objc/runtime.h>

static CGFloat const ATBallSize = 54.0;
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

@interface ATFloatingPanel () <UIGestureRecognizerDelegate, UITextViewDelegate>
@property (nonatomic, strong) ATOverlayWindow *window;
@property (nonatomic, strong) UIView *ballView;
@property (nonatomic, strong) UIView *panelContainer;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *rootStack;
@property (nonatomic, strong) UILabel *headerSubLabel;
@property (nonatomic, strong) NSMutableArray<UIButton *> *engineButtons;
@property (nonatomic, strong) UIButton *languageButton;
@property (nonatomic, strong) NSMutableArray<UIButton *> *languageButtons;
@property (nonatomic, strong) UIView *languageContainer;
@property (nonatomic, strong) UITextView *testInput;
@property (nonatomic, strong) UILabel *testResult;
@property (nonatomic, strong) UILabel *testStatus;
@property (nonatomic, strong) UISwitch *ballSwitch;
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) UISwitch *originalSwitch;
@property (nonatomic, assign) BOOL didDragBall;
@property (nonatomic, assign) BOOL panelVisible;
@end

static ATFloatingPanel *sPanel = nil;
static UIWindow *sPreviousKeyWindow = nil;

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
    // 兜底：部分 App 的 scene 激活通知晚于 constructor，延迟再检查一次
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

#pragma mark - Window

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

- (void)ensureWindow {
    if (self.window && self.window.windowScene == [self activeScene]) return;
    UIWindowScene *scene = [self activeScene];
    ATOverlayWindow *win = scene ? [[ATOverlayWindow alloc] initWithWindowScene:scene]
                                 : [[ATOverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    win.windowLevel = UIWindowLevelNormal + 100;
    win.backgroundColor = [UIColor clearColor];
    win.hidden = NO; // 不 makeKeyAndVisible，避免抢占宿主 App 的键盘与触摸

    ATOverlayWindow *old = self.window;
    self.window = win;
    win.ballView = self.ballView;
    win.panelContainer = self.panelContainer;
    if (self.ballView.superview != win) {
        [win addSubview:self.ballView];
    }
    if (self.panelContainer.superview != win) {
        [win addSubview:self.panelContainer];
    }
    [self layoutBall];
    if (old) {
        old.hidden = YES;
    }
}

#pragma mark - Ball

- (UIView *)ballView {
    if (!_ballView) {
        UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(0, 0, ATBallSize, ATBallSize)];
        ball.layer.cornerRadius = ATBallSize / 2.0;
        ball.clipsToBounds = YES;
        ball.layer.borderWidth = 1.5;
        ball.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.75].CGColor;
        ball.layer.shadowColor = [UIColor blackColor].CGColor;
        ball.layer.shadowOpacity = 0.30;
        ball.layer.shadowRadius = 6;
        ball.layer.shadowOffset = CGSizeMake(0, 2);

        CAGradientLayer *grad = [CAGradientLayer layer];
        grad.frame = ball.bounds;
        grad.colors = @[(id)[UIColor colorWithRed:1.0 green:0.76 blue:0.22 alpha:1.0].CGColor,
                        (id)[UIColor colorWithRed:0.99 green:0.45 blue:0.15 alpha:1.0].CGColor];
        grad.startPoint = CGPointMake(0, 0);
        grad.endPoint = CGPointMake(1, 1);
        [ball.layer insertSublayer:grad atIndex:0];

        UILabel *label = [[UILabel alloc] initWithFrame:ball.bounds];
        label.text = @"汉";
        label.textAlignment = NSTextAlignmentCenter;
        label.textColor = [UIColor whiteColor];
        label.font = [UIFont boldSystemFontOfSize:24];
        label.shadowColor = [UIColor colorWithWhite:0 alpha:0.2];
        label.shadowOffset = CGSizeMake(0, 1);
        [ball addSubview:label];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ballTapped)];
        tap.delegate = self;
        [ball addGestureRecognizer:tap];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ballPanned:)];
        pan.delegate = self;
        [ball addGestureRecognizer:pan];

        _ballView = ball;
        [self syncBallVisibility];
    }
    return _ballView;
}

- (void)syncBallVisibility {
    BOOL show = [ATPrefs boolForKey:ATPrefFloatingBall];
    self.ballView.hidden = !show;
    self.window.ballView = self.ballView;
    if (!show && self.panelVisible) [self closePanel];
    if (self.ballSwitch.on != show) self.ballSwitch.on = show;
}

- (CGSize)overlaySize {
    return self.window ? self.window.bounds.size : [UIScreen mainScreen].bounds.size;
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
    CGFloat rx = (f.origin.x + f.size.width / 2) / size.width;
    CGFloat ry = (f.origin.y + f.size.height / 2) / size.height;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setFloat:rx forKey:ATPrefBallX];
    [ud setFloat:ry forKey:ATPrefBallY];
    [ud synchronize];
}

- (void)ballTapped {
    if (self.didDragBall) {
        self.didDragBall = NO;
        return;
    }
    if (self.panelVisible) [self closePanel];
    else [self openPanel];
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
            // 松手自动吸附到左右边缘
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

#pragma mark - Panel Container

- (UIView *)panelContainer {
    if (!_panelContainer) {
        UIView *container = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
        container.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.42];
        container.hidden = YES;
        container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped)];
        tap.delegate = self;
        [container addGestureRecognizer:tap];
        [container addSubview:self.cardView];
        _panelContainer = container;
        [self.window setPanelContainer:container];
    }
    return _panelContainer;
}

- (void)backdropTapped {
    [self closePanel];
}

#pragma mark - Panel Card

- (UIView *)cardView {
    if (!_cardView) {
        UIView *card = [[UIView alloc] init];
        card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                              | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        card.backgroundColor = [UIColor systemBackgroundColor];
        card.layer.cornerRadius = 16;
        card.clipsToBounds = YES;
        card.layer.shadowColor = [UIColor blackColor].CGColor;
        card.layer.shadowOpacity = 0.28;
        card.layer.shadowRadius = 14;

        UIScrollView *scroll = [[UIScrollView alloc] init];
        scroll.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:scroll];
        self.scrollView = scroll;

        UIStackView *root = [[UIStackView alloc] init];
        root.axis = UILayoutConstraintAxisVertical;
        root.alignment = UIStackViewAlignmentFill;
        root.spacing = 10;
        root.translatesAutoresizingMaskIntoConstraints = NO;
        [scroll addSubview:root];
        self.rootStack = root;

        [NSLayoutConstraint activateConstraints:@[
            [scroll.topAnchor constraintEqualToAnchor:card.topAnchor],
            [scroll.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
            [scroll.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
            [scroll.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],

            [root.topAnchor constraintEqualToAnchor:scroll.topAnchor constant:14],
            [root.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:16],
            [root.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:-16],
            [root.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:-14],
            [root.widthAnchor constraintEqualToAnchor:scroll.widthAnchor constant:-32]
        ]];

        [self buildHeader];
        [self buildEngineSection];
        [self buildLanguageSection];
        [self buildSwitches];
        [self buildTestSection];
        [self buildFooter];
    }
    return _cardView;
}

- (UILabel *)sectionTitle:(NSString *)title {
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont boldSystemFontOfSize:13];
    label.textColor = [UIColor secondaryLabelColor];
    return label;
}

- (void)buildHeader {
    UIView *row = [[UIView alloc] init];
    UILabel *title = [[UILabel alloc] init];
    title.text = @"☀ 太阳汉化";
    title.font = [UIFont boldSystemFontOfSize:20];
    title.textColor = [UIColor labelColor];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:title];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"✕" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightMedium];
    [close addTarget:self action:@selector(closePanel) forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:34],
        [title.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [title.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [close.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [close.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [close.widthAnchor constraintEqualToConstant:34],
        [close.heightAnchor constraintEqualToConstant:34]
    ]];
    [self.rootStack addArrangedSubview:row];

    UILabel *sub = [[UILabel alloc] init];
    sub.font = [UIFont systemFontOfSize:12];
    sub.textColor = [UIColor tertiaryLabelColor];
    sub.numberOfLines = 2;
    [self.rootStack addArrangedSubview:sub];
    self.headerSubLabel = sub;
    [self refreshHeader];
}

- (void)refreshHeader {
    self.headerSubLabel.text = [NSString stringWithFormat:@"已注入运行 · 当前引擎：%@ · 目标：%@",
                                ATDisplayNameForEngine([ATPrefs engine]),
                                [self languageNameForCode:[ATPrefs targetLanguage]]];
}

- (NSString *)languageNameForCode:(NSString *)code {
    for (NSArray *pair in ATLanguageOptions()) {
        if ([pair[0] isEqualToString:code]) return pair[1];
    }
    return code;
}

- (void)buildEngineSection {
    [self.rootStack addArrangedSubview:[self sectionTitle:@"翻译引擎（点击即时切换）"]];
    self.engineButtons = [NSMutableArray array];
    for (NSString *engine in ATAllEngines()) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        btn.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
        btn.layer.cornerRadius = 9;
        btn.clipsToBounds = YES;
        [btn addTarget:self action:@selector(engineTapped:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(btn, "ATEngine", engine, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [btn.heightAnchor constraintEqualToConstant:40].active = YES;
        [self.engineButtons addObject:btn];
        [self.rootStack addArrangedSubview:btn];
    }
    [self refreshEngineButtons];
}

- (void)refreshEngineButtons {
    NSString *current = [ATPrefs engine];
    for (UIButton *btn in self.engineButtons) {
        NSString *engine = objc_getAssociatedObject(btn, "ATEngine");
        BOOL selected = [engine isEqualToString:current];
        btn.backgroundColor = selected ? [UIColor colorWithRed:1.0 green:0.55 blue:0.16 alpha:1.0]
                                       : [UIColor secondarySystemBackgroundColor];
        [btn setTitleColor:selected ? [UIColor whiteColor] : [UIColor labelColor] forState:UIControlStateNormal];
        NSString *name = ATDisplayNameForEngine(engine);
        [btn setTitle:selected ? [NSString stringWithFormat:@"✓  %@", name] : name
             forState:UIControlStateNormal];
    }
    [self refreshHeader];
}

- (void)engineTapped:(UIButton *)sender {
    NSString *engine = objc_getAssociatedObject(sender, "ATEngine");
    if (!engine) return;
    [ATPrefs setString:engine forKey:ATPrefEngine];
    [self refreshEngineButtons];
    [self refreshHeader];
}

- (void)buildLanguageSection {
    [self.rootStack addArrangedSubview:[self sectionTitle:@"目标语言"]];
    UIButton *langBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    langBtn.titleLabel.font = [UIFont systemFontOfSize:14];
    langBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    langBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    langBtn.backgroundColor = [UIColor secondarySystemBackgroundColor];
    langBtn.layer.cornerRadius = 9;
    [langBtn addTarget:self action:@selector(toggleLanguageList) forControlEvents:UIControlEventTouchUpInside];
    [langBtn.heightAnchor constraintEqualToConstant:40].active = YES;
    [self.rootStack addArrangedSubview:langBtn];
    self.languageButton = langBtn;
    [self refreshLanguageButton];

    UIView *list = [[UIView alloc] init];
    list.hidden = YES;
    UIStackView *listStack = [[UIStackView alloc] init];
    listStack.axis = UILayoutConstraintAxisVertical;
    listStack.spacing = 4;
    listStack.translatesAutoresizingMaskIntoConstraints = NO;
    [list addSubview:listStack];
    [NSLayoutConstraint activateConstraints:@[
        [listStack.topAnchor constraintEqualToAnchor:list.topAnchor],
        [listStack.leadingAnchor constraintEqualToAnchor:list.leadingAnchor],
        [listStack.trailingAnchor constraintEqualToAnchor:list.trailingAnchor],
        [listStack.bottomAnchor constraintEqualToAnchor:list.bottomAnchor]
    ]];
    self.languageButtons = [NSMutableArray array];
    for (NSArray *pair in ATLanguageOptions()) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.titleLabel.font = [UIFont systemFontOfSize:13];
        btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        btn.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
        btn.backgroundColor = [UIColor tertiarySystemBackgroundColor];
        btn.layer.cornerRadius = 7;
        [btn.heightAnchor constraintEqualToConstant:32].active = YES;
        [btn addTarget:self action:@selector(languageTapped:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(btn, "ATLang", pair[0], OBJC_ASSOCIATION_COPY_NONATOMIC);
        [self.languageButtons addObject:btn];
        [listStack addArrangedSubview:btn];
    }
    [self.rootStack addArrangedSubview:list];
    self.languageContainer = list;
    [self refreshLanguageButtons];
}

- (void)refreshLanguageButton {
    NSString *name = [self languageNameForCode:[ATPrefs targetLanguage]];
    [self.languageButton setTitle:[NSString stringWithFormat:@"%@  ▾", name]
                         forState:UIControlStateNormal];
}

- (void)refreshLanguageButtons {
    NSString *current = [ATPrefs targetLanguage];
    for (UIButton *btn in self.languageButtons) {
        NSString *code = objc_getAssociatedObject(btn, "ATLang");
        BOOL selected = [code isEqualToString:current];
        [btn setTitle:selected ? [NSString stringWithFormat:@"✓  %@", [self languageNameForCode:code]]
                              : [self languageNameForCode:code]
             forState:UIControlStateNormal];
        [btn setTitleColor:selected ? [UIColor colorWithRed:1.0 green:0.45 blue:0.15 alpha:1.0]
                                   : [UIColor labelColor]
                   forState:UIControlStateNormal];
    }
    [self refreshLanguageButton];
    [self refreshHeader];
}

- (void)toggleLanguageList {
    self.languageContainer.hidden = !self.languageContainer.hidden;
}

- (void)languageTapped:(UIButton *)sender {
    NSString *code = objc_getAssociatedObject(sender, "ATLang");
    if (!code) return;
    [ATPrefs setString:code forKey:ATPrefTargetLanguage];
    self.languageContainer.hidden = YES;
    [self refreshLanguageButtons];
}

- (UISwitch *)switchRow:(NSString *)title key:(NSString *)key action:(SEL)action {
    UIView *row = [[UIView alloc] init];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont systemFontOfSize:14];
    label.textColor = [UIColor labelColor];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:label];

    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = [ATPrefs boolForKey:key];
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    sw.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:sw];

    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:36],
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [sw.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [sw.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]
    ]];
    [self.rootStack addArrangedSubview:row];
    return sw;
}

- (void)buildSwitches {
    [self.rootStack addArrangedSubview:[self sectionTitle:@"开关"]];
    self.enableSwitch = [self switchRow:@"启用选词翻译" key:ATPrefEnabled action:@selector(enableChanged:)];
    self.ballSwitch = [self switchRow:@"显示悬浮球" key:ATPrefFloatingBall action:@selector(ballChanged:)];
    self.originalSwitch = [self switchRow:@"结果页显示原文" key:ATPrefShowOriginal action:@selector(originalChanged:)];
}

- (void)enableChanged:(UISwitch *)sw {
    [ATPrefs setBool:sw.on forKey:ATPrefEnabled];
}

- (void)ballChanged:(UISwitch *)sw {
    [ATPrefs setBool:sw.on forKey:ATPrefFloatingBall];
    [self syncBallVisibility];
}

- (void)originalChanged:(UISwitch *)sw {
    [ATPrefs setBool:sw.on forKey:ATPrefShowOriginal];
}

- (void)buildTestSection {
    [self.rootStack addArrangedSubview:[self sectionTitle:@"翻译测试（验证引擎是否可用）"]];

    UITextView *input = [[UITextView alloc] init];
    input.font = [UIFont systemFontOfSize:14];
    input.textColor = [UIColor labelColor];
    input.backgroundColor = [UIColor secondarySystemBackgroundColor];
    input.layer.cornerRadius = 9;
    input.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    input.text = @"Hello, solar localization";
    input.translatesAutoresizingMaskIntoConstraints = NO;
    [input.heightAnchor constraintEqualToConstant:62].active = YES;
    [self.rootStack addArrangedSubview:input];
    self.testInput = input;

    UIButton *go = [UIButton buttonWithType:UIButtonTypeSystem];
    [go setTitle:@"立即翻译" forState:UIControlStateNormal];
    go.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    go.backgroundColor = [UIColor colorWithRed:1.0 green:0.55 blue:0.16 alpha:1.0];
    [go setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    go.layer.cornerRadius = 9;
    [go addTarget:self action:@selector(testTranslate) forControlEvents:UIControlEventTouchUpInside];
    [go.heightAnchor constraintEqualToConstant:38].active = YES;
    [self.rootStack addArrangedSubview:go];

    UILabel *result = [[UILabel alloc] init];
    result.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    result.textColor = [UIColor labelColor];
    result.numberOfLines = 0;
    [self.rootStack addArrangedSubview:result];
    self.testResult = result;

    UILabel *status = [[UILabel alloc] init];
    status.font = [UIFont systemFontOfSize:11];
    status.textColor = [UIColor tertiaryLabelColor];
    status.numberOfLines = 0;
    status.text = @"选择引擎后点「立即翻译」，失败会显示具体原因";
    [self.rootStack addArrangedSubview:status];
    self.testStatus = status;
}

- (void)testTranslate {
    NSString *text = [self.testInput.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length) {
        self.testStatus.text = @"请先输入要翻译的文本";
        return;
    }
    NSString *engine = [ATPrefs engine];
    self.testResult.text = @"";
    self.testStatus.text = [NSString stringWithFormat:@"%@ 翻译中…", ATDisplayNameForEngine(engine)];
    [[ATTranslateManager sharedManager] translateText:text
                                               engine:engine
                                                   to:[ATPrefs targetLanguage]
                                           completion:^(NSString * _Nullable result, NSError * _Nullable error) {
        if (result.length) {
            self.testResult.text = result;
            self.testStatus.text = [NSString stringWithFormat:@"成功 · 引擎：%@", ATDisplayNameForEngine(engine)];
        } else {
            self.testStatus.text = error.localizedDescription ?: @"翻译失败，请检查网络或密钥";
        }
    }];
}

- (void)buildFooter {
    UIButton *more = [UIButton buttonWithType:UIButtonTypeSystem];
    [more setTitle:@"详细设置（密钥 / 配置导入导出）" forState:UIControlStateNormal];
    more.titleLabel.font = [UIFont systemFontOfSize:13];
    [more addTarget:self action:@selector(openDetailedSettings) forControlEvents:UIControlEventTouchUpInside];
    [more.heightAnchor constraintEqualToConstant:34].active = YES;
    [self.rootStack addArrangedSubview:more];

    UILabel *tip = [[UILabel alloc] init];
    tip.text = @"也可在任意输入框长按选中文本 →「翻译」使用选词翻译";
    tip.font = [UIFont systemFontOfSize:11];
    tip.textColor = [UIColor tertiaryLabelColor];
    tip.numberOfLines = 0;
    [self.rootStack addArrangedSubview:tip];
}

- (void)openDetailedSettings {
    [self closePanel];
    [ATSettingsViewController presentSettings];
}

#pragma mark - Open / Close

- (void)openPanel {
    [self ensureWindow];
    [self cardView]; // 确保面板控件已构建
    [self syncBallVisibility];
    [self refreshEngineButtons];
    [self refreshLanguageButtons];
    [self enableSwitch setOn:[ATPrefs boolForKey:ATPrefEnabled] animated:NO];
    [self ballSwitch setOn:[ATPrefs boolForKey:ATPrefFloatingBall] animated:NO];
    [self originalSwitch setOn:[ATPrefs boolForKey:ATPrefShowOriginal] animated:NO];

    CGSize size = [self overlaySize];
    CGFloat width = MIN(360, size.width - 28);
    CGFloat maxHeight = size.height * 0.82;
    self.cardView.frame = CGRectMake((size.width - width) / 2, (size.height - maxHeight) / 2, width, maxHeight);
    self.panelContainer.frame = self.window.bounds;
    [self.cardView layoutIfNeeded];
    // 让卡片高度贴合内容，但不超过最大高度
    CGFloat contentHeight = self.scrollView.contentSize.height;
    CGFloat height = MIN(MAX(contentHeight, 220), maxHeight);
    self.cardView.frame = CGRectMake((size.width - width) / 2, (size.height - height) / 2, width, height);

    sPreviousKeyWindow = [UIApplication sharedApplication].keyWindow;
    if (sPreviousKeyWindow == self.window) sPreviousKeyWindow = nil;
    self.panelContainer.hidden = NO;
    self.panelVisible = YES;
    [self.window makeKeyAndVisible];
}

- (void)closePanel {
    if (!self.panelVisible) return;
    self.panelVisible = NO;
    [self.window endEditing:YES];
    self.panelContainer.hidden = YES;
    if (sPreviousKeyWindow) {
        [sPreviousKeyWindow makeKeyAndVisible];
        sPreviousKeyWindow = nil;
    }
}

@end
