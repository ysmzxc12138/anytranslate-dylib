#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 通用截屏 OCR 汉化：剪贴板截图 -> Apple Vision 离线识别 -> 翻译 -> 屏幕坐标中文浮层
@interface TYHOCR : NSObject
+ (void)install;
+ (void)recognizePasteboardImage;
+ (void)recognizeImage:(nullable UIImage *)image;
+ (void)clearOverlay;
+ (void)retainOverlay;
+ (BOOL)hasOverlay;
@end

extern NSNotificationName const TYHOCRStatusNotification;
extern NSNotificationName const TYHOCROverlayAttachedNotification;

NS_ASSUME_NONNULL_END
