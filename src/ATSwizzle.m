#import "ATSwizzle.h"
#import "ATCommon.h"
#import "ATTextExtractor.h"
#import "ATResultViewController.h"
#import "ATSettingsViewController.h"
#import "ATFloatingPanel.h"
#import <objc/runtime.h>
#import <WebKit/WKWebView.h>

static SEL ATTranslateAction(void) {
    static SEL sel = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sel = @selector(at_translateSelectedText:); });
    return sel;
}

static SEL ATSettingsAction(void) {
    static SEL sel = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sel = @selector(at_openTranslateSettings:); });
    return sel;
}

static UIMenuItem *ATBuildMenuItem(NSString *title, SEL action) {
    return [[UIMenuItem alloc] initWithTitle:title action:action];
}

// iOS 16+ 的 UIEditMenuInteraction 与 UIMenuController 可能同时触发，用时间戳去重
static NSTimeInterval sLastEditMenuTime = 0;

static BOOL ATIsTextResponder(UIResponder *responder) {
    return [responder isKindOfClass:[UITextView class]]
        || [responder isKindOfClass:[UITextField class]]
        || [responder isKindOfClass:[WKWebView class]];
}

#pragma mark - UIMenuController 注入菜单项

@interface UIMenuController (ATInject)
- (void)at_setMenuItems:(NSArray *)items;
@end

@implementation UIMenuController (ATInject)

- (void)at_setMenuItems:(NSArray *)items {
    // 交换后本方法指向原始 setMenuItems:
    NSTimeInterval sinceEditMenu = [[NSDate date] timeIntervalSince1970] - sLastEditMenuTime;
    if ([ATPrefs enabled] && items.count && sinceEditMenu > 1.0) {
        SEL tAction = ATTranslateAction();
        SEL sAction = ATSettingsAction();
        NSMutableArray *merged = [NSMutableArray arrayWithCapacity:items.count + 2];
        for (UIMenuItem *item in items) {
            if (![item isKindOfClass:[UIMenuItem class]] || (item.action != tAction && item.action != sAction)) {
                [merged addObject:item];
            }
        }
        [merged addObject:ATBuildMenuItem([ATPrefs menuTitle], tAction)];
        [merged addObject:ATBuildMenuItem(@"太阳汉化设置", sAction)];
        [self at_setMenuItems:merged];
    } else {
        [self at_setMenuItems:items];
    }
}

@end

#pragma mark - UIResponder 响应自定义 action

@interface UIResponder (ATInject)
- (BOOL)at_canPerformAction:(SEL)action withSender:(id)sender;
- (void)at_translateSelectedText:(id)sender;
- (void)at_openTranslateSettings:(id)sender;
@end

@implementation UIResponder (ATInject)

- (BOOL)at_canPerformAction:(SEL)action withSender:(id)sender {
    // 交换后本方法指向原始 canPerformAction:withSender:
    if (action == ATTranslateAction()) {
        return [ATTextExtractor canTranslateResponder:self];
    }
    if (action == ATSettingsAction()) {
        return [ATPrefs enabled] && ATIsTextResponder(self);
    }
    return [self at_canPerformAction:action withSender:sender];
}

- (void)at_translateSelectedText:(id)sender {
    [ATTextExtractor extractTextFromResponder:self completion:^(NSString * _Nullable text) {
        if (text.length) {
            [[[ATResultViewController alloc] initWithSourceText:text] show];
        }
    }];
}

- (void)at_openTranslateSettings:(id)sender {
    [ATFloatingPanel showPanel];
}

@end

#pragma mark - iOS 16+ UIEditMenuInteraction 路径

@interface UIResponder (ATEditMenu)
- (UIMenu *)at_editMenuForTextInRange:(NSRange)range suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions API_AVAILABLE(ios(16.0));
@end

@implementation UIResponder (ATEditMenu)

- (UIMenu *)at_editMenuForTextInRange:(NSRange)range suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions API_AVAILABLE(ios(16.0)) {
    // 交换后本方法指向原始 editMenuForTextInRange:suggestedActions:
    UIMenu *menu = [self at_editMenuForTextInRange:range suggestedActions:suggestedActions];
    if (![ATPrefs enabled] || range.length == 0 || !ATIsTextResponder(self)) return menu;

    sLastEditMenuTime = [[NSDate date] timeIntervalSince1970];
    __weak typeof(self) weakSelf = self;
    UIAction *translateAction = [UIAction actionWithTitle:[ATPrefs menuTitle]
                                                    image:nil
                                               identifier:@"com.anytranslate.translate"
                                                  handler:^(__kindof UIAction * _Nonnull action) {
        [ATTextExtractor extractTextFromResponder:weakSelf completion:^(NSString * _Nullable text) {
            if (text.length) {
                [[[ATResultViewController alloc] initWithSourceText:text] show];
            }
        }];
    }];
    UIAction *settingsAction = [UIAction actionWithTitle:@"太阳汉化设置"
                                                   image:nil
                                              identifier:@"com.anytranslate.settings"
                                                 handler:^(__kindof UIAction * _Nonnull action) {
        [ATFloatingPanel showPanel];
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

static void ATSwizzleEditMenu(Class cls) {
    SEL orig = @selector(editMenuForTextInRange:suggestedActions:);
    SEL alt = @selector(at_editMenuForTextInRange:suggestedActions:);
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

#pragma mark - 安装

@implementation ATInjector

+ (void)install {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method setItemsOrig = class_getInstanceMethod([UIMenuController class], @selector(setMenuItems:));
        Method setItemsAlt  = class_getInstanceMethod([UIMenuController class], @selector(at_setMenuItems:));
        if (setItemsOrig && setItemsAlt) {
            method_exchangeImplementations(setItemsOrig, setItemsAlt);
        }

        Method canPerformOrig = class_getInstanceMethod([UIResponder class], @selector(canPerformAction:withSender:));
        Method canPerformAlt  = class_getInstanceMethod([UIResponder class], @selector(at_canPerformAction:withSender:));
        if (canPerformOrig && canPerformAlt) {
            method_exchangeImplementations(canPerformOrig, canPerformAlt);
        }

        // iOS 16+ 新版编辑菜单路径（iOS 17/18 上的主要长按菜单机制）
        if (@available(iOS 16.0, *)) {
            ATSwizzleEditMenu([UIResponder class]);
            for (Class cls in @[[UITextView class], [UITextField class], [WKWebView class]]) {
                ATSwizzleEditMenu(cls);
            }
        }

        // 预置菜单项（部分 App 首次显示菜单时不会主动调用 setMenuItems:）
        UIMenuController *menu = [UIMenuController sharedMenuController];
        if ([ATPrefs enabled]) {
            NSMutableArray *items = [NSMutableArray arrayWithArray:menu.menuItems ?: @[]];
            [items addObject:ATBuildMenuItem([ATPrefs menuTitle], ATTranslateAction())];
            [items addObject:ATBuildMenuItem(@"太阳汉化设置", ATSettingsAction())];
            menu.menuItems = items;
        }
        [ATFloatingPanel install];
        NSLog(@"[太阳汉化] injected for iOS 17+, engine = %@", ATDisplayNameForEngine([ATPrefs engine]));
    });
}

@end

__attribute__((constructor)) static void ATDylibConstructor(void) {
    @autoreleasepool {
        [ATInjector install];
    }
}
