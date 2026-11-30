// Patchman NW-ZX300 port r41: pmswipe — the measurement harness for the list-scrolling work (plan
// item H1). A test-session tool only: it is NOT in overlay.json or install.sh and never ships. Push
// it to /tmp on the player (tmpfs, exec allowed; /data is mounted noexec), run it as root from adb
// shell while no other session uses the player, and delete it afterwards. `pmswipe --help` lists
// the modes and options; source/tools/zx300-frames.py reads its CSV on the host.
//
// inject writes 16-byte struct input_event records (32-bit timeval) to the himax panel's node in
// the driver's own protocol-A order (himax_hx8526_icx.c:394-418), one write() per report:
//   MT_POSITION_X 2x, MT_POSITION_Y 2y, MT_WIDTH_MAJOR 40, MT_WIDTH_MINOR 40, MT_TOUCH_MAJOR 40,
//   ABS_PRESSURE 1, SYN_MT_REPORT, BTN_TOUCH 1, SYN_REPORT
// and lifts with ABS_PRESSURE 0, BTN_TOUCH 0, SYN_REPORT (no MT block, like the driver). The driver
// doubles the controller's 480x800 coordinates (axes 0..959 x 0..1599, its ROT_180 already
// applied), so a screen pixel is 2 units. TOUCH_MAJOR is never 0: Qt 5.3's evdev handler takes 0 as
// a lift (qevdevtouch.cpp:464-467). Injected reports skip the driver's first-report drop and its
// 30 ms gap filter (:355-360), so real-finger runs are worth recording with listen too.
// Guards: no injection unless the backlight is on (touches with the screen off still reach Qt as
// blind taps) or while BTN_TOUCH is down (a finger on the panel); the device is never grabbed; the
// lift goes out on every exit, also on SIGINT/SIGTERM/SIGHUP/SIGPIPE (adb disconnect) and crashes.
//
// The sampler (a thread, alongside inject or alone) reads on one CLOCK_MONOTONIC:
//   every --irq-ms (2): /proc/interrupts for the --irq lines (186 mtk_disp WDMA, one per composed
//     frame; 188, one per refresh; 202 Mali_GP; 212 Mali_PP_Broadcast; 145 EINT, the touch line)
//     and cpu0 scaling_cur_freq. A row is kept only when one of them changed.
//   every --thr-ms (10): schedstat run and wait ns of the app's GUI thread (tid = pid),
//     QSGRenderThread, each QThread and QQuickPixmapReader, the GUI thread's
//     voluntary_ctxt_switches, /sys/devices/system/cpu/online, cpu0's time at its top frequency,
//     and the sampler's own schedstat (what the measurement costs).
// --track: on each IRQ-186 increment, the shown buffer's yoffset (FBIOGET_VSCREENINFO on
//   /dev/graphics/fb0, read-only mmap) and the luminance of columns x=24 and x=240 over y 120..700,
//   or of the row y=400 for sideways gestures. The displacement between frames (the shift in
//   [-150,150] px with the lowest mean |difference|) is worked out after the run: capture stays
//   cheap. Positive = content moved up (left, for the row).
// listen: passive reader of /dev/input/event1 (no grab): a row per report, BTN_TOUCH edges, and
//   TOUCH_MAJOR 0 inside reports with BTN_TOUCH down.
// Everything stays in RAM until the end, then goes to --out (/tmp/pmswipe-LABEL.csv).
#include "pstapp.h"

extern "C" {
long syscall(long, ...);
int ioctl(int, unsigned long, ...);
void *mmap(void *, size_t, int, int, int, long);
int pread(int, void *, size_t, long);
int clock_nanosleep(int, int, const void *, void *);
int sigaction(int, const void *, void *);
int sigemptyset(void *);
int sigaddset(void *, int);
int pthread_sigmask(int, const void *, void *);
int pthread_create(unsigned long *, const void *, void *(*)(void *), void *);
int pthread_join(unsigned long, void **);
void *opendir(const char *);
void *readdir(void *);
int closedir(void *);
char *strstr(const char *, const char *);
int getpid();
int raise(int);
int *__errno_location();
char *strerror(int);
}

PM_APP_GLOBALS("pmswipe")
PM_APP_START

using namespace pm;

