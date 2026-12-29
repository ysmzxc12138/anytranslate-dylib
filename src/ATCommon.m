#import "ATCommon.h"

NSString * const ATPrefsDomain          = @"com.anytranslate.tweak";
NSString * const ATPrefEnabled          = @"enabled";
NSString * const ATPrefEngine           = @"engine";
NSString * const ATPrefTargetLanguage   = @"targetLanguage";
NSString * const ATPrefShowOriginal     = @"showOriginal";
NSString * const ATPrefMenuTitle        = @"menuTitle";
NSString * const ATPrefFloatingBall     = @"floatingBallVisible";
NSString * const ATPrefMenuHook         = @"menuHookEnabled";
NSString * const ATPrefOCRAuto          = @"ocrAutoEnabled";
NSString * const ATPrefUnityHook        = @"unityHookEnabled";
NSString * const ATPrefBallX            = @"floatingBallX";
NSString * const ATPrefBallY            = @"floatingBallY";
NSString * const ATPrefGoogleBaseURL    = @"googleBaseURL";
NSString * const ATPrefDeepLKey         = @"deeplKey";
NSString * const ATPrefDeepLPro         = @"deeplPro";
NSString * const ATPrefYoudaoAppKey     = @"youdaoAppKey";
NSString * const ATPrefYoudaoSecret     = @"youdaoSecret";
NSString * const ATPrefBaiduAppID       = @"baiduAppID";
NSString * const ATPrefBaiduSecret      = @"baiduSecret";
NSString * const ATPrefOpenAIEndpoint   = @"openAIEndpoint";
NSString * const ATPrefOpenAIKey        = @"openAIKey";
NSString * const ATPrefOpenAIModel      = @"openAIModel";

NSString * const ATEngineApple          = @"apple";
NSString * const ATEngineGoogle         = @"google";
NSString * const ATEngineDeepL          = @"deepl";
NSString * const ATEngineYoudao         = @"youdao";
NSString * const ATEngineBaidu          = @"baidu";
NSString * const ATEngineOpenAI         = @"openai";

NSArray<NSString *> *ATAllEngines(void) {
    return @[ATEngineGoogle, ATEngineApple, ATEngineDeepL, ATEngineYoudao, ATEngineBaidu, ATEngineOpenAI];
}

NSString *ATDisplayNameForEngine(NSString *engine) {
    if ([engine isEqualToString:ATEngineApple])  return @"Apple 离线翻译";
    if ([engine isEqualToString:ATEngineGoogle]) return @"Google 翻译";
    if ([engine isEqualToString:ATEngineDeepL])  return @"DeepL";
    if ([engine isEqualToString:ATEngineYoudao]) return @"有道翻译";
    if ([engine isEqualToString:ATEngineBaidu])  return @"百度翻译";
    if ([engine isEqualToString:ATEngineOpenAI]) return @"OpenAI 兼容接口";
    return engine;
}

NSArray<NSArray<NSString *> *> *ATLanguageOptions(void) {
    return @[
        @[@"auto",      @"自动检测"],
        @[@"zh-Hans",   @"中文（简体）"],
        @[@"zh-Hant",   @"中文（繁体）"],
        @[@"en",        @"英语"],
        @[@"ja",        @"日语"],
        @[@"ko",        @"韩语"],
        @[@"fr",        @"法语"],
        @[@"de",        @"德语"],
        @[@"es",        @"西班牙语"],
        @[@"ru",        @"俄语"],
        @[@"pt",        @"葡萄牙语"],
        @[@"it",        @"意大利语"],
        @[@"ar",        @"阿拉伯语"]
    ];
}

NSString *ATDefaultTargetLanguage(void) {
    NSString *lang = [[[NSLocale preferredLanguages] firstObject] lowercaseString];
    if ([lang hasPrefix:@"zh"]) return @"zh-Hans";
    return @"en";
}

