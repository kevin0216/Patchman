// DSEE Ultimate (ZX500 engine) behind the DSEE HX switch, in SoundServiceFw

// Audio thread: plain stores only, no locks or system calls
#include "dsxload.h"

extern "C" {
void *dlopen(const char *, int);
void *dlsym(void *, const char *);
int snprintf(char *, size_t, const char *, ...);
int clock_gettime(int, void *);
int vsnprintf(char *, size_t, const char *, __builtin_va_list);
char *getenv(const char *);
int memcmp(const void *, const void *, size_t);
int pthread_create(unsigned long *, const void *, void *(*)(void *), void *);
int pthread_attr_init(void *);
int pthread_attr_setinheritsched(void *, int);
int pthread_attr_setschedpolicy(void *, int);
int pthread_attr_setschedparam(void *, const void *);
int pthread_attr_destroy(void *);
unsigned int sleep(unsigned int);
int usleep(unsigned int);
int pipe2(int *, int);
int poll(void *, unsigned long, int);
int ftruncate(int, long);
int fsync(int);
long lseek(int, long, int);
int rename(const char *, const char *);
int fchmod(int, unsigned int);
int unlink(const char *);
}

namespace {

// Paths (PM_DSEE_HAL/MODEL/SWITCH/LOG/ACTIVE override them for tests)
const char *kHal = "/system/vendor/patchman/dsee/audio.primary.icx1295.so";
const char *kModel = "/system/vendor/patchman/dsee/DseeAi.bin";
const char *kSwitch = "/data/sony-peq/runtime/dsee-ultimate.txt";
const char *kBtSwitch = "/data/sony-peq/runtime/bt-effects.txt";
const char *kLog = "/tmp/pm-dsee.log";
// engine on the playback now, for the status bar (tmpfs)
const char *kActive = "/tmp/pm-dsee-active";
// Sony's fatal checks and BT switch changes (max 256 KB)
const char *kKeep = "/data/sony-peq/runtime/pm-dsee.log";
const u32 kInstSize = 256 << 10, kScratchSize = 64 << 10, kParamSize = 0xeaa8, kModelSize = 60000;
const u32 kMaxCh = 2, kMaxLen = 2048, kMaxRatio = 4, kHeader = 0x48;

typedef int (*InitFn)(u32 *, void *, u32, void *, u32);
typedef int (*SetParamFn)(u32 *, const void *, u32, u32);
typedef int (*ExecuteFn)(u32 *, void *);
typedef int (*UnitFn)(u32 *);
typedef int (*DelayFn)(u32 *, u32);
typedef int (*GetParamFn)(u32 *, void *, u32);
typedef int (*VersionFn)(void *);

struct Sony {           // ZX300's own engine in libSoundServiceFw.so
    InitFn init; SetParamFn setParam; ExecuteFn execute; DelayFn delay;
    UnitFn update, reset, finalize; GetParamFn getParam; VersionFn version;
} sony;

struct Ultimate {       // ZX500 engine
    InitFn init; SetParamFn setParam; ExecuteFn execute; UnitFn delay, reset;
} ultimate;

struct Unit {
    u32 *sonyUnit;
    u32 unit[16];
    u8 *inst, *scratch;
    bool active;
    bool broken;        // ZX500 engine failed this track (no retry until the next)
    bool haveHeader;
    u32 header[kHeader / 4]; // Sony's last parameter header (to switch engines while playing)
                             // words, since an unaligned copy faults on ARM
    u32 channels, inFs, outFs;
    bool hires;         // hi-res track (started with Ultimate off), never taken over
    float *in[kMaxCh], *out[kMaxCh];
    u32 frame[128];
    u32 frames, errors;
};
Unit g_units[4];
dsx::Image g_hal;
u8 *g_model;
int g_state;            // 0 not tried, 2 loading, 1 ready, -1 unavailable
int g_want = -1;        // Ultimate's switch as last read (audio thread reads only this)
int g_logFd = -1;
const u32 kLogMax = 256 << 10;
u32 g_logged;           // bytes since the start or the last cut

void say(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void say(const char *fmt, ...) {
    if (g_logFd < 0) g_logFd = open(kLog, 01 | 0100 | 02000 | 02000000, 0644);  // O_WRONLY|O_CREAT|O_APPEND|O_CLOEXEC
    if (g_logFd < 0) return;
    char buf[256];
    __builtin_va_list ap;
    __builtin_va_start(ap, fmt);
    int n = vsnprintf(buf, sizeof buf - 1, fmt, ap);
    __builtin_va_end(ap);
    if (n < 0) return;
    if (n > (int)sizeof buf - 2) n = sizeof buf - 2;
    buf[n++] = '\n';
    // Log is in RAM, so start it over when long
    if (__atomic_add_fetch(&g_logged, (u32)n, __ATOMIC_RELAXED) > kLogMax) {
        __atomic_store_n(&g_logged, 0, __ATOMIC_RELAXED);
        ftruncate(g_logFd, 0);
    }
    write(g_logFd, buf, n);
}

void *sonySym(const char *name) {
    static void *lib;
    if (!lib) lib = dlopen("libSoundServiceFw.so", 1 | 4);   // RTLD_LAZY | RTLD_NOLOAD
    return lib ? dlsym(lib, name) : 0;
}

void takePaths() {
    const char *v;
    if ((v = getenv("PM_DSEE_HAL")) && *v) kHal = v;
    if ((v = getenv("PM_DSEE_MODEL")) && *v) kModel = v;
    if ((v = getenv("PM_DSEE_SWITCH")) && *v) kSwitch = v;
    if ((v = getenv("PM_DSEE_LOG")) && *v) kLog = v;
    if ((v = getenv("PM_DSEE_ACTIVE")) && *v) kActive = v;
}

bool bindSony() {
    if (sony.execute) return true;
    takePaths();
    sony.init = (InitFn)sonySym("EffectInitDSX");
    sony.setParam = (SetParamFn)sonySym("EffectSetParamDSX");
    sony.execute = (ExecuteFn)sonySym("EffectExecuteDSX");
    sony.delay = (DelayFn)sonySym("EffectGetDelaySizeDSX");
    sony.update = (UnitFn)sonySym("EffectUpdateDSX");
    sony.reset = (UnitFn)sonySym("EffectResetDSX");
    sony.finalize = (UnitFn)sonySym("EffectFinalizeDSX");
    sony.getParam = (GetParamFn)sonySym("EffectGetParamDSX");
    sony.version = (VersionFn)sonySym("EffectGetVersionDSX");
    if (!sony.execute) say("cannot find Sony's EffectExecuteDSX");
    return sony.execute != 0;
}

char firstChar(const char *path) {
    int fd = open(path, 0);
    if (fd < 0) return 0;
    char c = 0;
    read(fd, &c, 1);
    close(fd);
    return c;
}
bool wanted() {
    bool on = firstChar(kSwitch) == '1';
    __atomic_store_n(&g_want, on ? 1 : 0, __ATOMIC_RELAXED);
    return on;
}
// bt-effects.txt: "0" off, "1" or no file on
bool btWanted() { return firstChar(kBtSwitch) != '0'; }

int g_keepFd = -1;
void keep(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void keep(const char *fmt, ...) {
    if (g_keepFd == -2) return;
    if (g_keepFd < 0) {
        g_keepFd = open(kKeep, 01 | 0100 | 02000 | 02000000, 0666);
        if (g_keepFd < 0) { g_keepFd = -2; return; }
        if (lseek(g_keepFd, 0, 2) > (256 << 10)) { close(g_keepFd); g_keepFd = open(kKeep, 01 | 0100 | 01000 | 02000000, 0666); }
        if (g_keepFd < 0) { g_keepFd = -2; return; }
    }
    char buf[300];
    __builtin_va_list ap;
    __builtin_va_start(ap, fmt);
    int n = vsnprintf(buf, sizeof buf - 1, fmt, ap);
    __builtin_va_end(ap);
    if (n < 0) return;
    if (n > (int)sizeof buf - 2) n = sizeof buf - 2;
    buf[n++] = '\n';
    write(g_keepFd, buf, n);
    fsync(g_keepFd);
}

// ================================================================================================= //
//   Hi-res check (as Sony decides it)
bool lossless(s32 codec) {
    switch (codec) { case 2: case 5: case 6: case 7: case 9: return false; }
    return true;
}
bool hiRes(const u8 *tp, u32 *fsOut, s32 *bitsOut, s32 *codecOut) {
    u32 fs = *(const u32 *)tp, src = *(const u32 *)(tp + 0x40);
    s32 codec = *(const s32 *)(tp + 0x34), bits = *(const s32 *)(tp + 0x44);
    if (src > fs) fs = src;
    *fsOut = fs; *bitsOut = bits; *codecOut = codec;
    if (codec == 0) return fs > 48000;                 // no source format, so rate alone
    return lossless(codec) && (fs > 48000 || bits > 16);
}
bool g_lastHr;          // verdict on the track Sony configures now


// ================================================================================================= //
//   libc++ strings and the Bluetooth switch
const char *strData(const void *str, u32 *len) {
    const u8 *b = (const u8 *)str;
    if (!(b[0] & 1)) { *len = b[0] >> 1; return (const char *)b + 1; }
    const u32 *w = (const u32 *)str;
    *len = w[1];
    return (const char *)w[2];
}
typedef void (*StrInitFn)(void *, const char *, size_t);
typedef void (*StrDtorFn)(void *);
typedef int (*ParamsFn)(void *, const void *);
ParamsFn g_setParamsFilter, g_setParams;

int passParams1(ParamsFn orig, void *self, const void *str, const char *which);
// Sony's own switch text (never sent by the ZX300 app)
const char kBtOn[] = "filter::master:set:btaudiosoundeffect=on";
const char kBtOff[] = "filter::master:set:btaudiosoundeffect=off";
void *g_impl;           // Sony's SoundServiceImpl
int g_btSent = -1;      // last sent: 1 on, 0 off
StrInitFn g_strInit;
StrDtorFn g_strDtor;
// Call Sony's function with `text` as its own libc++ string
int callWith(ParamsFn orig, void *self, const char *text, u32 len) {
    if (!g_strInit) g_strInit = (StrInitFn)dlsym(0, "_ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6__initEPKcj");
    if (!g_strDtor) g_strDtor = (StrDtorFn)dlsym(0, "_ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEED1Ev");
    if (!g_strInit || !g_strDtor) { say("Bluetooth: no libc++ string functions"); return -1; }
    alignas(4) u8 copy[12] = {0};
    g_strInit(copy, text, len);
    int r = orig(self, copy);
    g_strDtor(copy);
    return r;
}

// ================================================================================================= //
//   Status bar state and watcher
// frame count and latest engine (1 Ultimate, 0 Sony)
u32 g_frames, g_latestUltimate;
void countFrame(u32 ultimate) {
    __atomic_store_n(&g_latestUltimate, ultimate, __ATOMIC_RELAXED);
    __atomic_store_n(&g_frames, __atomic_load_n(&g_frames, __ATOMIC_RELAXED) + 1, __ATOMIC_RELAXED);
}
// Wake the watcher (not from the frames, a write is a system call)
int g_poke[2] = {-1, -1};
void poke() {
    int fd = __atomic_load_n(&g_poke[1], __ATOMIC_ACQUIRE);
    if (fd >= 0) write(fd, "", 1);
}
// Request "no DSEE" at once (frames after it win)
u32 g_noneSeq, g_noneAt;
void noneNow() {
    __atomic_store_n(&g_noneAt, __atomic_load_n(&g_frames, __ATOMIC_RELAXED), __ATOMIC_RELAXED);
    __atomic_fetch_add(&g_noneSeq, 1, __ATOMIC_RELEASE);
    poke();
}
// Call log ring (a hook claims a slot, fills it, marks it with number + 1)
enum { kCallInit, kCallSetParam, kCallUpdate, kCallReset, kCallFinalize };
const char *const kCallNames[] = {"EffectInitDSX", "EffectSetParamDSX", "EffectUpdateDSX", "EffectResetDSX", "EffectFinalizeDSX"};
struct Call { u32 seq, kind, unit, frames; s32 arg, result; };
const u32 kRing = 64, kCallLines = 20;
Call g_ring[kRing];
u32 g_ringHead;
void logCall(u32 kind, const void *unit, s32 arg, s32 result) {
    u32 i = __atomic_fetch_add(&g_ringHead, 1, __ATOMIC_RELAXED);
    Call &c = g_ring[i % kRing];
    __atomic_store_n(&c.seq, 0, __ATOMIC_RELAXED);
    c.kind = kind; c.unit = (u32)unit; c.arg = arg; c.result = result;
    c.frames = __atomic_load_n(&g_frames, __ATOMIC_RELAXED);
    __atomic_store_n(&c.seq, i + 1, __ATOMIC_RELEASE);
    poke();
}
u32 g_ringTail, g_callLines, g_callsSkipped;
void drainCalls() {
    u32 head = __atomic_load_n(&g_ringHead, __ATOMIC_ACQUIRE);
    if (head - g_ringTail > kRing) { g_callsSkipped += head - g_ringTail - kRing; g_ringTail = head - kRing; }
    while (g_ringTail != head) {
        Call &slot = g_ring[g_ringTail % kRing];
        if (__atomic_load_n(&slot.seq, __ATOMIC_ACQUIRE) != g_ringTail + 1) break;     // still being written
        Call c = slot;
        if (__atomic_load_n(&slot.seq, __ATOMIC_ACQUIRE) != g_ringTail + 1) { g_callsSkipped++; g_ringTail++; continue; }
        g_ringTail++;
        if (c.kind > kCallFinalize) continue;
        if (g_callLines >= kCallLines) { g_callsSkipped++; continue; }
        g_callLines++;
        say("call: %s unit %#x arg %d -> %d (frame %u)", kCallNames[c.kind], c.unit, c.arg, c.result, c.frames);
    }
}
const char kNone[] = "", kHx[] = "hx\n", kUltimate[] = "ultimate\n";
// ms between the watcher's looks: after a call, while DSEE waits for frames, otherwise
const u32 kQuick = 100, kWaiting = 500, kSlow = 1000, kQuickFor = 3000;
char g_activeNew[300];  // kActive + ".new", renamed over kActive
const char *g_shown;    // what kActive says (0 before the first write)
bool g_activeFailed;    // logged once
// Write kActive only when `state` differs
void showDsee(const char *state) {
    if (state == g_shown) return;
    u32 n = state == kUltimate ? sizeof kUltimate - 1 : state == kHx ? sizeof kHx - 1 : 0;
    int fd = open(g_activeNew, 01 | 0100 | 01000 | 02000000, 0644);   // O_WRONLY|O_CREAT|O_TRUNC|O_CLOEXEC
    bool ok = fd >= 0;
    if (ok) fchmod(fd, 0644);       // player must read it, whatever the umask
    if (ok && n) ok = write(fd, state, n) == (int)n;
    if (fd >= 0) close(fd);
    if (ok) ok = rename(g_activeNew, kActive) == 0;
    if (!ok) {
        if (fd >= 0) unlink(g_activeNew);
        if (!g_activeFailed) say("status bar: cannot write %s", kActive);
        g_activeFailed = true;
        return;                     // g_shown unchanged, so retried next time
    }
    g_shown = state;
    say("status bar: %s", n ? (state == kUltimate ? "DSEE Ultimate" : "DSEE HX") : "no DSEE");
}

u32 msNow() {
    long ts[2] = {0, 0};
    clock_gettime(1 /* CLOCK_MONOTONIC */, ts);
    return (u32)ts[0] * 1000 + (u32)(ts[1] / 1000000);
}
bool loadUltimate();
bool chained();         // Sony set up DSEE for a track

// Watcher: status bar state, call log and the switches
void *watch(void *) {
    showDsee(kNone);
    u32 seen = __atomic_load_n(&g_frames, __ATOMIC_RELAXED), moved = msNow();
    u32 noneSeen = __atomic_load_n(&g_noneSeq, __ATOMIC_ACQUIRE);
    u32 checked = msNow() - 1000, called = msNow();
    for (;;) {
        u32 t = msNow();
        bool look = t - checked >= 1000;
        if (look) {
            checked = t;
            // Engine loaded here, not in the audio thread
            int had = __atomic_load_n(&g_want, __ATOMIC_RELAXED);
            if ((wanted() ? 1 : 0) != had) called = t;
            if (__atomic_load_n(&g_want, __ATOMIC_RELAXED) == 1 && chained() && !__atomic_load_n(&g_state, __ATOMIC_ACQUIRE)) loadUltimate();
            void *impl = __atomic_load_n(&g_impl, __ATOMIC_ACQUIRE);
            int want = btWanted() ? 1 : 0;
            if (impl && want != g_btSent) {
                int b = want ? callWith(g_setParamsFilter, impl, kBtOn, sizeof kBtOn - 1)
                             : callWith(g_setParamsFilter, impl, kBtOff, sizeof kBtOff - 1);
                say("Bluetooth: sound effects %s (%d)", want ? "on" : "off", b);
                keep("Bluetooth: sound effects %s (%d)", want ? "on" : "off", b);
                g_btSent = want;
            }
        }
        u32 none = __atomic_load_n(&g_noneSeq, __ATOMIC_ACQUIRE);
        u32 frames = __atomic_load_n(&g_frames, __ATOMIC_RELAXED);
        if (none != noneSeen) {
            noneSeen = none;
            u32 at = __atomic_load_n(&g_noneAt, __ATOMIC_RELAXED);
            if (frames == at) { showDsee(kNone); seen = frames; }      // no frame since the request
        }
        if (frames != seen) {
            seen = frames;
            moved = t;
            showDsee(__atomic_load_n(&g_latestUltimate, __ATOMIC_RELAXED) ? kUltimate : kHx);
        } else if (t - moved >= 950) {
            showDsee(kNone);        // a second without frames
        }
        if (look) {
            if (g_callsSkipped) say("call: %u more not logged", g_callsSkipped);
            g_callsSkipped = 0;
            g_callLines = 0;
        }
        if (!g_shown) showDsee(kNone);  // first write failed, so again
        drainCalls();
        // Next look, sooner when Sony calls
        u32 wait = t - called < kQuickFor ? kQuick : g_shown == kNone && chained() ? kWaiting : kSlow;
        struct { int fd; short events, revents; } p = {g_poke[0], 1 /* POLLIN */, 0};
        if (poll(&p, 1, (int)wait) > 0) {
            char drain[64];
            while (read(g_poke[0], drain, sizeof drain) > 0) {}
            called = msNow();
            usleep(20000);              // calls come in bursts
        }
    }
    return 0;
}
// Start the watcher once (SCHED_OTHER)
u32 g_watching;
void startWatch() {
    if (__atomic_exchange_n(&g_watching, 1, __ATOMIC_ACQ_REL)) return;
    snprintf(g_activeNew, sizeof g_activeNew, "%s.new", kActive);
    int fds[2];
    if (pipe2(fds, 04000 | 02000000) == 0) {   // O_NONBLOCK|O_CLOEXEC
        g_poke[0] = fds[0];
        __atomic_store_n(&g_poke[1], fds[1], __ATOMIC_RELEASE);
    }
    alignas(8) u8 attr[64] = {0};   // pthread_attr_t is 36 bytes on 32-bit glibc
    int prio = 0;
    unsigned long t;
    bool ok = !pthread_attr_init(attr);
    if (ok) {
        pthread_attr_setinheritsched(attr, 1);  // PTHREAD_EXPLICIT_SCHED
        pthread_attr_setschedpolicy(attr, 0);   // SCHED_OTHER
        pthread_attr_setschedparam(attr, &prio);
        ok = !pthread_create(&t, attr, watch, 0);
        pthread_attr_destroy(attr);
    }
    if (!ok) ok = !pthread_create(&t, 0, watch, 0);
    if (!ok) say("no watcher thread");
}
int passParams(ParamsFn orig, void *self, const void *str, const char *which) {
    int r = passParams1(orig, self, str, which);
    if (orig == g_setParamsFilter && !__atomic_load_n(&g_impl, __ATOMIC_ACQUIRE))
        __atomic_store_n(&g_impl, self, __ATOMIC_RELEASE);
    startWatch();
    return r;
}
int passParams1(ParamsFn orig, void *self, const void *str, const char *which) {
    u32 n;
    const char *p = strData(str, &n);
    if (n == 0 || n > 4000) return orig(self, str);
    const char *key = "btaudiosoundeffect";
    const u32 klen = 18;
    int at = -1;
    for (u32 i = 0; i + klen <= n; i++) if (!memcmp(p + i, key, klen)) { at = (int)i; break; }
    if (at >= 0) say("%s: %.*s", which, (int)(n > 200 ? 200 : n), p);
    if (at < 0 || !btWanted()) return orig(self, str);
    // value after the key and ':' or '=' ("off" becomes "on")
    u32 v = (u32)at + klen + 1;
    if (v + 3 > n || memcmp(p + v, "off", 3)) return orig(self, str);
    char *text = (char *)malloc(n + 1);
    if (!text) return orig(self, str);
    memcpy(text, p, v);
    memcpy(text + v, "on", 2);
    memcpy(text + v + 2, p + v + 3, n - v - 3);
    say("Bluetooth: sound effects kept on (%s)", which);
    int r = callWith(orig, self, text, n - 1);
    free(text);
    return r < 0 && !g_strInit ? orig(self, str) : r;
}

bool loadEngine() {
    if (!dsx::load(g_hal, kHal)) { say("cannot load %s", kHal); return false; }
    ultimate.init = (InitFn)dsx::find(g_hal, "EffectInitDPFDSX");
    ultimate.setParam = (SetParamFn)dsx::find(g_hal, "EffectSetParamDPFDSX");
    ultimate.execute = (ExecuteFn)dsx::find(g_hal, "EffectExecuteDPFDSX");
    ultimate.delay = (UnitFn)dsx::find(g_hal, "EffectGetDelaySizeDPFDSX");
    ultimate.reset = (UnitFn)dsx::find(g_hal, "EffectResetDPFDSX");
    if (!ultimate.init || !ultimate.setParam || !ultimate.execute || !ultimate.delay || !ultimate.reset) {
        say("the HAL has no DPFDSX engine"); return false;
    }
    g_model = (u8 *)malloc(kModelSize);
    int fd = open(kModel, 0);
    int n = fd >= 0 ? read(fd, g_model, kModelSize) : -1;
    if (fd >= 0) close(fd);
    if (n != (int)kModelSize) { say("cannot read %s", kModel); return false; }
    say("ZX500 engine loaded (%d imports left unresolved)", g_hal.unresolved);
    return true;
}
// Loaded once, a second caller waits for the first
bool loadUltimate() {
    int none = 0;
    if (__atomic_compare_exchange_n(&g_state, &none, 2, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE))
        __atomic_store_n(&g_state, loadEngine() ? 1 : -1, __ATOMIC_RELEASE);
    while (__atomic_load_n(&g_state, __ATOMIC_ACQUIRE) == 2) usleep(5000);
    return __atomic_load_n(&g_state, __ATOMIC_ACQUIRE) == 1;
}
bool chained() {
    for (Unit &u : g_units) if (u.haveHeader) return true;
    return false;
}

Unit *find(u32 *sonyUnit, bool create) {
    for (Unit &u : g_units) if (u.sonyUnit == sonyUnit) return &u;
    if (!create) return 0;
    for (Unit &u : g_units) if (!u.sonyUnit) { u.sonyUnit = sonyUnit; return &u; }
    return 0;
}

bool allocate(Unit &u) {
    if (u.inst) return true;
    u.inst = (u8 *)calloc(kInstSize, 1);
    u.scratch = (u8 *)calloc(kScratchSize, 1);
    for (u32 c = 0; c < kMaxCh; c++) {
        u.in[c] = (float *)calloc(kMaxLen, 4);
        u.out[c] = (float *)calloc(kMaxLen * kMaxRatio, 4);
        if (!u.in[c] || !u.out[c]) return false;
    }
    return u.inst && u.scratch;
}

// DSX parameter: 0x48-byte header, then the coefficient table
bool configure(Unit &u, const u8 *sonyParam, u32 size, u32 update) {
    u.active = false;
    if (u.hires || size < 0x48 || !loadUltimate() || !allocate(u)) return false;
    const s32 *h = (const s32 *)sonyParam;
    u32 ch = h[1], inFs = h[2], outFs = h[3];
    if (ch == 0 || ch > kMaxCh || inFs == 0 || outFs < inFs || outFs > inFs * kMaxRatio) {
        say("not taking over: %u channels, %u -> %u Hz", ch, inFs, outFs); return false;
    }
    if (!u.unit[0]) {
        int r = ultimate.init(u.unit, u.inst, kInstSize, u.scratch, kScratchSize);
        if (r) { say("EffectInitDPFDSX failed: %d", r); return false; }
    }
    alignas(16) static u8 param[kParamSize];     // engine reads it as words
    memset(param, 0, sizeof param);
    memcpy(param, sonyParam, 0x48);
    ((s32 *)param)[0] = 3;          // DSEE AI mode, as the ZX500 runs it
    memcpy(param + 0x48, g_model, kModelSize);
    int r = ultimate.setParam(u.unit, param, kParamSize, update ? 1 : 0);
    if (r) { say("EffectSetParamDPFDSX failed: %d (%u ch, %u -> %u Hz)", r, ch, inFs, outFs); return false; }
    u.channels = ch; u.inFs = inFs; u.outFs = outFs;
    u.active = true;
    say("DSEE Ultimate on: %u ch, %u -> %u Hz, delay %d", ch, inFs, outFs, ultimate.delay(u.unit));
    return true;
}

// ZX300 frame: interleaved float only
int run(Unit &u, u8 *f) {
    u32 ch = *(u16 *)(f + 0x50), len = *(u16 *)(f + 0x56);
    if (f[0x5b] != 1 || *(u16 *)(f + 0x5c) != 1 || ch != u.channels || len == 0 || len > kMaxLen || len % 64) return -1;
    const float *in = *(const float **)f;
    float *out = *(float **)(f + 0x28);
    for (u32 i = 0; i < len; i++)
        for (u32 c = 0; c < ch; c++) u.in[c][i] = in[i * ch + c];
    memset(u.frame, 0, sizeof u.frame);
    for (u32 c = 0; c < ch; c++) { u.frame[0x08 / 4 + c] = (u32)u.in[c]; u.frame[0x68 / 4 + c] = (u32)u.out[c]; }
    u.frame[0xc8 / 4] = ch;
    u.frame[0xcc / 4] = len;
    int r = ultimate.execute(u.unit, u.frame);
    if (r) return r;
    u32 got = u.frame[0x14c / 4], want = len * (u.outFs / u.inFs);
    if (got != want) return 1000 + got;
    for (u32 i = 0; i < got; i++)
        for (u32 c = 0; c < ch; c++) out[i * ch + c] = u.out[c][i];
    return 0;
}

} // namespace

// ================================================================================================= //
//   Hooked exports
extern "C" {

__attribute__((visibility("default"))) int EffectInitDSX(u32 *unit, void *work, u32 size, void *scratch, u32 ssize) {
    if (!bindSony()) return 2;
    startWatch();
    int r = sony.init(unit, work, size, scratch, ssize);
    logCall(kCallInit, unit, (s32)size, r);
    Unit *u = find(unit, true);
    if (u) { u->active = false; u->broken = false; u->haveHeader = false; u->hires = false; u->unit[0] = 0; }
    return r;
}

__attribute__((visibility("default"))) int EffectSetParamDSX(u32 *unit, const void *param, u32 size, u32 update) {
    if (!bindSony()) return 2;
    int r = sony.setParam(unit, param, size, update);
    logCall(kCallSetParam, unit, (s32)update, r);
    if (r & 0xffff) noneNow();      // Sony's engine refused, so no DSEE
    Unit *u = find(unit, false);
    if (u && (r & 0xffff) == 0 && size >= kHeader) {
        memcpy(u->header, param, kHeader);
        u->haveHeader = true;
        u->broken = false;
        u->hires = g_lastHr;            // Sony just asked CheckAudioInfo about this track
        g_lastHr = false;
        if (!wanted()) u->active = false;
        else if (!configure(*u, (const u8 *)param, size, update) && g_state > 0) u->broken = true;
    }
    return r;
}

__attribute__((visibility("default"))) int EffectExecuteDSX(u32 *unit, void *frame) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u && u->haveHeader) {
        // Watcher reads the switch and loads the engine
        bool want = __atomic_load_n(&g_want, __ATOMIC_RELAXED) == 1;
        if (want && !u->active && !u->broken && __atomic_load_n(&g_state, __ATOMIC_ACQUIRE) == 1) {
            if (!configure(*u, (const u8 *)u->header, kHeader, 1)) u->broken = true;
        } else if (!want && u->active) {
            u->active = false;
            say("DSEE Ultimate off: Sony's DSEE HX again");
        }
    }
    if (u && u->active) {
        int r = run(*u, (u8 *)frame);
        if (r == 0) { u->frames++; countFrame(1); return 0; }
        u->active = false;
        u->broken = true;
        say("falling back to Sony's DSEE HX after %u frames: %d", u->frames, r);
    }
    countFrame(0);      // Sony's DSEE HX runs this frame
    return sony.execute(unit, frame);
}

__attribute__((visibility("default"))) int EffectGetDelaySizeDSX(u32 *unit, u32 frameLength) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u && u->active) return ultimate.delay(u->unit);     // in output samples, like Sony's
    return sony.delay(unit, frameLength);
}

