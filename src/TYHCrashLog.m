#import "TYHCrashLog.h"
#import <UIKit/UIKit.h>
#import <execinfo.h>
#import <signal.h>
#import <unistd.h>
#import <fcntl.h>
#import <stdlib.h>
#import <string.h>
#import <time.h>

static char gCrashPath[1024] = {0};
static char gTracePath[1024] = {0};
static int const gSigNums[7] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE, SIGSYS};
static char gAltStack[65536];
static volatile sig_atomic_t gInSignal = 0;

// 最近 40 条运行轨迹，崩溃时直接写入 crash 文件，避免 trace 文件损坏时丢失上下文
#define TYH_RING_COUNT 40
static char gRing[TYH_RING_COUNT][256];
static int gRingIndex = 0;
static int gRingCount = 0;

static void TYHSafeWrite(int fd, const char *s) {
    if (fd < 0 || !s) return;
    size_t n = strlen(s);
    if (n > 0) (void)write(fd, s, n);
}

static void TYHSafeInt(int fd, int v) {
    char buf[16];
    int i = 0;
    if (v == 0) { TYHSafeWrite(fd, "0"); return; }
    if (v < 0) { TYHSafeWrite(fd, "-"); v = -v; }
    while (v > 0 && i < 14) { buf[i++] = (char)('0' + (v % 10)); v /= 10; }
    for (int j = 0; j < i / 2; j++) {
        char t = buf[j];
        buf[j] = buf[i - 1 - j];
        buf[i - 1 - j] = t;
    }
    buf[i] = '\0';
    TYHSafeWrite(fd, buf);
}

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

static void TYHRecordRing(const char *line) {
    if (!line) return;
    strncpy(gRing[gRingIndex], line, sizeof(gRing[gRingIndex]) - 1);
    gRing[gRingIndex][sizeof(gRing[gRingIndex]) - 1] = '\0';
    gRingIndex = (gRingIndex + 1) % TYH_RING_COUNT;
    if (gRingCount < TYH_RING_COUNT) gRingCount++;
}

// 信号上下文内只使用 open/write/close/backtrace，不使用 localtime/Objective-C
static void TYHSignalDump(int sig, const char *tag) {
    const char *crashPath = gCrashPath[0] ? gCrashPath : "/tmp/tyh_crash.log";
    int fd = open(crashPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        TYHSafeWrite(fd, "CRASH ");
        TYHSafeWrite(fd, tag);
        TYHSafeWrite(fd, " signal=");
        TYHSafeInt(fd, sig);
        TYHSafeWrite(fd, "\n");
        void *frames[64];
        int count = backtrace(frames, 64);
        backtrace_symbols_fd(frames, count, fd);
        TYHSafeWrite(fd, "--- LAST TRACE ---\n");
        int start = (gRingIndex - gRingCount + TYH_RING_COUNT) % TYH_RING_COUNT;
        for (int i = 0; i < gRingCount; i++) {
            TYHSafeWrite(fd, gRing[(start + i) % TYH_RING_COUNT]);
            TYHSafeWrite(fd, "\n");
        }
        close(fd);
    }
    int fb = open("/tmp/tyh_crash.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fb >= 0) {
        TYHSafeWrite(fb, "CRASH ");
        TYHSafeWrite(fb, tag);
        TYHSafeWrite(fb, " signal=");
        TYHSafeInt(fb, sig);
        TYHSafeWrite(fb, "\n");
        void *frames[64];
        int count = backtrace(frames, 64);
        backtrace_symbols_fd(frames, count, fb);
        close(fb);
    }
}

static void TYHSignalHandler(int sig) {
    if (gInSignal) _exit(128 + sig);
    gInSignal = 1;
    const char *name = "SIGUNKNOWN";
    switch (sig) {
        case SIGABRT: name = "SIGABRT"; break;
        case SIGSEGV: name = "SIGSEGV"; break;
        case SIGBUS:  name = "SIGBUS";  break;
        case SIGILL:  name = "SIGILL";  break;
        case SIGTRAP: name = "SIGTRAP"; break;
        case SIGFPE:  name = "SIGFPE";  break;
        case SIGSYS:  name = "SIGSYS";  break;
        default: break;
    }
    TYHSignalDump(sig, name);
    // 不调用其他插件的 handler：它们可能直接 _exit 或自身崩溃，导致取证丢失
    struct sigaction dfl;
    memset(&dfl, 0, sizeof(dfl));
    dfl.sa_handler = SIG_DFL;
    sigemptyset(&dfl.sa_mask);
    sigaction(sig, &dfl, NULL);
    raise(sig);
    _exit(128 + sig);
}

static void TYHUncaughtExceptionHandler(NSException *exception) {
    NSString *desc = [NSString stringWithFormat:@"%@: %@\n%@",
                      exception.name, exception.reason,
                      [exception.callStackSymbols componentsJoinedByString:@"\n"]];
    const char *crashPath = gCrashPath[0] ? gCrashPath : "/tmp/tyh_crash.log";
    TYHWriteLine(crashPath, "CRASH", "NSException");
    TYHWriteLine(crashPath, "INFO", desc.UTF8String);
    int fd = open(crashPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        void *frames[64];
        int count = backtrace(frames, 64);
        backtrace_symbols_fd(frames, count, fd);
        TYHSafeWrite(fd, "--- LAST TRACE ---\n");
        int start = (gRingIndex - gRingCount + TYH_RING_COUNT) % TYH_RING_COUNT;
        for (int i = 0; i < gRingCount; i++) {
            TYHSafeWrite(fd, gRing[(start + i) % TYH_RING_COUNT]);
            TYHSafeWrite(fd, "\n");
        }
        close(fd);
    }
    TYHWriteLine("/tmp/tyh_crash.log", "CRASH", "NSException");
    // 直接退出，避免链式调用被其他插件覆盖/破坏的 handler
    _exit(1);
}

static void TYHEnsureHandlers(void) {
    if (NSGetUncaughtExceptionHandler() != &TYHUncaughtExceptionHandler) {
        NSSetUncaughtExceptionHandler(&TYHUncaughtExceptionHandler);
    }
    for (int i = 0; i < 7; i++) {
        struct sigaction cur;
        if (sigaction(gSigNums[i], NULL, &cur) != 0) continue;
        if (cur.sa_handler == &TYHSignalHandler) continue;
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_handler = TYHSignalHandler;
        sigemptyset(&sa.sa_mask);
        sa.sa_flags = SA_RESTART | SA_ONSTACK;
        sigaction(gSigNums[i], &sa, NULL);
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

        stack_t ss;
        memset(&ss, 0, sizeof(ss));
        ss.ss_sp = gAltStack;
        ss.ss_size = sizeof(gAltStack);
        ss.ss_flags = 0;
        sigaltstack(&ss, NULL);

        TYHEnsureHandlers();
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
    const char *msg = message.UTF8String ?: "";
    char line[512];
    snprintf(line, sizeof(line), "TRACE %s", msg);
    TYHRecordRing(line);
    TYHWriteLine(gTracePath[0] ? gTracePath : "/tmp/tyh_trace.log", "TRACE", msg);
    // 其他插件可能后加载并覆盖异常/信号处理器，这里周期自检并恢复
    TYHEnsureHandlers();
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
