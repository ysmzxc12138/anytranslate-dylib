#import "ATSettingsViewController.h"
#import "ATCommon.h"
#import "ATTranslator.h"
#import "TYHFloatingPanel.h"
#import "ATSwizzle.h"
#import <objc/runtime.h>

static UIWindow *sSettingsWindow = nil;
static UIWindow *sPreviousKeyWindow = nil;

#pragma mark - 文本输入 Cell

@interface ATTextFieldCell : UITableViewCell <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *textField;
@property (nonatomic, copy) void (^onChange)(NSString *value);
@end

@implementation ATTextFieldCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        UITextField *tf = [[UITextField alloc] init];
        tf.translatesAutoresizingMaskIntoConstraints = NO;
        tf.font = [UIFont systemFontOfSize:14];
        tf.textColor = [UIColor labelColor];
        tf.textAlignment = NSTextAlignmentRight;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.spellCheckingType = UITextSpellCheckingTypeNo;
        tf.delegate = self;
        [tf addTarget:self action:@selector(editingChanged:) forControlEvents:UIControlEventEditingChanged];
        [self.contentView addSubview:tf];
        self.textField = tf;
        [NSLayoutConstraint activateConstraints:@[
            [tf.leadingAnchor constraintEqualToAnchor:self.textLabel.trailingAnchor constant:8],
            [tf.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor],
            [tf.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [tf.heightAnchor constraintGreaterThanOrEqualToConstant:30],
            [tf.widthAnchor constraintGreaterThanOrEqualToConstant:100]
        ]];
    }
    return self;
}

- (void)editingChanged:(UITextField *)tf {
    if (self.onChange) self.onChange(tf.text ?: @"");
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf {
    [tf resignFirstResponder];
    return YES;
}

@end

#pragma mark - 选项选择页

@interface ATOptionPickerViewController : UITableViewController
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *options;
@property (nonatomic, copy) NSString *selectedValue;
@property (nonatomic, copy) void (^onSelect)(NSString *value);
@end

@implementation ATOptionPickerViewController

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.options.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ATOption"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ATOption"];
    NSArray *pair = self.options[indexPath.row];
    cell.textLabel.text = pair[1];
    cell.textLabel.font = [UIFont systemFontOfSize:15];
    cell.accessoryType = [pair[0] isEqualToString:self.selectedValue] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *value = self.options[indexPath.row][0];
    if (self.onSelect) self.onSelect(value);
    [self.navigationController popViewControllerAnimated:YES];
}

@end

#pragma mark - 设置主页

@interface ATSettingsViewController ()
@property (nonatomic, strong) NSArray<NSArray<NSDictionary *> *> *sections;
@property (nonatomic, strong) NSArray<NSString *> *sectionTitles;
@end

@implementation ATSettingsViewController

+ (void)presentSettings {
    if (sSettingsWindow) [self dismissSettings];

    sPreviousKeyWindow = [UIApplication sharedApplication].keyWindow;
    ATSettingsViewController *settings = [[ATSettingsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:settings];

    UIWindowScene *scene = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
                scene = (UIWindowScene *)s;
                break;
            }
        }
    }
    sSettingsWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                            : [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    sSettingsWindow.windowLevel = UIWindowLevelAlert + 1;
    sSettingsWindow.rootViewController = nav;
    // 设置页需要输入 API Key，必须成为 keyWindow 才能弹出键盘；关闭时恢复原窗口
    [sSettingsWindow makeKeyAndVisible];
}

+ (void)dismissSettings {
    [sSettingsWindow endEditing:YES];
    sSettingsWindow.hidden = YES;
    sSettingsWindow.rootViewController = nil;
    sSettingsWindow = nil;
    [sPreviousKeyWindow makeKeyAndVisible];
    sPreviousKeyWindow = nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"太阳汉化 · 详细设置";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                           target:self
                                                                                           action:@selector(doneTapped)];
    [self buildSections];
}