NSString *ATLanguageCodeForEngine(NSString *internalCode, NSString *engine) {
    static NSDictionary<NSString *, NSDictionary *> *mapping;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mapping = @{
            @"google": @{
                @"auto": @"auto", @"zh-Hans": @"zh-CN", @"zh-Hant": @"zh-TW",
                @"en": @"en", @"ja": @"ja", @"ko": @"ko", @"fr": @"fr",
                @"de": @"de", @"es": @"es", @"ru": @"ru", @"pt": @"pt",
                @"it": @"it", @"ar": @"ar"
            },
            @"deepl": @{
                @"auto": @"auto", @"zh-Hans": @"ZH", @"zh-Hant": @"ZH-HANT",
                @"en": @"EN", @"ja": @"JA", @"ko": @"KO", @"fr": @"FR",
                @"de": @"DE", @"es": @"ES", @"ru": @"RU", @"pt": @"PT",
                @"it": @"IT", @"ar": @"AR"
            },
            @"youdao": @{
                @"auto": @"auto", @"zh-Hans": @"zh-CHS", @"zh-Hant": @"zh-CHT",
                @"en": @"en", @"ja": @"ja", @"ko": @"ko", @"fr": @"fr",
                @"de": @"de", @"es": @"es", @"ru": @"ru", @"pt": @"pt",
                @"it": @"it", @"ar": @"ar"
            },
            @"baidu": @{
                @"auto": @"auto", @"zh-Hans": @"zh", @"zh-Hant": @"cht",
                @"en": @"en", @"ja": @"ja", @"ko": @"ko", @"fr": @"fra",
                @"de": @"de", @"es": @"spa", @"ru": @"ru", @"pt": @"pt",
                @"it": @"it", @"ar": @"ara"
            },
            @"apple": @{
                @"auto": @"auto", @"zh-Hans": @"zh-Hans", @"zh-Hant": @"zh-Hant",
                @"en": @"en", @"ja": @"ja", @"ko": @"ko", @"fr": @"fr",
                @"de": @"de", @"es": @"es", @"ru": @"ru", @"pt": @"pt",
                @"it": @"it", @"ar": @"ar"
            },
            @"openai": @{
                @"auto": @"自动", @"zh-Hans": @"简体中文", @"zh-Hant": @"繁体中文",
                @"en": @"英文", @"ja": @"日文", @"ko": @"韩文", @"fr": @"法文",
                @"de": @"德文", @"es": @"西班牙文", @"ru": @"俄文", @"pt": @"葡萄牙文",
                @"it": @"意大利文", @"ar": @"阿拉伯文"
            }
        };
    });
    return mapping[engine][internalCode] ?: internalCode;
}

#pragma mark - ATPrefs

@implementation ATPrefs

+ (nullable id)rawValueForKey:(NSString *)key {
    return [[NSUserDefaults standardUserDefaults] objectForKey:key];
}

+ (void)setRawValue:(nullable id)value forKey:(NSString *)key {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (value) [ud setObject:value forKey:key];
    else [ud removeObjectForKey:key];
    [ud synchronize];
}

+ (BOOL)enabled {
    return [self boolForKey:ATPrefEnabled];
}

+ (NSString *)engine {
    NSString *e = [self stringForKey:ATPrefEngine];
    return [ATAllEngines() containsObject:e] ? e : ATEngineGoogle;
}

+ (NSString *)targetLanguage {
    NSString *l = [self stringForKey:ATPrefTargetLanguage];
    return l.length ? l : ATDefaultTargetLanguage();
}

+ (BOOL)showOriginal {
    return [self boolForKey:ATPrefShowOriginal];
}

+ (NSString *)menuTitle {
    NSString *t = [self stringForKey:ATPrefMenuTitle];
    return t.length ? t : @"翻译";
}

+ (NSString *)stringForKey:(NSString *)key {
    id v = [self rawValueForKey:key];
    return [v isKindOfClass:[NSString class]] ? v : @"";
}