namespace {

const int EV_SYN = 0, EV_KEY = 1, EV_ABS = 3;
const int SYN_REPORT = 0, SYN_MT_REPORT = 2;
const int BTN_TOUCH = 0x14a, KEY_POWER = 116;
const int ABS_PRESSURE = 0x18, ABS_MT_TOUCH_MAJOR = 0x30, ABS_MT_WIDTH_MAJOR = 0x32,
          ABS_MT_WIDTH_MINOR = 0x33, ABS_MT_POSITION_X = 0x35, ABS_MT_POSITION_Y = 0x36;
const int kContactSize = 40;            // width/touch major of an injected finger (driver: 0..480)
const int kKeyBytes = 0x2ff / 8 + 1;    // KEY_MAX + 1 bits
const unsigned long kIocRead = 2ul << 30, kIocWrite = 1ul << 30;
const unsigned long EVIOCGKEY = kIocRead | ((unsigned long)kKeyBytes << 16) | ('E' << 8) | 0x18;
const unsigned long EVIOCGBIT_KEY = kIocRead | ((unsigned long)kKeyBytes << 16) | ('E' << 8) | (0x20 + EV_KEY);
const unsigned long EVIOCGNAME64 = kIocRead | (64ul << 16) | ('E' << 8) | 0x06;
const unsigned long EVIOCSCLOCKID = kIocWrite | (4ul << 16) | ('E' << 8) | 0xa0;
const unsigned long FBIOGET_VSCREENINFO = 0x4600, FBIOGET_FSCREENINFO = 0x4602;
const int PROT_READ = 1, PROT_WRITE = 2, MAP_SHARED = 1, MAP_PRIVATE = 2, MAP_ANONYMOUS = 0x20, TIMER_ABSTIME = 1, EINTR = 4;
const int SIGHUP = 1, SIGINT = 2, SIGILL = 4, SIGABRT = 6, SIGBUS = 7, SIGFPE = 8, SIGSEGV = 11,
          SIGPIPE = 13, SIGTERM = 15;
const int SIG_BLOCK = 0, SIG_SETMASK = 2;
const unsigned SA_RESETHAND = 0x80000000u;
const long NR_gettid = 224;             // ARM EABI

struct InputEvent { uint32_t sec, usec; uint16_t type, code; int32_t value; };   // 32-bit timeval
static_assert(sizeof(InputEvent) == 16, "struct input_event of a 32-bit kernel");
struct SigAction { void (*handler)(int); uint32_t mask[32]; int flags; void (*restorer)(); };
static_assert(sizeof(SigAction) == 140, "glibc ARM struct sigaction");
struct SigSet { uint32_t w[32]; };

const char *const kTouch = "/dev/input/event1";
const char *const kBacklight = "/sys/class/leds/lcd-backlight/brightness";
const char *const kFb = "/dev/graphics/fb0";
const char *const kFreq = "/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq";
const char *const kOnline = "/sys/devices/system/cpu/online";
const char *const kTimeInState = "/sys/devices/system/cpu/cpu0/cpufreq/stats/time_in_state";

const int kMaxIrq = 8, kMaxCol = 8, kMaxCpu = 4, kMaxThr = 9, kMaxShift = 150, kMaxMs = 600000;

// ---- options -------------------------------------------------------------------------------------

enum Mode { kInject, kSample, kListen, kKey, kInfo };
enum Profile { kTap, kFlick, kDrag, kHold, kHswipe };
const char *const kProfiles[] = {"tap", "flick", "drag", "hold", "hswipe"};

struct Options {
    int mode, profile;
    int x, y, speed, ms, dist, hold, repeat, gap, hz, pre, post, secs, irqMs, thrMs, pid, keyCode;
    int irq[kMaxIrq], nirq;
    const char *dir, *out, *label, *app, *keyDev;
    bool track, sample, listen, row, force;
};
Options opt;
char g_outPath[256], g_label[64];

void say(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vlog(2, fmt, ap);
    va_end(ap);
}

void usage(int fd) {
    dprintf(fd,
        "usage: pmswipe MODE ...   (test sessions only: run from /tmp as root, screen on, nobody else on the player)\n"
        "  inject PROFILE [X Y]  touches on /dev/input/event1 in the himax driver's order, sampled meanwhile\n"
        "      tap X Y   down for --ms (80)             flick   --speed (2000) px/s for --ms (120), then lift\n"
        "      drag      --speed (400) for --ms (1000), still for --hold (300), lift\n"
        "      hold      still for --ms (2000)          hswipe  --dist (300) px in --ms (150), sideways\n"
        "      --x/--y start (240 and 650 going up, 150 going down; sideways 390/90 and 400)\n"
        "      --dir up|down|left|right (up; hswipe left)  --repeat N (1)  --gap MS lift to next touch (2500)\n"
        "      --hz (100) reports/s  --pre MS (500) / --post MS (3000) sampled before the first touch / after\n"
        "      the last lift  --no-sample (inject only)\n"
        "  sample [--secs N]     counters only, N s (30): idle runs, real-finger runs (--track, --listen add those)\n"
        "  track [--secs N]      sample --track\n"
        "  listen [--secs N]     passive log of /dev/input/event1 (--sample, --track add those)\n"
        "  key CODE DEVICE       one press and release on /dev/input/event0 or /dev/input/event4, held --ms (100);\n"
        "                        116 (KEY_POWER) is refused while the screen is on, unless --force\n"
        "  info                  what would be sampled: app threads, IRQ lines, fb0, input devices (changes nothing)\n"
        "options: --irq LIST (186,188,202,212,145)  --irq-ms (2)  --thr-ms (10)  --track  --row (track the row y=400)\n"
        "  --label NAME  --out FILE (/tmp/pmswipe-LABEL.csv)  --app NAME (HgrmMediaPlayerApp.album-test)  --pid N\n"
        "Coordinates are screen pixels (480x800). The CSV is for source/tools/zx300-frames.py.\n");
}

bool isDigit(char c) { return c >= '0' && c <= '9'; }

bool number(const char *s, int *v) {
    int sign = 1, n = 0;
    if (*s == '-') { sign = -1; s++; }
    if (!isDigit(*s)) return false;
    while (isDigit(*s)) {
        n = n * 10 + (*s++ - '0');
        if (n > 100000000) return false;
    }
    if (*s) return false;
    *v = sign * n;
    return true;
}

bool parseIrqs(const char *s) {
    opt.nirq = 0;
    while (*s) {
        if (opt.nirq == kMaxIrq || !isDigit(*s)) return false;
        int v = 0;
        while (isDigit(*s)) v = v * 10 + (*s++ - '0');
        opt.irq[opt.nirq++] = v;
        if (*s == ',') s++;
        else if (*s) return false;
    }
    return opt.nirq > 0;
}

int irqIndex(int irq) {
    for (int i = 0; i < opt.nirq; i++)
        if (opt.irq[i] == irq) return i;
    return -1;
}

bool horizontal() {
    return opt.profile == kHswipe || !strcmp(opt.dir, "left") || !strcmp(opt.dir, "right");
}

bool parseArgs(int argc, char **argv) {
    memset(&opt, 0, sizeof opt);
    opt.x = opt.y = opt.speed = opt.ms = opt.dist = opt.hold = opt.pre = opt.post = opt.secs = -1;
    opt.repeat = 1;
    opt.gap = 2500;
    opt.hz = 100;
    opt.irqMs = 2;
    opt.thrMs = 10;
    opt.sample = true;
    opt.dir = "";
    opt.app = "HgrmMediaPlayerApp.album-test";
    parseIrqs("186,188,202,212,145");
    if (argc < 2) { usage(2); return false; }
    const char *mode = argv[1];
    int i = 2;
    if (!strcmp(mode, "--help") || !strcmp(mode, "-h") || !strcmp(mode, "help")) { usage(1); exit(0); }
    if (!strcmp(mode, "inject")) {
        opt.mode = kInject;
        if (argc < 3) { say("inject needs a profile: tap, flick, drag, hold, hswipe"); return false; }
        opt.profile = -1;
        for (int p = 0; p < 5; p++)
            if (!strcmp(argv[2], kProfiles[p])) opt.profile = p;
        if (opt.profile < 0) { say("unknown profile %s", argv[2]); return false; }
        i = 3;
        if (opt.profile == kTap && argc >= 5 && number(argv[3], &opt.x) && number(argv[4], &opt.y)) i = 5;
    } else if (!strcmp(mode, "sample")) {
        opt.mode = kSample;
    } else if (!strcmp(mode, "track")) {
        opt.mode = kSample;
        opt.track = true;
    } else if (!strcmp(mode, "listen")) {
        opt.mode = kListen;
        opt.listen = true;
        opt.sample = false;
    } else if (!strcmp(mode, "key")) {
        opt.mode = kKey;
        if (argc < 4 || !number(argv[2], &opt.keyCode)) { say("usage: pmswipe key CODE DEVICE"); return false; }
        opt.keyDev = argv[3];
        i = 4;
    } else if (!strcmp(mode, "info")) {
        opt.mode = kInfo;
    } else {
        say("unknown mode %s (pmswipe --help)", mode);
        return false;
    }
    for (; i < argc; i++) {
        const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : nullptr;
        struct { const char *name; int *to; } ints[] = {
            {"--x", &opt.x}, {"--y", &opt.y}, {"--speed", &opt.speed}, {"--ms", &opt.ms},
            {"--dist", &opt.dist}, {"--hold", &opt.hold}, {"--repeat", &opt.repeat}, {"--gap", &opt.gap},
            {"--hz", &opt.hz}, {"--pre", &opt.pre}, {"--post", &opt.post}, {"--secs", &opt.secs},
            {"--irq-ms", &opt.irqMs}, {"--thr-ms", &opt.thrMs}, {"--pid", &opt.pid}};
        bool done = false;
        for (unsigned k = 0; k < sizeof ints / sizeof ints[0]; k++) {
            if (strcmp(a, ints[k].name)) continue;
            if (!v || !number(v, ints[k].to)) { say("%s needs a number", a); return false; }
            i++;
            done = true;
        }
        if (done) continue;
        if (!strcmp(a, "--help") || !strcmp(a, "-h")) { usage(1); exit(0); }
        else if (!strcmp(a, "--track")) opt.track = true;
        else if (!strcmp(a, "--row")) opt.row = true;
        else if (!strcmp(a, "--listen")) opt.listen = true;
        else if (!strcmp(a, "--sample")) opt.sample = true;
        else if (!strcmp(a, "--no-sample")) opt.sample = false;
        else if (!strcmp(a, "--force")) opt.force = true;
        else if (v && !strcmp(a, "--dir")) { opt.dir = v; i++; }
        else if (v && !strcmp(a, "--out")) { opt.out = v; i++; }
        else if (v && !strcmp(a, "--label")) { opt.label = v; i++; }
        else if (v && !strcmp(a, "--app")) { opt.app = v; i++; }
        else if (v && !strcmp(a, "--irq")) {
            if (!parseIrqs(v)) { say("--irq takes up to %d IRQ numbers, comma separated", kMaxIrq); return false; }
            i++;
        } else { say("unknown option %s (pmswipe --help)", a); return false; }
    }
    if (opt.row) opt.track = true;
    if (opt.mode == kInject && opt.listen) { say("listen cannot run with inject (it would log the injected reports)"); return false; }
    if (opt.mode == kInject && opt.track && !opt.sample) { say("--track needs the sampler"); return false; }
    if (opt.track) opt.sample = true;
    if (opt.irqMs < 1 || opt.irqMs > 100 || opt.thrMs < opt.irqMs || opt.thrMs > 1000) { say("bad --irq-ms/--thr-ms"); return false; }
    if (opt.hz < 10 || opt.hz > 500) { say("--hz must be 10..500"); return false; }
    if (opt.repeat < 1 || opt.repeat > 1000 || opt.gap < 0 || opt.gap > 60000) { say("bad --repeat/--gap"); return false; }
    if (opt.pre > 60000 || opt.post > 60000 || opt.dist > 2000) { say("bad --pre/--post/--dist"); return false; }
    if (opt.track && irqIndex(186) < 0) {
        if (opt.nirq == kMaxIrq) { say("--track needs IRQ 186 in --irq"); return false; }
        opt.irq[opt.nirq++] = 186;
    }
    if (opt.pre < 0) opt.pre = 500;
    if (opt.post < 0) opt.post = 3000;
    if (opt.secs < 0) opt.secs = 30;
    if (opt.secs < 1 || opt.secs * 1000 > kMaxMs) { say("--secs must be 1..%d", kMaxMs / 1000); return false; }

    if (opt.mode == kInject) {
        bool side;
        if (!*opt.dir) opt.dir = opt.profile == kHswipe ? "left" : "up";
        if (strcmp(opt.dir, "up") && strcmp(opt.dir, "down") && strcmp(opt.dir, "left") && strcmp(opt.dir, "right")) {
            say("--dir must be up, down, left or right");
            return false;
        }
        side = horizontal();
        if (opt.profile == kHswipe && !side) { say("hswipe goes left or right"); return false; }
        if (opt.ms < 0) {
            const int ms[] = {80, 120, 1000, 2000, 150};
            opt.ms = ms[opt.profile];
        }
        if (opt.speed < 0) opt.speed = opt.profile == kDrag ? 400 : 2000;
        if (opt.dist < 0) opt.dist = 300;
        if (opt.hold < 0) opt.hold = opt.profile == kDrag ? 300 : 0;
        if (opt.profile == kHswipe) opt.speed = opt.ms > 0 ? opt.dist * 1000 / opt.ms : 0;
        if (opt.x < 0) opt.x = opt.profile == kTap || opt.profile == kHold || !side ? 240 : !strcmp(opt.dir, "left") ? 390 : 90;
        if (opt.y < 0) opt.y = opt.profile == kTap || opt.profile == kHold || side ? 400 : !strcmp(opt.dir, "up") ? 650 : 150;
        if (opt.ms < 1 || opt.ms > 60000 || opt.speed < 0 || opt.speed > 20000 || opt.hold < 0 || opt.hold > 60000) {
            say("bad --ms/--speed/--hold");
            return false;
        }
    }
    const char *label = opt.label ? opt.label : opt.mode == kInject ? kProfiles[opt.profile] : opt.track ? "track" : mode;
    int n = 0;
    for (; label[n] && n < (int)sizeof g_label - 1; n++) {
        char c = label[n];
        bool ok = isDigit(c) || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-' || c == '_' || c == '.';
        g_label[n] = ok ? c : '_';
    }
    g_label[n] = 0;
    snprintf(g_outPath, sizeof g_outPath, "%s", opt.out ? opt.out : "");
    if (!opt.out) snprintf(g_outPath, sizeof g_outPath, "/tmp/pmswipe-%s.csv", g_label);
    return true;
}

// ---- small helpers -------------------------------------------------------------------------------

int64_t nowUs() {
    timespec_t t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.sec * 1000000 + t.nsec / 1000;
}

void addMs(timespec_t *t, int ms) {
    while (ms >= 1000) { t->sec++; ms -= 1000; }
    t->nsec += (long)ms * 1000000;
    while (t->nsec >= 1000000000) { t->nsec -= 1000000000; t->sec++; }
}

void addUs(timespec_t *t, int us) {
    while (us >= 1000000) { t->sec++; us -= 1000000; }
    t->nsec += (long)us * 1000;
    while (t->nsec >= 1000000000) { t->nsec -= 1000000000; t->sec++; }
}

int64_t tsUs(const timespec_t &t) { return (int64_t)t.sec * 1000000 + t.nsec / 1000; }

// Microseconds from b to a as milliseconds, without 64-bit division (no libgcc here).
int msBetween(int64_t a, int64_t b) {
    int64_t d = a - b;
    if (d < 0 || d > 2000000000) return -1;
    return (int)d / 1000;
}

int readFile(const char *path, char *buf, int cap) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    int n = 0;
    while (n < cap - 1) {
        int r = read(fd, buf + n, cap - 1 - n);
        if (r <= 0) break;
        n += r;
    }
    close(fd);
    buf[n] = 0;
    return n;
}

