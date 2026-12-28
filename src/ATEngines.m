#import "ATTranslator.h"
#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>

static NSError *ATMakeError(NSString *message) {
    return [NSError errorWithDomain:@"AnyTranslate" code:-9 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSString *ATMD5Hex(NSString *input) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *out = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [out appendFormat:@"%02x", digest[i]];
    return out;
}

static NSString *ATSHA256Hex(NSString *input) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *out = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [out appendFormat:@"%02x", digest[i]];
    return out;
}

static NSString *ATTrim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

#pragma mark - Google（免费，无需 API Key）

@interface ATGoogleTranslator : NSObject <ATTranslator>
@end

@implementation ATGoogleTranslator
- (NSString *)identifier { return ATEngineGoogle; }

- (void)translateText:(NSString *)text
                 from:(NSString *)sourceLanguage
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSString *base = [ATPrefs stringForKey:ATPrefGoogleBaseURL];
    if (!base.length) base = @"https://translate.googleapis.com";
    NSString *sl = ATLanguageCodeForEngine(sourceLanguage, ATEngineGoogle);
    NSString *tl = ATLanguageCodeForEngine(targetLanguage, ATEngineGoogle);
    NSString *url = [NSString stringWithFormat:@"%@/translate_a/single?client=gtx&sl=%@&tl=%@&dt=t&q=%@",
                     base, [ATHTTPClient urlEncode:sl], [ATHTTPClient urlEncode:tl], [ATHTTPClient urlEncode:text]];

    [ATHTTPClient requestURL:url method:@"GET" headers:nil body:nil completion:^(id json, NSError *error) {
        if (error) { completion(nil, error); return; }
        if (![json isKindOfClass:[NSArray class]] || ![(NSArray *)json count]) {
            completion(nil, ATMakeError(@"Google 翻译返回格式异常")); return;
        }
        NSArray *segments = json[0];
        if (![segments isKindOfClass:[NSArray class]]) {
            completion(nil, ATMakeError(@"Google 翻译返回格式异常")); return;
        }
        NSMutableString *result = [NSMutableString string];
        for (id seg in segments) {
            if ([seg isKindOfClass:[NSArray class]] && [seg count] > 0 && [seg[0] isKindOfClass:[NSString class]]) {
                [result appendString:seg[0]];
            }
        }
        completion(result.length ? result : nil, result.length ? nil : ATMakeError(@"未获得译文"));
    }];
}
@end

#pragma mark - Apple 离线翻译（iOS 14+ Translation.framework，动态调用）

@interface ATAppleTranslator : NSObject <ATTranslator>
@end

@implementation ATAppleTranslator
- (NSString *)identifier { return ATEngineApple; }

