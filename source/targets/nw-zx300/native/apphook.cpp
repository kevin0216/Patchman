// apphook: preloaded into Sony's app, lends its track and side keys

#include <stddef.h>

// glibc's struct mallinfo (ten ints)
struct pm_mallinfo { int arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks, keepcost; };

extern "C" {
pm_mallinfo mallinfo(void);
int malloc_trim(size_t);
int fflush(void *);
void *dlsym(void *, const char *);
int open(const char *, int, ...);
int read(int, void *, unsigned);
int write(int, const void *, unsigned);
int close(int);
int rename(const char *, const char *);
int access(const char *, int);
long lseek(int, long, int);
int unlink(const char *);
int mkdir(const char *, unsigned);
int mkfifo(const char *, unsigned);
int chmod(const char *, unsigned);
int snprintf(char *, size_t, const char *, ...);
size_t strlen(const char *);
int strcmp(const char *, const char *);
int strncmp(const char *, const char *, size_t);
char *strstr(const char *, const char *);
int usleep(unsigned);
int clock_gettime(int, void *);
int pthread_create(unsigned long *, const void *, void *(*)(void *), void *);
int pthread_detach(unsigned long);
unsigned long pthread_self();
void *opendir(const char *);
void *readdir(void *);
int closedir(void *);
int readlink(const char *, char *, size_t);
char *getenv(const char *);
int setenv(const char *, const char *, int);
int unsetenv(const char *);
}

namespace {

void *const RTLD_NEXT = (void *)-1l;
void *const RTLD_DEFAULT = (void *)0;
const int O_RDONLY = 0, O_WRONLY = 1, O_RDWR = 2, O_CREAT = 0100, O_TRUNC = 01000, O_APPEND = 02000,
          O_NONBLOCK = 04000, O_CLOEXEC = 02000000;
const int kDirectConnection = 1;

const char *const kDir = "/tmp/patchman-app";
const char *const kCmd = "/tmp/patchman-app/cmd";
const char *const kState = "/tmp/patchman-app/state";
const char *const kLog = "/tmp/patchman-app/log";

typedef void (*ConnectFn)(void *, const void *, const char *, const void *, const char *, int);
typedef void (*ActivateFn)(void *, const void *, int, void **);
typedef int (*IndexOfSignalFn)(const void *, const char *);
typedef int (*MethodOffsetFn)(const void *);
// QMetaObject::invokeMethod with 10 QGenericArgument (by value)
typedef bool (*InvokeFn)(void *, const char *, int, void *, void *, void *, void *, void *, void *, void *, void *, void *, void *,
                         void *, void *, void *, void *, void *, void *, void *, void *, void *, void *, void *, void *);

bool g_enabled;  // in Sony's app (not a child process)
ConnectFn g_connect;
ActivateFn g_activate;
unsigned g_logs;
volatile unsigned long g_ours_thread;  // thread emitting a signal for the hook (while it does)

// =============================================================================================== //
//   Sony's Audio Players

const void *volatile g_facades[6];
volatile int g_nfacades;
const void *volatile g_facade_meta;
int g_sig_open = -1, g_sig_close = -1, g_sig_suspend = -1, g_sig_resume = -1, g_sig_pause = -1;
volatile int g_suspended;  // music player suspended for netplayd
volatile unsigned g_sony;  // app requests that stopped the network player
// app's FuncMode (see the end of the file), -1 not seen yet
const int kModeMediaPlay = 0, kModeUsbDac = 1, kModeInitial = 6, kModeA2dpSink = 7;
volatile int g_func = -1;
// netplayd word for `mode` (none for music, Initial or unknown)
const char *away_command(int mode) {
    if (mode == kModeUsbDac) return "usbdac";
    if (mode == kModeA2dpSink) return "btrx";
    return mode > kModeUsbDac && mode < kModeInitial ? "away" : nullptr;
}
// Leaving `mode` for none: "usbdac-end", "btrx-end", or none
const char *end_command(int mode) {
    return mode == kModeUsbDac ? "usbdac-end" : mode == kModeA2dpSink ? "btrx-end" : nullptr;
}

// Side button state
const int kKeyPlay = 4, kKeyNext = 5, kKeyPrev = 6;
const int kShort = 2, kLong = 3, kRepeat = 5;  // 1 press, 4 long release
const void *volatile g_keysrc[4];
struct KeyMeta { const void *meta; int index; };  // index -1: no keyEventSignal
KeyMeta g_keymeta[8];
volatile int g_net_keys;
volatile unsigned g_cmd_serial;

// Sleep vote state
const int kTriggerMusicPlay = 39, kTriggerMusicPause = 40;  // PowerSaveTrigger, index 1 deny / allow
unsigned long g_main;                     // app's main thread (loads the hook)
const void *volatile g_powersave;         // PowerSave, receiver of onPowerSaveNotify(PowerSaveTrigger)
const void *volatile g_ps_senders[16];    // senders of PowerSaveNotify(PowerSaveTrigger) to it
volatile int g_nps_senders;
KeyMeta g_ps_meta[8];                     // their classes' PowerSaveNotify index (-1: none)
int g_vote;                               // hook's last vote: 0 none, 39 or 40
unsigned g_seen_votes;                    // Sony's own votes logged so far
void *g_vote_sender;                      // a Sony sender seen voting (fallback)
const void *g_vote_meta;
int g_vote_index = -1;
volatile unsigned g_music_votes;          // Sony's own music votes (39/40) seen so far
volatile unsigned g_music_votes_at_restore;

// =============================================================================================== //
//   Files

void put(const char *path, const char *text, int flags) {
    int fd = open(path, O_WRONLY | O_CREAT | O_CLOEXEC | flags, 0660);
    if (fd < 0) return;
    int ignored = write(fd, text, strlen(text));
    (void)ignored;
    close(fd);
}

long now_ms();

// Each line stamped with time since boot, max 2000 lines
void log(const char *text) {
    if (g_logs++ > 2000) return;
    char line[256];
    long ms = now_ms();
    snprintf(line, sizeof line, "[%5ld.%03ld %lu] %s\n", ms / 1000, ms % 1000, pthread_self() & 0xffffff, text);
    put(kLog, line, O_APPEND);
}

unsigned g_gc;  // "gc" commands so far (top bar collects the JS heap at each new one)

void publish() {
    char text[128], tmp[64], gc[16] = "";
    if (g_gc) snprintf(gc, sizeof gc, " gc %u", g_gc);
    snprintf(text, sizeof text, "keys %s suspended %d sony %u sleep %s func %d%s\n", g_net_keys ? "net" : "sony", g_suspended, g_sony,
             g_vote == kTriggerMusicPlay ? "held" : "sony", g_func, gc);
    snprintf(tmp, sizeof tmp, "%s.tmp", kState);
    put(tmp, text, O_TRUNC);
    rename(tmp, kState);
}

void *sym(const char *name) {
    void *f = dlsym(RTLD_DEFAULT, name);
    if (!f) {
        char m[200];
        snprintf(m, sizeof m, "missing %s", name);
        log(m);
    }
    return f;
}

// Command file for netplayd (like the QML's cmd.N)
void send_netplayd(const char *command) {
    char tmp[64], path[64], text[48];
    unsigned n = g_cmd_serial++ & 7;
    snprintf(tmp, sizeof tmp, "/tmp/patchman-net/app-%u.tmp", n);
    snprintf(path, sizeof path, "/tmp/patchman-net/app-%u", n);
    snprintf(text, sizeof text, "%s\n", command);
    put(tmp, text, O_TRUNC);
    rename(tmp, path);
}

bool sstrack_running() {
    void *d = opendir("/proc");
    if (!d) return false;
    bool found = false;
    while (void *e = readdir(d)) {
        // glibc 32-bit dirent (d_name at offset 11)
        const char *name = (const char *)e + 11;
        if (name[0] < '1' || name[0] > '9') continue;
        char path[48], comm[32];
        snprintf(path, sizeof path, "/proc/%s/comm", name);
        int fd = open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) continue;
        int n = read(fd, comm, sizeof comm - 1);
        close(fd);
        if (n > 0) {
            comm[n] = 0;
            if (!strncmp(comm, "sstrack\n", 8)) { found = true; break; }
        }
    }
    closedir(d);
    return found;
}

