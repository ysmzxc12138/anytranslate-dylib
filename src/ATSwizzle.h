#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// dylib 加载入口：安装所有 Method Swizzling
@interface ATInjector : NSObject
+ (void)install;
@end

NS_ASSUME_NONNULL_END
