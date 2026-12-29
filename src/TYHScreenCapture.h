#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 按需抓取游戏当前一帧（Metal / OpenGL ES），避免每帧开销
@interface TYHScreenCapture : NSObject
+ (void)installHooksIfNeeded;
+ (void)captureWithCompletion:(void (^)(UIImage * _Nullable image))completion;
@end

NS_ASSUME_NONNULL_END
