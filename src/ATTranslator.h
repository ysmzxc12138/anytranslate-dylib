#import <Foundation/Foundation.h>
#import "ATCommon.h"

NS_ASSUME_NONNULL_BEGIN

@protocol ATTranslator <NSObject>
@property (nonatomic, copy, readonly) NSString *identifier;
- (void)translateText:(NSString *)text
                 from:(NSString *)sourceLanguage
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable result, NSError * _Nullable error))completion;
@end

id<ATTranslator> ATTranslatorForEngine(NSString *engine);

@interface ATTranslateManager : NSObject
@property (nonatomic, strong, readonly) NSCache *cache;
+ (instancetype)sharedManager;
// 使用当前偏好引擎翻译
- (void)translateText:(NSString *)text
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable result, NSError * _Nullable error))completion;
// 指定引擎翻译（用于结果页即时切换引擎）
- (void)translateText:(NSString *)text
               engine:(NSString *)engine
                   to:(NSString *)targetLanguage
           completion:(void (^)(NSString * _Nullable result, NSError * _Nullable error))completion;
- (void)clearCache;
@end

NS_ASSUME_NONNULL_END
