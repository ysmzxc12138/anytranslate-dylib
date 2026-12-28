#import "ATTranslator.h"

@implementation ATTranslateManager

+ (instancetype)sharedManager {
    static ATTranslateManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
        instance->_cache = [[NSCache alloc] init];
        instance.cache.countLimit = 200;
    });
    return instance;
}

- (void)translateText:(NSString *)text
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    [self translateText:text engine:[ATPrefs engine] to:targetLanguage completion:completion];
}

- (void)translateText:(NSString *)text
               engine:(NSString *)engine
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    if (!text.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, [NSError errorWithDomain:@"AnyTranslate" code:-1
                                            userInfo:@{NSLocalizedDescriptionKey: @"未选中文本"}]);
        });
        return;
    }
    NSString *cacheKey = [NSString stringWithFormat:@"%@|%@|%@", engine, targetLanguage, text];
    NSString *cached = [self.cache objectForKey:cacheKey];
    if (cached) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(cached, nil); });
        return;
    }
    id<ATTranslator> translator = ATTranslatorForEngine(engine);
    [translator translateText:text
                         from:@"auto"
                           to:targetLanguage
                   completion:^(NSString * _Nullable result, NSError * _Nullable error) {
        if (result.length) [self.cache setObject:result forKey:cacheKey];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(result, error);
        });
    }];
}

- (void)clearCache {
    [self.cache removeAllObjects];
}

@end
