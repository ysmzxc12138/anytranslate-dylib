#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 太阳汉化专属日志：纯 ASCII 路径，避免与其他插件的崩溃处理器或中文路径冲突
@interface TYHCrashLog : NSObject
+ (void)install;
+ (void)trace:(NSString *)message;
+ (NSString *)crashLog;
+ (NSString *)traceLog;
+ (void)clearCrashLog;
@end

NS_ASSUME_NONNULL_END
