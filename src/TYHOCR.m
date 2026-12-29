#import "TYHOCR.h"
#import "ATCommon.h"
#import "ATTranslator.h"
#import "TYHCrashLog.h"
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>

NSNotificationName const TYHOCRStatusNotification = @"TYHOCRStatusNotification";
NSNotificationName const TYHOCROverlayAttachedNotification = @"TYHOCROverlayAttachedNotification";

#pragma mark - 中文覆盖层（触摸穿透，不拦截游戏操作）

@interface TYHOCROverlayView : UIView
@property (nonatomic, copy) NSArray<NSDictionary *> *items; // text / rect(NSValue)
@end

@implementation TYHOCROverlayView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil; // 只显示中文，所有触摸穿透给游戏
}

- (void)drawRect:(CGRect)rect {
    [super drawRect:rect];
    for (NSDictionary *item in self.items) {
        NSString *text = item[@"text"];
        NSValue *rv = item[@"rect"];
        if (!text.length || !rv) continue;
        CGRect box = rv.CGRectValue;
        if (box.size.width < 8 || box.size.height < 8) continue;

        CGFloat fontSize = MIN(MAX(box.size.height * 0.72, 11), 22);
        UIFont *font = [UIFont boldSystemFontOfSize:fontSize];
        NSDictionary *attrs = @{NSFontAttributeName: font,
                                NSForegroundColorAttributeName: [UIColor whiteColor]};
        CGRect bg = CGRectInset(box, -2, -1);
        [[[UIColor blackColor] colorWithAlphaComponent:0.72] setFill];
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:bg cornerRadius:4];
        [path fill];

        CGRect textRect = CGRectInset(bg, 3, 1);
        [text drawInRect:textRect withAttributes:attrs];
    }
}

@end

#pragma mark - 主逻辑

@interface TYHOCR ()
@property (nonatomic, strong) TYHOCROverlayView *overlay;
@property (nonatomic, assign) NSInteger lastChangeCount;
@property (nonatomic, assign) BOOL busy;
@end

static TYHOCR *sOCR = nil;

@implementation TYHOCR

+ (instancetype)shared {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sOCR = [[self alloc] init]; });
    return sOCR;
}

+ (void)install {
    TYHOCR *ocr = [self shared];
    ocr.lastChangeCount = [UIPasteboard generalPasteboard].changeCount;
    [[NSNotificationCenter defaultCenter] addObserver:ocr
                                             selector:@selector(onPasteboardChanged:)
                                                 name:UIPasteboardChangedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:ocr
                                             selector:@selector(onBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
    [TYHCrashLog trace:@"OCR installed"];
}

- (void)postStatus:(NSString *)text {
    [[NSNotificationCenter defaultCenter] postNotificationName:TYHOCRStatusNotification
                                                        object:nil
                                                      userInfo:@{@"status": text ?: @""}];
}

- (void)onPasteboardChanged:(NSNotification *)note {
    NSInteger cur = [UIPasteboard generalPasteboard].changeCount;
    if (cur == self.lastChangeCount) return;
    self.lastChangeCount = cur;
    if ([ATPrefs boolForKey:ATPrefOCRAuto] && [ATPrefs enabled]) {
        [self.class recognizePasteboardImage];
    }
}

- (void)onBecomeActive:(NSNotification *)note {
    NSInteger cur = [UIPasteboard generalPasteboard].changeCount;
    if (cur != self.lastChangeCount) {
        self.lastChangeCount = cur;
        if ([ATPrefs boolForKey:ATPrefOCRAuto] && [ATPrefs enabled]) {
            [self.class recognizePasteboardImage];
        }
    }
    [self.class retainOverlay];
}

+ (UIWindow *)keyWindow {
    UIApplication *app = [UIApplication sharedApplication];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *w in [(UIWindowScene *)scene windows]) {
                if (w.isKeyWindow && !w.hidden) return w;
            }
        }
    }
    for (UIWindow *w in app.windows) {
        if (w.isKeyWindow && !w.hidden) return w;
    }
    return nil;
}

+ (BOOL)hasOverlay {
    return sOCR.overlay.superview != nil;
}

+ (void)clearOverlay {
    [sOCR.overlay removeFromSuperview];
    sOCR.overlay.items = @[];
    [sOCR postStatus:@"已清除 OCR 中文覆盖"];
}

+ (void)retainOverlay {
    TYHOCR *ocr = sOCR;
    if (!ocr.overlay || !ocr.overlay.items.count) return;
    UIWindow *win = [self keyWindow];
    if (!win) return;
    @try {
        if (ocr.overlay.superview != win) {
            [win addSubview:ocr.overlay];
            [win bringSubviewToFront:ocr.overlay];
            [[NSNotificationCenter defaultCenter] postNotificationName:TYHOCROverlayAttachedNotification object:nil];
            [TYHCrashLog trace:@"OCR overlay reattached"];
        }
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"OCR attach exception: %@", e.reason]];
    }
}

