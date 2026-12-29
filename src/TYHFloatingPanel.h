#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 太阳汉化专属悬浮球 + 展开面板（TYH 前缀，避免与其他插件类名冲突）
@interface TYHFloatingPanel : NSObject

+ (void)install;
+ (void)showPanel;
+ (void)hidePanel;
+ (void)syncVisibility;

@end

NS_ASSUME_NONNULL_END