// Re-reads a held /proc or sysfs file from offset 0 (both regenerate it there).
int preadAll(int fd, char *buf, int cap) {
    int n = 0;
    if (fd < 0) { buf[0] = 0; return -1; }
    while (n < cap - 1) {
        int r = pread(fd, buf + n, cap - 1 - n, n);
        if (r <= 0) break;
        n += r;
    }
    buf[n] = 0;
    return n;
}

const char *skipSpaces(const char *p) {
    while (*p == ' ' || *p == '\t') p++;
    return p;
}

const char *parseU64(const char *p, uint64_t *v) {
    uint64_t x = 0;
    while (isDigit(*p)) x = x * 10 + (uint64_t)(*p++ - '0');
    *v = x;
    return p;
}

const char *parseU32(const char *p, uint32_t *v) {
    uint32_t x = 0;
    while (isDigit(*p)) x = x * 10 + (uint32_t)(*p++ - '0');
    *v = x;
    return p;
}

uint32_t readU32(int fd) {
    char buf[32];
    uint32_t v = 0;
    if (preadAll(fd, buf, sizeof buf) > 0) parseU32(skipSpaces(buf), &v);
    return v;
}

uint32_t cpuMask(const char *s) {    // "0-1", "0", "0,1"
    uint32_t m = 0;
    while (*s) {
        if (!isDigit(*s)) { s++; continue; }
        uint32_t a, b;
        s = parseU32(s, &a);
        b = a;
        if (*s == '-') s = parseU32(s + 1, &b);
        for (uint32_t c = a; c <= b && c < 32; c++) m |= 1u << c;
    }
    return m;
}

bool screenOn() {
    char buf[32];
    return readFile(kBacklight, buf, sizeof buf) > 0 && atoi(buf) > 0;
}

// -1: the state cannot be read (treated as "down").
int keyDown(int fd, int code) {
    uint8_t keys[kKeyBytes];
    memset(keys, 0, sizeof keys);
    if (ioctl(fd, EVIOCGKEY, keys) < 0) return -1;
    return (keys[code / 8] >> (code % 8)) & 1;
}

bool keyDeclared(int fd, int code) {
    uint8_t bits[kKeyBytes];
    memset(bits, 0, sizeof bits);
    if (ioctl(fd, EVIOCGBIT_KEY, bits) < 0) return false;
    return (bits[code / 8] >> (code % 8)) & 1;
}

void blockAsync(SigSet *set) {
    sigemptyset(set);
    sigaddset(set, SIGINT);
    sigaddset(set, SIGTERM);
    sigaddset(set, SIGHUP);
    sigaddset(set, SIGPIPE);
}

// ---- injection -----------------------------------------------------------------------------------

int g_ev = -1;                  // /dev/input/event1, written
volatile int g_down = 0;        // a contact is out without its lift
volatile int g_stop = 0;

void sendLift() {
    InputEvent e[3] = {{0, 0, EV_ABS, ABS_PRESSURE, 0}, {0, 0, EV_KEY, BTN_TOUCH, 0}, {0, 0, EV_SYN, SYN_REPORT, 0}};
    if (g_ev >= 0 && write(g_ev, e, sizeof e) != (int)sizeof e) {}
}

// The kernel stamps injected events itself (evdev_write ignores the time field).
bool sendContact(int ux, int uy) {
    InputEvent e[9] = {
        {0, 0, EV_ABS, ABS_MT_POSITION_X, ux}, {0, 0, EV_ABS, ABS_MT_POSITION_Y, uy},
        {0, 0, EV_ABS, ABS_MT_WIDTH_MAJOR, kContactSize}, {0, 0, EV_ABS, ABS_MT_WIDTH_MINOR, kContactSize},
        {0, 0, EV_ABS, ABS_MT_TOUCH_MAJOR, kContactSize}, {0, 0, EV_ABS, ABS_PRESSURE, 1},
        {0, 0, EV_SYN, SYN_MT_REPORT, 0}, {0, 0, EV_KEY, BTN_TOUCH, 1}, {0, 0, EV_SYN, SYN_REPORT, 0}};
    return write(g_ev, e, sizeof e) == (int)sizeof e;
}

void lift() {
    if (g_down) {
        g_down = 0;
        sendLift();
    }
}

void onStop(int) {
    g_stop = 1;
    lift();
}

void onCrash(int sig) {     // installed with SA_RESETHAND: the default action follows
    lift();
    raise(sig);
}

void handle(int sig, void (*fn)(int), unsigned flags) {
    SigAction a;
    memset(&a, 0, sizeof a);
    a.handler = fn;
    a.flags = (int)flags;    // no SA_RESTART: sleeps and reads return EINTR, so g_stop is seen at once
    sigaction(sig, &a, nullptr);
}

// ---- recorded rows (each array has one writer thread) --------------------------------------------

struct IrqRow { int64_t t; uint32_t c[kMaxIrq]; uint32_t freq; };
struct ThrRow { int64_t t; uint64_t run[kMaxThr], wait[kMaxThr]; uint32_t vcsw, online, top; };
struct FrameRow { int64_t t; uint32_t c186, yoff; int bad; };
struct InjRow { int64_t t; int g, x, y, down; };
struct EvRow { int64_t t; int g, what, x, y, extra; };
struct RepRow { int64_t t; int16_t n, x, y, major, pressure; uint8_t btn, flags; };
enum { kEvDown, kEvMove, kEvHold, kEvUp, kEvStart, kEvEnd };
const char *const kEvNames[] = {"down", "move", "hold", "up", "run_start", "run_end"};

