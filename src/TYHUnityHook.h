#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Unity IL2CPP 实时文本替换：Hook UGUI Text / TMP_Text 的 set_text，从译文缓存中替换字符串
@interface TYHUnityHook : NSObject
+ (void)tryInstall;
+ (BOOL)isInstalled;
+ (NSString *)statusText;
@end

NS_ASSUME_NONNULL_END