__attribute__((visibility("default"))) int EffectUpdateDSX(u32 *unit) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u && u->active) ultimate.reset(u->unit);
    int r = sony.update(unit);
    logCall(kCallUpdate, unit, 0, r);
    return r;
}

__attribute__((visibility("default"))) int EffectResetDSX(u32 *unit) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u && u->active) ultimate.reset(u->unit);
    int r = sony.reset(unit);
    logCall(kCallReset, unit, 0, r);
    return r;
}

__attribute__((visibility("default"))) int EffectFinalizeDSX(u32 *unit) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    // Slot free again (its buffers stay)
    if (u) { u->active = false; u->haveHeader = false; u->unit[0] = 0; u->sonyUnit = 0; }
    int r = sony.finalize(unit);
    logCall(kCallFinalize, unit, 0, r);
    noneNow();          // DSEE left the chain
    return r;
}

__attribute__((visibility("default"))) int EffectGetParamDSX(u32 *unit, void *out, u32 size) {
    if (!bindSony()) return 2;
    return sony.getParam(unit, out, size);
}

__attribute__((visibility("default"))) int EffectGetVersionDSX(void *out) {
    if (!bindSony()) return 2;
    return sony.version(out);
}

// bool DseeHxCustom::CheckAudioInfo(const TrackParam &) (`this` unused)
typedef int (*CheckFn)(void *, const u8 *);
__attribute__((visibility("default"))) int _ZN3pst8services5sound6mobile12DseeHxCustom14CheckAudioInfoERKNS1_10TrackParamE(void *self, const u8 *tp) {
    static CheckFn orig;
    if (!orig) orig = (CheckFn)sonySym("_ZN3pst8services5sound6mobile12DseeHxCustom14CheckAudioInfoERKNS1_10TrackParamE");
    if (!orig) return 0;
    bindSony();
    startWatch();
    int ok = orig(self, tp) & 0xff;
    u32 fs; s32 bits, codec;
    bool hr = hiRes(tp, &fs, &bits, &codec);
    g_lastHr = ok && hr;
    u32 device = *(const u32 *)(tp - 0x34 + 0xfc);     // output device
    say("track: device %u, codec %d, %u Hz, %d bit%s%s", device, codec, fs, bits, g_lastHr ? " (hi-res)" : "", ok ? "" : " (Sony: no)");
    if (g_lastHr && wanted()) {
        say("hi-res: no DSEE for this track");
        g_lastHr = false;
        ok = 0;
    }
    if (!ok) noneNow();     // no DSEE for this track
    return ok;
}

