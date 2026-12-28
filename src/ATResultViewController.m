#import "ATResultViewController.h"
#import "ATCommon.h"
#import "ATTranslator.h"
#import "ATSettingsViewController.h"
#import <objc/runtime.h>

static ATResultViewController *sCurrentResultVC = nil;

@interface ATResultViewController () <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSString *sourceText;
@property (nonatomic, copy) NSString *resultText;
@property (nonatomic, copy) NSString *currentEngine;
@property (nonatomic, strong) UIWindow *overlayWindow;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIScrollView *engineBar;
@property (nonatomic, strong) UILabel *sourceLabel;
@property (nonatomic, strong) UITextView *resultView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *languageButton;
@property (nonatomic, strong) UITableView *languageTable;
@property (nonatomic, strong) NSArray<NSArray<NSString *> *> *languages;
@end

@implementation ATResultViewController

- (instancetype)initWithSourceText:(NSString *)text {
    self = [super init];
    if (self) {
        _sourceText = [text copy];
        _currentEngine = [ATPrefs engine];
        _languages = ATLanguageOptions();
    }
    return self;
}

- (void)show {
    if (sCurrentResultVC) [sCurrentResultVC dismissAnimated:NO];
    sCurrentResultVC = self;

    UIWindowScene *scene = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
                scene = (UIWindowScene *)s;
                break;
            }
        }
    }
    if (scene) {
        self.overlayWindow = [[UIWindow alloc] initWithWindowScene:scene];
    } else {
        self.overlayWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }
    self.overlayWindow.windowLevel = UIWindowLevelAlert + 1;
    self.overlayWindow.rootViewController = self;
    self.overlayWindow.hidden = NO;
    self.overlayWindow.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];

    // 确保子视图已加载后再写入译文，否则首次显示会丢失结果
    [self loadViewIfNeeded];
    [self performTranslate];
}

- (void)dismissAnimated:(BOOL)animated {
    if (animated) {
        [UIView animateWithDuration:0.18 animations:^{
            self.cardView.alpha = 0;
            self.cardView.transform = CGAffineTransformMakeScale(0.96, 0.96);
        } completion:^(BOOL finished) {
            [self cleanup];
        }];
    } else {
        [self cleanup];
    }
}

- (void)cleanup {
    self.overlayWindow.hidden = YES;
    self.overlayWindow.rootViewController = nil;
    self.overlayWindow = nil;
    if (sCurrentResultVC == self) sCurrentResultVC = nil;
}

#pragma mark - UI