- (void)translateText:(NSString *)text
                 from:(NSString *)sourceLanguage
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    // Translation.framework 未链接进 dylib 时，先尝试按需加载
    dlopen("/System/Library/Frameworks/Translation.framework/Translation", RTLD_LAZY);
    Class cls = NSClassFromString(@"TranslationManager");
    if (!cls) {
        completion(nil, ATMakeError(@"当前系统不支持 Apple 离线翻译（需 iOS 14+）"));
        return;
    }
    id manager = nil;
    if ([cls respondsToSelector:NSSelectorFromString(@"sharedManager")]) {
        manager = [cls performSelector:NSSelectorFromString(@"sharedManager")];
    } else if ([cls respondsToSelector:NSSelectorFromString(@"shared")]) {
        manager = [cls performSelector:NSSelectorFromString(@"shared")];
    }
    if (!manager) {
        completion(nil, ATMakeError(@"无法初始化 Apple 翻译管理器"));
        return;
    }

    NSArray<NSString *> *candidates = @[
        @"translateText:from:to:completionHandler:",
        @"translateText:from:to:completion:",
        @"translate:from:to:completionHandler:"
    ];
    NSString *sl = ATLanguageCodeForEngine(sourceLanguage, ATEngineApple);
    NSString *tl = ATLanguageCodeForEngine(targetLanguage, ATEngineApple);
    if ([sl isEqualToString:@"auto"]) sl = nil;

    for (NSString *name in candidates) {
        SEL sel = NSSelectorFromString(name);
        if (![manager respondsToSelector:sel]) continue;
        NSMethodSignature *sig = [manager methodSignatureForSelector:sel];
        if (sig.numberOfArguments != 6) continue;
        const char *argType = [sig getArgumentTypeAtIndex:5];
        if (strncmp(argType, "@", 1) != 0) continue;

        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.selector = sel;
        [inv setArgument:&text atIndex:2];
        [inv setArgument:&sl atIndex:3];
        [inv setArgument:&tl atIndex:4];

        void (^handler)(id _Nullable, NSError * _Nullable) = ^(id _Nullable translation, NSError * _Nullable error) {
            if (error) { completion(nil, error); return; }
            NSString *translated = nil;
            if ([translation isKindOfClass:[NSString class]]) {
                translated = (NSString *)translation;
            } else if ([translation respondsToSelector:NSSelectorFromString(@"translatedText")]) {
                translated = [translation performSelector:NSSelectorFromString(@"translatedText")];
            } else if ([translation respondsToSelector:NSSelectorFromString(@"text")]) {
                translated = [translation performSelector:NSSelectorFromString(@"text")];
            }
            completion(translated.length ? translated : nil,
                       translated.length ? nil : ATMakeError(@"Apple 离线翻译未返回译文，请确认已下载对应语言包"));
        };
        [inv setArgument:&handler atIndex:5];
        [inv invokeWithTarget:manager];
        return;
    }
    completion(nil, ATMakeError(@"Apple 翻译接口在当前 iOS 版本不可用，请在设置中切换其他引擎"));
}
@end

#pragma mark - DeepL

@interface ATDeepLTranslator : NSObject <ATTranslator>
@end

@implementation ATDeepLTranslator
- (NSString *)identifier { return ATEngineDeepL; }