// Anonymous pages, not malloc: libpstcore.so exports a malloc that would bind first and keep it
// linked. Pages are only committed as rows fill them.
void *pages(size_t size) {
    void *p = mmap(nullptr, size ? size : 1, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    return p == (void *)-1 ? nullptr : p;
}

template <typename T> struct Rows {
    T *row;
    int n, cap, lost;
    bool alloc(int c) {
        cap = c;
        n = lost = 0;
        row = (T *)pages(sizeof(T) * (size_t)c);
        return row != nullptr;
    }
    T *add() {
        if (n >= cap) { lost++; return nullptr; }
        return &row[n++];
    }
};

Rows<IrqRow> g_irqRows;
Rows<ThrRow> g_thrRows;
Rows<FrameRow> g_frames;
Rows<InjRow> g_inj;
Rows<EvRow> g_events;        // main thread: injection and run marks
Rows<EvRow> g_touchEvents;   // listener thread: real touch edges
Rows<RepRow> g_reps;

void mark(int64_t t, int gi, int what, int x, int y, int extra) {
    if (EvRow *e = g_events.add()) { e->t = t; e->g = gi; e->what = what; e->x = x; e->y = y; e->extra = extra; }
}

// ---- the app's threads ---------------------------------------------------------------------------

struct Thr { char name[24]; int tid, fd; };
Thr g_thr[kMaxThr];
int g_nthr = 0, g_pid = 0, g_statusFd = -1, g_irqFd = -1, g_freqFd = -1, g_onlineFd = -1, g_topFd = -1;
uint32_t g_topFreq = 0;

bool addThr(const char *name, int pid, int tid) {
    char path[64];
    if (g_nthr >= kMaxThr) return false;
    if (pid) snprintf(path, sizeof path, "/proc/%d/task/%d/schedstat", pid, tid);
    else snprintf(path, sizeof path, "/proc/self/task/%d/schedstat", tid);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    snprintf(g_thr[g_nthr].name, sizeof g_thr[0].name, "%s", name);
    g_thr[g_nthr].tid = tid;
    g_thr[g_nthr++].fd = fd;
    return true;
}

// The player by argv[0] (a shell that starts it has its own argv[0]).
int findApp() {
    void *d = opendir("/proc");
    if (!d) return 0;
    int self = getpid(), found = 0;
    while (void *e = readdir(d)) {
        // glibc 32-bit struct dirent: d_ino, d_off (4 bytes each), d_reclen (2), d_type (1), d_name
        const char *name = (const char *)e + 11;
        if (!isDigit(name[0])) continue;
        int pid = atoi(name);
        if (pid == self) continue;
        char path[48], cmd[256];
        snprintf(path, sizeof path, "/proc/%s/cmdline", name);
        if (readFile(path, cmd, sizeof cmd) > 0 && strstr(cmd, opt.app)) { found = pid; break; }
    }
    closedir(d);
    return found;
}

void findThreads(int pid) {
    char path[64], comm[32], name[24];
    addThr("gui", pid, pid);
    snprintf(path, sizeof path, "/proc/%d/task", pid);
    void *d = opendir(path);
    if (!d) return;
    bool render = false, pixmap = false;
    int qthreads = 0;
    while (void *e = readdir(d)) {
        const char *entry = (const char *)e + 11;
        if (!isDigit(entry[0])) continue;
        int tid = atoi(entry);
        if (tid == pid) continue;
        snprintf(path, sizeof path, "/proc/%d/task/%d/comm", pid, tid);
        int n = readFile(path, comm, sizeof comm);
        if (n <= 0) continue;
        if (comm[n - 1] == '\n') comm[n - 1] = 0;
        if (!render && !strcmp(comm, "QSGRenderThread")) render = addThr("render", pid, tid);
        else if (!pixmap && !strcmp(comm, "QQuickPixmapRea")) pixmap = addThr("pixmap", pid, tid);
        else if (qthreads < 4 && !strcmp(comm, "QThread")) {
            snprintf(name, sizeof name, "qthread%d", tid);
            if (addThr(name, pid, tid)) qthreads++;
        }
    }
    closedir(d);
    snprintf(path, sizeof path, "/proc/%d/task/%d/status", pid, pid);
    g_statusFd = open(path, O_RDONLY | O_CLOEXEC);
}

// ---- interrupts ----------------------------------------------------------------------------------

char g_irqBuf[16384];
uint32_t g_irqLast[kMaxIrq][kMaxCpu], g_irqBase[kMaxIrq][kMaxCpu], g_irqStart[kMaxIrq];
bool g_irqSeen[kMaxIrq][kMaxCpu], g_irqFirst = true;

// Sums each --irq line over the CPUs. An offline CPU's column disappears from /proc/interrupts
// while its count stays frozen: its last value is kept, and a CPU first seen after the start adds
// only what it counts from then on, so the sum neither steps back nor jumps when CPU1 comes online.
bool readIrqs(uint32_t *out) {
    if (preadAll(g_irqFd, g_irqBuf, sizeof g_irqBuf) <= 0) return false;
    int cols[kMaxCol], ncol = 0;
    const char *p = g_irqBuf;
    while (*p && *p != '\n') {       // "           CPU0       CPU1"
        if (p[0] == 'C' && p[1] == 'P' && p[2] == 'U' && isDigit(p[3])) {
            uint32_t c;
            p = parseU32(p + 3, &c);
            if (ncol < kMaxCol) cols[ncol++] = c < (uint32_t)kMaxCpu ? (int)c : -1;
        } else {
            p++;
        }
    }
    while (*p) {
        if (*p == '\n') p++;
        const char *q = skipSpaces(p);
        if (isDigit(*q)) {
            uint32_t irq;
            q = parseU32(q, &irq);
            int idx = *q == ':' ? irqIndex((int)irq) : -1;
            if (idx >= 0) {
                q++;
                for (int c = 0; c < ncol; c++) {
                    q = skipSpaces(q);
                    if (!isDigit(*q)) break;
                    uint32_t v;
                    q = parseU32(q, &v);
                    int cpu = cols[c];
                    if (cpu < 0) continue;
                    if (!g_irqSeen[idx][cpu]) {
                        g_irqSeen[idx][cpu] = true;
                        g_irqBase[idx][cpu] = v;
                        if (g_irqFirst) g_irqStart[idx] += v;
                    }
                    g_irqLast[idx][cpu] = v;
                }
            }
        }
        while (*p && *p != '\n') p++;
    }
    g_irqFirst = false;
    for (int i = 0; i < opt.nirq; i++) {
        uint32_t s = g_irqStart[i];
        for (int c = 0; c < kMaxCpu; c++)
            if (g_irqSeen[i][c]) s += g_irqLast[i][c] - g_irqBase[i][c];
        out[i] = s;
    }
    return true;
}

// ---- thread counters -----------------------------------------------------------------------------

char g_statBuf[2048];

uint32_t topFreqTime(uint32_t *freq) {     // time_in_state line of the highest frequency (10 ms units)
    uint32_t bestF = 0, bestT = 0;
    if (preadAll(g_topFd, g_statBuf, sizeof g_statBuf) <= 0) return 0;
    for (const char *p = g_statBuf; *p;) {
        uint32_t f, t;
        p = parseU32(skipSpaces(p), &f);
        p = parseU32(skipSpaces(p), &t);
        if (f > bestF) { bestF = f; bestT = t; }
        while (*p && *p != '\n') p++;
        if (*p) p++;
    }
    if (freq) *freq = bestF;
    return bestT;
}

void sampleThreads(int64_t t) {
    ThrRow *r = g_thrRows.add();
    if (!r) return;
    r->t = t;
    for (int i = 0; i < g_nthr; i++) {
        r->run[i] = r->wait[i] = 0;
        if (preadAll(g_thr[i].fd, g_statBuf, sizeof g_statBuf) > 0) {
            const char *p = parseU64(skipSpaces(g_statBuf), &r->run[i]);
            parseU64(skipSpaces(p), &r->wait[i]);
        }
    }
    r->vcsw = 0;
    if (preadAll(g_statusFd, g_statBuf, sizeof g_statBuf) > 0)
        if (const char *p = strstr(g_statBuf, "\nvoluntary_ctxt_switches:")) parseU32(skipSpaces(p + 25), &r->vcsw);
    char buf[32];
    r->online = preadAll(g_onlineFd, buf, sizeof buf) > 0 ? cpuMask(buf) : 0;
    r->top = topFreqTime(nullptr);
}

// ---- framebuffer tracking ------------------------------------------------------------------------

int g_fbFd = -1, g_shift[3];
const uint8_t *g_fbMem = nullptr;
uint32_t g_fbStride, g_fbXres, g_fbYres, g_fbYvirt, g_fbBpp;
int g_lineLen, g_nlines, g_lineX[2] = {24, 240}, g_lineY0 = 120, g_rowY = 400;
bool g_horizontal = false;
uint8_t *g_luma = nullptr;

bool fbInfo(uint32_t *var) {
    uint32_t fix[17];
    memset(fix, 0, sizeof fix);
    if (ioctl(g_fbFd, FBIOGET_FSCREENINFO, fix) != 0 || ioctl(g_fbFd, FBIOGET_VSCREENINFO, var) != 0) return false;
    g_fbStride = fix[11];        // line_length (struct fb_fix_screeninfo, 32-bit: offset 44)
    g_fbXres = var[0];
    g_fbYres = var[1];
    g_fbYvirt = var[3];
    g_fbBpp = var[6];
    g_shift[0] = (int)var[8];    // red.offset
    g_shift[1] = (int)var[11];   // green.offset
    g_shift[2] = (int)var[14];   // blue.offset
    return true;
}

bool openTrack(char *why, int cap) {
    uint32_t var[40];
    g_fbFd = open(kFb, O_RDONLY | O_CLOEXEC);
    if (g_fbFd < 0) { snprintf(why, cap, "%s: %s", kFb, strerror(*__errno_location())); return false; }
    if (!fbInfo(var)) { snprintf(why, cap, "fb ioctls failed"); return false; }
    if (g_fbBpp != 32 || g_fbXres != 480 || g_fbYres != 800 || g_fbStride < 1920) {
        snprintf(why, cap, "unexpected fb0 %ux%u %u bpp stride %u", g_fbXres, g_fbYres, g_fbBpp, g_fbStride);
        return false;
    }
    void *m = mmap(nullptr, (size_t)g_fbStride * g_fbYvirt, PROT_READ, MAP_SHARED, g_fbFd, 0);
    if (m == (void *)-1) { snprintf(why, cap, "mmap fb0: %s", strerror(*__errno_location())); return false; }
    g_fbMem = (const uint8_t *)m;
    g_horizontal = opt.row || (opt.mode == kInject && horizontal());
    g_nlines = g_horizontal ? 1 : 2;
    g_lineLen = g_horizontal ? 480 : 581;     // x 0..479, or y 120..700
    return true;
}

void captureFrame(int64_t t, uint32_t c186) {
    FrameRow *f = g_frames.add();
    if (!f) return;
    uint8_t *dst = g_luma + (size_t)(g_frames.n - 1) * (size_t)(g_lineLen * g_nlines);
    uint32_t var[40];
    f->t = t;
    f->c186 = c186;
    f->bad = 0;
    f->yoff = 0;
    if (ioctl(g_fbFd, FBIOGET_VSCREENINFO, var) != 0) f->bad = 1;
    else if ((f->yoff = var[5]) + g_fbYres > g_fbYvirt) f->bad = 1;
    if (f->bad) { memset(dst, 0, (size_t)(g_lineLen * g_nlines)); return; }
    const uint8_t *base = g_fbMem + f->yoff * g_fbStride;
    for (int l = 0; l < g_nlines; l++) {
        for (int i = 0; i < g_lineLen; i++) {
            const uint8_t *px = g_horizontal ? base + g_rowY * g_fbStride + i * 4
                                             : base + (g_lineY0 + i) * g_fbStride + g_lineX[l] * 4;
            uint32_t v = *(const volatile uint32_t *)px;   // one uncached word per pixel
            dst[l * g_lineLen + i] = (uint8_t)((((v >> g_shift[0]) & 255) * 77 + ((v >> g_shift[1]) & 255) * 150 +
                                                ((v >> g_shift[2]) & 255) * 29) >> 8);
        }
    }
}

struct Match { int d, da, db, q, q0, ca, cb, flags; };
enum { kLowA = 1, kLowB = 2, kAmbiguous = 4, kSkipped = 8, kSameBuffer = 16, kNoRef = 32, kBadFrame = 64, kDisagree = 128 };

int meanDeviation(const uint8_t *v, int n) {
    int s = 0, a = 0;
    for (int i = 0; i < n; i++) s += v[i];
    int m = s / n;
    for (int i = 0; i < n; i++) a += v[i] > m ? v[i] - m : m - v[i];
    return a / n;
}

int absi(int v) { return v < 0 ? -v : v; }

// cur(y) = prev(y + s) for the s in [-150, 150] with the lowest mean |difference| (x256), both
// columns together (d) and each alone (da, db); ties go to the smaller shift.
void matchFrames(const uint8_t *prev, const uint8_t *cur, Match *m) {
    static int score[2 * kMaxShift + 1];
    const int L = g_lineLen;
    int best = -1, bestA = 0, bestB = 0, qa0 = -1, qb0 = -1;
    for (int s = -kMaxShift; s <= kMaxShift; s++) {
        int y0 = s < 0 ? -s : 0, y1 = s > 0 ? L - s : L, n = y1 - y0;
        int sa = 0, sb = 0;
        for (int y = y0; y < y1; y++) sa += absi(cur[y] - prev[y + s]);
        if (g_nlines > 1)
            for (int y = y0; y < y1; y++) sb += absi(cur[L + y] - prev[L + y + s]);
        int qa = sa * 256 / n, qb = g_nlines > 1 ? sb * 256 / n : qa;
        score[s + kMaxShift] = (qa + qb) / 2;
        if (best < 0 || score[s + kMaxShift] < score[best] ||
            (score[s + kMaxShift] == score[best] && absi(s) < absi(best - kMaxShift)))
            best = s + kMaxShift;
        if (qa0 < 0 || qa < qa0 || (qa == qa0 && absi(s) < absi(bestA))) { qa0 = qa; bestA = s; }
        if (qb0 < 0 || qb < qb0 || (qb == qb0 && absi(s) < absi(bestB))) { qb0 = qb; bestB = s; }
    }
    m->d = best - kMaxShift;
    m->da = bestA;
    m->db = bestB;
    m->q = score[best];
    m->q0 = score[kMaxShift];
    m->ca = meanDeviation(cur, L);
    m->cb = g_nlines > 1 ? meanDeviation(cur + L, L) : m->ca;
    m->flags = 0;
    if (m->ca < 4) m->flags |= kLowA;
    if (g_nlines > 1 && m->cb < 4) m->flags |= kLowB;
    if (g_nlines > 1 && !(m->flags & (kLowA | kLowB)) && absi(m->da - m->db) > 2) m->flags |= kDisagree;
    // another local minimum more than 3 px away, nearly as good (repeating rows can alias)
    for (int i = 1; i < 2 * kMaxShift; i++) {
        if (absi(i - best) <= 3 || score[i] > score[i - 1] || score[i] > score[i + 1]) continue;
        if (score[i] <= score[best] + score[best] / 10 + 32) { m->flags |= kAmbiguous; break; }
    }
}

// ---- sampler and listener threads ----------------------------------------------------------------

volatile int g_samplerRun = 0, g_listenRun = 0;
int g_i186 = -1, g_listenMono = 0;

void *sampler(void *) {
    addThr("self", 0, (int)syscall(NR_gettid));     // the sampler's own cost
    timespec_t tick;
    clock_gettime(CLOCK_MONOTONIC, &tick);
    uint32_t cur[kMaxIrq], last186 = 0;
    IrqRow prev;
    bool have = false;
    int every = opt.thrMs / opt.irqMs, k = 0;
    memset(&prev, 0, sizeof prev);
    for (;;) {
        bool last = !g_samplerRun;
        int64_t t = nowUs();
        if (readIrqs(cur)) {
            uint32_t f = readU32(g_freqFd);
            if (!have || last || f != prev.freq || memcmp(cur, prev.c, sizeof(uint32_t) * (size_t)opt.nirq)) {
                memcpy(prev.c, cur, sizeof prev.c);
                prev.freq = f;
                prev.t = t;
                if (IrqRow *r = g_irqRows.add()) *r = prev;
            }
            if (g_luma && g_i186 >= 0 && (!have || cur[g_i186] != last186)) captureFrame(t, cur[g_i186]);
            if (g_i186 >= 0) last186 = cur[g_i186];
            have = true;
        }
        if (k++ % every == 0 || last) sampleThreads(t);
        if (last) break;
        addUs(&tick, opt.irqMs * 1000);
        if (tsUs(tick) < nowUs() - opt.irqMs * 1000) clock_gettime(CLOCK_MONOTONIC, &tick);   // fell behind: no burst
        while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &tick, nullptr) == EINTR) {}
    }
    return nullptr;
}

