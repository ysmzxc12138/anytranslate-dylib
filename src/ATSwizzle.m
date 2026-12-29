#import "ATSwizzle.h"
#import "ATCommon.h"
#import "ATTextExtractor.h"
#import "ATResultViewController.h"
#import "ATSettingsViewController.h"
#import "TYHFloatingPanel.h"
#import "TYHCrashLog.h"
#import <objc/runtime.h>
#import <WebKit/WKWebView.h>

// 所有新增 selector 统一 tyh_ 前缀，避免与其他插件的 Method Swizzling 撞名
static SEL TYHTranslateAction(void) {
    static SEL sel = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sel = @selector(tyh_translateSelectedText:); });
    return sel;
}

static SEL TYHSettingsAction(void) {
    static SEL sel = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sel = @selector(tyh_openTranslateSettings:); });
    return sel;
}

static UIMenuItem *TYHBuildMenuItem(NSString *title, SEL action) {
    return [[UIMenuItem alloc] initWithTitle:title action:action];
}

static NSTimeInterval sLastEditMenuTime = 0;

static BOOL TYHIsTextResponder(UIResponder *responder) {
    return [responder isKindOfClass:[UITextView class]]
        || [responder isKindOfClass:[UITextField class]]
        || [responder isKindOfClass:[WKWebView class]];
}

#pragma mark - UIMenuController（可选）

@interface UIMenuController (TYHInject)
- (void)tyh_setMenuItems:(NSArray *)items;
@end

@implementation UIMenuController (TYHInject)

- (void)tyh_setMenuItems:(NSArray *)items {
    // 交换后本方法指向原始 setMenuItems:
    if (![ATInjector menuHookEnabled] || ![ATPrefs enabled] || !items.count ||
        ([[NSDate date] timeIntervalSince1970] - sLastEditMenuTime) <= 1.0) {
        [self tyh_setMenuItems:items];
        return;
    }
    SEL tAction = TYHTranslateAction();
    SEL sAction = TYHSettingsAction();
    NSMutableArray *merged = [NSMutableArray arrayWithCapacity:items.count + 2];
    for (UIMenuItem *item in items) {
        if (![item isKindOfClass:[UIMenuItem class]] || (item.action != tAction && item.action != sAction)) {
            [merged addObject:item];
        }
    }
    [merged addObject:TYHBuildMenuItem([ATPrefs menuTitle], tAction)];
    [merged addObject:TYHBuildMenuItem(@"太阳汉化设置", sAction)];
    [self tyh_setMenuItems:merged];
}

@end

#pragma mark - UIResponder（可选）

@interface UIResponder (TYHInject)
- (BOOL)tyh_canPerformAction:(SEL)action withSender:(id)sender;
- (void)tyh_translateSelectedText:(id)sender;
- (void)tyh_openTranslateSettings:(id)sender;
@end

@implementation UIResponder (TYHInject)

- (BOOL)tyh_canPerformAction:(SEL)action withSender:(id)sender {
    // 交换后本方法指向原始 canPerformAction:withSender:
    if ([ATInjector menuHookEnabled] && [ATPrefs enabled]) {
        if (action == TYHTranslateAction()) return [ATTextExtractor canTranslateResponder:self];
        if (action == TYHSettingsAction()) return TYHIsTextResponder(self);
    }
    return [self tyh_canPerformAction:action withSender:sender];
}

- (void)tyh_translateSelectedText:(id)sender {
    [ATTextExtractor extractTextFromResponder:self completion:^(NSString * _Nullable text) {
        if (text.length) {
            [[[ATResultViewController alloc] initWithSourceText:text] show];
        }
    }];
}

- (void)tyh_openTranslateSettings:(id)sender {
    [TYHFloatingPanel showPanel];
}

@end

#pragma mark - iOS 16+ UIEditMenuInteraction（可选）

@interface UIResponder (TYHEditMenu)
- (UIMenu *)tyh_editMenuForTextInRange:(NSRange)range suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions API_AVAILABLE(ios(16.0));
@end

@implementation UIResponder (TYHEditMenu)

