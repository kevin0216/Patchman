// Keeps Nextman's helpers running (pmkeep BIN_DIR LOG_DIR "HELPER [ARG]"...)

#ifdef PM_HOST
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#else
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
extern "C" {
int open(const char *, int, ...);
int close(int);
int write(int, const void *, unsigned);
int dup2(int, int);
int flock(int, int);
int poll(void *, unsigned long, int);
int fork();
int execv(const char *, char *const *);
int waitpid(int, int *, int);
typedef void (*sighandler_t)(int);
sighandler_t signal(int, sighandler_t);
int clock_gettime(int, void *);
int snprintf(char *, size_t, const char *, ...);
int vsnprintf(char *, size_t, const char *, va_list);
char *strchr(const char *, int);
void _exit(int);
void abort();
int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(), void (*)(), void (*)(), void *);
}
const int O_RDWR = 2, O_WRONLY = 1, O_CREAT = 0100, O_APPEND = 02000, O_CLOEXEC = 02000000, LOCK_EX = 2, LOCK_NB = 4, WNOHANG = 1,
          CLOCK_MONOTONIC = 1, SIGCHLD = 17;
// Process entry without crt1.o, like glibc's ARM start.S
extern "C" __attribute__((naked, noreturn)) void _start() {
    __asm__ volatile("mov fp, #0\n"
                     "mov lr, #0\n"
                     "pop {r1}\n"
                     "mov r2, sp\n"
                     "push {r2}\n"
                     "push {r0}\n"
                     "mov r3, #0\n"
                     "mov ip, #0\n"
                     "push {ip}\n"
                     "ldr r0, =main\n"
                     "bl __libc_start_main\n"
                     "bl abort\n");
}
#endif

namespace {

#ifndef KEEP_FIRST_MS
#define KEEP_FIRST_MS 2000          // wait before the first restart, then four times longer each
#endif
#ifndef KEEP_LONGEST_MS
#define KEEP_LONGEST_MS 600000
#endif
#ifndef KEEP_STEADY_MS
#define KEEP_STEADY_MS 600000       // ran this long: its earlier failures are forgotten
#endif
const int kTries = 8;               // failures in a row, then left alone
const int kMax = 8;

struct Helper {
    char name[32];
    char *arg;                      // one argument or null
    int pid;                        // 0: not running
    int fails;
    int64_t startedAt, dueAt;       // ms; dueAt 0: no start planned
};
Helper g_helpers[kMax];
const char *g_bin, *g_logs;

int64_t nowMs() {
#ifdef PM_HOST
    struct timespec t;
#else
    struct { long tv_sec, tv_nsec; } t;
#endif
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

int openLog(const Helper &h) {
    char path[256];
    snprintf(path, sizeof path, "%s/%s.log", g_logs, h.name);
    return open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
}

// Line in the helper's own log
void note(const Helper &h, const char *fmt, ...) {
    char line[200];
    int n = snprintf(line, sizeof line, "[pmkeep] %s ", h.name);
    va_list ap;
    va_start(ap, fmt);
    int m = vsnprintf(line + n, sizeof line - n - 1, fmt, ap);
    va_end(ap);
    n += m < (int)sizeof line - n - 1 ? m : (int)sizeof line - n - 2;
    line[n++] = '\n';
    int fd = openLog(h);
    if (fd < 0) return;
    int ignored = (int)write(fd, line, n);
    (void)ignored;
    close(fd);
}

void start(Helper &h) {
    h.dueAt = 0;
    h.startedAt = nowMs();
    int pid = fork();
    if (pid == 0) {
        int in = open("/dev/null", O_RDWR), out = openLog(h);
        if (in >= 0) dup2(in, 0);
        dup2(out >= 0 ? out : in, 1);
        dup2(out >= 0 ? out : in, 2);
        char path[256];
        snprintf(path, sizeof path, "%s/%s", g_bin, h.name);
        char *argv[] = {path, h.arg, nullptr};
        execv(path, argv);
        _exit(127);
    }
    h.pid = pid > 0 ? pid : 0;
    if (pid < 0) h.dueAt = h.startedAt + KEEP_LONGEST_MS;     // no memory for it now
}

// If it ended on purpose, then it stays ended
bool onPurpose(int status) {
    int sig = status & 0x7f, code = status >> 8 & 0xff;
    if (sig) return sig == 15 || sig == 2 || sig == 1;        // asked to end
    return code == 0 || code == 3 || code == 4 || code == 127; // done, not set up, not there
}

void ended(Helper &h, int status) {
    h.pid = 0;
    if (onPurpose(status)) return;
    int64_t now = nowMs();
    if (now - h.startedAt >= KEEP_STEADY_MS) h.fails = 0;
    int sig = status & 0x7f;
    const char *how = sig ? "signal" : "code";
    int what = sig ? sig : status >> 8 & 0xff;
    if (++h.fails > kTries) {
        note(h, "ended (%s %d) %d times in a row; not starting it again", how, what, h.fails);
        return;
    }
    int64_t wait = KEEP_FIRST_MS;
    for (int i = 1; i < h.fails && wait < KEEP_LONGEST_MS; i++) wait *= 4;
    if (wait > KEEP_LONGEST_MS) wait = KEEP_LONGEST_MS;
    h.dueAt = now + wait;
    note(h, "ended (%s %d); starting it again in %d s", how, what, (int)(wait / 1000));
}

int run(int argc, char **argv) {
    if (argc < 4) return 2;
    g_bin = argv[1];
    g_logs = argv[2];
    char path[256];
    snprintf(path, sizeof path, "%s/pmkeep.lock", g_logs);
    int lock = open(path, O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0) return 0;     // one per boot
    signal(SIGCHLD, nullptr);           // default, or waitpid would find nobody
    int n = 0;
    for (int i = 3; i < argc && n < kMax; i++) {
        Helper &h = g_helpers[n++];
        char *space = strchr(argv[i], ' ');
        if (space) *space = 0;
        snprintf(h.name, sizeof h.name, "%s", argv[i]);
        h.arg = space ? space + 1 : nullptr;
        start(h);
    }
    for (;;) {
        bool running = false;
        int64_t due = 0;
        for (int i = 0; i < n; i++) {
            Helper &h = g_helpers[i];
            if (h.dueAt && h.dueAt <= nowMs()) start(h);
            if (h.pid) running = true;
            if (h.dueAt && (!due || h.dueAt < due)) due = h.dueAt;
        }
        if (!running && !due) return 0;
        // Nothing planned: sleep until a helper ends
        int status = 0, pid = waitpid(-1, &status, due ? WNOHANG : 0);
        if (pid > 0) {
            for (int i = 0; i < n; i++)
                if (g_helpers[i].pid == pid) ended(g_helpers[i], status);
            continue;
        }
        if (due) {
            int64_t left = due - nowMs();
            if (left > 0) poll(nullptr, 0, (int)(left < 2000 ? left : 2000));
        }
    }
}

}  // namespace

#ifdef PM_HOST
int main(int argc, char **argv) { return run(argc, argv); }
#else
extern "C" int main(int argc, char **argv, char **) {
    _exit(run(argc, argv));
    return 0;
}
#endif
