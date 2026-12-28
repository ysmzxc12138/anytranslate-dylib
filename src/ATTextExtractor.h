#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ATTextExtractor : NSObject
+ (BOOL)canTranslateResponder:(UIResponder *)responder;
+ (void)extractTextFromResponder:(UIResponder *)responder
                      completion:(void (^)(NSString * _Nullable text))completion;
@end

NS_ASSUME_NONNULL_END
