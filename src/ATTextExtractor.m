#import "ATTextExtractor.h"
#import "ATCommon.h"
#import <WebKit/WKWebView.h>

@implementation ATTextExtractor

+ (BOOL)canTranslateResponder:(UIResponder *)responder {
    if (![ATPrefs enabled]) return NO;
    if ([responder isKindOfClass:[UITextView class]] || [responder isKindOfClass:[UITextField class]]) {
        UITextRange *range = [(id)responder selectedTextRange];
        return range && !range.isEmpty;
    }
    if ([responder isKindOfClass:[WKWebView class]]) return YES; // 异步读取选区
    return NO;
}

+ (void)extractTextFromResponder:(UIResponder *)responder
                      completion:(void (^)(NSString * _Nullable text))completion {
    if ([responder isKindOfClass:[UITextView class]] || [responder isKindOfClass:[UITextField class]]) {
        UITextRange *range = [(id)responder selectedTextRange];
        NSString *text = (range && !range.isEmpty) ? [(id)responder textInRange:range] : nil;
        completion(text.length ? text : nil);
        return;
    }
    if ([responder isKindOfClass:[WKWebView class]]) {
        WKWebView *webView = (WKWebView *)responder;
        [webView evaluateJavaScript:@"window.getSelection().toString()"
                    completionHandler:^(id _Nullable result, NSError * _Nullable error) {
            NSString *text = [result isKindOfClass:[NSString class]] ? result : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(text.length ? [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : nil);
            });
        }];
        return;
    }
    completion(nil);
}

@end
