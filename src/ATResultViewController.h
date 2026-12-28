#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ATResultViewController : UIViewController
- (instancetype)initWithSourceText:(NSString *)text;
- (void)show;
- (void)dismissAnimated:(BOOL)animated;
@end

NS_ASSUME_NONNULL_END
