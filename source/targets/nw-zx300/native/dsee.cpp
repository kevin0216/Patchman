// Patchman NW-ZX300 port: DSEE Ultimate (the ZX500's DSEE AI engine) for the
// ZX300's DSEE HX switch.
//
// libpm_dsee.so is preloaded into Sony's sound daemon (hagodaemon SoundServiceFw).
// It defines the nine Effect*DSX functions that libSoundServiceFw.so calls
// through its PLT. While /data/sony-peq/runtime/dsee-ultimate.txt says "1", the
// DSEE HX filter's audio goes through the ZX500 engine (mode 3, the mode the
// ZX500 uses) loaded from Sony's ZX500 audio HAL; otherwise, and whenever
// anything is not as expected, every call goes to Sony's own ZX300 engine.
// The ZX300 engine is always kept configured, so falling back is seamless.
// The switch (Settings > Sound > DSEE Ultimate, ui/dsee/DseeRow.qml) is read
// when a track is configured and again every 64 blocks (about 0.75 s) while
// audio plays, so turning it on or off takes effect at once.
//
// r40: DSEE Ultimate leaves hi-res tracks alone, by Sony's own rule (lossless above 48 kHz or 16
// bit, the tracks Sony's status bar writes in gold): Sony's DSEE filter asks
// DseeHxCustom::CheckAudioInfo (through the PLT) whether it takes a track, with the track's
// source format in its TrackParam; while DSEE Ultimate is on, a hi-res track is refused there, so
// no DSEE touches it (Sony's own path for a track DSEE does not take). Exact per track, gapless
// next tracks too.
//
// r40: Bluetooth through Sony's sound processing. Sony's sound service has a switch for sound
// effects on Bluetooth (the app's "btaudiosoundeffect" filter parameter) that the ZX300's app
// never turns on. While /data/sony-peq/runtime/bt-effects.txt is not "0" (Settings > Sound >
// Bluetooth sound effects, ui/dsee/BtEffectsRow.qml) it is on, and the effects Sony's per-effect
// output tables allow on A2DP (device 5) apply there: the EQs, Vinyl Processor, Dynamic Normalizer,
// VPT. DSEE and DC Phase stay off Bluetooth, as Sony has them: with DSEE let onto Bluetooth (its
// table changed in memory) Sony's sound service restarted the player as it set DSEE up for the
// Bluetooth device (2026-11-30, twice). A thread here reads the file every second and sends Sony's
// switch when it changes, so the row takes effect at once.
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
unsigned int sleep(unsigned int);
int fsync(int);
long lseek(int, long, int);
}