// Sony's fatal checks go to the kept log first, then to Sony's own
typedef void (*AbortFn)(const char *, int);
typedef void (*AssertFn)(const char *, const char *, int);
__attribute__((visibility("default"))) void _ZN3pst4base5AbortEPKci(const char *file, int line) {
    keep("SONY ABORT %s:%d", file ? file : "?", line);
    AbortFn orig = (AbortFn)dlsym((void *)-1, "_ZN3pst4base5AbortEPKci");
    if (orig) orig(file, line);
    abort();
}
__attribute__((visibility("default"))) void _ZN3pst4base10AssertFailEPKcS2_i(const char *expr, const char *file, int line) {
    keep("SONY ASSERT %s at %s:%d", expr ? expr : "?", file ? file : "?", line);
    AssertFn orig = (AssertFn)dlsym((void *)-1, "_ZN3pst4base10AssertFailEPKcS2_i");
    if (orig) orig(expr, file, line);
    abort();
}

// int SoundServiceImpl::SetParamsFilter / SetParams(const std::string &)
__attribute__((visibility("default"))) int _ZN3pst8services5sound16SoundServiceImpl15SetParamsFilterERKNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE(void *self, const void *str) {
    if (!g_setParamsFilter) g_setParamsFilter = (ParamsFn)sonySym("_ZN3pst8services5sound16SoundServiceImpl15SetParamsFilterERKNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE");
    if (!g_setParamsFilter) return -1;
    bindSony();
    return passParams(g_setParamsFilter, self, str, "filter");
}
__attribute__((visibility("default"))) int _ZN3pst8services5sound16SoundServiceImpl9SetParamsERKNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE(void *self, const void *str) {
    if (!g_setParams) g_setParams = (ParamsFn)sonySym("_ZN3pst8services5sound16SoundServiceImpl9SetParamsERKNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE");
    if (!g_setParams) return -1;
    bindSony();
    return passParams(g_setParams, self, str, "params");
}

} // extern "C"