+ (void)recognizePasteboardImage {
    UIImage *image = [UIPasteboard generalPasteboard].image;
    if (!image || !image.CGImage) {
        [sOCR postStatus:@"剪贴板没有图片，可先截屏并点「复制」，或再点一次悬浮球重试"];
        [TYHCrashLog trace:@"OCR no image in pasteboard"];
        return;
    }
    [self recognizeImage:image];
}

+ (void)recognizeImage:(UIImage *)image {
    TYHOCR *ocr = sOCR;
    if (ocr.busy) return;
    if (!image || !image.CGImage) {
        [ocr postStatus:@"未能获取画面，请再点一次悬浮球"];
        return;
    }
    ocr.busy = YES;
    [ocr postStatus:@"OCR 识别中…"];
    [TYHCrashLog trace:@"OCR start"];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            CGImageRef cg = image.CGImage;
            NSError *err = nil;
            VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
            VNRecognizeTextRequest *request = [[VNRecognizeTextRequest alloc] init];
            request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
            request.recognitionLanguages = @[@"en-US"];
            request.usesLanguageCorrection = YES;
            BOOL ok = [handler performRequests:@[request] error:&err];
            if (!ok) {
                [TYHCrashLog trace:[NSString stringWithFormat:@"OCR failed: %@", err.localizedDescription]];
                dispatch_async(dispatch_get_main_queue(), ^{
                    ocr.busy = NO;
                    [ocr postStatus:@"OCR 识别失败"];
                });
                return;
            }

            NSMutableArray<NSDictionary *> *found = [NSMutableArray array];
            for (VNRecognizedTextObservation *obs in request.results) {
                if (![obs isKindOfClass:[VNRecognizedTextObservation class]]) continue;
                VNRecognizedText *cand = [[obs topCandidates:1] firstObject];
                NSString *text = cand.string;
                if (text.length < 2 || text.length > 300 || cand.confidence < 0.3) continue;
                // 过滤几乎不含字母的噪声
                NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
                BOOL hasLetter = NO;
                for (NSUInteger i = 0; i < text.length; i++) {
                    if ([letters characterIsMember:[text characterAtIndex:i]]) { hasLetter = YES; break; }
                }
                if (!hasLetter) continue;
                [found addObject:@{@"text": text,
                                   @"box": [NSValue valueWithCGRect:obs.boundingBox]}];
                if (found.count >= 20) break;
            }
            [TYHCrashLog trace:[NSString stringWithFormat:@"OCR found %lu blocks", (unsigned long)found.count]];
            if (!found.count) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    ocr.busy = NO;
                    [ocr postStatus:@"未识别到文字（可试试提高截图清晰度）"];
                });
                return;
            }

            NSString *target = [ATPrefs targetLanguage];
            NSString *engine = [ATPrefs engine];
            NSMutableArray<NSDictionary *> *results = [NSMutableArray arrayWithCapacity:found.count];
            dispatch_group_t group = dispatch_group_create();
            for (NSDictionary *item in found) {
                dispatch_group_enter(group);
                [[ATTranslateManager sharedManager] translateText:item[@"text"]
                                                           engine:engine
                                                               to:target
                                                       completion:^(NSString * _Nullable translated, NSError * _Nullable error) {
                    if (translated.length) {
                        @synchronized (results) {
                            [results addObject:@{@"text": translated, @"box": item[@"box"]}];
                        }
                    }
                    dispatch_group_leave(group);
                }];
            }
            dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)));

            dispatch_async(dispatch_get_main_queue(), ^{
                ocr.busy = NO;
                if (!results.count) {
                    [ocr postStatus:@"OCR 已识别，但翻译失败（检查网络/密钥）"];
                    return;
                }
                CGSize size = [UIScreen mainScreen].bounds.size;
                NSMutableArray<NSDictionary *> *drawItems = [NSMutableArray arrayWithCapacity:results.count];
                for (NSDictionary *r in results) {
                    CGRect b = [r[@"box"] CGRectValue];
                    // Vision 坐标为归一化、原点在左下；转换为屏幕坐标（原点左上）
                    CGRect screen = CGRectMake(b.origin.x * size.width,
                                               (1.0 - b.origin.y - b.size.height) * size.height,
                                               b.size.width * size.width,
                                               b.size.height * size.height);
                    [drawItems addObject:@{@"text": r[@"text"], @"rect": [NSValue valueWithCGRect:screen]}];
                }
                TYHOCROverlayView *view = ocr.overlay;
                if (!view) {
                    view = [[TYHOCROverlayView alloc] initWithFrame:CGRectZero];
                    view.backgroundColor = [UIColor clearColor];
                    view.userInteractionEnabled = NO;
                    ocr.overlay = view;
                }
                view.frame = [UIScreen mainScreen].bounds;
                view.items = drawItems;
                [view setNeedsDisplay];
                [self retainOverlay];
                [TYHCrashLog trace:[NSString stringWithFormat:@"OCR overlay shown %lu blocks", (unsigned long)drawItems.count]];
                [ocr postStatus:[NSString stringWithFormat:@"✓ 已叠加 %lu 处中文译文", (unsigned long)drawItems.count]];
            });
        }
    });
}

@end