- (void)doneTapped {
    [self.view endEditing:YES];
    [[self class] dismissSettings];
}

- (NSDictionary *)row:(NSString *)title key:(NSString *)key type:(NSString *)type {
    return @{@"title": title, @"key": key, @"type": type};
}

- (NSDictionary *)textRow:(NSString *)title key:(NSString *)key placeholder:(NSString *)placeholder secure:(BOOL)secure {
    return @{@"title": title, @"key": key, @"type": @"text", @"placeholder": placeholder, @"secure": @(secure)};
}

- (void)buildSections {
    NSArray *engineOptions = @[@[@"google", @"Google 翻译（免 Key）"],
                               @[@"apple",  @"Apple 离线翻译（iOS 14+）"],
                               @[@"deepl",  @"DeepL"],
                               @[@"youdao", @"有道翻译"],
                               @[@"baidu",  @"百度翻译"],
                               @[@"openai", @"OpenAI 兼容接口"]];
    NSArray *langOptions = ATLanguageOptions();

    self.sectionTitles = @[@"通用", @"Google 翻译", @"DeepL", @"有道翻译", @"百度翻译", @"OpenAI 兼容接口", @"配置与管理"];
    self.sections = @[
        @[
            [self row:@"启用插件" key:ATPrefEnabled type:@"switch"],
            @{@"title": @"翻译引擎", @"key": ATPrefEngine, @"type": @"picker", @"options": engineOptions},
            @{@"title": @"目标语言", @"key": ATPrefTargetLanguage, @"type": @"picker", @"options": langOptions},
            [self row:@"显示悬浮球" key:ATPrefFloatingBall type:@"switch"],
            [self row:@"显示原文" key:ATPrefShowOriginal type:@"switch"],
            [self row:@"长按菜单翻译（可选，兼容模式）" key:ATPrefMenuHook type:@"switch"],
            [self textRow:@"菜单按钮文字" key:ATPrefMenuTitle placeholder:@"翻译" secure:NO]
        ],
        @[
            [self textRow:@"自定义端点" key:ATPrefGoogleBaseURL placeholder:@"https://translate.googleapis.com" secure:NO]
        ],
        @[
            [self textRow:@"Auth Key" key:ATPrefDeepLKey placeholder:@"DeepL API 密钥" secure:YES],
            [self row:@"使用 Pro 接口" key:ATPrefDeepLPro type:@"switch"]
        ],
        @[
            [self textRow:@"appKey" key:ATPrefYoudaoAppKey placeholder:@"有道应用 ID" secure:NO],
            [self textRow:@"密钥" key:ATPrefYoudaoSecret placeholder:@"有道应用密钥" secure:YES]
        ],
        @[
            [self textRow:@"appid" key:ATPrefBaiduAppID placeholder:@"百度应用 ID" secure:NO],
            [self textRow:@"密钥" key:ATPrefBaiduSecret placeholder:@"百度应用密钥" secure:YES]
        ],
        @[
            [self textRow:@"Endpoint" key:ATPrefOpenAIEndpoint placeholder:@"https://api.openai.com/v1/chat/completions" secure:NO],
            [self textRow:@"API Key" key:ATPrefOpenAIKey placeholder:@"sk-..." secure:YES],
            [self textRow:@"模型" key:ATPrefOpenAIModel placeholder:@"gpt-4o-mini" secure:NO]
        ],
        @[
            [self row:@"复制配置到剪贴板" key:@"export" type:@"action"],
            [self row:@"从剪贴板导入配置" key:@"import" type:@"action"],
            [self row:@"清除翻译缓存" key:@"clearCache" type:@"action"]
        ]
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sections.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sectionTitles[section];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == self.sections.count - 1) {
        return @"点击悬浮球「汉」可展开面板切换引擎；长按选中文本 → 点「翻译」；结果页也可即时切换引擎。配置保存在当前 App 内，可用复制/导入迁移到其他已注入的 App。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.sections[section].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *item = self.sections[indexPath.section][indexPath.row];
    NSString *type = item[@"type"];
    NSString *key = item[@"key"];

    if ([type isEqualToString:@"text"]) {
        ATTextFieldCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ATTextCell"];
        if (!cell) cell = [[ATTextFieldCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ATTextCell"];
        cell.textLabel.text = item[@"title"];
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.textField.placeholder = item[@"placeholder"];
        cell.textField.secureTextEntry = [item[@"secure"] boolValue];
        cell.textField.text = [ATPrefs stringForKey:key];
        __weak typeof(key) weakKey = key;
        cell.onChange = ^(NSString *value) {
            [ATPrefs setString:value forKey:weakKey];
        };
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ATBasicCell"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"ATBasicCell"];
    cell.textLabel.text = item[@"title"];
    cell.textLabel.font = [UIFont systemFontOfSize:14];
    cell.detailTextLabel.text = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    if ([type isEqualToString:@"switch"]) {
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = [ATPrefs boolForKey:key];
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        objc_setAssociatedObject(sw, "ATKey", key, OBJC_ASSOCIATION_COPY_NONATOMIC);
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"picker"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if ([key isEqualToString:ATPrefEngine]) {
            cell.detailTextLabel.text = ATDisplayNameForEngine([ATPrefs engine]);
        } else {
            NSString *code = [ATPrefs targetLanguage];
            NSString *name = code;
            for (NSArray *pair in ATLanguageOptions()) {
                if ([pair[0] isEqualToString:code]) { name = pair[1]; break; }
            }
            cell.detailTextLabel.text = name;
        }
    } else if ([type isEqualToString:@"action"]) {
        cell.textLabel.textColor = [UIColor systemBlueColor];
    }
    return cell;
}

- (void)switchChanged:(UISwitch *)sw {
    NSString *key = objc_getAssociatedObject(sw, "ATKey");
    if (!key) return;
    [ATPrefs setBool:sw.on forKey:key];
    if ([key isEqualToString:ATPrefFloatingBall]) {
        [TYHFloatingPanel syncVisibility];
    }
    if ([key isEqualToString:ATPrefMenuHook]) {
        [ATInjector setMenuHookEnabled:sw.on];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *item = self.sections[indexPath.section][indexPath.row];
    NSString *type = item[@"type"];
    NSString *key = item[@"key"];

    if ([type isEqualToString:@"picker"]) {
        ATOptionPickerViewController *picker = [[ATOptionPickerViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
        picker.title = item[@"title"];
        picker.options = item[@"options"];
        picker.selectedValue = [ATPrefs stringForKey:key];
        __weak typeof(key) weakKey = key;
        picker.onSelect = ^(NSString *value) {
            [ATPrefs setString:value forKey:weakKey];
        };
        [self.navigationController pushViewController:picker animated:YES];
    } else if ([type isEqualToString:@"action"]) {
        if ([key isEqualToString:@"export"]) {
            NSData *data = [NSJSONSerialization dataWithJSONObject:[ATPrefs exportConfig]
                                                           options:NSJSONWritingPrettyPrinted error:nil];
            NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{}";
            [UIPasteboard generalPasteboard].string = json;
            [self showToast:@"配置已复制到剪贴板"];
        } else if ([key isEqualToString:@"import"]) {
            NSString *json = [UIPasteboard generalPasteboard].string;
            NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                                 options:0 error:nil];
            if ([ATPrefs importConfig:dict]) {
                [self.tableView reloadData];
                [self showToast:@"配置已导入"];
            } else {
                [self showToast:@"剪贴板中没有有效配置"];
            }
        } else if ([key isEqualToString:@"clearCache"]) {
            [[ATTranslateManager sharedManager] clearCache];
            [self showToast:@"缓存已清除"];
        }
    }
}

- (void)showToast:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:message message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:alert animated:YES completion:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [alert dismissViewControllerAnimated:YES completion:nil];
    });
}

@end