namespace {

// PM_DSEE_HAL, PM_DSEE_MODEL, PM_DSEE_SWITCH and PM_DSEE_LOG override these (for tests).
const char *kHal = "/system/vendor/patchman/dsee/audio.primary.icx1295.so";
const char *kModel = "/system/vendor/patchman/dsee/DseeAi.bin";
const char *kSwitch = "/data/sony-peq/runtime/dsee-ultimate.txt";
const char *kBtSwitch = "/data/sony-peq/runtime/bt-effects.txt";
const char *kLog = "/tmp/pm-dsee.log";
// Sony's fatal checks and the Bluetooth switch's changes, kept across a restart (the sound
// service's fatal checks restart the whole player): synced, at most 256 KB
const char *kKeep = "/data/sony-peq/runtime/pm-dsee.log";
const u32 kInstSize = 256 << 10, kScratchSize = 64 << 10, kParamSize = 0xeaa8, kModelSize = 60000;
const u32 kMaxCh = 2, kMaxLen = 2048, kMaxRatio = 4, kHeader = 0x48, kRecheck = 64;

typedef int (*InitFn)(u32 *, void *, u32, void *, u32);
typedef int (*SetParamFn)(u32 *, const void *, u32, u32);
typedef int (*ExecuteFn)(u32 *, void *);
typedef int (*UnitFn)(u32 *);
typedef int (*DelayFn)(u32 *, u32);
typedef int (*GetParamFn)(u32 *, void *, u32);
typedef int (*VersionFn)(void *);

struct Sony {           // the ZX300's own engine in libSoundServiceFw.so
    InitFn init; SetParamFn setParam; ExecuteFn execute; DelayFn delay;
    UnitFn update, reset, finalize; GetParamFn getParam; VersionFn version;
} sony;

struct Ultimate {       // the ZX500 engine
    InitFn init; SetParamFn setParam; ExecuteFn execute; UnitFn delay, reset;
} ultimate;

struct Unit {
    u32 *sonyUnit;
    u32 unit[16];
    u8 *inst, *scratch;
    bool active;
    bool broken;        // the ZX500 engine failed for this track: no retry until the next one
    bool haveHeader;
    u32 header[kHeader / 4]; // Sony's last parameter header, to switch engines while playing
                             // (words: it is read as s32, and an unaligned copy faults on ARM)
    u32 recheck;
    u32 channels, inFs, outFs;
    bool hires;         // the track is hi-res (DSEE Ultimate was off as it began): never taken over
    float *in[kMaxCh], *out[kMaxCh];
    u32 frame[128];
    u32 frames, errors;
};
Unit g_units[4];
dsx::Image g_hal;
u8 *g_model;
int g_state;            // 0 not tried, 1 ready, -1 unavailable
int g_logFd = -1;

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
bool wanted() { return firstChar(kSwitch) == '1'; }
// bt-effects.txt: "0" off; "1" (the Settings row) or no file: on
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

// ---- hi-res, as Sony decides it -------------------------------------------------------------
// TrackParam (pst::services::sound, ShowTrackParam): +0x00 the rate DSEE gets, then at +0x34 the
// source's PreAudioInfo: codec_type, bitrate_type, bitrate_value, f_samp (+0x40), bits_per_samp
// (+0x44: 16, 24, 32). Lossy are the codecs Sony's own DSEE table (DseeHxCustom::ResolveCodecType)
// files in its lossy classes (2, 5, 6, 7, 9); everything else is linear PCM to DSEE: the file
// codecs it files as class 16 (1, 3, 4, 8, 12, 17-20) and sources it does not list, such as the
// USB DAC's input from a computer (40), which Sony's USB DAC screen also calls hi-res. DSD it
// refuses anyway.
bool lossless(s32 codec) {
    switch (codec) { case 2: case 5: case 6: case 7: case 9: return false; }
    return true;
}
bool hiRes(const u8 *tp, u32 *fsOut, s32 *bitsOut, s32 *codecOut) {
    u32 fs = *(const u32 *)tp, src = *(const u32 *)(tp + 0x40);
    s32 codec = *(const s32 *)(tp + 0x34), bits = *(const s32 *)(tp + 0x44);
    if (src > fs) fs = src;
    *fsOut = fs; *bitsOut = bits; *codecOut = codec;
    if (codec == 0) return fs > 48000;                 // no source format told: the rate alone
    return lossless(codec) && (fs > 48000 || bits > 16);
}
bool g_lastHr;          // the verdict on the track Sony configures now (CheckAudioInfo, then SetParam)


// ---- libc++ strings (std::__1, 32-bit): short form byte 0 = size << 1 and the characters from
// byte 1; long form word 0 = capacity | 1, word 1 = size, word 2 = the characters.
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
// Sony's own text for the switch (EffectCtrlDmp::SetBtAudioSoundEffect: "filter::" "master:"
// "set:" + "btaudiosoundeffect" + "=" + "on"); the ZX300's app never sends it.
const char kBtOn[] = "filter::master:set:btaudiosoundeffect=on";
const char kBtOff[] = "filter::master:set:btaudiosoundeffect=off";
void *g_impl;           // Sony's SoundServiceImpl (from the app's first filter parameter)
int g_btSent = -1;      // what was sent last: 1 on, 0 off
StrInitFn g_strInit;
StrDtorFn g_strDtor;
// Sony's function with `text` as a libc++ string of its own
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

// The app's filter parameters as they come ("filter::master:set:eqtone,type=1,centerfreq=2"):
// "btaudiosoundeffect=off" is sent on as "=on" while the switch is on; with the first one (the app
// sends its settings as it starts) the watcher starts.
void *btWatch(void *) {
    for (;;) {
        int want = btWanted() ? 1 : 0;
        if (want != g_btSent) {
            int b = want ? callWith(g_setParamsFilter, g_impl, kBtOn, sizeof kBtOn - 1)
                         : callWith(g_setParamsFilter, g_impl, kBtOff, sizeof kBtOff - 1);
            say("Bluetooth: sound effects %s (%d)", want ? "on" : "off", b);
            keep("Bluetooth: sound effects %s (%d)", want ? "on" : "off", b);
            g_btSent = want;
        }
        sleep(1);
    }
    return 0;
}
int passParams(ParamsFn orig, void *self, const void *str, const char *which) {
    int r = passParams1(orig, self, str, which);
    if (!g_impl && orig == g_setParamsFilter) {
        g_impl = self;
        unsigned long t;
        if (pthread_create(&t, 0, btWatch, 0)) say("Bluetooth: no watcher thread");
    }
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
    // the value after the key and one separator (':' or '='): "off" becomes "on"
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

bool loadUltimate() {
    if (g_state) return g_state > 0;
    g_state = -1;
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
    g_state = 1;
    return true;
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

// Sony's DSX parameter: 18 words (rates, channels, source codec, bitrate, the
// headphone .dcfg values), then the mode's coefficient table. The header is
// the same in both engines; the ZX500 takes its 60000-byte AI table instead.
bool configure(Unit &u, const u8 *sonyParam, u32 size, u32 update) {
    u.active = false;
    if (u.hires || size < 0x48 || !wanted() || !loadUltimate() || !allocate(u)) return false;
    const s32 *h = (const s32 *)sonyParam;
    u32 ch = h[1], inFs = h[2], outFs = h[3];
    if (ch == 0 || ch > kMaxCh || inFs == 0 || outFs < inFs || outFs > inFs * kMaxRatio) {
        say("not taking over: %u channels, %u -> %u Hz", ch, inFs, outFs); return false;
    }
    if (!u.unit[0]) {
        int r = ultimate.init(u.unit, u.inst, kInstSize, u.scratch, kScratchSize);
        if (r) { say("EffectInitDPFDSX failed: %d", r); return false; }
    }
    alignas(16) static u8 param[kParamSize];     // read as words by the engine
    memset(param, 0, sizeof param);
    memcpy(param, sonyParam, 0x48);
    ((s32 *)param)[0] = 3;          // DSEE AI, as the ZX500 runs it
    memcpy(param + 0x48, g_model, kModelSize);
    int r = ultimate.setParam(u.unit, param, kParamSize, update ? 1 : 0);
    if (r) { say("EffectSetParamDPFDSX failed: %d (%u ch, %u -> %u Hz)", r, ch, inFs, outFs); return false; }
    u.channels = ch; u.inFs = inFs; u.outFs = outFs;
    u.active = true;
    say("DSEE Ultimate on: %u ch, %u -> %u Hz, delay %d", ch, inFs, outFs, ultimate.delay(u.unit));
    return true;
}

// Sony's ZX300 frame: up to 10 input pointers, 10 output pointers, then
// u16 channels @0x50, u16 length @0x56, u8 format @0x5b (1 = float),
// u16 interleaved @0x5c. The DSEE HX filter sends interleaved float.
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

extern "C" {

__attribute__((visibility("default"))) int EffectInitDSX(u32 *unit, void *work, u32 size, void *scratch, u32 ssize) {
    if (!bindSony()) return 2;
    int r = sony.init(unit, work, size, scratch, ssize);
    Unit *u = find(unit, true);
    if (u) { u->active = false; u->broken = false; u->haveHeader = false; u->hires = false; u->unit[0] = 0; }
    return r;
}

__attribute__((visibility("default"))) int EffectSetParamDSX(u32 *unit, const void *param, u32 size, u32 update) {
    if (!bindSony()) return 2;
    int r = sony.setParam(unit, param, size, update);
    Unit *u = find(unit, false);
    if (u && (r & 0xffff) == 0 && size >= kHeader) {
        memcpy(u->header, param, kHeader);
        u->haveHeader = true;
        u->broken = false;
        u->hires = g_lastHr;            // (Sony asked CheckAudioInfo about this track just now)
        g_lastHr = false;
        u->recheck = kRecheck;
        if (!configure(*u, (const u8 *)param, size, update) && g_state > 0 && wanted()) u->broken = true;
    }
    return r;
}

__attribute__((visibility("default"))) int EffectExecuteDSX(u32 *unit, void *frame) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u && u->haveHeader && --u->recheck == 0) {
        u->recheck = kRecheck;
        bool want = wanted();
        if (want && !u->active && !u->broken) {
            if (!configure(*u, (const u8 *)u->header, kHeader, 1)) u->broken = true;
        } else if (!want && u->active) {
            u->active = false;
            say("DSEE Ultimate off: Sony's DSEE HX again");
        }
    }
    if (u && u->active) {
        int r = run(*u, (u8 *)frame);
        if (r == 0) { u->frames++; return 0; }
        u->active = false;
        u->broken = true;
        say("falling back to Sony's DSEE HX after %u frames: %d", u->frames, r);
    }
    return sony.execute(unit, frame);
}

__attribute__((visibility("default"))) int EffectGetDelaySizeDSX(u32 *unit, u32 frameLength) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u && u->active) return ultimate.delay(u->unit);     // output samples, like Sony's
    return sony.delay(unit, frameLength);
}

