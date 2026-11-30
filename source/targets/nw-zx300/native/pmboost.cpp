// Patchman NW-ZX300 port (r42, owner's request): pmboost — the CPU at its top speed the moment the
// screen is touched, for swipes, slides, screen transitions and pages opening.
//
//     pmboost        (no arguments; started by the launcher; setuid root, run by the player's group only)
//
// The MT8590's two Cortex-A7 share one clock (598 MHz to 1.3 GHz) under MediaTek's hotplug governor,
// which samples the load every 30 ms and goes up above 85 %: a swipe begins at 598 MHz until it does
// (its own input boost only brings the second core online). pmboost reads the touch panel and, at
// the first touch report, raises cpufreq's floor (cpu0 scaling_min_freq, both cores) to the top
// frequency (cpuinfo_max_freq), so the clock is up before the first frame; the floor stays up while
// the finger moves and for 1 s after it lifts (a fling's start, the transition, a page loading),
// then goes back to what it was. Without touches nothing changes: the governor as before.
//
// Privileges: the touch panel (/dev/input/event*, system:system 660) is not the player's to read.
// Installed setuid root and run only by the player's group (4750 0:100), pmboost opens the touch
// panel and the cpufreq files as root, then drops to the player's user and groups at once, before
// reading anything; it takes no arguments, no environment and writes only scaling_min_freq (which
// is world-writable on the player anyway). One per boot (an abstract socket, nothing on disk).
// At start, a floor left at the top by a pmboost that was killed is put back to the bottom. With
// /data/sony-peq/runtime/boost-off it does nothing.
//
// The host build (-DPM_HOST, tests/zx300-boost/run-tests.sh) takes the paths as arguments instead:
//     pmboost INPUT SCALING_MIN_FREQ CPUINFO_MAX_FREQ CPUINFO_MIN_FREQ
// and reads 16-byte input events (the player's 32-bit struct input_event) from INPUT (a FIFO).

#ifdef PM_HOST
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#else
#include <stddef.h>
#include <stdint.h>
extern "C" {
int open(const char *, int, ...);
int read(int, void *, unsigned);
int close(int);
int pread(int, void *, unsigned, long);
int pwrite(int, const void *, unsigned, long);
int poll(void *, unsigned long, int);
int ioctl(int, unsigned long, ...);
int clock_gettime(int, void *);
int snprintf(char *, size_t, const char *, ...);
int dprintf(int, const char *, ...);
size_t strlen(const char *);
char *strstr(const char *, const char *);
int atoi(const char *);
int access(const char *, int);
int socket(int, int, int);
int bind(int, const void *, unsigned);
unsigned getuid();
unsigned getgid();
unsigned geteuid();
int setgroups(size_t, const unsigned *);
int setresgid(unsigned, unsigned, unsigned);
int setresuid(unsigned, unsigned, unsigned);
typedef void (*sighandler_t)(int);
sighandler_t signal(int, sighandler_t);
void *memset(void *, int, size_t);
void _exit(int);
void abort();
int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(), void (*)(), void (*)(), void *);
}
// Process entry without crt1.o, as glibc's ARM start.S (pmsplash.cpp, pstapp.h).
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
#define O_RDONLY 0
#define O_RDWR 02
#define O_NONBLOCK 04000
#define O_CLOEXEC 02000000
#define EINTR 4
#define SIGINT 2
#define SIGTERM 15
#define SIGPIPE 13
#define SIG_IGN ((sighandler_t)1)
#define F_OK 0
#endif

namespace {

const int kHoldMs = 500;           // while the finger is down, after its last report
const int kAfterLiftMs = 1000;     // after it lifts
// Linux input: EV_SYN 0, EV_KEY 1, EV_ABS 3; BTN_TOUCH 0x14a; ABS_MT_POSITION_X 0x35
const uint16_t kEvKey = 1, kEvAbs = 3, kBtnTouch = 0x14a;
struct Ev { uint32_t sec, usec; uint16_t type, code; int32_t value; };   // 32-bit struct input_event
static_assert(sizeof(Ev) == 16, "the player's input_event");

volatile int g_stop = 0;
void onStop(int) { g_stop = 1; }

int64_t nowMs() {
    struct { long s, ns; } t;   // struct timespec on both builds' ABIs (32-bit long on the player)
#ifdef PM_HOST
    timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    t.s = ts.tv_sec;
    t.ns = ts.tv_nsec;
#else
    clock_gettime(1, &t);       // CLOCK_MONOTONIC
#endif
    return (int64_t)t.s * 1000 + t.ns / 1000000;
}

int readInt(const char *path) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    char b[32];
    int n = read(fd, b, sizeof b - 1);
    close(fd);
    if (n <= 0) return -1;
    b[n] = 0;
    return atoi(b);
}
int readFd(int fd) {
    char b[32];
    int n = pread(fd, b, sizeof b - 1, 0);
    if (n <= 0) return -1;
    b[n] = 0;
    return atoi(b);
}
bool writeFd(int fd, int v) {
    char b[32];
    int n = snprintf(b, sizeof b, "%d\n", v);
    bool ok = pwrite(fd, b, n, 0) == n;
#ifdef PM_HOST
    ok = ftruncate(fd, n) == 0 && ok;      // (a plain file stands in for sysfs)
#endif
    return ok;
}

struct Boost {
    int fd = -1;        // scaling_min_freq
    int top = 0;        // cpuinfo_max_freq
    int base = 0;       // the floor to go back to
    bool up = false;
    void raise() {
        if (up) return;
        int now = readFd(fd);
        if (now <= 0 || now >= top) return;       // someone else's floor at the top: theirs
        base = now;
        up = writeFd(fd, top);
    }
    void lower() {
        if (!up) return;
        up = false;
        if (readFd(fd) == top) writeFd(fd, base);  // (changed meanwhile by someone else: theirs)
    }
};