- (void)translateText:(NSString *)text
                 from:(NSString *)sourceLanguage
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSString *key = [ATPrefs stringForKey:ATPrefDeepLKey];
    if (!key.length) { completion(nil, ATMakeError(@"请先在设置中填写 DeepL Auth Key")); return; }
    BOOL pro = [ATPrefs boolForKey:ATPrefDeepLPro];
    NSString *host = pro ? @"https://api.deepl.com" : @"https://api-free.deepl.com";
    NSMutableArray *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:@"auth_key=%@", [ATHTTPClient urlEncode:key]]];
    [parts addObject:[NSString stringWithFormat:@"text=%@", [ATHTTPClient urlEncode:text]]];
    [parts addObject:[NSString stringWithFormat:@"target_lang=%@", [ATHTTPClient urlEncode:ATLanguageCodeForEngine(targetLanguage, ATEngineDeepL)]]];
    if (![sourceLanguage isEqualToString:@"auto"]) {
        [parts addObject:[NSString stringWithFormat:@"source_lang=%@", [ATHTTPClient urlEncode:ATLanguageCodeForEngine(sourceLanguage, ATEngineDeepL)]]];
    }
    NSData *body = [[parts componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
    [ATHTTPClient requestURL:[host stringByAppendingString:@"/v2/translate"]
                      method:@"POST"
                     headers:@{@"Content-Type": @"application/x-www-form-urlencoded"}
                        body:body
                  completion:^(id json, NSError *error) {
                      if (error) { completion(nil, error); return; }
                      NSArray *list = [json isKindOfClass:[NSDictionary class]] ? json[@"translations"] : nil;
                      NSString *out = [list.firstObject isKindOfClass:[NSDictionary class]] ? list.firstObject[@"text"] : nil;
                      completion(out.length ? out : nil, out.length ? nil : ATMakeError(@"DeepL 未返回译文"));
                  }];
}
@end

#pragma mark - 有道翻译

@interface ATYoudaoTranslator : NSObject <ATTranslator>
@end

@implementation ATYoudaoTranslator
- (NSString *)identifier { return ATEngineYoudao; }

- (void)translateText:(NSString *)text
                 from:(NSString *)sourceLanguage
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSString *appKey = [ATPrefs stringForKey:ATPrefYoudaoAppKey];
    NSString *secret = [ATPrefs stringForKey:ATPrefYoudaoSecret];
    if (!appKey.length || !secret.length) { completion(nil, ATMakeError(@"请先在设置中填写有道 appKey 与密钥")); return; }

    NSString *salt = [NSString stringWithFormat:@"%u", arc4random() % 100000000];
    NSString *curtime = [NSString stringWithFormat:@"%.0f", [[NSDate date] timeIntervalSince1970]];
    NSRegularExpression *alnum = [NSRegularExpression regularExpressionWithPattern:@"^[a-zA-Z0-9]{1,20}$" options:0 error:nil];
    BOOL simple = [alnum firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
    NSString *input = simple ? text : [NSString stringWithFormat:@"%@%lu%@",
                                      [text substringToIndex:1], (unsigned long)text.length,
                                      [text substringFromIndex:text.length - 1]];
    NSString *sign = ATSHA256Hex([NSString stringWithFormat:@"%@%@%@%@%@", appKey, input, salt, curtime, secret]);

    NSMutableArray *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:@"q=%@", [ATHTTPClient urlEncode:text]]];
    [parts addObject:[NSString stringWithFormat:@"from=%@", [ATHTTPClient urlEncode:ATLanguageCodeForEngine(sourceLanguage, ATEngineYoudao)]]];
    [parts addObject:[NSString stringWithFormat:@"to=%@", [ATHTTPClient urlEncode:ATLanguageCodeForEngine(targetLanguage, ATEngineYoudao)]]];
    [parts addObject:[NSString stringWithFormat:@"appKey=%@", [ATHTTPClient urlEncode:appKey]]];
    [parts addObject:[NSString stringWithFormat:@"salt=%@", salt]];
    [parts addObject:[NSString stringWithFormat:@"curtime=%@", curtime]];
    [parts addObject:@"signType=v3"];
    [parts addObject:[NSString stringWithFormat:@"sign=%@", sign]];

    [ATHTTPClient requestURL:@"https://openapi.youdao.com/api"
                      method:@"POST"
                     headers:@{@"Content-Type": @"application/x-www-form-urlencoded"}
                        body:[[parts componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding]
                  completion:^(id json, NSError *error) {
                      if (error) { completion(nil, error); return; }
                      if (![json isKindOfClass:[NSDictionary class]]) { completion(nil, ATMakeError(@"有道返回格式异常")); return; }
                      NSString *errCode = [json[@"errorCode"] stringValue];
                      if (errCode.length && ![errCode isEqualToString:@"0"]) {
                          completion(nil, ATMakeError([NSString stringWithFormat:@"有道错误码：%@", errCode])); return;
                      }
                      NSArray *list = json[@"translation"];
                      NSString *out = [list isKindOfClass:[NSArray class]] ? list.firstObject : nil;
                      completion(out.length ? out : nil, out.length ? nil : ATMakeError(@"有道未返回译文"));
                  }];
}
@end

#pragma mark - 百度翻译

@interface ATBaiduTranslator : NSObject <ATTranslator>
@end

@implementation ATBaiduTranslator
- (NSString *)identifier { return ATEngineBaidu; }

- (void)translateText:(NSString *)text
                 from:(NSString *)sourceLanguage
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSString *appid = [ATPrefs stringForKey:ATPrefBaiduAppID];
    NSString *secret = [ATPrefs stringForKey:ATPrefBaiduSecret];
    if (!appid.length || !secret.length) { completion(nil, ATMakeError(@"请先在设置中填写百度 appid 与密钥")); return; }

    NSString *salt = [NSString stringWithFormat:@"%u", arc4random() % 100000000];
    NSString *sign = ATMD5Hex([NSString stringWithFormat:@"%@%@%@%@", appid, text, salt, secret]);
    NSString *url = [NSString stringWithFormat:@"https://fanyi-api.baidu.com/api/trans/vip/translate?q=%@&from=%@&to=%@&appid=%@&salt=%@&sign=%@",
                     [ATHTTPClient urlEncode:text],
                     [ATHTTPClient urlEncode:ATLanguageCodeForEngine(sourceLanguage, ATEngineBaidu)],
                     [ATHTTPClient urlEncode:ATLanguageCodeForEngine(targetLanguage, ATEngineBaidu)],
                     [ATHTTPClient urlEncode:appid], salt, sign];
    [ATHTTPClient requestURL:url method:@"GET" headers:nil body:nil completion:^(id json, NSError *error) {
        if (error) { completion(nil, error); return; }
        if (![json isKindOfClass:[NSDictionary class]]) { completion(nil, ATMakeError(@"百度返回格式异常")); return; }
        if (json[@"error_code"]) {
            completion(nil, ATMakeError([NSString stringWithFormat:@"百度错误 %@：%@", json[@"error_code"], json[@"error_msg"] ?: @""])); return;
        }
        NSArray *list = json[@"trans_result"];
        NSString *out = [list.firstObject isKindOfClass:[NSDictionary class]] ? list.firstObject[@"dst"] : nil;
        completion(out.length ? out : nil, out.length ? nil : ATMakeError(@"百度未返回译文"));
    }];
}
@end

