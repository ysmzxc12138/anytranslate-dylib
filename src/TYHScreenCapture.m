#import "TYHScreenCapture.h"
#import "TYHCrashLog.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES2/gl.h>
#import <string.h>

@interface TYHScreenCapture ()
+ (void)deliverImage:(UIImage * _Nullable)image;
@end

static BOOL gCapturePending = NO;
static BOOL gHooksInstalled = NO;
static void (^gCaptureCompletion)(UIImage * _Nullable) = nil;

#pragma mark - Metal: Hook MTLCommandBuffer.presentDrawable:

typedef void (*TYHPresentDrawableImpl)(id self, SEL _cmd, id<CAMetalDrawable> drawable);
static TYHPresentDrawableImpl gOrigPresentDrawable = NULL;

static UIImage *TYHImageFromMetalDrawable(id<CAMetalDrawable> drawable) {
    if (!drawable) return nil;
    id<MTLTexture> tex = drawable.texture;
    if (!tex || !tex.device) return nil;
    NSUInteger w = tex.width, h = tex.height;
    if (w < 8 || h < 8 || w > 4096 || h > 4096) return nil;

    MTLPixelFormat pf = tex.pixelFormat;
    BOOL isBGRA = (pf == MTLPixelFormatBGRA8Unorm || pf == MTLPixelFormatBGRA8Unorm_sRGB);
    BOOL isRGBA = (pf == MTLPixelFormatRGBA8Unorm || pf == MTLPixelFormatRGBA8Unorm_sRGB);
    if (!isBGRA && !isRGBA) return nil;

    @try {
        MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf
                                                                                       width:w
                                                                                      height:h
                                                                                   mipmapped:NO];
        desc.storageMode = MTLStorageModeShared;
        desc.usage = MTLTextureUsageShaderRead;
        id<MTLTexture> readTex = [tex.device newTextureWithDescriptor:desc];
        if (!readTex) return nil;

        // 用 objc_msgSend 按 selector 调用，规避不同 Xcode SDK 的 Metal 协议声明差异
        id device = (id)tex.device;
        id cb = ((id (*)(id, SEL))objc_msgSend)(device, NSSelectorFromString(@"newCommandBuffer"));
        id enc = cb ? ((id (*)(id, SEL))objc_msgSend)(cb, NSSelectorFromString(@"blitCommandEncoder")) : nil;
        if (!enc) return nil;
        ((void (*)(id, SEL, id, id))objc_msgSend)(enc, NSSelectorFromString(@"copyFromTexture:toTexture:"), tex, readTex);
        ((void (*)(id, SEL))objc_msgSend)(enc, NSSelectorFromString(@"endEncoding"));
        ((void (*)(id, SEL))objc_msgSend)(cb, NSSelectorFromString(@"commit"));
        ((void (*)(id, SEL))objc_msgSend)(cb, NSSelectorFromString(@"waitUntilCompleted"));

        NSUInteger bpr = w * 4;
        NSMutableData *buf = [NSMutableData dataWithLength:bpr * h];
        ((void (*)(id, SEL, void *, NSUInteger, MTLRegion, NSUInteger, NSUInteger))objc_msgSend)
            ((id)readTex, NSSelectorFromString(@"getBytes:bytesPerRow:region:fromSlice:mipmapLevel:"),
             buf.mutableBytes, bpr, MTLRegionMake2D(0, 0, w, h), 0, 0);

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGBitmapInfo info = isBGRA ? (kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst)
                                   : (kCGBitmapByteOrder32Big | kCGImageAlphaNoneSkipLast);
        CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, buf.bytes, buf.length, NULL);
        CGImageRef cg = CGImageCreate(w, h, 8, 32, bpr, cs, info, provider, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(provider);
        CGColorSpaceRelease(cs);
        if (!cg) return nil;
        UIImage *img = [UIImage imageWithCGImage:cg];
        CGImageRelease(cg);
        return img;
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"Metal capture exception: %@", e.reason]];
        return nil;
    }
}

static void TYHHookedPresentDrawable(id self, SEL _cmd, id<CAMetalDrawable> drawable) {
    if (gCapturePending) {
        gCapturePending = NO;
        UIImage *img = TYHImageFromMetalDrawable(drawable);
        [TYHScreenCapture deliverImage:img];
    }
    if (gOrigPresentDrawable) gOrigPresentDrawable(self, _cmd, drawable);
}

static void TYHInstallMetalHook(void) {
    if (gOrigPresentDrawable) return;
    int count = objc_getClassList(NULL, 0);
    if (count <= 0 || count > 40000) return;
    Class *classes = (Class *)calloc((size_t)count, sizeof(Class));
    if (!classes) return;
    objc_getClassList(classes, count);
    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        if (!class_conformsToProtocol(cls, @protocol(MTLCommandBuffer))) continue;
        Method orig = class_getInstanceMethod(cls, @selector(presentDrawable:));
        if (!orig) continue;
        const char *types = method_getTypeEncoding(orig);
        if (class_addMethod(cls, @selector(tyh_presentDrawable:), (IMP)TYHHookedPresentDrawable, types)) {
            Method alt = class_getInstanceMethod(cls, @selector(tyh_presentDrawable:));
            if (alt && orig != alt) {
                method_exchangeImplementations(orig, alt);
                gOrigPresentDrawable = (TYHPresentDrawableImpl)method_getImplementation(alt);
                [TYHCrashLog trace:[NSString stringWithFormat:@"Metal capture hook installed: %s", class_getName(cls)]];
                break;
            }
        }
    }
    free(classes);
}