// =============================================================================================== //
//   Sony's Music Player

int facade_index(const void *sender) {
    for (int i = 0; i < g_nfacades; i++) if (g_facades[i] == sender) return i;
    return -1;
}

void learn_facade(const void *meta) {
    IndexOfSignalFn find = (IndexOfSignalFn)sym("_ZNK11QMetaObject13indexOfSignalEPKc");
    MethodOffsetFn offset = (MethodOffsetFn)sym("_ZNK11QMetaObject12methodOffsetEv");
    if (!find || !offset) return;
    int open = find(meta, "reqOpen(TrackSequenceModel*,PlayState,int)");
    if (open < 0) return;  // base class's signal
    int base = offset(meta);
    g_sig_open = open - base;
    g_sig_close = find(meta, "reqClose()") - base;
    g_sig_suspend = find(meta, "reqSuspend()") - base;
    g_sig_resume = find(meta, "reqResume()") - base;
    g_sig_pause = find(meta, "reqPause()") - base;
    g_facade_meta = meta;
    char m[96];
    snprintf(m, sizeof m, "player signals: open %d close %d suspend %d resume %d pause %d", g_sig_open, g_sig_close,
             g_sig_suspend, g_sig_resume, g_sig_pause);
    log(m);
}

// =============================================================================================== //
//   Sleep Votes

long now_ms() {
    long ts[2] = {0, 0};  // struct timespec on 32-bit glibc: tv_sec, tv_nsec
    clock_gettime(1 /* CLOCK_MONOTONIC */, ts);
    return ts[0] * 1000 + ts[1] / 1000000;
}

volatile long g_vote_after;  // hold vote not before this (ms), after release's pause vote

int ps_sender_index(const void *sender) {
    for (int i = 0; i < g_nps_senders; i++) if (g_ps_senders[i] == sender) return i;
    return -1;
}

// Local index of PowerSaveNotify in a sender's class (-1: none)
int ps_signal(const void *meta) {
    for (int i = 0; i < 8; i++) if (g_ps_meta[i].meta == meta) return g_ps_meta[i].index;
    IndexOfSignalFn find = (IndexOfSignalFn)sym("_ZNK11QMetaObject13indexOfSignalEPKc");
    MethodOffsetFn offset = (MethodOffsetFn)sym("_ZNK11QMetaObject12methodOffsetEv");
    int index = -1;
    if (find && offset) {
        int i = find(meta, "PowerSaveNotify(PowerSaveTrigger)");
        if (i >= 0) index = i - offset(meta);
    }
    for (int i = 0; i < 8; i++)
        if (!g_ps_meta[i].meta) { g_ps_meta[i].index = index; g_ps_meta[i].meta = meta; break; }
    return index;
}

// Hook's vote: "playing" while suspended, "paused" once after
int vote_wanted() {
    if (g_suspended) return kTriggerMusicPlay;
    return g_vote == kTriggerMusicPlay ? kTriggerMusicPause : g_vote;
}

bool vote_due() {
    if (!g_powersave || vote_wanted() == g_vote) return false;
    return g_vote_after == 0 || now_ms() >= g_vote_after;
}