void *listener(void *) {
    int fd = open(kTouch, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) { say("listen: %s: %s", kTouch, strerror(*__errno_location())); return nullptr; }
    int mono = CLOCK_MONOTONIC;
    g_listenMono = ioctl(fd, EVIOCSCLOCKID, &mono) == 0;   // this reader's stamps only; not a grab
    InputEvent ev[64];
    int x = 0, y = 0, major = 0, pressure = 0, n = 0, fx = 0, fy = 0, fmajor = 0, flags = 0, gi = 0;
    int btn = keyDown(fd, BTN_TOUCH) == 1, downX = 0, downY = 0;
    bool zeroMajor = false, moved = true;
    int64_t lastUp = 0, downAt = 0;
    while (g_listenRun) {
        pollfd_t p = {fd, POLLIN, 0};
        if (poll(&p, 1, 100) <= 0) continue;
        int r = read(fd, ev, sizeof ev);
        if (r <= 0) continue;
        for (int i = 0; i < r / (int)sizeof(InputEvent); i++) {
            const InputEvent &e = ev[i];
            int64_t t = g_listenMono ? (int64_t)e.sec * 1000000 + e.usec : nowUs();
            if (e.type == EV_ABS) {
                if (e.code == ABS_MT_POSITION_X) x = e.value;
                else if (e.code == ABS_MT_POSITION_Y) y = e.value;
                else if (e.code == ABS_MT_TOUCH_MAJOR) { major = e.value; if (!e.value) zeroMajor = true; }
                else if (e.code == ABS_PRESSURE) pressure = e.value;
            } else if (e.type == EV_SYN && e.code == SYN_MT_REPORT) {
                if (!n) { fx = x; fy = y; fmajor = major; }
                n++;
            } else if (e.type == EV_KEY && e.code == BTN_TOUCH && e.value != btn) {
                btn = e.value;
                EvRow *row = g_touchEvents.add();
                if (btn) {
                    gi++;
                    downX = n ? fx : x;
                    downY = n ? fy : y;
                    downAt = t;
                    moved = false;
                    // gap since the last lift: short gaps are lifts the finger never made
                    if (row) { row->t = t; row->g = gi; row->what = kEvDown; row->x = downX; row->y = downY;
                               row->extra = lastUp ? msBetween(t, lastUp) : -1; }
                } else {
                    lastUp = t;
                    if (row) { row->t = t; row->g = gi; row->what = kEvUp; row->x = x; row->y = y;
                               row->extra = msBetween(t, downAt); }
                }
            } else if (e.type == EV_SYN && e.code == SYN_REPORT) {
                if (btn && zeroMajor) flags |= 1;     // Qt 5.3 takes this report as a lift
                if (btn && !n) flags |= 2;            // down, but no contact in the report
                if (btn && !moved && n && (absi(fx - downX) >= 2 || absi(fy - downY) >= 2)) {
                    moved = true;
                    if (EvRow *row = g_touchEvents.add()) {
                        row->t = t; row->g = gi; row->what = kEvMove; row->x = fx; row->y = fy; row->extra = 0;
                    }
                }
                if (RepRow *row = g_reps.add()) {
                    row->t = t;
                    row->n = (int16_t)n;
                    row->x = (int16_t)(n ? fx : -1);
                    row->y = (int16_t)(n ? fy : -1);
                    row->major = (int16_t)(n ? fmajor : -1);
                    row->pressure = (int16_t)pressure;
                    row->btn = (uint8_t)btn;
                    row->flags = (uint8_t)flags;
                }
                n = 0;
                flags = 0;
                zeroMajor = false;
            }
        }
    }
    close(fd);
    return nullptr;
}