+ (BOOL)boolForKey:(NSString *)key {
    id v = [self rawValueForKey:key];
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    if ([v isKindOfClass:[NSString class]]) return [v boolValue];
    if ([key isEqualToString:ATPrefEnabled]) return YES;      // 默认开启
    if ([key isEqualToString:ATPrefShowOriginal]) return YES; // 默认显示原文
    if ([key isEqualToString:ATPrefFloatingBall]) return YES; // 默认显示悬浮球
    return NO;
}

+ (void)setString:(nullable NSString *)value forKey:(NSString *)key {
    [self setRawValue:value.length ? value : nil forKey:key];
}

+ (void)setBool:(BOOL)value forKey:(NSString *)key {
    [self setRawValue:@(value) forKey:key];
}

+ (NSArray<NSString *> *)configKeys {
    return @[ATPrefEnabled, ATPrefEngine, ATPrefTargetLanguage, ATPrefShowOriginal, ATPrefMenuTitle,
             ATPrefFloatingBall, ATPrefMenuHook, ATPrefBallX, ATPrefBallY,
             ATPrefOCRAuto, ATPrefUnityHook,
             ATPrefGoogleBaseURL, ATPrefDeepLKey, ATPrefDeepLPro,
             ATPrefYoudaoAppKey, ATPrefYoudaoSecret,
             ATPrefBaiduAppID, ATPrefBaiduSecret,
             ATPrefOpenAIEndpoint, ATPrefOpenAIKey, ATPrefOpenAIModel];
}

+ (NSDictionary<NSString *, id> *)exportConfig {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    for (NSString *key in [self configKeys]) {
        id value = [self rawValueForKey:key];
        if (value) dict[key] = value;
    }
    return dict;
}

+ (BOOL)importConfig:(NSDictionary *)config {
    if (![config isKindOfClass:[NSDictionary class]]) return NO;
    for (NSString *key in [self configKeys]) {
        id value = config[key];
        if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) {
            [self setRawValue:value forKey:key];
        }
    }
    return YES;
}

@end

#pragma mark - ATHTTPClient

@implementation ATHTTPClient

+ (NSString *)urlEncode:(NSString *)text {
    NSCharacterSet *allowed = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~"] invertedSet];
    return [text stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

+ (void)requestURL:(NSString *)urlString
            method:(NSString *)method
           headers:(nullable NSDictionary<NSString *, NSString *> *)headers
              body:(nullable NSData *)body
        completion:(void (^)(id _Nullable json, NSError * _Nullable error))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        completion(nil, [NSError errorWithDomain:@"AnyTranslate" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"无效的请求地址"}]);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method.uppercaseString;
    request.timeoutInterval = 15.0;
    [request setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS like Mac OS X) AnyTranslate/1.0" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    for (NSString *key in headers) {
        [request setValue:headers[key] forHTTPHeaderField:key];
    }
    if (body) {
        request.HTTPBody = body;
        if (!headers[@"Content-Type"]) {
            [request setValue:@"application/x-www-form-urlencoded; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
        }
    }

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
            if (error) {
                completion(nil, error);
                return;
            }
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            if (http.statusCode >= 400) {
                NSString *desc = [NSString stringWithFormat:@"服务返回 HTTP %ld，请检查密钥或网络", (long)http.statusCode];
                completion(nil, [NSError errorWithDomain:@"AnyTranslate" code:http.statusCode userInfo:@{NSLocalizedDescriptionKey: desc}]);
                return;
            }
            if (!data.length) {
                completion(nil, [NSError errorWithDomain:@"AnyTranslate" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"服务返回空响应"}]);
                return;
            }
            NSError *jsonError = nil;
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
            if (jsonError) {
                NSString *raw = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                completion(nil, [NSError errorWithDomain:@"AnyTranslate" code:-3 userInfo:@{NSLocalizedDescriptionKey: (raw.length ? [raw substringToIndex:MIN(raw.length, 120)] : @"响应不是有效 JSON")}]);
                return;
            }
            completion(json, nil);
        }];
    [task resume];
}

@end