#pragma mark - OpenGL ES: Hook EAGLContext.presentRenderbuffer:

typedef BOOL (*TYHPresentRenderbufferImpl)(EAGLContext *self, SEL _cmd, NSUInteger target);
static TYHPresentRenderbufferImpl gOrigPresentRenderbuffer = NULL;

static UIImage *TYHImageFromGLContext(EAGLContext *ctx) {
    if (!ctx) return nil;
    @try {
        [EAGLContext setCurrentContext:ctx];
        GLint w = 0, h = 0;
        glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &w);
        glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &h);
        if (w < 8 || h < 8 || w > 4096 || h > 4096) return nil;

        NSUInteger bpr = (NSUInteger)w * 4;
        NSMutableData *raw = [NSMutableData dataWithLength:bpr * (NSUInteger)h];
        glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, raw.mutableBytes);

        // glReadPixels 原点在左下，垂直翻转行序
        NSMutableData *flipped = [NSMutableData dataWithLength:raw.length];
        unsigned char *src = (unsigned char *)raw.bytes;
        unsigned char *dst = (unsigned char *)flipped.bytes;
        for (GLint y = 0; y < h; y++) {
            memcpy(dst + (NSUInteger)(h - 1 - y) * bpr, src + (NSUInteger)y * bpr, bpr);
        }

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, flipped.bytes, flipped.length, NULL);
        CGImageRef cg = CGImageCreate((size_t)w, (size_t)h, 8, 32, bpr, cs,
                                      (kCGBitmapByteOrder32Big | kCGImageAlphaNoneSkipLast),
                                      provider, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(provider);
        CGColorSpaceRelease(cs);
        if (!cg) return nil;
        UIImage *img = [UIImage imageWithCGImage:cg];
        CGImageRelease(cg);
        return img;
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"GLES capture exception: %@", e.reason]];
        return nil;
    }
}

static BOOL TYHHookedPresentRenderbuffer(EAGLContext *self, SEL _cmd, NSUInteger target) {
    if (gCapturePending) {
        gCapturePending = NO;
        UIImage *img = TYHImageFromGLContext(self);
        [TYHScreenCapture deliverImage:img];
    }
    return gOrigPresentRenderbuffer ? gOrigPresentRenderbuffer(self, _cmd, target) : YES;
}

static void TYHInstallGLESHook(void) {
    if (gOrigPresentRenderbuffer) return;
    Class cls = [EAGLContext class];
    Method orig = class_getInstanceMethod(cls, @selector(presentRenderbuffer:));
    if (!orig) return;
    const char *types = method_getTypeEncoding(orig);
    if (class_addMethod(cls, @selector(tyh_presentRenderbuffer:), (IMP)TYHHookedPresentRenderbuffer, types)) {
        Method alt = class_getInstanceMethod(cls, @selector(tyh_presentRenderbuffer:));
        if (alt && orig != alt) {
            method_exchangeImplementations(orig, alt);
            gOrigPresentRenderbuffer = (TYHPresentRenderbufferImpl)method_getImplementation(alt);
            [TYHCrashLog trace:@"GLES capture hook installed"];
        }
    }
}

#pragma mark - UIKit 兜底快照

static UIImage *TYHUIKitSnapshot(void) {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindow *win = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *w in [(UIWindowScene *)scene windows]) {
                if (w.isKeyWindow && !w.hidden) { win = w; break; }
            }
        }
    }
    if (!win) win = app.keyWindow;
    if (!win) return nil;
    @try {
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:win.bounds];
        return [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
            [win.layer renderInContext:ctx.CGContext];
        }];
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"UIKit snapshot exception: %@", e.reason]];
        return nil;
    }
}

#pragma mark - 对外接口

@implementation TYHScreenCapture

+ (void)installHooksIfNeeded {
    if (gHooksInstalled) return;
    gHooksInstalled = YES;
    @try {
        TYHInstallMetalHook();
        TYHInstallGLESHook();
        if (!gOrigPresentDrawable && !gOrigPresentRenderbuffer) {
            [TYHCrashLog trace:@"render hooks unavailable, fallback to UIKit/clipboard"];
        }
    } @catch (NSException *e) {
        [TYHCrashLog trace:[NSString stringWithFormat:@"capture hook install exception: %@", e.reason]];
    }
}

+ (void)deliverImage:(UIImage * _Nullable)image {
    void (^cb)(UIImage * _Nullable) = gCaptureCompletion;
    gCaptureCompletion = nil;
    if (cb) cb(image);
}

+ (void)captureWithCompletion:(void (^)(UIImage * _Nullable image))completion {
    [self installHooksIfNeeded];
    gCaptureCompletion = [completion copy];
    gCapturePending = YES;
    [TYHCrashLog trace:@"capture requested"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gCapturePending) {
            gCapturePending = NO;
            [TYHCrashLog trace:@"capture timeout, fallback UIKit snapshot"];
            [self deliverImage:TYHUIKitSnapshot()];
        }
    });
}

@end