#pragma mark - OpenAI 兼容接口（可填 DeepSeek / Ollama / 任意兼容端点）

@interface ATOpenAITranslator : NSObject <ATTranslator>
@end

@implementation ATOpenAITranslator
- (NSString *)identifier { return ATEngineOpenAI; }

- (void)translateText:(NSString *)text
                 from:(NSString *)sourceLanguage
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSString *endpoint = [ATPrefs stringForKey:ATPrefOpenAIEndpoint];
    if (!endpoint.length) endpoint = @"https://api.openai.com/v1/chat/completions";
    NSString *key = [ATPrefs stringForKey:ATPrefOpenAIKey];
    NSString *model = [ATPrefs stringForKey:ATPrefOpenAIModel];
    if (!model.length) model = @"gpt-4o-mini";
    if (!key.length) { completion(nil, ATMakeError(@"请先在设置中填写 API Key")); return; }

    NSString *targetName = ATLanguageCodeForEngine(targetLanguage, ATEngineOpenAI);
    NSString *system = [NSString stringWithFormat:@"You are a professional translator. Translate the user's text into %@. Output ONLY the translated text, with no explanation, no notes, and no quotation marks.", targetName];
    NSDictionary *payload = @{
        @"model": model,
        @"temperature": @0,
        @"messages": @[
            @{@"role": @"system", @"content": system},
            @{@"role": @"user", @"content": text}
        ]
    };
    NSError *serErr = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&serErr];
    if (serErr) { completion(nil, serErr); return; }

    [ATHTTPClient requestURL:endpoint
                      method:@"POST"
                     headers:@{@"Authorization": [NSString stringWithFormat:@"Bearer %@", key],
                               @"Content-Type": @"application/json"}
                        body:body
                  completion:^(id json, NSError *error) {
                      if (error) { completion(nil, error); return; }
                      if (json[@"error"]) {
                          completion(nil, ATMakeError([NSString stringWithFormat:@"接口错误：%@", json[@"error"][@"message"] ?: @"未知"])); return;
                      }
                      NSArray *choices = json[@"choices"];
                      NSDictionary *message = [choices.firstObject isKindOfClass:[NSDictionary class]] ? choices.firstObject[@"message"] : nil;
                      NSString *out = [message[@"content"] isKindOfClass:[NSString class]] ? ATTrim(message[@"content"]) : nil;
                      completion(out.length ? out : nil, out.length ? nil : ATMakeError(@"接口未返回译文"));
                  }];
}
@end

#pragma mark - 工厂

id<ATTranslator> ATTranslatorForEngine(NSString *engine) {
    if ([engine isEqualToString:ATEngineApple])  return [[ATAppleTranslator alloc] init];
    if ([engine isEqualToString:ATEngineDeepL])  return [[ATDeepLTranslator alloc] init];
    if ([engine isEqualToString:ATEngineYoudao]) return [[ATYoudaoTranslator alloc] init];
    if ([engine isEqualToString:ATEngineBaidu])  return [[ATBaiduTranslator alloc] init];
    if ([engine isEqualToString:ATEngineOpenAI]) return [[ATOpenAITranslator alloc] init];
    return [[ATGoogleTranslator alloc] init];
}
