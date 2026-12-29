#import "TYHUnityHook.h"
#import "ATCommon.h"
#import "ATTranslator.h"
#import "TYHCrashLog.h"
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach/vm_map.h>
#import <mach/vm_page_size.h>

#pragma mark - IL2CPP 导出 API（全部运行时解析，缺失则安全跳过）

typedef void *(*TYHDomainGetFn)(void);
typedef void *(*TYHDomainAssemblyOpenFn)(void *, const char *);
typedef void *(*TYHAssemblyGetImageFn)(void *);
typedef void *(*TYHClassFromNameFn)(void *, const char *, const char *);
typedef void *(*TYHClassGetMethodFn)(void *, const char *, int);
typedef const uint16_t *(*TYHStringCharsFn)(void *);
typedef int (*TYHStringLengthFn)(void *);
typedef void *(*TYHStringNewFn)(const char *);

// IL2CPP 生成方法：实例方法调用约定为 (void *self, Arg1..., MethodInfo *method)
typedef void (*TYHSetTextImpl)(void *self, void *text, void *method);

static TYHDomainGetFn gDomainGet = NULL;
static TYHDomainAssemblyOpenFn gAssemblyOpen = NULL;
static TYHAssemblyGetImageFn gAssemblyGetImage = NULL;
static TYHClassFromNameFn gClassFromName = NULL;
static TYHClassGetMethodFn gClassGetMethod = NULL;
static TYHStringCharsFn gStringChars = NULL;
static TYHStringLengthFn gStringLength = NULL;
static TYHStringNewFn gStringNew = NULL;

static TYHSetTextImpl gOrigUGUI = NULL;
static TYHSetTextImpl gOrigTMP = NULL;
static BOOL gInstalled = NO;
static NSString *gStatus = @"未检测";

static NSMutableDictionary<NSString *, NSString *> *gTranslations = nil;
static NSMutableSet<NSString *> *gPending = nil;

static void *TYHResolve(const char *name) {
    return dlsym(RTLD_DEFAULT, name);
}

static void TYHLoadIl2cppAPI(void) {
    gDomainGet       = (TYHDomainGetFn)TYHResolve("il2cpp_domain_get");
    gAssemblyOpen    = (TYHDomainAssemblyOpenFn)TYHResolve("il2cpp_domain_assembly_open");
    gAssemblyGetImage= (TYHAssemblyGetImageFn)TYHResolve("il2cpp_assembly_get_image");
    gClassFromName   = (TYHClassFromNameFn)TYHResolve("il2cpp_class_from_name");
    gClassGetMethod  = (TYHClassGetMethodFn)TYHResolve("il2cpp_class_get_method_from_name");
    gStringChars     = (TYHStringCharsFn)TYHResolve("il2cpp_string_chars");
    gStringLength    = (TYHStringLengthFn)TYHResolve("il2cpp_string_length");
    gStringNew       = (TYHStringNewFn)TYHResolve("il2cpp_string_new");
}

static BOOL TYHAPIAvailable(void) {
    return gDomainGet && gAssemblyOpen && gAssemblyGetImage && gClassFromName &&
           gClassGetMethod && gStringChars && gStringLength && gStringNew;
}

static BOOL TYHIsEnglishText(NSString *s) {
    if (s.length < 2 || s.length > 500) return NO;
    unichar first = [s characterAtIndex:0];
    if (!((first >= 'A' && first <= 'Z') || (first >= 'a' && first <= 'z'))) return NO;
    NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
    NSUInteger letterCount = 0;
    for (NSUInteger i = 0; i < s.length && letterCount < 40; i++) {
        if ([letters characterIsMember:[s characterAtIndex:i]]) letterCount++;
    }
    return letterCount >= 2;
}

// 返回一个新的 Il2CppString（由 GC 管理），或 NULL 表示保持原文并异步触发翻译
static void *TYHReplacementForIl2CppString(void *il2String) {
    if (!il2String || !TYHAPIAvailable()) return NULL;
    if (![ATPrefs boolForKey:ATPrefUnityHook] || ![ATPrefs enabled]) return NULL;

    int len = gStringLength(il2String);
    if (len < 2 || len > 512) return NULL;
    const uint16_t *chars = gStringChars(il2String);
    if (!chars) return NULL;
    NSString *src = [[NSString alloc] initWithBytes:chars
                                           length:(NSUInteger)len * sizeof(uint16_t)
                                         encoding:NSUTF16LittleEndianStringEncoding];
    if (!TYHIsEnglishText(src)) return NULL;

    NSString *cached = nil;
    @synchronized (gTranslations) {
        cached = [gTranslations objectForKey:src];
    }
    if (cached.length) {
        return gStringNew(cached.UTF8String);
    }
    BOOL shouldFetch = NO;
    @synchronized (gPending) {
        if (![gPending containsObject:src]) {
            [gPending addObject:src];
            shouldFetch = YES;
        }
    }
    if (shouldFetch) {
        // 绝不在 Unity 线程做同步网络/翻译，后台异步预热缓存
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            [[ATTranslateManager sharedManager] translateText:src
                                                       to:[ATPrefs targetLanguage]
                                               completion:^(NSString * _Nullable res, NSError * _Nullable err) {
                if (res.length) {
                    @synchronized (gTranslations) {
                        [gTranslations setObject:res forKey:src];
                    }
                    [TYHCrashLog trace:[NSString stringWithFormat:@"Unity cached: %@ -> %@", src, res]];
                }
                @synchronized (gPending) {
                    [gPending removeObject:src];
                }
            }];
        });
    }
    return NULL;
}