bool startThread(void *(*fn)(void *), unsigned long *t) {
    SigSet block, old;     // stop signals go to the main thread, which sends the lift
    blockAsync(&block);
    pthread_sigmask(SIG_BLOCK, &block, &old);
    int r = pthread_create(t, nullptr, fn, nullptr);
    pthread_sigmask(SIG_SETMASK, &old, nullptr);
    return r == 0;
}

// ---- the gestures --------------------------------------------------------------------------------

void sleepUntil(const timespec_t &t) {
    while (!g_stop && clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &t, nullptr) == EINTR) {}
}

void waitMs(int ms) {
    timespec_t t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    addMs(&t, ms);
    sleepUntil(t);
}

int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }

struct Gesture { double vx, vy; int moveMs, stillMs; };

Gesture gesture() {
    Gesture g;
    double s = opt.speed;
    g.vx = !strcmp(opt.dir, "left") ? -s : !strcmp(opt.dir, "right") ? s : 0;
    g.vy = !strcmp(opt.dir, "up") ? -s : !strcmp(opt.dir, "down") ? s : 0;
    g.moveMs = opt.ms;
    g.stillMs = opt.hold;
    if (opt.profile == kTap || opt.profile == kHold) {
        g.vx = g.vy = 0;
        g.moveMs = 0;
        g.stillMs = opt.ms;
    }
    return g;
}

bool checkGesture(const Gesture &g) {
    double ex = opt.x + g.vx * g.moveMs / 1000, ey = opt.y + g.vy * g.moveMs / 1000;
    if (opt.x < 0 || opt.x > 479 || opt.y < 0 || opt.y > 799 || ex < 0 || ex > 479 || ey < 0 || ey > 799) {
        say("the gesture leaves the screen: (%d,%d) to (%d,%d); change --x/--y/--ms/--speed", opt.x, opt.y, (int)ex, (int)ey);
        return false;
    }
    if (g.vy != 0 && (opt.x < 60 || opt.x > 400))
        say("warning: x=%d is outside 60..400 (the scroll-bar thumb starts at x 410)", opt.x);
    int ms = opt.pre + opt.repeat * (g.moveMs + g.stillMs + 2 * 1000 / opt.hz + opt.gap) + opt.post;
    if (ms > kMaxMs) { say("the run would take %d s; keep it under %d s", ms / 1000, kMaxMs / 1000); return false; }
    return true;
}

// One gesture: reports at --hz on an absolute schedule, then the lift one period after the last.
void runGesture(int gi, const Gesture &g) {
    const int period = 1000000 / opt.hz, moveUs = g.moveMs * 1000;
    const int frames = (g.moveMs + g.stillMs) * 1000 / period + 1;
    timespec_t start, at;
    clock_gettime(CLOCK_MONOTONIC, &start);
    bool still = false;
    int ux = 0, uy = 0;
    for (int k = 0; k < frames && !g_stop; k++) {
        int us = k * period;
        double t = (us < moveUs ? us : moveUs) * 1e-6;
        ux = clampi((int)(2 * (opt.x + g.vx * t) + 0.5), 0, 959);
        uy = clampi((int)(2 * (opt.y + g.vy * t) + 0.5), 0, 1599);
        if (k) {
            at = start;
            addUs(&at, us);
            sleepUntil(at);
            if (g_stop) break;
        }
        bool ok = sendContact(ux, uy);
        g_down = 1;            // after the write: a stop signal before this line is caught below
        int64_t now = nowUs();
        if (!ok) { say("write %s: %s", kTouch, strerror(*__errno_location())); g_stop = 1; break; }
        if (InjRow *r = g_inj.add()) { r->t = now; r->g = gi; r->x = ux; r->y = uy; r->down = 1; }
        if (k == 0) mark(now, gi, kEvDown, ux, uy, 0);
        else if (k == 1 && moveUs > 0) mark(now, gi, kEvMove, ux, uy, 0);
        if (!still && moveUs > 0 && us > moveUs && g.stillMs > 0) {
            still = true;
            mark(now, gi, kEvHold, ux, uy, 0);
        }
    }
    if (!g_stop) {
        at = start;
        addUs(&at, frames * period);
        sleepUntil(at);
    }
    lift();
    int64_t now = nowUs();
    if (InjRow *r = g_inj.add()) { r->t = now; r->g = gi; r->x = ux; r->y = uy; r->down = 0; }
    mark(now, gi, kEvUp, ux, uy, 0);
}

// ---- output --------------------------------------------------------------------------------------

int g_outFd = -1;
char g_obuf[65536];
int g_on = 0;
bool g_oerr = false;

void oflush() {
    int at = 0;
    while (at < g_on && !g_oerr) {
        int r = write(g_outFd, g_obuf + at, g_on - at);
        if (r <= 0) g_oerr = true;
        else at += r;
    }
    g_on = 0;
}

void out(const char *fmt, ...) {
    if (g_on > (int)sizeof g_obuf - 2048) oflush();
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(g_obuf + g_on, sizeof g_obuf - g_on, fmt, ap);
    va_end(ap);
    if (n > 0) g_on += n < (int)sizeof g_obuf - g_on ? n : (int)sizeof g_obuf - g_on - 1;
}