- (void)loadView {
    self.view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.view.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeTapped)];
    tap.cancelsTouchesInView = NO;
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor systemBackgroundColor];
    card.layer.cornerRadius = 16;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.25;
    card.layer.shadowRadius = 14;
    card.layer.shadowOffset = CGSizeMake(0, 6);
    [self.view addSubview:card];
    self.cardView = card;

    CGFloat maxWidth = MIN(430, [UIScreen mainScreen].bounds.size.width - 32);
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:maxWidth],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:self.view.heightAnchor multiplier:0.78]
    ]];

    // 顶部标题栏
    UILabel *title = [[UILabel alloc] init];
    title.text = @"AnyTranslate";
    title.font = [UIFont boldSystemFontOfSize:15];
    title.textColor = [UIColor labelColor];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"✕" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightMedium];
    [close addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [close.topAnchor constraintEqualToAnchor:card.topAnchor constant:8],
        [close.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:10],
        [close.widthAnchor constraintEqualToConstant:32],
        [close.heightAnchor constraintEqualToConstant:32]
    ]];

    // 引擎切换条
    UIScrollView *engineBar = [[UIScrollView alloc] init];
    engineBar.showsHorizontalScrollIndicator = NO;
    engineBar.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:engineBar];
    self.engineBar = engineBar;
    [NSLayoutConstraint activateConstraints:@[
        [engineBar.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:10],
        [engineBar.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [engineBar.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [engineBar.heightAnchor constraintEqualToConstant:38]
    ]];
    [self rebuildEngineChips];

    // 原文
    UILabel *source = [[UILabel alloc] init];
    source.font = [UIFont systemFontOfSize:13];
    source.textColor = [UIColor secondaryLabelColor];
    source.numberOfLines = 4;
    source.text = self.sourceText;
    source.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:source];
    self.sourceLabel = source;
    source.hidden = ![ATPrefs showOriginal];

    // 分隔线
    UIView *line = [[UIView alloc] init];
    line.backgroundColor = [UIColor separatorColor];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:line];

    // 译文
    UITextView *resultView = [[UITextView alloc] init];
    resultView.font = [UIFont systemFontOfSize:17];
    resultView.textColor = [UIColor labelColor];
    resultView.backgroundColor = [UIColor clearColor];
    resultView.editable = NO;
    resultView.selectable = YES;
    resultView.textContainerInset = UIEdgeInsetsMake(6, 0, 6, 0);
    resultView.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:resultView];
    self.resultView = resultView;

    // 状态
    UILabel *status = [[UILabel alloc] init];
    status.font = [UIFont systemFontOfSize:12];
    status.textColor = [UIColor tertiaryLabelColor];
    status.text = @"翻译中…";
    status.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:status];
    self.statusLabel = status;

    [NSLayoutConstraint activateConstraints:@[
        [source.topAnchor constraintEqualToAnchor:engineBar.bottomAnchor constant:8],
        [source.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [source.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],

        [line.topAnchor constraintEqualToAnchor:source.bottomAnchor constant:8],
        [line.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [line.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [line.heightAnchor constraintEqualToConstant:1],

        [resultView.topAnchor constraintEqualToAnchor:line.bottomAnchor constant:8],
        [resultView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [resultView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [resultView.heightAnchor constraintGreaterThanOrEqualToConstant:56],

        [status.topAnchor constraintEqualToAnchor:resultView.bottomAnchor constant:2],
        [status.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [status.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16]
    ]];

    // 底部操作栏
    UIView *footer = [[UIView alloc] init];
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:footer];

    UIButton *settingsBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [settingsBtn setTitle:@"设置" forState:UIControlStateNormal];
    settingsBtn.titleLabel.font = [UIFont systemFontOfSize:13];
    [settingsBtn addTarget:self action:@selector(settingsTapped) forControlEvents:UIControlEventTouchUpInside];
    settingsBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [footer addSubview:settingsBtn];

    UIButton *langBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    langBtn.titleLabel.font = [UIFont systemFontOfSize:13];
    [langBtn setTitle:@"目标语言 ▾" forState:UIControlStateNormal];
    [langBtn addTarget:self action:@selector(toggleLanguageList) forControlEvents:UIControlEventTouchUpInside];
    langBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [footer addSubview:langBtn];
    self.languageButton = langBtn;
    [self refreshLanguageButtonTitle];

    UIButton *copyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [copyBtn setTitle:@"复制" forState:UIControlStateNormal];
    copyBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    [copyBtn addTarget:self action:@selector(copyTapped) forControlEvents:UIControlEventTouchUpInside];
    copyBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [footer addSubview:copyBtn];

    UIButton *retryBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [retryBtn setTitle:@"重试" forState:UIControlStateNormal];
    retryBtn.titleLabel.font = [UIFont systemFontOfSize:13];
    [retryBtn addTarget:self action:@selector(performTranslate) forControlEvents:UIControlEventTouchUpInside];
    retryBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [footer addSubview:retryBtn];

    [NSLayoutConstraint activateConstraints:@[
        [footer.topAnchor constraintEqualToAnchor:status.bottomAnchor constant:6],
        [footer.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:10],
        [footer.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10],
        [footer.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10],
        [footer.heightAnchor constraintEqualToConstant:38],

        [settingsBtn.leadingAnchor constraintEqualToAnchor:footer.leadingAnchor],
        [settingsBtn.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
        [langBtn.leadingAnchor constraintEqualToAnchor:settingsBtn.trailingAnchor constant:10],
        [langBtn.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
        [copyBtn.trailingAnchor constraintEqualToAnchor:retryBtn.leadingAnchor constant:-14],
        [copyBtn.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
        [retryBtn.trailingAnchor constraintEqualToAnchor:footer.trailingAnchor],
        [retryBtn.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor]
    ]];

    // 语言列表（覆盖在卡片下部）
    UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    table.dataSource = self;
    table.delegate = self;
    table.rowHeight = 36;
    table.backgroundColor = [UIColor secondarySystemBackgroundColor];
    table.layer.cornerRadius = 10;
    table.hidden = YES;
    table.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:table];
    self.languageTable = table;
    [NSLayoutConstraint activateConstraints:@[
        [table.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [table.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [table.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:56],
        [table.heightAnchor constraintEqualToConstant:180]
    ]];
}

- (void)rebuildEngineChips {
    [self.engineBar.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    CGFloat x = 12;
    for (NSString *engine in ATAllEngines()) {
        NSString *label = ATDisplayNameForEngine(engine);
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeSystem];
        chip.tag = engine.hash;
        chip.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        [chip setTitle:label forState:UIControlStateNormal];
        BOOL selected = [engine isEqualToString:self.currentEngine];
        chip.backgroundColor = selected ? [UIColor systemBlueColor] : [UIColor secondarySystemBackgroundColor];
        [chip setTitleColor:selected ? [UIColor whiteColor] : [UIColor labelColor] forState:UIControlStateNormal];
        chip.layer.cornerRadius = 13;
        chip.clipsToBounds = YES;
        [chip addTarget:self action:@selector(engineChipTapped:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(chip, "ATEngine", engine, OBJC_ASSOCIATION_COPY_NONATOMIC);
        CGFloat w = [label sizeWithAttributes:@{NSFontAttributeName: chip.titleLabel.font}].width + 22;
        chip.frame = CGRectMake(x, 5, w, 28);
        [self.engineBar addSubview:chip];
        x += w + 8;
    }
    self.engineBar.contentSize = CGSizeMake(x + 8, 38);
}

- (void)refreshLanguageButtonTitle {
    NSString *code = [ATPrefs targetLanguage];
    NSString *name = @"";
    for (NSArray *pair in self.languages) {
        if ([pair[0] isEqualToString:code]) { name = pair[1]; break; }
    }
    [self.languageButton setTitle:[NSString stringWithFormat:@"%@ ▾", name.length ? name : code]
                         forState:UIControlStateNormal];
}

#pragma mark - UIGestureRecognizerDelegate

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return touch.view == self.view;
}

#pragma mark - Action

- (void)engineChipTapped:(UIButton *)sender {
    NSString *engine = objc_getAssociatedObject(sender, "ATEngine");
    if (!engine || [engine isEqualToString:self.currentEngine]) return;
    self.currentEngine = engine;
    [ATPrefs setString:engine forKey:ATPrefEngine]; // 同步到设置，记住用户选择
    [self rebuildEngineChips];
    [self performTranslate];
}

- (void)toggleLanguageList {
    self.languageTable.hidden = !self.languageTable.hidden;
}

- (void)copyTapped {
    if (self.resultText.length) {
        [UIPasteboard generalPasteboard].string = self.resultText;
        self.statusLabel.text = @"已复制到剪贴板";
    }
}

- (void)closeTapped {
    [self dismissAnimated:YES];
}

- (void)settingsTapped {
    [self dismissAnimated:NO];
    [ATSettingsViewController presentSettings];
}

- (void)performTranslate {
    self.resultText = nil;
    self.resultView.text = @"";
    self.statusLabel.text = [NSString stringWithFormat:@"%@ 翻译中…", ATDisplayNameForEngine(self.currentEngine)];
    [[ATTranslateManager sharedManager] translateText:self.sourceText
                                               engine:self.currentEngine
                                                   to:[ATPrefs targetLanguage]
                                           completion:^(NSString * _Nullable result, NSError * _Nullable error) {
        if (!self.overlayWindow) return; // 已关闭
        if (result) {
            self.resultText = result;
            self.resultView.text = result;
            self.statusLabel.text = [NSString stringWithFormat:@"引擎：%@", ATDisplayNameForEngine(self.currentEngine)];
        } else {
            self.statusLabel.text = error.localizedDescription ?: @"翻译失败";
        }
    }];
}

#pragma mark - UITableView

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.languages.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ATLang"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ATLang"];
    NSArray *pair = self.languages[indexPath.row];
    cell.textLabel.text = pair[1];
    cell.textLabel.font = [UIFont systemFontOfSize:13];
    cell.accessoryType = [pair[0] isEqualToString:[ATPrefs targetLanguage]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *code = self.languages[indexPath.row][0];
    [ATPrefs setString:code forKey:ATPrefTargetLanguage];
    [self refreshLanguageButtonTitle];
    tableView.hidden = YES;
    [self performTranslate];
}

@end
