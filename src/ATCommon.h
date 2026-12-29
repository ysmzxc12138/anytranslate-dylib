#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 偏好存储：非越狱注入版使用 NSUserDefaults（每个被注入 App 独立）
// 可通过「复制配置 / 导入配置」在多个 App 之间迁移引擎密钥
extern NSString * const ATPrefsDomain;

// 偏好键
extern NSString * const ATPrefEnabled;          // BOOL，总开关
extern NSString * const ATPrefEngine;           // NSString，当前引擎标识
extern NSString * const ATPrefTargetLanguage;   // NSString，目标语言（内部统一码）
extern NSString * const ATPrefShowOriginal;     // BOOL，结果页显示原文
extern NSString * const ATPrefMenuTitle;        // NSString，菜单项标题
extern NSString * const ATPrefFloatingBall;     // BOOL，悬浮球显示开关
extern NSString * const ATPrefMenuHook;         // BOOL，长按菜单 Hook（默认 NO，避免与其他插件冲突）
extern NSString * const ATPrefOCRAuto;          // BOOL，剪贴板截图自动 OCR 汉化（默认 NO）
extern NSString * const ATPrefUnityHook;        // BOOL，Unity IL2CPP 文本实时替换（默认 NO）
extern NSString * const ATPrefBallX;            // NSNumber，悬浮球归一化 X
extern NSString * const ATPrefBallY;            // NSNumber，悬浮球归一化 Y
extern NSString * const ATPrefGoogleBaseURL;    // NSString，可自定义 Google 端点
extern NSString * const ATPrefDeepLKey;         // NSString
extern NSString * const ATPrefDeepLPro;         // BOOL，YES 使用 api.deepl.com
extern NSString * const ATPrefYoudaoAppKey;
extern NSString * const ATPrefYoudaoSecret;
extern NSString * const ATPrefBaiduAppID;
extern NSString * const ATPrefBaiduSecret;
extern NSString * const ATPrefOpenAIEndpoint;   // 兼容 OpenAI 的 chat/completions 完整地址
extern NSString * const ATPrefOpenAIKey;
extern NSString * const ATPrefOpenAIModel;

// 引擎标识
extern NSString * const ATEngineApple;
extern NSString * const ATEngineGoogle;
extern NSString * const ATEngineDeepL;
extern NSString * const ATEngineYoudao;
extern NSString * const ATEngineBaidu;
extern NSString * const ATEngineOpenAI;

extern NSArray<NSString *> *ATAllEngines(void);
extern NSString *ATDisplayNameForEngine(NSString *engine);

// 语言（内部统一码：auto / zh-Hans / en / ja / ko / fr / de / es / ru / pt / it / ar）
extern NSArray<NSArray<NSString *> *> *ATLanguageOptions(void);
extern NSString *ATDefaultTargetLanguage(void);
// 将内部统一码转换为各引擎所需语言码
extern NSString *ATLanguageCodeForEngine(NSString *internalCode, NSString *engine);

@interface ATPrefs : NSObject
+ (BOOL)enabled;
+ (NSString *)engine;
+ (NSString *)targetLanguage;
+ (BOOL)showOriginal;
+ (NSString *)menuTitle;
+ (NSString *)stringForKey:(NSString *)key;
+ (BOOL)boolForKey:(NSString *)key;
+ (void)setString:(nullable NSString *)value forKey:(NSString *)key;
+ (void)setBool:(BOOL)value forKey:(NSString *)key;
+ (NSDictionary<NSString *, id> *)exportConfig;
+ (BOOL)importConfig:(NSDictionary *)config;
@end

@interface ATHTTPClient : NSObject
// 发起 HTTP 请求并解析 JSON；失败时 error.localizedDescription 可直接展示
+ (void)requestURL:(NSString *)urlString
            method:(NSString *)method
           headers:(nullable NSDictionary<NSString *, NSString *> *)headers
              body:(nullable NSData *)body
        completion:(void (^)(id _Nullable json, NSError * _Nullable error))completion;
+ (NSString * _Nullable)urlEncode:(NSString *)text;
@end

NS_ASSUME_NONNULL_END