#ifndef PM_HOST
// The touch panel: the input device reporting ABS_MT_POSITION_X (the himax panel, event1 on the player).
int openTouch(char *name, int cap) {
    for (int i = 0; i < 16; i++) {
        char path[32];
        snprintf(path, sizeof path, "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;
        unsigned char abs[8];
        memset(abs, 0, sizeof abs);
        // EVIOCGBIT(EV_ABS, 8): _IOC(_IOC_READ, 'E', 0x20 + 3, 8)
        if (ioctl(fd, (2u << 30) | (8u << 16) | ('E' << 8) | (0x20 + kEvAbs), abs) >= 0 && (abs[0x35 / 8] >> (0x35 % 8) & 1)) {
            memset(name, 0, cap);
            // EVIOCGNAME(cap): _IOC(_IOC_READ, 'E', 0x06, cap)
            ioctl(fd, (2u << 30) | ((unsigned)(cap - 1) << 16) | ('E' << 8) | 0x06, name);
            return fd;
        }
        close(fd);
    }
    return -1;
}
#endif

int run(int argc, char **argv) {
    signal(SIGTERM, onStop);
    signal(SIGINT, onStop);
    signal(SIGPIPE, SIG_IGN);
    Boost b;
    int touch = -1;
    char name[64] = "";
#ifdef PM_HOST
    if (argc != 5) {
        dprintf(2, "usage: pmboost INPUT SCALING_MIN_FREQ CPUINFO_MAX_FREQ CPUINFO_MIN_FREQ\n");
        return 1;
    }
    touch = open(argv[1], O_RDONLY | O_NONBLOCK);
    b.fd = open(argv[2], O_RDWR);
    b.top = readInt(argv[3]);
    int bottom = readInt(argv[4]);
    snprintf(name, sizeof name, "%s", argv[1]);
#else
    (void)argc;
    (void)argv;
    if (access("/data/sony-peq/runtime/boost-off", F_OK) == 0) {
        dprintf(1, "pmboost: boost-off: nothing to do\n");
        return 0;
    }
    // one per boot: an abstract socket name (nothing on disk); a second pmboost exits
    int one = socket(1, 1 | O_CLOEXEC, 0);       // AF_UNIX, SOCK_STREAM
    struct { unsigned short family; char path[20]; } addr;
    memset(&addr, 0, sizeof addr);
    addr.family = 1;
    const char *tag = "nextman-pmboost";
    for (unsigned i = 0; tag[i]; i++) addr.path[1 + i] = tag[i];
    if (one < 0 || bind(one, &addr, (unsigned)(2 + 1 + strlen(tag))) != 0) {
        dprintf(1, "pmboost: already running\n");
        return 0;
    }
    touch = openTouch(name, sizeof name);
    b.fd = open("/sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq", O_RDWR | O_CLOEXEC);
    b.top = readInt("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq");
    int bottom = readInt("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_min_freq");
    // root no longer: the player's user and groups (the real ones), before anything is read
    unsigned uid = getuid(), gid = getgid();
    if (setgroups(0, nullptr) != 0 || setresgid(gid, gid, gid) != 0 || setresuid(uid, uid, uid) != 0 ||
        (uid != 0 && geteuid() == 0)) {
        dprintf(1, "pmboost: could not leave root; stopping\n");
        return 1;
    }
#endif
    if (touch < 0 || b.fd < 0 || b.top <= 0 || bottom <= 0) {
        dprintf(1, "pmboost: no touch panel or cpufreq (touch %d, floor %d, top %d); nothing to do\n", touch, b.fd, b.top);
        return 0;
    }
    // a floor left at the top by a pmboost that was stopped hard: back to the bottom
    if (readFd(b.fd) >= b.top) writeFd(b.fd, bottom);
    dprintf(1, "pmboost: %s; touches raise the floor to %d kHz\n", name, b.top);

    int64_t until = 0;      // the floor goes back down then (0: down)
    bool down = false;      // a finger on the panel
#ifdef PM_HOST
    pollfd p = {touch, POLLIN, 0};
#else
    struct { int fd; short events, revents; } p = {touch, 1 /* POLLIN */, 0};
#endif
    while (!g_stop) {
        int wait = -1;
        if (b.up) {
            int64_t left = until - nowMs();
            if (left <= 0) {
                b.lower();
                continue;
            }
            wait = (int)left;
        }
        int r = poll(&p, 1, wait);
        if (r < 0) continue;          // (EINTR: g_stop is looked at)
        if (r == 0) continue;         // (the time is up: lowered above)
        if (p.revents & (8 | 16 | 32)) break;    // POLLERR, POLLHUP, POLLNVAL: the panel went
        Ev ev[32];
        int n = read(touch, ev, sizeof ev);
        if (n <= 0) {
#ifdef PM_HOST
            if (n == 0) break;        // (the test's FIFO closed)
#endif
            continue;
        }
        bool touched = false;
        for (int i = 0; i < n / (int)sizeof(Ev); i++) {
            if (ev[i].type == kEvKey && ev[i].code == kBtnTouch) {
                down = ev[i].value != 0;
                touched = true;
            } else if (ev[i].type == kEvAbs) {
                touched = true;
            }
        }
        if (!touched) continue;
        b.raise();
        until = nowMs() + (down ? kHoldMs : kAfterLiftMs);
    }
    b.lower();
    return 0;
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
