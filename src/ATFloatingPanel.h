#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 常驻悬浮球 + 展开面板：点击可直接切换翻译引擎、目标语言、开关、测试翻译，
// 也是判断 dylib 是否成功注入的最直观标志。
@interface ATFloatingPanel : NSObject

+ (void)install;
+ (void)showPanel;
+ (void)hidePanel;
+ (void)syncVisibility;

@end

NS_ASSUME_NONNULL_END