static void TYHHookedUGUISetText(void *self, void *text, void *method) {
    if (self && text) {
        void *rep = TYHReplacementForIl2CppString(text);
        if (rep) text = rep;
    }
    if (gOrigUGUI) gOrigUGUI(self, text, method);
}

static void TYHHookedTMPTextSetText(void *self, void *text, void *method) {
    if (self && text) {
        void *rep = TYHReplacementForIl2CppString(text);
        if (rep) text = rep;
    }
    if (gOrigTMP) gOrigTMP(self, text, method);
}

// MethodInfo->methodPointer 在 IL2CPP 64 位各版本均位于偏移 0x00
static void *TYHFindMethod(const char *assemblyName, const char *ns, const char *clsName) {
    void *domain = gDomainGet();
    if (!domain) return NULL;
    void *asm_ = gAssemblyOpen(domain, assemblyName);
    if (!asm_) return NULL;
    void *img = gAssemblyGetImage(asm_);
    if (!img) return NULL;
    void *cls = gClassFromName(img, ns, clsName);
    if (!cls) return NULL;
    void *method = gClassGetMethod(cls, "set_text", 1);
    if (!method) return NULL;
    void *fn = *(void **)method;
    if (!fn) return NULL;
    Dl_info info;
    if (!dladdr(fn, &info) || !info.dli_fname) return NULL;
    return method;
}

// 修改 __TEXT 段中的方法指针；任何权限失败都安全放弃，绝不写入只读页
static BOOL TYHPatchMethod(void *method, void *replacement, TYHSetTextImpl *outOrig) {
    if (!method || !replacement || !outOrig) return NO;
    void **slot = (void **)method;
    void *orig = *slot;
    if (!orig) return NO;
    uintptr_t pageStart = ((uintptr_t)slot) & ~((uintptr_t)vm_page_size - 1);
    kern_return_t kr = vm_protect(mach_task_self(), pageStart, (vm_size_t)vm_page_size, FALSE,
                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_EXECUTE);
    if (kr != KERN_SUCCESS) return NO;
    *slot = replacement;
    vm_protect(mach_task_self(), pageStart, (vm_size_t)vm_page_size, FALSE,
               VM_PROT_READ | VM_PROT_EXECUTE);
    *outOrig = (TYHSetTextImpl)orig;
    return YES;
}

@implementation TYHUnityHook

+ (BOOL)isInstalled {
    return gInstalled;
}

+ (NSString *)statusText {
    return gStatus ?: @"未检测";
}

+ (void)tryInstall {
    if (gInstalled) return;
    if (![ATPrefs boolForKey:ATPrefUnityHook]) return;
    @try {
        TYHLoadIl2cppAPI();
        if (!TYHAPIAvailable()) {
            gStatus = @"非 Unity IL2CPP 游戏";
            return;
        }
        if (!gTranslations) gTranslations = [NSMutableDictionary dictionary];
        if (!gPending) gPending = [NSMutableSet set];

        const char *uiAssemblies[] = {"UnityEngine.UI", "UnityEngine.UI.dll"};
        const char *tmpAssemblies[] = {"Unity.TextMeshPro", "Unity.TextMeshPro.dll", "Assembly-CSharp"};
        BOOL patchedAny = NO;

        if (!gOrigUGUI) {
            for (size_t i = 0; i < sizeof(uiAssemblies) / sizeof(uiAssemblies[0]); i++) {
                void *m = TYHFindMethod(uiAssemblies[i], "UnityEngine.UI", "Text");
                if (m && TYHPatchMethod(m, (void *)&TYHHookedUGUISetText, &gOrigUGUI)) {
                    patchedAny = YES;
                    break;
                }
            }
        }
        if (!gOrigTMP) {
            for (size_t i = 0; i < sizeof(tmpAssemblies) / sizeof(tmpAssemblies[0]); i++) {
                void *m = TYHFindMethod(tmpAssemblies[i], "TMPro", "TMP_Text");
                if (m && TYHPatchMethod(m, (void *)&TYHHookedTMPTextSetText, &gOrigTMP)) {
                    patchedAny = YES;
                    break;
                }
            }
        }
        if (patchedAny) {
            gInstalled = YES;
            gStatus = @"Unity 文本 Hook 已启用";
            [TYHCrashLog trace:@"Unity IL2CPP set_text hook installed"];
        } else {
            gStatus = @"未找到可 Hook 的 Unity 文本方法";
            [TYHCrashLog trace:@"Unity set_text hook not installed"];
        }
    } @catch (NSException *e) {
        gStatus = @"Unity Hook 安装异常，已跳过";
        [TYHCrashLog trace:[NSString stringWithFormat:@"Unity hook exception: %@", e.reason]];
    }
}

@end