- (UIMenu *)tyh_editMenuForTextInRange:(NSRange)range suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions API_AVAILABLE(ios(16.0)) {
    // 交换后本方法指向原始 editMenuForTextInRange:suggestedActions:
    UIMenu *menu = [self tyh_editMenuForTextInRange:range suggestedActions:suggestedActions];
    if (![ATInjector menuHookEnabled] || ![ATPrefs enabled] || range.length == 0 || !TYHIsTextResponder(self)) return menu;

    sLastEditMenuTime = [[NSDate date] timeIntervalSince1970];
    __weak typeof(self) weakSelf = self;
    UIAction *translateAction = [UIAction actionWithTitle:[ATPrefs menuTitle]
                                                    image:nil
                                               identifier:@"com.tyh.translate"
                                                 handler:^(__kindof UIAction * _Nonnull action) {
        [ATTextExtractor extractTextFromResponder:weakSelf completion:^(NSString * _Nullable text) {
            if (text.length) {
                [[[ATResultViewController alloc] initWithSourceText:text] show];
            }
        }];
    }];
    UIAction *settingsAction = [UIAction actionWithTitle:@"太阳汉化设置"
                                                   image:nil
                                              identifier:@"com.tyh.settings"
                                                 handler:^(__kindof UIAction * _Nonnull action) {
        [TYHFloatingPanel showPanel];
    }];

    NSMutableArray *children = [NSMutableArray arrayWithArray:menu.children ?: @[]];
    [children addObject:translateAction];
    [children addObject:settingsAction];
    return [UIMenu menuWithTitle:menu.title ?: @""
                           image:menu.image
                      identifier:menu.identifier
                         options:menu.options
                        children:children];
}

@end

static void TYHSwizzleEditMenu(Class cls) {
    SEL orig = @selector(editMenuForTextInRange:suggestedActions:);
    SEL alt = @selector(tyh_editMenuForTextInRange:suggestedActions:);
    if (!class_getInstanceMethod(cls, orig)) return;
    Method altImpl = class_getInstanceMethod([UIResponder class], alt);
    if (!altImpl) return;
    class_addMethod(cls, alt, method_getImplementation(altImpl), method_getTypeEncoding(altImpl));
    Method origMethod = class_getInstanceMethod(cls, orig);
    Method altMethod = class_getInstanceMethod(cls, alt);
    if (origMethod && altMethod && origMethod != altMethod) {
        method_exchangeImplementations(origMethod, altMethod);
    }
}

static void TYHInstallMenuHooksOnce(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @try {
            Method setItemsOrig = class_getInstanceMethod([UIMenuController class], @selector(setMenuItems:));
            Method setItemsAlt  = class_getInstanceMethod([UIMenuController class], @selector(tyh_setMenuItems:));
            if (setItemsOrig && setItemsAlt) method_exchangeImplementations(setItemsOrig, setItemsAlt);

            Method canPerformOrig = class_getInstanceMethod([UIResponder class], @selector(canPerformAction:withSender:));
            Method canPerformAlt  = class_getInstanceMethod([UIResponder class], @selector(tyh_canPerformAction:withSender:));
            if (canPerformOrig && canPerformAlt) method_exchangeImplementations(canPerformOrig, canPerformAlt);

            if (@available(iOS 16.0, *)) {
                TYHSwizzleEditMenu([UIResponder class]);
                for (Class cls in @[[UITextView class], [UITextField class], [WKWebView class]]) {
                    TYHSwizzleEditMenu(cls);
                }
            }
            [TYHCrashLog trace:@"menu hooks installed (opt-in)"];
        } @catch (NSException *e) {
            [TYHCrashLog trace:[NSString stringWithFormat:@"menu hook install failed: %@", e.reason]];
        }
    });
}

#pragma mark - 安装入口

@implementation ATInjector

+ (BOOL)menuHookEnabled {
    return [ATPrefs boolForKey:ATPrefMenuHook];
}

+ (void)setMenuHookEnabled:(BOOL)enabled {
    [ATPrefs setBool:enabled forKey:ATPrefMenuHook];
    if (enabled) {
        [TYHCrashLog trace:@"menu hook enabled"];
        TYHInstallMenuHooksOnce();
    } else {
        [TYHCrashLog trace:@"menu hook disabled"];
    }
}

+ (void)install {
    // 默认不安装任何 Method Swizzling，也不提前触碰 UIMenuController，避免与其他插件冲突
    [TYHCrashLog install];
    dispatch_async(dispatch_get_main_queue(), ^{
        [TYHFloatingPanel install];
        if ([self menuHookEnabled]) TYHInstallMenuHooksOnce();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [TYHFloatingPanel install];
    });
}

@end

__attribute__((constructor)) static void TYHDylibConstructor(void) {
    @autoreleasepool {
        [ATInjector install];
    }
}