void writeEvents(const Rows<EvRow> &rows) {
    for (int i = 0; i < rows.n; i++) {
        const EvRow &e = rows.row[i];
        out("ev,%lld,%d,%s,%d,%d,%d\n", (long long)e.t, e.g, kEvNames[e.what], e.x, e.y, e.extra);
    }
}

bool writeCsv(int64_t t0, const char *trackNote) {
    g_outFd = open(g_outPath, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (g_outFd < 0) { say("%s: %s", g_outPath, strerror(*__errno_location())); return false; }
    const char *mode = opt.mode == kInject ? "inject" : opt.mode == kListen ? "listen" : "sample";
    char note[160];     // one header token: key=value pairs are split at spaces
    snprintf(note, sizeof note, "%s", trackNote);
    for (char *c = note; *c; c++)
        if (*c == ' ' || *c == ',' || *c == '=') *c = '_';
    trackNote = note;
    out("# pmswipe r41 label=%s mode=%s profile=%s x=%d y=%d dir=%s speed=%d ms=%d hold=%d dist=%d hz=%d repeat=%d "
        "gap=%d pre=%d post=%d secs=%d irq_ms=%d thr_ms=%d sample=%d listen=%d track=%d track_lines=%s pid=%d "
        "top_freq=%u listen_clock=%s t0=%lld",
        g_label, mode, opt.mode == kInject ? kProfiles[opt.profile] : "-", opt.x, opt.y, *opt.dir ? opt.dir : "-",
        opt.speed, opt.ms, opt.hold, opt.dist, opt.hz, opt.repeat, opt.gap, opt.pre, opt.post, opt.secs, opt.irqMs,
        opt.thrMs, opt.sample, opt.listen, g_luma ? 1 : 0,
        !g_luma ? trackNote : g_horizontal ? "row400" : "x24+x240", g_pid, g_topFreq,
        !opt.listen ? "-" : g_listenMono ? "mono" : "read", (long long)t0);
    out(" threads=");
    for (int i = 0; i < g_nthr; i++) out("%s%s:%d", i ? "," : "", g_thr[i].name, g_thr[i].tid);
    out("\n#cols,irq,t_us");
    for (int i = 0; i < opt.nirq; i++) out(",irq%d", opt.irq[i]);
    out(",freq0\n#cols,thr,t_us");
    for (int i = 0; i < g_nthr; i++) out(",%s_run,%s_wait", g_thr[i].name, g_thr[i].name);
    out(",gui_vcsw,online,top_time\n"
        "#cols,frame,t_us,irq186,yoff,d,da,db,q,q0,ca,cb,flags\n"
        "#cols,inj,t_us,g,x2,y2,down\n"
        "#cols,ev,t_us,g,what,x2,y2,extra\n"
        "#cols,rep,t_us,n,x2,y2,major,pressure,btn,flags\n");
    writeEvents(g_events);
    writeEvents(g_touchEvents);
    for (int i = 0; i < g_inj.n; i++) {
        const InjRow &r = g_inj.row[i];
        out("inj,%lld,%d,%d,%d,%d\n", (long long)r.t, r.g, r.x, r.y, r.down);
    }
    for (int i = 0; i < g_irqRows.n; i++) {
        const IrqRow &r = g_irqRows.row[i];
        out("irq,%lld", (long long)r.t);
        for (int k = 0; k < opt.nirq; k++) out(",%u", r.c[k]);
        out(",%u\n", r.freq);
    }
    for (int i = 0; i < g_thrRows.n; i++) {
        const ThrRow &r = g_thrRows.row[i];
        out("thr,%lld", (long long)r.t);
        for (int k = 0; k < g_nthr; k++) out(",%llu,%llu", (unsigned long long)r.run[k], (unsigned long long)r.wait[k]);
        out(",%u,%u,%u\n", r.vcsw, r.online, r.top);
    }
    const int frameBytes = g_lineLen * g_nlines;
    int matched = 0;
    for (int i = 0; i < g_frames.n; i++) {
        const FrameRow &f = g_frames.row[i];
        Match m;
        memset(&m, 0, sizeof m);
        if (f.bad) m.flags = kBadFrame;
        else if (!i || g_frames.row[i - 1].bad) m.flags = kNoRef;
        else {
            matchFrames(g_luma + (size_t)(i - 1) * frameBytes, g_luma + (size_t)i * frameBytes, &m);
            matched++;
            if (f.c186 - g_frames.row[i - 1].c186 > 1) m.flags |= kSkipped;
            if (f.yoff == g_frames.row[i - 1].yoff) m.flags |= kSameBuffer;
        }
        out("frame,%lld,%u,%u,%d,%d,%d,%d,%d,%d,%d,%d\n", (long long)f.t, f.c186, f.yoff, m.d, m.da, m.db, m.q, m.q0,
            m.ca, m.cb, m.flags);
    }
    for (int i = 0; i < g_reps.n; i++) {
        const RepRow &r = g_reps.row[i];
        out("rep,%lld,%d,%d,%d,%d,%d,%d,%d\n", (long long)r.t, r.n, r.x, r.y, r.major, r.pressure, r.btn, r.flags);
    }
    out("#stats irq_rows=%d irq_lost=%d thr_rows=%d thr_lost=%d frames=%d frames_lost=%d matched=%d reps=%d "
        "reps_lost=%d inj=%d inj_lost=%d stopped=%d\n",
        g_irqRows.n, g_irqRows.lost, g_thrRows.n, g_thrRows.lost, g_frames.n, g_frames.lost, matched, g_reps.n,
        g_reps.lost, g_inj.n, g_inj.lost, g_stop);
    oflush();
    close(g_outFd);
    if (g_oerr) say("%s: write failed (/tmp is a 32 MB tmpfs)", g_outPath);
    return !g_oerr;
}

// ---- modes ---------------------------------------------------------------------------------------

void openCounters() {
    g_irqFd = open("/proc/interrupts", O_RDONLY | O_CLOEXEC);
    g_freqFd = open(kFreq, O_RDONLY | O_CLOEXEC);
    g_onlineFd = open(kOnline, O_RDONLY | O_CLOEXEC);
    g_topFd = open(kTimeInState, O_RDONLY | O_CLOEXEC);
    topFreqTime(&g_topFreq);
    g_pid = opt.pid > 0 ? opt.pid : findApp();
    if (g_pid) findThreads(g_pid);
    else say("warning: %s is not running: no thread counters", opt.app);
    if (g_irqFd < 0) say("warning: /proc/interrupts: %s", strerror(*__errno_location()));
}

int capture() {
    Gesture g = {0, 0, 0, 0};
    if (opt.mode == kInject) {
        g = gesture();
        if (!checkGesture(g)) return 64;
        if (!screenOn()) {
            say("the screen is off (%s is 0): touches now would press things nobody sees; wake it first "
                "(pmswipe key 116 /dev/input/event0 or event4) or ask the owner", kBacklight);
            return 2;
        }
        g_ev = open(kTouch, O_WRONLY | O_CLOEXEC);   // never EVIOCGRAB: Qt and the kernel see every report
        if (g_ev < 0) { say("%s: %s", kTouch, strerror(*__errno_location())); return 2; }
        int down = keyDown(g_ev, BTN_TOUCH);
        if (down != 0) {
            say(down < 0 ? "cannot read the touch state (EVIOCGKEY)" : "BTN_TOUCH is down (a finger on the panel): not injecting");
            return 2;
        }
    }
    SigAction hup;
    memset(&hup, 0, sizeof hup);
    sigaction(SIGHUP, nullptr, &hup);
    handle(SIGINT, onStop, 0);
    handle(SIGTERM, onStop, 0);
    // inject always stops and lifts on an adb disconnect; a counters-only run under nohup keeps going
    if (opt.mode == kInject || hup.handler != (void (*)(int))1) handle(SIGHUP, onStop, 0);
    handle(SIGPIPE, onStop, 0);
    handle(SIGSEGV, onCrash, SA_RESETHAND);
    handle(SIGBUS, onCrash, SA_RESETHAND);
    handle(SIGILL, onCrash, SA_RESETHAND);
    handle(SIGFPE, onCrash, SA_RESETHAND);
    handle(SIGABRT, onCrash, SA_RESETHAND);

    int ms = opt.mode == kInject ? opt.pre + opt.repeat * (g.moveMs + g.stillMs + 2 * 1000 / opt.hz + opt.gap) + opt.post
                                 : opt.secs * 1000;
    ms += 1000;
    char trackNote[160] = "off";
    if (opt.sample) {
        openCounters();
        g_i186 = irqIndex(186);
        bool ok = g_irqRows.alloc(ms / opt.irqMs + 64) && g_thrRows.alloc(ms / opt.thrMs + 64);
        if (opt.track && ok) {
            if (!openTrack(trackNote, sizeof trackNote)) {
                say("track off: %s", trackNote);
            } else {
                int cap = clampi(ms / 1000 * 70 + 64, 64, 12000);   // at most one frame per 16.4 ms refresh
                if (g_frames.alloc(cap)) g_luma = (uint8_t *)pages((size_t)cap * (size_t)(g_lineLen * g_nlines));
                if (!g_luma) { snprintf(trackNote, sizeof trackNote, "no memory"); say("track off: no memory"); }
            }
        }
        if (!ok) { say("no memory for %d ms of samples", ms); return 1; }
    }
    if (opt.listen && (!g_reps.alloc(ms / 4 + 64) || !g_touchEvents.alloc(ms / 20 + 64))) { say("no memory"); return 1; }
    if (!g_events.alloc(opt.repeat * 4 + 16) || !g_inj.alloc(opt.repeat * ((g.moveMs + g.stillMs) * opt.hz / 1000 + 3) + 16)) {
        say("no memory");
        return 1;
    }

    unsigned long samplerThread = 0, listenThread = 0;
    bool sampling = false, listening = false;
    if (opt.sample) {
        g_samplerRun = 1;
        sampling = startThread(sampler, &samplerThread);
        if (!sampling) say("no sampler thread");
    }
    if (opt.listen) {
        g_listenRun = 1;
        listening = startThread(listener, &listenThread);
        if (!listening) say("no listener thread");
    }
    int64_t t0 = nowUs();
    mark(t0, -1, kEvStart, 0, 0, 0);
    if (opt.mode == kInject) {
        waitMs(opt.pre);
        for (int r = 0; r < opt.repeat && !g_stop; r++) {
            if (r) waitMs(opt.gap);
            if (g_stop) break;
            if (!screenOn()) { say("the screen went off: stopped before gesture %d", r + 1); break; }
            if (keyDown(g_ev, BTN_TOUCH) != 0) { say("BTN_TOUCH is down (a finger?): stopped before gesture %d", r + 1); break; }
            runGesture(r, g);
        }
        lift();
        if (!g_stop) waitMs(opt.post);
    } else {
        waitMs(opt.secs * 1000);
    }
    mark(nowUs(), -1, kEvEnd, 0, 0, 0);
    g_samplerRun = 0;
    g_listenRun = 0;
    if (sampling) pthread_join(samplerThread, nullptr);
    if (listening) pthread_join(listenThread, nullptr);
    lift();

    bool ok = writeCsv(t0, trackNote);
    if (ok) {
        int gestures = 0;
        for (int i = 0; i < g_events.n; i++) gestures += g_events.row[i].what == kEvDown;
        dprintf(1, "pmswipe: %s: %d irq rows, %d thread rows, %d frames, %d reports, %d gestures%s\n", g_outPath,
                g_irqRows.n, g_thrRows.n, g_frames.n, g_reps.n, gestures, g_stop ? " (stopped)" : "");
        if (g_irqRows.n > 1) {
            const IrqRow &a = g_irqRows.row[0], &b = g_irqRows.row[g_irqRows.n - 1];
            int span = msBetween(b.t, a.t);
            dprintf(1, "pmswipe: over %d ms:", span);
            for (int i = 0; i < opt.nirq; i++) dprintf(1, " irq%d +%u", opt.irq[i], b.c[i] - a.c[i]);
            dprintf(1, "\n");
        }
    }
    return ok ? 0 : 1;
}

int keyPress() {
    if (strcmp(opt.keyDev, "/dev/input/event0") && strcmp(opt.keyDev, "/dev/input/event4")) {
        say("key goes to /dev/input/event0 (mtk-kpd) or /dev/input/event4 (icx_key) only");
        return 64;
    }
    if (opt.keyCode <= 0 || opt.keyCode >= kKeyBytes * 8 || opt.keyCode == BTN_TOUCH) { say("bad key code %d", opt.keyCode); return 64; }
    bool on = screenOn();
    if (opt.keyCode == KEY_POWER && on && !opt.force) {
        say("the screen is already on: KEY_POWER would turn it off (--force to send it anyway)");
        return 2;
    }
    int fd = open(opt.keyDev, O_WRONLY | O_CLOEXEC);
    if (fd < 0) { say("%s: %s", opt.keyDev, strerror(*__errno_location())); return 2; }
    if (!keyDeclared(fd, opt.keyCode)) {
        say("%s does not declare key %d: the kernel would drop it", opt.keyDev, opt.keyCode);
        return 2;
    }
    if (keyDown(fd, opt.keyCode) != 0) { say("key %d is already down", opt.keyCode); return 2; }
    int ms = opt.ms > 0 ? opt.ms : 100;
    InputEvent press[2] = {{0, 0, EV_KEY, (uint16_t)opt.keyCode, 1}, {0, 0, EV_SYN, SYN_REPORT, 0}};
    InputEvent release[2] = {{0, 0, EV_KEY, (uint16_t)opt.keyCode, 0}, {0, 0, EV_SYN, SYN_REPORT, 0}};
    SigSet block, old;      // the release always follows the press
    blockAsync(&block);
    pthread_sigmask(SIG_BLOCK, &block, &old);
    bool ok = write(fd, press, sizeof press) == (int)sizeof press;
    if (ok) {
        waitMs(ms);
        if (write(fd, release, sizeof release) != (int)sizeof release) say("release write failed");
    }
    pthread_sigmask(SIG_SETMASK, &old, nullptr);
    close(fd);
    if (!ok) { say("write %s: %s", opt.keyDev, strerror(*__errno_location())); return 1; }
    waitMs(1500);
    char buf[32];
    readFile(kBacklight, buf, sizeof buf);
    dprintf(1, "pmswipe: key %d on %s (held %d ms); backlight before %s, now %s", opt.keyCode, opt.keyDev, ms,
            on ? "on" : "off", buf[0] ? buf : "?\n");
    return 0;
}

void infoDevice(const char *path) {
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) { dprintf(1, "%s: %s\n", path, strerror(*__errno_location())); return; }
    char name[64];
    memset(name, 0, sizeof name);
    ioctl(fd, EVIOCGNAME64, name);
    name[63] = 0;
    dprintf(1, "%s: \"%s\" KEY_POWER %s, BTN_TOUCH %s\n", path, name,
            keyDeclared(fd, KEY_POWER) ? "declared" : "not declared",
            !keyDeclared(fd, BTN_TOUCH) ? "not declared" : keyDown(fd, BTN_TOUCH) == 1 ? "DOWN" : "up");
    close(fd);
}

