#import "TYHCrashLog.h"
#import <UIKit/UIKit.h>
#import <execinfo.h>
#import <signal.h>
#import <unistd.h>
#import <fcntl.h>
#import <stdio.h>
#import <string.h>
#import <time.h>

static char gCrashPath[1024] = {0};
static char gTracePath[1024] = {0};
static NSUncaughtExceptionHandler *gPrevExceptionHandler = NULL;
static struct sigaction gPrevSig[4];
static int const gSigNums[4] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL};

static void TYHWriteLine(const char *path, const char *prefix, const char *msg) {
    if (!path || path[0] == '\0') return;
    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0) return;
    time_t now = time(NULL);
    struct tm tmNow;
    localtime_r(&now, &tmNow);
    char ts[64];
    strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tmNow);
    dprintf(fd, "[%s] %s %s\n", ts, prefix, msg ? msg : "");
    close(fd);
}

static void TYHAppendCrash(const char *tag, const char *msg) {
    TYHWriteLine(gCrashPath[0] ? gCrashPath : "/tmp/tyh_crash.log", "CRASH", tag);
    TYHWriteLine(gCrashPath[0] ? gCrashPath : "/tmp/tyh_crash.log", "INFO", msg);
    int fd = open(gCrashPath[0] ? gCrashPath : "/tmp/tyh_crash.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        void *frames[64];
        int count = backtrace(frames, 64);
        backtrace_symbols_fd(frames, count, fd);
        close(fd);
    }
    // 同时写一份到 /tmp，确保 Documents 不可写时也能取证
    if (gCrashPath[0]) {
        int fb = open("/tmp/tyh_crash.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fb >= 0) {
            dprintf(fb, "[TYH] %s: %s\n", tag, msg ? msg : "");
            void *frames[64];
            int count = backtrace(frames, 64);
            backtrace_symbols_fd(frames, count, fb);
            close(fb);
        }
    }
}

static void TYHUncaughtExceptionHandler(NSException *exception) {
    NSString *desc = [NSString stringWithFormat:@"%@: %@\n%@",
                      exception.name, exception.reason,
                      [exception.callStackSymbols componentsJoinedByString:@"\n"]];
    TYHAppendCrash("NSException", desc.UTF8String);
    if (gPrevExceptionHandler) gPrevExceptionHandler(exception);
}

static void TYHSignalHandler(int sig) {
    const char *name = "SIGUNKNOWN";
    if (sig == SIGABRT) name = "SIGABRT";
    else if (sig == SIGSEGV) name = "SIGSEGV";
    else if (sig == SIGBUS) name = "SIGBUS";
    else if (sig == SIGILL) name = "SIGILL";
    TYHAppendCrash(name, "signal received");
    for (int i = 0; i < 4; i++) {
        if (gSigNums[i] != sig) continue;
        struct sigaction old = gPrevSig[i];
        if (old.sa_handler == SIG_DFL) {
            sigaction(sig, &old, NULL);
            raise(sig);
        } else if (old.sa_handler && old.sa_handler != SIG_IGN) {
            old.sa_handler(sig);
        }
        return;
    }
}

@implementation TYHCrashLog

+ (void)install {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        if (!docs.length) docs = NSHomeDirectory();
        snprintf(gCrashPath, sizeof(gCrashPath), "%s/tyh_crash.log", docs.UTF8String);
        snprintf(gTracePath, sizeof(gTracePath), "%s/tyh_trace.log", docs.UTF8String);

        gPrevExceptionHandler = NSGetUncaughtExceptionHandler();
        NSSetUncaughtExceptionHandler(&TYHUncaughtExceptionHandler);
        for (int i = 0; i < 4; i++) {
            struct sigaction sa;
            memset(&sa, 0, sizeof(sa));
            sa.sa_handler = TYHSignalHandler;
            sigemptyset(&sa.sa_mask);
            sa.sa_flags = SA_RESTART;
            sigaction(gSigNums[i], &sa, &gPrevSig[i]);
        }

        [self trace:@"installed"];
        // 若上次崩溃过，把堆栈自动复制到剪贴板（同一份只复制一次）
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSString *log = [self crashLog];
            if (!log.length) return;
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            if (![[ud stringForKey:@"TYHCopiedCrashLog"] isEqualToString:log]) {
                [[UIPasteboard generalPasteboard] setString:log];
                [ud setObject:log forKey:@"TYHCopiedCrashLog"];
                [ud synchronize];
                [self trace:@"crash log copied to pasteboard"];
            }
        });
    });
}

+ (void)trace:(NSString *)message {
    TYHWriteLine(gTracePath[0] ? gTracePath : "/tmp/tyh_trace.log", "TRACE", message.UTF8String);
}

+ (NSString *)crashLog {
    NSString *path = gCrashPath[0] ? [NSString stringWithUTF8String:gCrashPath] : @"/tmp/tyh_crash.log";
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!text.length) text = [NSString stringWithContentsOfFile:@"/tmp/tyh_crash.log" encoding:NSUTF8StringEncoding error:nil];
    return text ?: @"";
}

+ (NSString *)traceLog {
    NSString *path = gTracePath[0] ? [NSString stringWithUTF8String:gTracePath] : @"/tmp/tyh_trace.log";
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
}

+ (void)clearCrashLog {
    if (gCrashPath[0]) unlink(gCrashPath);
    unlink("/tmp/tyh_crash.log");
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"TYHCopiedCrashLog"];
}

@end
