#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ATSettingsViewController : UITableViewController
// 在独立浮层中打开设置（非越狱证书注入版无系统设置入口）
+ (void)presentSettings;
@end

NS_ASSUME_NONNULL_END
