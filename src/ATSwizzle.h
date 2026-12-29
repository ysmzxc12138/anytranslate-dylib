#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// dylib 加载入口：默认零 Swizzle，仅安装悬浮球与日志，保证与其他插件共存
@interface ATInjector : NSObject
+ (void)install;
+ (void)setMenuHookEnabled:(BOOL)enabled;
+ (BOOL)menuHookEnabled;
@end

NS_ASSUME_NONNULL_END