int info() {
    char buf[64];
    readFile(kBacklight, buf, sizeof buf);
    dprintf(1, "backlight: %s", buf[0] ? buf : "?\n");
    infoDevice("/dev/input/event0");
    infoDevice(kTouch);
    infoDevice("/dev/input/event4");
    openCounters();
    dprintf(1, "app: pid %d (%s)\nthreads:", g_pid, opt.app);
    for (int i = 0; i < g_nthr; i++) dprintf(1, " %s=%d", g_thr[i].name, g_thr[i].tid);
    dprintf(1, "\n");
    if (preadAll(g_irqFd, g_irqBuf, sizeof g_irqBuf) > 0) {
        const char *p = g_irqBuf;
        while (*p) {
            const char *e = p;
            while (*e && *e != '\n') e++;
            const char *q = skipSpaces(p);
            uint32_t irq = 0;
            if (isDigit(*q)) parseU32(q, &irq);
            if (p == g_irqBuf || (isDigit(*q) && irqIndex((int)irq) >= 0)) dprintf(1, "%.*s\n", (int)(e - p), p);
            p = *e ? e + 1 : e;
        }
    }
    uint32_t var[40];
    g_fbFd = open(kFb, O_RDONLY | O_CLOEXEC);
    if (g_fbFd >= 0 && fbInfo(var))
        dprintf(1, "fb0: %ux%u, virtual %ux%u, yoffset %u, %u bpp, stride %u, red/green/blue at bits %d/%d/%d\n",
                g_fbXres, g_fbYres, var[2], g_fbYvirt, var[5], g_fbBpp, g_fbStride, g_shift[0], g_shift[1], g_shift[2]);
    else dprintf(1, "fb0: %s\n", strerror(*__errno_location()));
    readFile(kOnline, buf, sizeof buf);
    dprintf(1, "cpu online: %scpu0: %u kHz (top %u kHz)\n", buf, readU32(g_freqFd), g_topFreq);
    return 0;
}

} // namespace

extern "C" int main(int argc, char **argv, char **) {
    if (!parseArgs(argc, argv)) return 64;
    switch (opt.mode) {
    case kInfo: return info();
    case kKey: return keyPress();
    default: return capture();
    }
}