// Main thread only: vote into PowerSave's own slot (like Sony's music source)
void vote() {
    int want = vote_wanted();
    g_vote = want;  // first, since the slot's own signals pass through activate again
    g_vote_after = 0;
    if (want == kTriggerMusicPause && g_music_votes != g_music_votes_at_restore) {
        // If Sony's player voted since getting the track back, then its vote stands
        log("sleep: Sony's again (its player voted)");
        publish();
        return;
    }
    InvokeFn invoke = (InvokeFn)sym("_ZN11QMetaObject12invokeMethodEP7QObjectPKcN2Qt14ConnectionTypeE22QGenericReturnArgument16QGenericArgumentS7_S7_S7_S7_S7_S7_S7_S7_S7_");
    int trigger = want;
    bool ok = invoke && invoke((void *)g_powersave, "onPowerSaveNotify", kDirectConnection, 0, 0, &trigger,
                               (void *)"PowerSaveTrigger", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    if (!ok && g_vote_sender && g_activate) {
        // Fallback: vote as one of Sony's senders
        void *args[2] = {nullptr, &trigger};
        g_activate(g_vote_sender, g_vote_meta, g_vote_index, args);
        ok = true;
        log("sleep: voted through Sony's sender (the slot was refused)");
    }
    if (!ok) log("sleep: PowerSave refused the vote");
    else if (want == kTriggerMusicPlay) log("sleep: held off while the network player has the track");
    else log("sleep: Sony's again");
    publish();
}

// On suspension change: vote now on the main thread, else at its next signal
void vote_soon() {
    if (pthread_self() == g_main && vote_due()) vote();
}

// Emit a facade signal like the app does (queued to the player's thread)
bool emit_music(const char *signal) {
    if (!g_nfacades) { log("no music player"); return false; }
    InvokeFn invoke = (InvokeFn)sym("_ZN11QMetaObject12invokeMethodEP7QObjectPKcN2Qt14ConnectionTypeE22QGenericReturnArgument16QGenericArgumentS7_S7_S7_S7_S7_S7_S7_S7_S7_");
    if (!invoke) return false;
    g_ours_thread = pthread_self();
    bool ok = invoke((void *)g_facades[0], signal, kDirectConnection, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    g_ours_thread = 0;
    if (!ok) {
        char m[64];
        snprintf(m, sizeof m, "%s refused by Qt", signal);
        log(m);
    }
    return ok;
}

void release() {
    if (g_suspended) return;
    // Pause first so the app never shows a suspended player as playing
    emit_music("reqPause");
    if (emit_music("reqSuspend")) {
        // hold waits for the pause's own "paused" vote (~0.3 s)
        g_vote_after = now_ms() + 1500;
        g_suspended = 1;
        log("release: Sony's player suspended");
    }
}

void restore() {
    if (!g_suspended) return;
    g_music_votes_at_restore = g_music_votes;
    g_suspended = 0;
    vote_soon();  // before the request goes on (its own "playing" vote comes after)
    if (emit_music("reqResume")) log("restore: Sony's player resumed");
}

// App wants a player while the network player has the track: yield first
void make_room(int facade, int signal) {
    g_sony++;
    int waited = 0;
    if (sstrack_running()) {
        // in another function, the network player pauses instead of stopping
        const char *away = away_command(g_func);
        send_netplayd(away ? away : "yield");
        while (sstrack_running() && waited < 1500) { usleep(50000); waited += 50; }
    }
    bool resumed = g_suspended;
    restore();
    char m[128];
    snprintf(m, sizeof m, "the app asked player %d (signal %d): netplayd stopped after %d ms%s", facade, signal, waited,
             resumed ? ", Sony's player resumed" : "");
    log(m);
    publish();
}

void answer_resumes_soon();

// true: request held back
bool on_facade_signal(int facade, const void *meta, int index) {
    if (g_ours_thread && g_ours_thread == pthread_self()) return false;
    if (g_facade_meta != meta) learn_facade(meta);
    if (meta != g_facade_meta) return false;
    if (index == g_sig_suspend || index == g_sig_pause) return false;
    if (index == g_sig_close) {
        if (facade == 0 && g_suspended) {
            g_music_votes_at_restore = g_music_votes;
            g_suspended = 0;
            log("the app closed Sony's player itself");
            vote_soon();
            publish();
        }
        return false;
    }
    if (index == g_sig_resume) {
        if (facade == 0 && g_suspended) {
            log("held back the app's resume (the network player has the track)");
            answer_resumes_soon();  // answer Sony's wait (waking from warm sleep)
            return true;
        }
        return false;
    }
    // open, play, play/pause, forward, rewind, seek, next, previous, …
    if (g_suspended || sstrack_running()) make_room(facade, index);
    return false;
}

// =============================================================================================== //
//   Side Buttons

// Re-emit volume keys with the screen off while suspended
const int kKeyVolA = 2, kKeyVolB = 3;
const void *volatile g_appsys;            // AppSystem (receiver of HardkeyModel's keyEventSignal)
const void *volatile g_hardkey;           // HardkeyModel
const void *volatile g_display;           // Display
volatile int g_screen_on = 1;
const void *g_lcd_meta;
int g_lcd_index = -1;
int local_signal(const void *meta, const char *name) {
    IndexOfSignalFn find = (IndexOfSignalFn)sym("_ZNK11QMetaObject13indexOfSignalEPKc");
    MethodOffsetFn offset = (MethodOffsetFn)sym("_ZNK11QMetaObject12methodOffsetEv");
    if (!find || !offset) return -1;
    int i = find(meta, name);
    return i < 0 ? -1 : i - offset(meta);
}
// QObject::metaObject() is the first virtual of every QObject
const void *meta_of(const void *obj) {
    typedef const void *(*MetaFn)(const void *);
    return obj ? (*(MetaFn *const *)obj)[0](obj) : nullptr;
}

// =============================================================================================== //
//   Bluetooth and NFC Off (Lite)
// Never stop Sony's services (reboots the Walkman), use Sony's own switches
const void *volatile g_settings;
const void *g_settings_meta;
int g_sig_nfc_changed = -1, g_sig_bt_changed = -1;
volatile long g_radios_due;   // ms: look then (0: nothing due)

bool class_is(const void *obj, const char *name) {
    typedef const char *(*ClassNameFn)(const void *);
    ClassNameFn class_name = (ClassNameFn)sym("_ZNK11QMetaObject9classNameEv");
    const void *meta = meta_of(obj);
    const char *n = class_name && meta ? class_name(meta) : nullptr;
    return n && !strcmp(n, name);
}

// QObject::property(name): bool 1 or 0, string 1 (text), none -1
int read_property(const void *obj, const char *name, char *text, int cap) {
    typedef void (*PropertyFn)(void *, const void *, const char *);   // QVariant comes back through r0
    typedef void (*DtorFn)(void *);
    typedef bool (*ToBoolFn)(const void *);
    PropertyFn property = (PropertyFn)sym("_ZNK7QObject8propertyEPKc");
    DtorFn destroy = (DtorFn)sym("_ZN8QVariantD1Ev");
    ToBoolFn to_bool = (ToBoolFn)sym("_ZNK8QVariant6toBoolEv");
    if (!property || !destroy || !to_bool) return -1;
    // QVariant::Private on the player (type in the word after the data)
    union { double align; unsigned char b[16]; } v;
    for (int i = 0; i < 16; i++) v.b[i] = 0;
    property(v.b, obj, name);
    unsigned flags = v.b[8] | v.b[9] << 8 | v.b[10] << 16 | (unsigned)v.b[11] << 24;
    unsigned type = flags & 0x3fffffff;
    int r = -1;
    if (type == 1) {                                  // QMetaType::Bool
        r = to_bool(v.b) ? 1 : 0;
    } else if (type == 10 && text && cap > 0) {       // QMetaType::QString: inline, or in a PrivateShared
        const void *qs = v.b;
        if (flags >> 30 & 1) qs = **(const void *const *const *)v.b;
        const int *d = *(const int *const *)qs;      // QArrayData: ref, size, alloc, offset
        int n = 0;
        if (d) {
            const unsigned short *c = (const unsigned short *)((const char *)d + d[3]);
            for (; n < d[1] && n < cap - 1; n++) text[n] = c[n] < 128 ? (char)c[n] : '?';
        }
        text[n] = 0;
        r = 1;
    }
    destroy(v.b);
    return r;
}

void radios_off() {
    void *vm = const_cast<void *>(g_settings);
    if (!vm || access("/data/sony-peq/runtime/radios-on", 0) == 0) return;
    char bt[16] = "";
    int nfc = read_property(vm, "isNfcOn", nullptr, 0);
    int have_bt = read_property(vm, "btQuickButtonState", bt, sizeof bt);
    bool bt_on = have_bt == 1 && (!strcmp(bt, "BtOn") || !strcmp(bt, "Connected"));
    char m[96];
    snprintf(m, sizeof m, "radios: NFC %d, Bluetooth %s", nfc, have_bt == 1 ? bt : "?");
    log(m);
    InvokeFn invoke = (InvokeFn)sym("_ZN11QMetaObject12invokeMethodEP7QObjectPKcN2Qt14ConnectionTypeE22QGenericReturnArgument16QGenericArgumentS7_S7_S7_S7_S7_S7_S7_S7_S7_");
    if (!invoke) return;
    if (nfc == 1 && !invoke(vm, "OnNfcOnOffToggled", kDirectConnection, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        log("radios: NFC switch refused");
    if (bt_on && !invoke(vm, "BtQuickButtonClicked", kDirectConnection, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        log("radios: Bluetooth switch refused");
}

bool is_key_source(const void *sender) {
    for (int i = 0; i < 4; i++) if (g_keysrc[i] == sender) return true;
    return false;
}

int key_signal(const void *meta) {
    for (int i = 0; i < 8; i++) if (g_keymeta[i].meta == meta) return g_keymeta[i].index;
    IndexOfSignalFn find = (IndexOfSignalFn)sym("_ZNK11QMetaObject13indexOfSignalEPKc");
    MethodOffsetFn offset = (MethodOffsetFn)sym("_ZNK11QMetaObject12methodOffsetEv");
    int index = -1;
    if (find && offset) {
        int i = find(meta, "keyEventSignal(dmpapp::HardKey,dmpapp::HardkeyEventType)");
        if (i < 0) i = find(meta, "keyEventSignal(HardKey,HardkeyEventType)");
        if (i >= 0) index = i - offset(meta);
    }
    for (int i = 0; i < 8; i++)
        if (!g_keymeta[i].meta) { g_keymeta[i].index = index; g_keymeta[i].meta = meta; break; }
    return index;
}

// true: key is netplayd's, held at the first emitter (acts once)
bool on_key(const void *meta, int index, void **argv) {
    if (index != key_signal(meta) || !argv || !argv[1] || !argv[2]) return false;
    int key = *(const int *)argv[1], type = *(const int *)argv[2];
    if (key != kKeyPlay && key != kKeyNext && key != kKeyPrev) return false;
    const char *action = nullptr;
    if (type == kShort) action = key == kKeyPlay ? "toggle" : key == kKeyNext ? "next" : "prev";
    else if ((type == kLong || type == kRepeat) && key != kKeyPlay) action = key == kKeyNext ? "seekby 5" : "seekby -5";
    if (action) send_netplayd(action);
    return true;  // press and releases of these keys all netplayd's
}

// =============================================================================================== //
//   Sony's Sleep Sequence
// AudioSourceMgr waits forever for its sources, so the hook answers
const long kAnswerAfterMs = 3000, kDirectAfterMs = 2000, kHeldBackAnswerMs = 500;
const int kQueuedConnection = 2;
const int kMaxSources = 128;   // app has more than 32 (every source of every function)
struct SourceMeta { const void *meta; int req_suspend, req_resume, res_suspend, res_resume; };
SourceMeta g_srcmeta[8];
const void *volatile g_sources[kMaxSources];   // senders of resSuspend(bool) to onResSuspend(bool)
volatile int g_nsources;
const SourceMeta *volatile g_pend_meta[kMaxSources];
volatile int g_pend_kind[kMaxSources];         // 0 none, 1 suspend, 2 resume
volatile long g_pend_since[kMaxSources];
volatile long g_pend_due[kMaxSources];         // hook answers from then (ms)
volatile int g_pend_stage[kMaxSources];        // hook answers so far: 1 queued, 2 direct
volatile long g_round_since;                   // sequence's first request (ms), 0 none waiting
unsigned g_round_logs;
typedef const char *(*ClassNameFn)(const void *);
ClassNameFn g_classname;

int source_index(const void *sender) {
    for (int i = 0; i < g_nsources; i++) if (g_sources[i] == sender) return i;
    return -1;
}

// Class declaring the four signals (AbstractServiceModelAsync)
const void *volatile g_src_meta;
const void *declaring_meta(const void *obj, const char *signal) {
    int guard = 0;
    for (const void *m = meta_of(obj); m && guard < 16; m = *(const void *const *)m, guard++)
        if (local_signal(m, signal) >= 0) return m;
    return nullptr;
}

// Local indexes of the four signals in a class (negative: not its own)
const SourceMeta *source_meta(const void *meta) {
    for (int i = 0; i < 8; i++) if (g_srcmeta[i].meta == meta) return &g_srcmeta[i];
    for (int i = 0; i < 8; i++) {
        if (g_srcmeta[i].meta) continue;
        g_srcmeta[i].req_suspend = local_signal(meta, "reqSuspend()");
        g_srcmeta[i].req_resume = local_signal(meta, "reqResume()");
        g_srcmeta[i].res_suspend = local_signal(meta, "resSuspend(bool)");
        g_srcmeta[i].res_resume = local_signal(meta, "resResume(bool)");
        g_srcmeta[i].meta = meta;  // last, another thread reads the indexes once it sees it
        return &g_srcmeta[i];
    }
    return nullptr;
}

const char *class_name(const void *obj) {
    if (!g_classname) g_classname = (ClassNameFn)sym("_ZNK11QMetaObject9classNameEv");
    const void *m = meta_of(obj);
    const char *n = g_classname && m ? g_classname(m) : nullptr;
    return n ? n : "?";
}

// Source answered (itself or the hook)
void source_answered(int i, long t) {
    int stage = g_pend_stage[i];
    long waited = t - g_pend_since[i];
    g_pend_kind[i] = 0;
    char m[160];
    if ((waited >= 1000 || stage) && g_round_logs < 400) {
        g_round_logs++;
        snprintf(m, sizeof m, "sleep sequence: source %d answered after %ld ms%s", i, waited, stage ? " (the hook had answered for it)" : "");
        log(m);
    }
    for (int j = 0; j < g_nsources; j++) if (g_pend_kind[j]) return;
    long since = g_round_since;
    g_round_since = 0;
    if (since && g_round_logs < 400) {
        g_round_logs++;
        snprintf(m, sizeof m, "sleep sequence: every source answered in %ld ms", t - since);
        log(m);
    }
}

// Audio source signal, before it goes on (requests noted first)
void on_source_signal(int i, const void *meta, int index) {
    const SourceMeta *sm = source_meta(meta);
    if (!sm) return;
    long t = now_ms();
    if (index == sm->req_suspend || index == sm->req_resume) {
        int kind = index == sm->req_suspend ? 1 : 2;
        bool first = g_round_since == 0;
        if (first) g_round_since = t;
        g_pend_meta[i] = sm;
        g_pend_since[i] = t;
        g_pend_due[i] = t + kAnswerAfterMs;
        g_pend_stage[i] = 0;
        g_pend_kind[i] = kind;
        if (first && g_round_logs < 400) {
            g_round_logs++;
            log(kind == 1 ? "sleep sequence: the audio sources asked to suspend" : "sleep sequence: the audio sources asked to resume");
        }
    } else if ((index == sm->res_suspend || index == sm->res_resume) && g_pend_kind[i]) {
        source_answered(i, t);
    }
}

// Watchdog thread: answer "true" for source i
void answer_for(int i) {
    const SourceMeta *sm = g_pend_meta[i];
    int kind = g_pend_kind[i], stage = g_pend_stage[i] + 1;
    void *src = const_cast<void *>(g_sources[i]);
    if (!sm || !kind || stage > 2) return;
    long t = now_ms();
    char m[200];
    snprintf(m, sizeof m, "sleep sequence: source %d (%s) has not answered the %s in %ld ms: answered for it %s", i, class_name(src),
             kind == 1 ? "suspend" : "resume", t - g_pend_since[i], stage == 1 ? "on its thread" : "directly");
    log(m);
    g_pend_stage[i] = stage;
    bool yes = true;
    if (stage == 1) {
        g_pend_due[i] = t + kDirectAfterMs;
        InvokeFn invoke = (InvokeFn)sym("_ZN11QMetaObject12invokeMethodEP7QObjectPKcN2Qt14ConnectionTypeE22QGenericReturnArgument16QGenericArgumentS7_S7_S7_S7_S7_S7_S7_S7_S7_");
        bool ok = invoke && invoke(src, kind == 1 ? "resSuspend" : "resResume", kQueuedConnection, 0, 0, &yes, (void *)"bool",
                                   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
        if (!ok) { log("sleep sequence: the queued answer was refused by Qt"); g_pend_due[i] = t; }
        return;
    }
    // real activate (this wrapper won't see it), so note the answer here
    source_answered(i, t);
    void *args[2] = {nullptr, &yes};
    g_activate(src, sm->meta, kind == 1 ? sm->res_suspend : sm->res_resume, args);
}

void answer_resumes_soon() {
    long due = now_ms() + kHeldBackAnswerMs;
    for (int i = 0; i < g_nsources; i++)
        if (g_pend_kind[i] == 2 && g_pend_stage[i] == 0 && g_pend_due[i] > due) g_pend_due[i] = due;
}

// =============================================================================================== //
//   Screen-off Memory Cleanup
// Backlight off 20 s: "gc"; 85 s: "trim" (once per screen-off)
const char *const kBacklight = "/sys/class/leds/lcd-backlight/brightness";
const long kCollectAfterMs = 20000, kTrimAfterMs = 85000;
long g_dark_checked = -1;  // last backlight look (once a second)
long g_dark_since = -1;    // backlight first seen off at (-1: on)
int g_dark_done;           // 0 nothing yet, 1 collection asked, 2 trimmed

bool screen_dark() {
    char b[16];
    int fd = open(kBacklight, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;  // unreadable counts as on
    int n = read(fd, b, sizeof b - 1);
    close(fd);
    return n > 0 && b[0] == '0' && (n == 1 || b[1] == '\n');
}

void self_command(const char *text) {
    int fd = open(kCmd, O_WRONLY | O_NONBLOCK | O_CLOEXEC);  // serve thread holds it open
    if (fd < 0) return;
    int ignored = write(fd, text, strlen(text));
    (void)ignored;
    close(fd);
}

void memory_tick(long t) {
    if (g_dark_checked >= 0 && t - g_dark_checked < 1000) return;
    g_dark_checked = t;
    if (!screen_dark()) {
        g_dark_since = -1;
        g_dark_done = 0;
    } else if (g_dark_since < 0) {
        g_dark_since = t;
    } else if (g_dark_done == 0 && t - g_dark_since >= kCollectAfterMs) {
        self_command("gc\n");
        g_dark_done = 1;
    } else if (g_dark_done == 1 && t - g_dark_since >= kTrimAfterMs) {
        self_command("trim\n");
        g_dark_done = 2;
    }
}

void *watch(void *) {
    for (;;) {
        bool waiting = false;
        long t = now_ms();
        memory_tick(t);
        for (int i = 0; i < g_nsources; i++) {
            if (!g_pend_kind[i]) continue;
            waiting = true;
            if (t >= g_pend_due[i] && g_pend_stage[i] < 2) answer_for(i);
        }
        usleep(waiting ? 200000 : 1000000);
    }
}

// =============================================================================================== //
//   Qt Messages
// Qt message handler in front of Sony's (messages still go on)
typedef void (*MsgHandler)(int, const void *, const void *);
const char *const kQtLog = "/tmp/patchman-app/qt.log";
MsgHandler volatile g_sony_handler;
unsigned g_qt_logs;

// Debug copy: /data/sony-peq/runtime/qt.log
const char *const kQtKeep = "/data/sony-peq/runtime/qt.log";
const char *const kQtKeepOld = "/data/sony-peq/runtime/qt.log.1";
const long kQtKeepMax = 131072;
const int kQtKeepPerMinute = 60;
bool g_keep;
long g_keep_bytes = -1;  // qt.log size (-1: not read yet)
long g_keep_minute = -1, g_keep_dropped;
int g_keep_count;

long wall_s() {
    long ts[2] = {0, 0};
    clock_gettime(0 /* CLOCK_REALTIME */, ts);
    return ts[0];
}

// line as in qt.log: "[ 1234.567] text\n"
void keep(const char *line) {
    if (!g_keep) return;
    long minute = now_ms() / 60000;
    if (minute != g_keep_minute) {
        g_keep_minute = minute;
        g_keep_count = 0;
    }
    if (g_keep_count >= kQtKeepPerMinute) {
        g_keep_dropped++;
        return;
    }
    g_keep_count++;
    if (g_keep_bytes < 0) {
        int fd = open(kQtKeep, O_RDONLY | O_CLOEXEC);
        g_keep_bytes = fd >= 0 ? lseek(fd, 0, 2 /* SEEK_END */) : 0;
        if (fd >= 0) close(fd);
        if (g_keep_bytes < 0) g_keep_bytes = 0;
    }
    if (g_keep_bytes > kQtKeepMax) {
        rename(kQtKeep, kQtKeepOld);
        g_keep_bytes = 0;
    }
    char text[480];
    int n;
    if (g_keep_dropped) {
        n = snprintf(text, sizeof text, "[%ld] (%ld more messages left out)\n", wall_s(), g_keep_dropped);
        put(kQtKeep, text, O_APPEND);
        g_keep_bytes += n > 0 ? n : 0;
        g_keep_dropped = 0;
    }
    n = snprintf(text, sizeof text, "[%ld %s", wall_s(), line[0] == '[' ? line + 1 : line);
    put(kQtKeep, text, O_APPEND);
    g_keep_bytes += n > 0 ? n : 0;
}

void qt_message(int type, const void *context, const void *message) {
    // QString -> QArrayData, UTF-16 at d + offset
    const char *d = message ? *(const char *const *)message : nullptr;
    if (d && (g_qt_logs < 300 || g_keep)) {
        int size = *(const int *)(d + 4);
        long offset = *(const long *)(d + 12);
        const unsigned short *u = (const unsigned short *)(d + offset);
        char text[360];
        int n = 0;
        for (int i = 0; i < size && n < (int)sizeof text - 4; i++) {
            unsigned c = u[i];
            if (c < 0x80) text[n++] = c == '\n' ? ' ' : (char)c;
            else if (c < 0x800) { text[n++] = (char)(0xc0 | c >> 6); text[n++] = (char)(0x80 | (c & 0x3f)); }
            else { text[n++] = (char)(0xe0 | c >> 12); text[n++] = (char)(0x80 | ((c >> 6) & 0x3f)); text[n++] = (char)(0x80 | (c & 0x3f)); }
        }
        text[n] = 0;
        if (strstr(text, "/sony-peq/") || !strncmp(text, "patchman:", 9)) {
            char line[420];
            long ms = now_ms();
            snprintf(line, sizeof line, "[%5ld.%03ld] %s%s\n", ms / 1000, ms % 1000, type == 0 ? "" : type == 1 ? "warning: " : "error: ", text);
            if (g_qt_logs < 300) {
                g_qt_logs++;
                put(kQtLog, line, O_APPEND);
            }
            keep(line);
        }
    }
    MsgHandler sony = g_sony_handler;
    if (sony) sony(type, context, message);
}

// =============================================================================================== //
//   Memory
// "mem": log memory use; "trim": malloc_trim(0)

long number_after(const char *p) {
    while (*p == ' ' || *p == '\t') p++;
    long n = 0;
    while (*p >= '0' && *p <= '9') n = n * 10 + (*p++ - '0');
    return n;
}

// Sum of "Anonymous:" lines in /proc/self/smaps, kB
long anonymous_kb() {
    int fd = open("/proc/self/smaps", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    char buf[4096];
    int have = 0;
    long total = 0;
    for (;;) {
        int n = read(fd, buf + have, sizeof buf - 1 - have);
        if (n <= 0) break;
        have += n;
        buf[have] = 0;
        int start = 0;
        for (int i = 0; i < have; i++) {
            if (buf[i] != '\n') continue;
            buf[i] = 0;
            if (!strncmp(buf + start, "Anonymous:", 10)) total += number_after(buf + start + 10);
            start = i + 1;
        }
        int rest = have - start;
        for (int i = 0; i < rest; i++) buf[i] = buf[start + i];
        have = rest < (int)sizeof buf - 1 ? rest : 0;  // drop a line longer than the buffer
    }
    close(fd);
    return total;
}

long resident_kb() {
    char buf[128];
    int fd = open("/proc/self/statm", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    int n = read(fd, buf, sizeof buf - 1);
    close(fd);
    if (n <= 0) return -1;
    buf[n] = 0;
    const char *p = buf;
    while (*p && *p != ' ') p++;  // size, then resident (pages)
    return number_after(p) * 4;
}

void log_memory(const char *what) {
    pm_mallinfo mi = mallinfo();
    char m[240];
    snprintf(m, sizeof m,
             "%s: resident %ld kB, anonymous %ld kB; malloc: in use %d kB + mmapped %d kB in %d, "
             "arenas %d kB with %d kB free (top %d kB)",
             what, resident_kb(), anonymous_kb(), mi.uordblks / 1024, mi.hblkhd / 1024, mi.hblks, mi.arena / 1024,
             mi.fordblks / 1024, mi.keepcost / 1024);
    log(m);
    // also kept in sony_qt.log while debugging
    char line[300];
    long ms = now_ms();
    snprintf(line, sizeof line, "[%5ld.%03ld] patchman: %s\n", ms / 1000, ms % 1000, m);
    keep(line);
}

// =============================================================================================== //
//   Commands

void handle(const char *line) {
    char m[96];
    if (!strcmp(line, "release")) {
        release();
    } else if (!strcmp(line, "restore")) {
        restore();
    } else if (!strcmp(line, "keys net")) {
        if (!g_net_keys) log("keys: network player");
        g_net_keys = 1;
    } else if (!strcmp(line, "keys sony")) {
        if (g_net_keys) log("keys: Sony's player");
        g_net_keys = 0;
    } else if (!strcmp(line, "mem")) {
        log_memory("mem");
    } else if (!strcmp(line, "gc")) {  // published as "gc N", top bar's next sample collects
        g_gc++;
        log_memory("gc: asked; before");
    } else if (!strcmp(line, "trim")) {
        log_memory("trim: before");
        long t = now_ms();
        int r = malloc_trim(0);
        snprintf(m, sizeof m, "trim: malloc_trim gave back %s, %ld ms", r ? "memory" : "nothing", now_ms() - t);
        log(m);
        log_memory("trim: after");
    } else if (!strcmp(line, "flush")) {
        fflush(nullptr);  // app's own log (buffered stderr), for testing
    } else if (!strcmp(line, "reboot")) {
        // Power menu Restart via Reboot() (never FactoryReset next to it)
        typedef void *(*GetFn)();
        typedef int (*RebootFn)(void *);
        GetFn get = (GetFn)dlsym(RTLD_DEFAULT, "_ZN3pst8services8funcarch8powermgr24GetPowerMgrServiceClientEv");
        RebootFn reboot = (RebootFn)dlsym(RTLD_DEFAULT, "_ZN3pst8services8funcarch8powermgr21PowerMgrServiceClient6RebootEv");
        void *client = get ? get() : nullptr;
        if (client && reboot) {
            log("reboot: asked of Sony's power manager");
            fflush(nullptr);
            snprintf(m, sizeof m, "reboot: answer %d", reboot(client));
            log(m);
        } else {
            log("reboot: no power manager client");
        }
    } else {
        snprintf(m, sizeof m, "unknown command: %s", line);
        log(m);
    }
    publish();
}

void *serve(void *) {
    mkdir(kDir, 0770);
    chmod(kDir, 0770);
    unlink(kCmd);
    if (mkfifo(kCmd, 0660) != 0) { log("cannot make the command FIFO"); return nullptr; }
    publish();
    // O_RDWR, so the FIFO never reports EOF between writers
    int fd = open(kCmd, O_RDWR | O_CLOEXEC);
    if (fd < 0) { log("cannot open the command FIFO"); return nullptr; }
    char buf[256];
    int have = 0;
    for (;;) {
        int n = read(fd, buf + have, sizeof buf - 1 - have);
        if (n <= 0) { usleep(200000); continue; }
        have += n;
        int start = 0;
        for (int i = 0; i < have; i++) {
            if (buf[i] != '\n') continue;
            buf[i] = 0;
            if (i > start) handle(buf + start);
            start = i + 1;
        }
        for (int i = start; i < have; i++) buf[i - start] = buf[i];
        have -= start;
        if (have >= (int)sizeof buf - 1) have = 0;  // drop an overlong line
    }
}

// Drop this library from LD_PRELOAD (children won't load it)
void forget_preload() {
    const char *all = getenv("LD_PRELOAD");
    if (!all) return;
    char keep[512];
    int n = 0;
    const char *p = all;
    while (*p) {
        const char *e = p;
        while (*e && *e != ':' && *e != ' ') e++;
        int len = (int)(e - p);
        bool mine = len >= 16 && !strncmp(e - 16, "libpm_apphook.so", 16);
        if (len > 0 && !mine && n + len + 2 < (int)sizeof keep) {
            if (n) keep[n++] = ':';
            for (int i = 0; i < len; i++) keep[n++] = p[i];
        }
        p = *e ? e + 1 : e;
    }
    keep[n] = 0;
    if (n) setenv("LD_PRELOAD", keep, 1); else unsetenv("LD_PRELOAD");
}

__attribute__((constructor)) void init() {
    char exe[128];
    int n = readlink("/proc/self/exe", exe, sizeof exe - 1);
    exe[n > 0 ? n : 0] = 0;
    // Only Sony's app (the launcher's shells pass the variable on unchanged)
    if (!strstr(exe, "/HgrmMediaPlayerApp")) return;
    forget_preload();
    g_enabled = true;
    g_main = pthread_self();
    g_connect = (ConnectFn)dlsym(RTLD_NEXT, "_ZN7QObject7connectEPKS_PKcS1_S3_N2Qt14ConnectionTypeE");
    g_activate = (ActivateFn)dlsym(RTLD_NEXT, "_ZN11QMetaObject8activateEP7QObjectPKS_iPPv");
    mkdir(kDir, 0770);
    unlink(kLog);
    unlink(kQtLog);
    // Debug copy, marking the start of this run
    g_keep = access("/contents/Nextman-debug", 0) == 0 || access("/contents/Patchman-debug", 0) == 0;
    if (g_keep) {
        char line[64];
        long ms = now_ms();
        snprintf(line, sizeof line, "[%5ld.%03ld] patchman: the player started\n", ms / 1000, ms % 1000);
        keep(line);
    }
    log("loaded");
    unsigned long t;
    if (pthread_create(&t, nullptr, serve, nullptr) == 0) pthread_detach(t);
    if (pthread_create(&t, nullptr, watch, nullptr) == 0) pthread_detach(t);
}

}  // namespace

// =============================================================================================== //
//   Wrapped Qt Functions

// QObject::connect (string form), Connection returned via r0
extern "C" void _ZN7QObject7connectEPKS_PKcS1_S3_N2Qt14ConnectionTypeE(void *result, const void *sender, const char *signal,
                                                                     const void *receiver, const char *method, int type) {
    if (g_enabled && sender && signal && method) {
        // AppSystem and HardkeyModel (this slot's one connect), Sony's Display
        if (!g_appsys && !strcmp(method, "1keyEventSlot(dmpapp::HardKey, dmpapp::HardkeyEventType)")) {
            g_appsys = receiver;
            g_hardkey = sender;
            log("AppSystem found");
        }
        if (!g_display && sender == receiver && !strcmp(signal, "2executeSetLcdValidate(const bool)")) {
            g_display = sender;
            log("Display found");
        }
        // Settings' view model (Lite's Bluetooth and NFC off)
        if (!g_settings && receiver && (!strcmp(method, "1OnNotifyNfcStatusChanged()") || !strcmp(method, "1OnNotifyBtStatusChanged()")) &&
            class_is(receiver, "dmpapp::SettingTopViewModel")) {
            g_settings = receiver;
            g_radios_due = now_ms() + 3000;
            log("Settings view model found");
        }
    }
    if (g_enabled && sender && signal) {
        if (!strncmp(signal, "2keyEventSignal(", 16) && !is_key_source(sender)) {
            for (int i = 0; i < 4; i++) if (!g_keysrc[i]) { g_keysrc[i] = sender; log("key source found"); break; }
        } else if (sender == receiver && !strcmp(signal, "2reqSuspend()") && method && !strcmp(method, "1OnReqSuspend()") &&
                   g_nfacades < 6 && facade_index(sender) < 0) {
            g_facades[g_nfacades] = sender;
            g_nfacades = g_nfacades + 1;
            char m[64];
            snprintf(m, sizeof m, "player %d found", g_nfacades - 1);
            log(m);
        } else if (!strcmp(signal, "2resSuspend(bool)") && method && !strcmp(method, "1onResSuspend(bool)") &&
                   g_nsources < kMaxSources && source_index(sender) < 0) {
            // audio source of Sony's sleep sequence (receiver: AudioSourceMgr)
            if (!g_src_meta) g_src_meta = declaring_meta(sender, "resSuspend(bool)");
            g_sources[g_nsources] = sender;
            g_nsources = g_nsources + 1;
            if (g_nsources <= 2 || g_nsources == kMaxSources) {  // first ones and the last slot
                char m[96];
                snprintf(m, sizeof m, "audio source %d found (connection %d)%s", g_nsources - 1, type,
                         g_src_meta ? "" : ", its signals' class not found");
                log(m);
            }
        } else if (!strcmp(signal, "2PowerSaveNotify(PowerSaveTrigger)") && method &&
                   !strcmp(method, "1onPowerSaveNotify(PowerSaveTrigger)")) {
            if (!g_powersave) { g_powersave = receiver; log("PowerSave found"); }
            if (ps_sender_index(sender) < 0 && g_nps_senders < 16) { g_ps_senders[g_nps_senders] = sender; g_nps_senders = g_nps_senders + 1; }
        }
    }
    if (!g_connect) g_connect = (ConnectFn)dlsym(RTLD_NEXT, "_ZN7QObject7connectEPKS_PKcS1_S3_N2Qt14ConnectionTypeE");
    g_connect(result, sender, signal, receiver, method, type);
}

// static void QMetaObject::activate(sender, meta, local index, argv)
extern "C" void _ZN11QMetaObject8activateEP7QObjectPKS_iPPv(void *sender, const void *meta, int index, void **argv) {
    if (sender && g_nsources && (!g_src_meta || meta == g_src_meta)) {  // Sony's sleep sequence
        int source = source_index(sender);
        if (source >= 0) on_source_signal(source, meta, index);
    }
    if (sender && g_nfacades) {
        int facade = facade_index(sender);
        if (facade >= 0 && on_facade_signal(facade, meta, index)) return;  // held back
    }
    if (sender && g_net_keys && is_key_source(sender) && on_key(meta, index, argv)) return;  // netplayd's key
    if (!g_activate) g_activate = (ActivateFn)dlsym(RTLD_NEXT, "_ZN11QMetaObject8activateEP7QObjectPKS_iPPv");
    // If Sony votes "paused" during the hold, then re-cast the hold
    int sony_vote = 0;
    if (sender && g_nps_senders && ps_sender_index(sender) >= 0 && index == ps_signal(meta) && argv && argv[1]) {
        sony_vote = *(const int *)argv[1];
        if (sony_vote == kTriggerMusicPlay || sony_vote == kTriggerMusicPause) g_music_votes = g_music_votes + 1;
        if (!g_vote_sender && pthread_self() == g_main) { g_vote_sender = sender; g_vote_meta = meta; g_vote_index = index; }
        if (g_seen_votes < 400) {
            g_seen_votes++;
            char m[80];
            snprintf(m, sizeof m, "PowerSave vote %d%s", sony_vote, pthread_self() == g_main ? "" : " (not the main thread)");
            log(m);
        }
    }
    // If Bluetooth or NFC state changed in Settings' view model, then look again in 2 s
    if (sender && sender == g_settings) {
        if (g_settings_meta != meta) {
            g_sig_nfc_changed = local_signal(meta, "isNfcOnChanged()");
            g_sig_bt_changed = local_signal(meta, "btQuickButtonStateChanged()");
            g_settings_meta = meta;
        }
        if (index >= 0 && (index == g_sig_nfc_changed || index == g_sig_bt_changed)) g_radios_due = now_ms() + 2000;
    }
    // screen state from Sony's Display
    if (sender && sender == g_display && argv && argv[1]) {
        if (g_lcd_meta != meta) { g_lcd_index = local_signal(meta, "notifyLcdValidate(bool)"); g_lcd_meta = meta; }
        if (index == g_lcd_index) {
            int on = *(const bool *)argv[1] ? 1 : 0;
            if (on != g_screen_on) log(on ? "screen: on" : "screen: off");
            g_screen_on = on;
        }
    }
    g_activate(sender, meta, index, argv);
    // volume key, screen off, network player has the track: pass it on
    if (sender && sender == g_hardkey && g_appsys && g_suspended && !g_screen_on && argv && argv[1] && argv[2] &&
        index == key_signal(meta)) {
        int key = *(const int *)argv[1];
        if (key == kKeyVolA || key == kKeyVolB) {
            const void *ameta = meta_of(g_appsys);
            int ai = ameta ? key_signal(ameta) : -1;
            if (ai >= 0) g_activate(const_cast<void *>(g_appsys), ameta, ai, argv);
        }
    }
    if (sony_vote == kTriggerMusicPause && g_vote == kTriggerMusicPlay && g_suspended) g_vote = 0;
    if (pthread_self() == g_main && vote_due()) vote();
    if (g_radios_due && pthread_self() == g_main && now_ms() >= g_radios_due) {
        g_radios_due = 0;
        radios_off();
    }
}

// Qt message handler (see "Qt Messages"), Sony's goes behind the hook's
extern "C" void *_Z22qInstallMessageHandlerPFv9QtMsgTypeRK18QMessageLogContextRK7QStringE(void *handler) {
    typedef void *(*Fn)(void *);
    static Fn real = 0;
    if (!real) real = (Fn)dlsym(RTLD_NEXT, "_Z22qInstallMessageHandlerPFv9QtMsgTypeRK18QMessageLogContextRK7QStringE");
    if (!real) return nullptr;
    if (!g_enabled || handler == (void *)qt_message) return real(handler);
    void *before = (void *)g_sony_handler;
    g_sony_handler = (MsgHandler)handler;
    void *prev = real((void *)qt_message);
    if (!before) log("Qt's messages: Sony's handler behind the hook's");
    return prev == (void *)qt_message ? before : prev;
}

// =============================================================================================== //
//   Sony's Audio Analyzer
// AudioAnalyzerService runs one session shared with pmlevel
namespace {
volatile int g_aa_skipped;  // Sony's last Start answered unmade
void *aa_real(const char *name) { return dlsym(RTLD_NEXT, name); }
}  // namespace
#define PM_AA "_ZN3pst8services20audioanalyzerservice20AudioAnalyzerService"
// int AudioAnalyzerService::Start(IEventListener *)
extern "C" int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService5StartEPNS1_14IEventListenerE(void *self, void *listener) {
    typedef int (*Fn)(void *, void *);
    static Fn real = 0;
    if (g_suspended) {
        if (!g_aa_skipped) log("analyzer: Sony's meter left off (network player)");
        g_aa_skipped = 1;
        return 0;
    }
    g_aa_skipped = 0;
    if (!real) real = (Fn)aa_real(PM_AA "5StartEPNS1_14IEventListenerE");
    if (!real) return 0;
    int st = real(self, listener);
    if (st == 1) { log("analyzer started already: shared"); return 0; }
    return st;
}
// void AudioAnalyzerService::Stop()
extern "C" void _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService4StopEv(void *self) {
    typedef void (*Fn)(void *);
    static Fn real = 0;
    if (g_aa_skipped) { g_aa_skipped = 0; return; }
    if (!real) real = (Fn)aa_real(PM_AA "4StopEv");
    if (real) real(self);
}
// AudioAnalyzerService setters: skipped while Sony's meter is off
extern "C" int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService7SetModeENS1_6mode_tE(void *self, int mode) {
    typedef int (*Fn)(void *, int);
    static Fn real = 0;
    if (g_suspended) return 0;
    if (!real) real = (Fn)aa_real(PM_AA "7SetModeENS1_6mode_tE");
    return real ? real(self, mode) : 0;
}
extern "C" int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService14SetCalcSamplesEj(void *self, unsigned n) {
    typedef int (*Fn)(void *, unsigned);
    static Fn real = 0;
    if (g_suspended) return 0;
    if (!real) real = (Fn)aa_real(PM_AA "14SetCalcSamplesEj");
    return real ? real(self, n) : 0;
}
extern "C" int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService11SetPassbandERKNSt3__16vectorINS1_8PassbandENS3_9allocatorIS5_EEEE(void *self, const void *bands) {
    typedef int (*Fn)(void *, const void *);
    static Fn real = 0;
    if (g_suspended) return 0;
    if (!real) real = (Fn)aa_real(PM_AA "11SetPassbandERKNSt3__16vectorINS1_8PassbandENS3_9allocatorIS5_EEEE");
    return real ? real(self, bands) : 0;
}
extern "C" int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService13SetUpdateRateEf(void *self, float hz) {
    typedef int (*Fn)(void *, float);
    static Fn real = 0;
    if (g_suspended) return 0;
    if (!real) real = (Fn)aa_real(PM_AA "13SetUpdateRateEf");
    return real ? real(self, hz) : 0;
}

// =============================================================================================== //
//   Sony's Function Changes
// Function mode tracking (calls pass through, no waits, no Qt)
namespace {
// Function takes the output: netplayd pauses, buttons back to Sony
void leave_music(int mode, const char *command) {
    send_netplayd(command);
    g_net_keys = 0;
    bool was = g_suspended;
    if (was) {
        g_music_votes_at_restore = g_music_votes;
        g_suspended = 0;
    }
    char m[128];
    snprintf(m, sizeof m, "function mode %d: netplayd asked to pause (%s)%s", mode, command,
             was ? ", Sony's player left to the app" : "");
    log(m);
    publish();
}
}  // namespace
// int FuncMgrService::EnterFuncMode(const FuncMode &)
extern "C" int _ZN3pst8services8funcarch7funcmgr14FuncMgrService13EnterFuncModeERKNS1_8FuncModeE(void *self, const int *mode) {
    typedef int (*Fn)(void *, const int *);
    static Fn real = 0;
    int m = mode ? *mode : -1;
    if (g_enabled && mode) {
        int was = g_func;
        g_func = m;
        if (const char *command = away_command(m)) {
            leave_music(m, command);
        } else if (const char *end = end_command(was)) {
            // USB DAC or Bluetooth receiver ends: Sony's player's turn
            send_netplayd(end);
            char line[64];
            snprintf(line, sizeof line, "function mode %d ended: netplayd told (%s)", was, end);
            log(line);
            publish();
        } else {
            publish();
        }
    }
    if (!real) real = (Fn)dlsym(RTLD_NEXT, "_ZN3pst8services8funcarch7funcmgr14FuncMgrService13EnterFuncModeERKNS1_8FuncModeE");
    int st = real ? real(self, mode) : 1;  // 1: Sony's client answer without its service
    if (g_enabled && mode) {
        char line[64];
        snprintf(line, sizeof line, "function mode %d: answer %d", m, st);
        log(line);
    }
    return st;
}
// FuncMgrService::GetCurrentFuncMode(): mode before one was entered
extern "C" int _ZN3pst8services8funcarch7funcmgr14FuncMgrService18GetCurrentFuncModeEv(void *self) {
    typedef int (*Fn)(void *);
    static Fn real = 0;
    if (!real) real = (Fn)dlsym(RTLD_NEXT, "_ZN3pst8services8funcarch7funcmgr14FuncMgrService18GetCurrentFuncModeEv");
    int m = real ? real(self) : 9;  // 9: Sony's client answer without its service
    if (g_enabled && g_func < 0 && m >= kModeMediaPlay && m <= kModeA2dpSink) {
        g_func = m;
        char line[64];
        snprintf(line, sizeof line, "function mode %d (the app's first look)", m);
        log(line);
        if (const char *command = away_command(m)) leave_music(m, command);
        else publish();
    }
    return m;
}