__attribute__((visibility("default"))) int EffectUpdateDSX(u32 *unit) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u && u->active) ultimate.reset(u->unit);
    return sony.update(unit);
}

__attribute__((visibility("default"))) int EffectResetDSX(u32 *unit) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u && u->active) ultimate.reset(u->unit);
    return sony.reset(unit);
}

__attribute__((visibility("default"))) int EffectFinalizeDSX(u32 *unit) {
    if (!bindSony()) return 2;
    Unit *u = find(unit, false);
    if (u) u->active = false;
    return sony.finalize(unit);
}

__attribute__((visibility("default"))) int EffectGetParamDSX(u32 *unit, void *out, u32 size) {
    if (!bindSony()) return 2;
    return sony.getParam(unit, out, size);
}

__attribute__((visibility("default"))) int EffectGetVersionDSX(void *out) {
    if (!bindSony()) return 2;
    return sony.version(out);
}

// r40: bool DseeHxCustom::CheckAudioInfo(const TrackParam &) (its only caller,
// DseeHxCustom::ConfigureEffect, passes its own TrackParam and nothing useful as `this`).
typedef int (*CheckFn)(void *, const u8 *);
__attribute__((visibility("default"))) int _ZN3pst8services5sound6mobile12DseeHxCustom14CheckAudioInfoERKNS1_10TrackParamE(void *self, const u8 *tp) {
    static CheckFn orig;
    if (!orig) orig = (CheckFn)sonySym("_ZN3pst8services5sound6mobile12DseeHxCustom14CheckAudioInfoERKNS1_10TrackParamE");
    if (!orig) return 0;
    bindSony();
    int ok = orig(self, tp) & 0xff;
    u32 fs; s32 bits, codec;
    bool hr = hiRes(tp, &fs, &bits, &codec);
    g_lastHr = ok && hr;
    u32 device = *(const u32 *)(tp - 0x34 + 0xfc);     // DseeHxCustom's output device (its TrackParam is at +0x34)
    say("track: device %u, codec %d, %u Hz, %d bit%s%s", device, codec, fs, bits, g_lastHr ? " (hi-res)" : "", ok ? "" : " (Sony: no)");
    if (g_lastHr && wanted()) {
        say("hi-res: no DSEE for this track");
        g_lastHr = false;
        return 0;
    }
    return ok;
}

// r40: Sony's fatal checks (pst::base::Abort, AssertFail) into the kept log first; then Sony's own.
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

// r40: int SoundServiceImpl::SetParamsFilter / SetParams(const std::string &)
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
