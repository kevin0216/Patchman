// Patchman NW-ZX300 port r31: apphook — preloaded into the modified player (Sony's app) so the
// network player can borrow Sony's music track, and with it Sony's sound processing (DSEE HX, the
// EQs, DC Phase, Vinyl processor, Patchman's PEQ), and so the side buttons control the network
// player while it is the one in use.
//
// The track. Sony's sound service gives one "music" track at a time, and Sony's player takes it
// once its start-up database check ends and keeps it while paused, so netplayd's sstrack is
// refused. Each of Sony's audio players has a facade object whose signals reqOpen, reqClose,
// reqSuspend, reqResume, reqPlay, reqPause, reqPlayPause, reqSeek, reqMoveNextTrack, … are
// connected to its own OnReq… slots, run on the player's thread. The app suspends its player that
// way during its database update (AudioPlayerImpl state 11 or 5 -> 1: the player is closed and
// the track freed) and resumes it afterwards (1 -> 5: reopened, paused where it was). The hook
// does the same on request: "release" emits reqPause and reqSuspend on the music player's facade
// (the first one the app creates, StandardPlayer's), "restore" emits reqResume. Tested 2026-11-29: sstrack
// got the track after reqSuspend and was refused again after reqResume; no database update, no
// dialog. (r28–r29 switched the app to "no function" instead, which the app treats like USB mass
// storage — a database update on every switch — and looped; r30 dropped it.)
//
// While the track is the network player's (Sony's player suspended by the hook, or sstrack
// running), a request from the app to any player to open, play, seek or skip (a song picked,
// Sony's on-screen buttons, a Bluetooth remote) first asks netplayd to stop ("yield"), waits up to
// 1.5 s for sstrack to end, and resumes Sony's player, then lets the request through. The app's own
// reqResume (after a database update) is held back while the hook has Sony's player suspended;
// "restore" resumes it later. reqClose from the app ends the hook's suspension (the app took the
// player over).
//
// Sleep (r38). With the screen off and nothing of its own playing, the app goes to warm sleep 10 s
// later: PowerSave's AutoSleepTimer runs once every part of the app allows it, and Sony's music
// source votes through PowerSave's onPowerSaveNotify(PowerSaveTrigger) slot, 39 when it plays
// (index 1, "deny") and 40 when it pauses ("allow"). The warm-sleep sequence then asks every audio
// source to stop and waits for the music player's 5 -> 1 transition. A player the hook has already
// suspended never makes it, so the app waited forever, half asleep: the screen stayed black, every
// power press reached the app ("Power Key event", ResumeProcess()) and nothing happened, until
// USB woke it or the Walkman restarted (2026-11-29, reproduced: the screen timed out while YouTube
// played through Sony's sound service). So while the hook has Sony's player suspended it votes 39
// as Sony's player does when it plays, and 40 when it gives the player back: the network player
// keeps the Walkman awake exactly like Sony's own playback, and the app sleeps normally after it.
// PowerSave lives on the app's main thread; a vote decided on the hook's thread is cast at the next
// signal the main thread emits. r45: the votes did not cover a sleep that had begun, nor a player
// still reopening after the hook gave it back (2026-12-03: twice a black screen no press woke); the
// hook now answers, after 3 s, for an audio source that does not answer the sleep sequence (see
// "Sony's sleep sequence" below).
//
// Functions (r41). Sony's player pauses when the app leaves music playback for another function
// (USB DAC, the Bluetooth receiver, …); the network player kept playing through Sony's sound service
// over USB DAC (2026-11-30). Every function change of the app goes through Sony's function
// manager, FuncMgrService::EnterFuncMode (wrapped here, see the end of the file), so when the app
// enters a function that takes the output the hook asks netplayd to pause where it is: "usbdac" for
// Sony's USB DAC mode (state.json's owner "usbdac"), "btrx" for Sony's Bluetooth receiver (owner
// "btrx"), "away" for the others (owner "sony"); it gives the side buttons back to Sony at once and
// ends its own suspension of Sony's player without resuming it (the function change takes the
// player over). When USB DAC mode or the Bluetooth receiver ends, "usbdac-end" or "btrx-end" (owner
// "sony": the app goes back to Sony's player). Nothing resumes the network player: its owner does.
//
// The keys. Sony's HardkeyModel emits keyEventSignal(HardKey, HardkeyEventType) for each side
// button; two more objects relay it. HardKey: 4 play/pause, 5 next, 6 previous (volume and HOLD
// are not touched). Event: 1 press, 2 short release, 3 long press, 5 repeat, 4 long release.
// While netplayd owns the keys ("keys net": something is playing, paused or loading there; r41: and
// the network player is its owner, not Sony's player or USB DAC mode), those
// three keys never reach Sony's player: a short press is toggle / next / prev for netplayd, and
// holding next or previous seeks 5 s per repeat.
//
// Finding the objects needs no address: the facades connect their own reqSuspend() to
// OnReqSuspend(), and the key objects connect keyEventSignal, through Qt's string connect, which
// the app imports from libQt5Core; their signals pass through QMetaObject::activate, imported the
// same way. Both are wrapped here and passed on unchanged except as described.
//
// netplayd talks to it through /tmp/patchman-app (rootfs, cleared at every boot):
//   cmd     a FIFO, one line per command:  release | restore | keys net | keys sony | flush |
//           mem | trim | gc (r49: memory, see "memory")
//   state   "keys K suspended S sony R sleep L func F[ gc G]": who has the keys, whether the hook has Sony's
//           player suspended, how many times the app's requests made the network player stop,
//           whether the hook holds the app's auto-sleep off (held) or leaves it to Sony (sony), and
//           (r41) the function mode the app last entered (Sony's FuncMode, 1 USB DAC; -1 not seen yet),
//           (r49) how many "gc" commands it has had, once it has had one
//   log     what happened (capped)
// Commands to netplayd are files /tmp/patchman-net/app-N, read like the QML's cmd.N (the side
// buttons' toggle, next, prev, seekby; yield; r41: usbdac, usbdac-end, btrx, btrx-end, away).
//
// The launcher preloads it into the modified player only; the hook drops itself from LD_PRELOAD
// there, so the processes the app starts do not load it. Built without any SDK (see build.sh);
// every Qt function is looked up with dlsym.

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
// QMetaObject::invokeMethod(obj, member, type, QGenericReturnArgument, 10 × QGenericArgument):
// each argument is { data, name }, trivially copyable, passed by value (two words each).
typedef bool (*InvokeFn)(void *, const char *, int, void *, void *, void *, void *, void *, void *, void *, void *, void *, void *,
                         void *, void *, void *, void *, void *, void *, void *, void *, void *, void *, void *, void *);

bool g_enabled;  // in Sony's app (not in a process it starts)
ConnectFn g_connect;
ActivateFn g_activate;
unsigned g_logs;
volatile unsigned long g_ours_thread;  // the thread emitting a signal for the hook, while it does

// ---- Sony's audio players ---------------------------------------------------------------------

const void *volatile g_facades[6];
volatile int g_nfacades;
const void *volatile g_facade_meta;
int g_sig_open = -1, g_sig_close = -1, g_sig_suspend = -1, g_sig_resume = -1, g_sig_pause = -1;
volatile int g_suspended;  // the hook has suspended the music player for netplayd
volatile unsigned g_sony;  // requests from the app that made the network player stop
// r41: the app's function mode (Sony's FuncMode, see the end of the file); -1 not seen yet
const int kModeMediaPlay = 0, kModeUsbDac = 1, kModeInitial = 6, kModeA2dpSink = 7;
volatile int g_func = -1;
// What netplayd is told when the app is in `mode`: "usbdac" (USB DAC), "btrx" (the Bluetooth
// receiver), "away" (another function that takes the output: 2–5), none (music playback, Initial, not
// known)
const char *away_command(int mode) {
    if (mode == kModeUsbDac) return "usbdac";
    if (mode == kModeA2dpSink) return "btrx";
    return mode > kModeUsbDac && mode < kModeInitial ? "away" : nullptr;
}
// ... and when the app leaves `mode` for one of none: "usbdac-end", "btrx-end", or none
const char *end_command(int mode) {
    return mode == kModeUsbDac ? "usbdac-end" : mode == kModeA2dpSink ? "btrx-end" : nullptr;
}

// ---- side buttons -----------------------------------------------------------------------------

const int kKeyPlay = 4, kKeyNext = 5, kKeyPrev = 6;
const int kShort = 2, kLong = 3, kRepeat = 5;  // (1 is the press, 4 the end of a long press)
const void *volatile g_keysrc[4];
struct KeyMeta { const void *meta; int index; };  // index -1: that class has no keyEventSignal
KeyMeta g_keymeta[8];
volatile int g_net_keys;
volatile unsigned g_cmd_serial;

// ---- sleep (r38) ------------------------------------------------------------------------------

const int kTriggerMusicPlay = 39, kTriggerMusicPause = 40;  // PowerSaveTrigger: index 1 deny / allow
unsigned long g_main;                     // the app's main thread (the one that loads the hook)
const void *volatile g_powersave;         // PowerSave: receiver of onPowerSaveNotify(PowerSaveTrigger)
const void *volatile g_ps_senders[16];    // objects whose PowerSaveNotify(PowerSaveTrigger) reaches it
volatile int g_nps_senders;
KeyMeta g_ps_meta[8];                     // their classes' PowerSaveNotify index (-1: none)
int g_vote;                               // the hook's last vote: 0 none, 39 or 40
unsigned g_seen_votes;                    // Sony's own votes logged so far
void *g_vote_sender;                      // one of Sony's senders, seen voting (for the fallback)
const void *g_vote_meta;
int g_vote_index = -1;
volatile unsigned g_music_votes;          // Sony's own music votes (39/40) seen so far
volatile unsigned g_music_votes_at_restore;

// ---- files --------------------------------------------------------------------------------------

void put(const char *path, const char *text, int flags) {
    int fd = open(path, O_WRONLY | O_CREAT | O_CLOEXEC | flags, 0660);
    if (fd < 0) return;
    int ignored = write(fd, text, strlen(text));
    (void)ignored;
    close(fd);
}

long now_ms();

// r45: each line with the time since boot as dmesg gives it (CLOCK_MONOTONIC, seconds), so the
// app's events can be lined up with the kernel's (the screen that would not wake, 2026-12-03); 2000
// lines at most (about 150 KB of /tmp)
void log(const char *text) {
    if (g_logs++ > 2000) return;
    char line[256];
    long ms = now_ms();
    snprintf(line, sizeof line, "[%5ld.%03ld %lu] %s\n", ms / 1000, ms % 1000, pthread_self() & 0xffffff, text);
    put(kLog, line, O_APPEND);
}

unsigned g_gc;  // r49: "gc" commands so far (the top bar collects the JavaScript heap at each new one)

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

// A command for netplayd, read like the QML's cmd.N files.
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
        // glibc 32-bit struct dirent: d_ino, d_off (4 bytes each), d_reclen (2), d_type (1), d_name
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

// ---- Sony's music player ------------------------------------------------------------------------

int facade_index(const void *sender) {
    for (int i = 0; i < g_nfacades; i++) if (g_facades[i] == sender) return i;
    return -1;
}

void learn_facade(const void *meta) {
    IndexOfSignalFn find = (IndexOfSignalFn)sym("_ZNK11QMetaObject13indexOfSignalEPKc");
    MethodOffsetFn offset = (MethodOffsetFn)sym("_ZNK11QMetaObject12methodOffsetEv");
    if (!find || !offset) return;
    int open = find(meta, "reqOpen(TrackSequenceModel*,PlayState,int)");
    if (open < 0) return;  // a base class's signal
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

// ---- sleep (r38) --------------------------------------------------------------------------------

long now_ms() {
    long ts[2] = {0, 0};  // struct timespec on 32-bit glibc: tv_sec, tv_nsec
    clock_gettime(1 /* CLOCK_MONOTONIC */, ts);
    return ts[0] * 1000 + ts[1] / 1000000;
}

volatile long g_vote_after;  // the hold is cast no earlier than this (ms): after release's pause vote

int ps_sender_index(const void *sender) {
    for (int i = 0; i < g_nps_senders; i++) if (g_ps_senders[i] == sender) return i;
    return -1;
}

// The local index of PowerSaveNotify(PowerSaveTrigger) in a sender's class (-1: not there).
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

// The hook's vote now: "playing" while it has Sony's player suspended, "paused" once afterwards.
int vote_wanted() {
    if (g_suspended) return kTriggerMusicPlay;
    return g_vote == kTriggerMusicPlay ? kTriggerMusicPause : g_vote;
}

bool vote_due() {
    if (!g_powersave || vote_wanted() == g_vote) return false;
    return g_vote_after == 0 || now_ms() >= g_vote_after;
}

// On the main thread only: the vote goes to PowerSave's own slot, as Sony's music source's does.
void vote() {
    int want = vote_wanted();
    g_vote = want;  // first: the slot's own signals pass through activate again
    g_vote_after = 0;
    if (want == kTriggerMusicPause && g_music_votes != g_music_votes_at_restore) {
        // Sony's player voted itself since it got the track back (it plays, or paused): its vote stands
        log("sleep: Sony's again (its player voted)");
        publish();
        return;
    }
    InvokeFn invoke = (InvokeFn)sym("_ZN11QMetaObject12invokeMethodEP7QObjectPKcN2Qt14ConnectionTypeE22QGenericReturnArgument16QGenericArgumentS7_S7_S7_S7_S7_S7_S7_S7_S7_");
    int trigger = want;
    bool ok = invoke && invoke((void *)g_powersave, "onPowerSaveNotify", kDirectConnection, 0, 0, &trigger,
                               (void *)"PowerSaveTrigger", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    if (!ok && g_vote_sender && g_activate) {
        // as one of Sony's senders: its PowerSaveNotify signal, the way Sony's own votes travel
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

// Where the suspension changes: vote now on the main thread, otherwise at its next signal.
void vote_soon() {
    if (pthread_self() == g_main && vote_due()) vote();
}

// The music player's facade emits one of its own signals, as the app does (from this thread; the
// connection to the player's thread is queued).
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
    // Paused first (a no-op when it is), so the app never shows a suspended player as playing;
    // both requests reach the player's thread in this order.
    emit_music("reqPause");
    if (emit_music("reqSuspend")) {
        // the hold waits for the pause's own "paused" vote (it reaches PowerSave within ~0.3 s)
        g_vote_after = now_ms() + 1500;
        g_suspended = 1;
        log("release: Sony's player suspended");
    }
}

void restore() {
    if (!g_suspended) return;
    g_music_votes_at_restore = g_music_votes;
    g_suspended = 0;
    vote_soon();  // before the request that made room goes on (its own "playing" vote comes after)
    if (emit_music("reqResume")) log("restore: Sony's player resumed");
}

// The app wants a player while the track is the network player's: let it go first.
void make_room(int facade, int signal) {
    g_sony++;
    int waited = 0;
    if (sstrack_running()) {
        // r41: within another function (its player opening, say) the network player pauses as on
        // the function change itself, instead of stopping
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

// true: the request is held back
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
            answer_resumes_soon();  // r45: Sony's wait for it (waking from warm sleep) is answered
            return true;
        }
        return false;
    }
    // open, play, play/pause, forward, rewind, seek, next, previous, …
    if (g_suspended || sstrack_running()) make_room(facade, index);
    return false;
}

// ---- side buttons -----------------------------------------------------------------------------

// r39: volume keys with the screen off. Sony's AppSystem::keyEventSlot (connected to HardkeyModel's
// keyEventSignal) passes a key on (its own keyEventSignal, to BridgeModel and the KeyReceivers, of
// which VolumeController::keyActionSlot turns HardKey 2/3 into VolumeService Increment/Decrement)
// in its running state only when the screen is on or the current audio source plays
// (StandardPlayer's play state); a key it drops it logs "AppSystem key filter[1] key, event". While
// the network player has the track the hook keeps Sony's player suspended, so with the screen off
// the volume keys went nowhere (2026-11-30). Then the hook passes them on itself, as the filter does
// (AppSystem's keyEventSignal with the same arguments). Display's notifyLcdValidate(bool) tells
// the screen's state. (Found in the app's code: the session notes' zx300-volume-screen-off.md.)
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
// QObject::metaObject() is the first virtual function of every QObject
const void *meta_of(const void *obj) {
    typedef const void *(*MetaFn)(const void *);
    return obj ? (*(MetaFn *const *)obj)[0](obj) : nullptr;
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

// true: the key is netplayd's and the app does not see it. Held back at the first object that
// emits it, it never reaches the relays, so each press acts once.
bool on_key(const void *meta, int index, void **argv) {
    if (index != key_signal(meta) || !argv || !argv[1] || !argv[2]) return false;
    int key = *(const int *)argv[1], type = *(const int *)argv[2];
    if (key != kKeyPlay && key != kKeyNext && key != kKeyPrev) return false;
    const char *action = nullptr;
    if (type == kShort) action = key == kKeyPlay ? "toggle" : key == kKeyNext ? "next" : "prev";
    else if ((type == kLong || type == kRepeat) && key != kKeyPlay) action = key == kKeyNext ? "seekby 5" : "seekby -5";
    if (action) send_netplayd(action);
    return true;  // the press and the releases of these keys are all netplayd's
}

// ---- HOLD (r45) -------------------------------------------------------------------------------
// Settings > Device Settings > Buttons Locked by HOLD (ui/settings/HoldKeys.qml) saves what HOLD
// locks: "all" (Sony's HOLD; also without the file), "volumes", "play" (play/pause, next and
// previous) or "touch" (owner, r45: the touch screen only; no button, holding power included; an
// earlier "both" reads as all). Sony's HardkeyModel holds no key back under HOLD:
// it marks it (HardKey | 0x8000: every event of the side buttons 2-6 from the icx_key driver; of
// the power key 0 only the long press and its end) and emits it as usual. Nothing downstream acts
// on a marked key (KeyReceiver's table has none of them), and the status bar's HOLD icon blinks
// for 2 s. A key the choice leaves free has its mark cleared at HardkeyModel's own signal, before
// any receiver sees it, so it works as with HOLD off (AppSystem's filter, Sony's actions and
// netplayd's side buttons alike, and no blink). Holding the power button (the power menu) is locked
// by "all" only. HOLD's own key (1) and keys from other drivers are never marked. The file is
// read when a marked key comes (only under HOLD). (Found in the app's code: 0x1bd8e0.)
const int kHoldMark = 0x8000, kKeyPower = 0;
const char *const kHoldKeys = "/data/sony-peq/runtime/hold-keys.txt";
int g_hold_logged;
bool hold_lets(int key) {
    bool vol = key == kKeyVolA || key == kKeyVolB, play = key == kKeyPlay || key == kKeyNext || key == kKeyPrev;
    if (key != kKeyPower && !vol && !play) return false;
    char b[16];
    int fd = open(kHoldKeys, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    int n = read(fd, b, sizeof b - 1);
    close(fd);
    b[n > 0 ? n : 0] = 0;
    bool lets = !strncmp(b, "volumes", 7) ? !vol : !strncmp(b, "play", 4) ? !play : !strncmp(b, "touch", 5);
    if (lets && g_hold_logged < 20) {
        g_hold_logged++;
        char m[64];
        snprintf(m, sizeof m, "HOLD: key %d let through", key);
        log(m);
    }
    return lets;
}

// ---- Sony's sleep sequence: answers that never come (r45) -------------------------------------
// Warm sleep, and waking from it, run Sony's AudioSourceMgr::Suspend / Resume on the function
// manager's thread: it emits reqSuspend() (reqResume()) of dmpapp::AbstractServiceModelAsync on every
// audio source and then waits, with no time limit, until each has emitted resSuspend(bool)
// (resResume(bool)), connected to its onResSuspend(bool) (onResResume(bool)), which counts the answers
// down (never below 0) and wakes it at 0; the source is looked up (sender()) only to name it in
// Sony's log. While it waits, the app's AppSystem thread waits too, so no power press reaches it, and
// PowerService stays in partial wakeup, where ResumeProcess() ignores a press: a black screen no press
// wakes, until USB or a restart (2026-12-03, twice, after the network player gave Sony's player back:
// the music player, reopening or still suspended by the hook, never answered). (Found in the app's
// code: AudioSourceMgr::Suspend 0x206ea4, its wait 0x206d92, onResSuspend 0x208c14; Sony's own answers
// take about 15 ms.) So the hook notes each request and its answer and, for a source that has not
// answered within 3 s, answers "true" for it, as the source does: first from the source's own thread
// (a queued call of its signal, the way the source emits it), then, 2 s later if that never ran,
// from the hook's thread. A late answer of the source's own is then ignored by Sony's count. The
// app's resume of Sony's player that the hook holds back (the network player has the track) is
// answered after 0.5 s. Each sequence is logged (when it began, how long its answers took).
const long kAnswerAfterMs = 3000, kDirectAfterMs = 2000, kHeldBackAnswerMs = 500;
const int kQueuedConnection = 2;
const int kMaxSources = 128;   // (the app has more than 32: every source of every function)
struct SourceMeta { const void *meta; int req_suspend, req_resume, res_suspend, res_resume; };
SourceMeta g_srcmeta[8];
const void *volatile g_sources[kMaxSources];   // senders of resSuspend(bool) to onResSuspend(bool)
volatile int g_nsources;
const SourceMeta *volatile g_pend_meta[kMaxSources];
volatile int g_pend_kind[kMaxSources];         // 0 none waited for, 1 suspend, 2 resume
volatile long g_pend_since[kMaxSources];
volatile long g_pend_due[kMaxSources];         // the hook answers for it from then (ms)
volatile int g_pend_stage[kMaxSources];        // the hook's answers so far: 1 queued, 2 direct
volatile long g_round_since;                   // the sequence's first request (ms); 0 none waiting
unsigned g_round_logs;
typedef const char *(*ClassNameFn)(const void *);
ClassNameFn g_classname;

int source_index(const void *sender) {
    for (int i = 0; i < g_nsources; i++) if (g_sources[i] == sender) return i;
    return -1;
}

// The class that declares the four signals (dmpapp::AbstractServiceModelAsync): the one the app's
// signals of theirs pass through activate with, so the sources are looked up only for its signals.
// Found from a source's own class, going up its superclasses (a QMetaObject begins with its
// superclass's).
const void *volatile g_src_meta;
const void *declaring_meta(const void *obj, const char *signal) {
    int guard = 0;
    for (const void *m = meta_of(obj); m && guard < 16; m = *(const void *const *)m, guard++)
        if (local_signal(m, signal) >= 0) return m;
    return nullptr;
}

// The local indexes of the four signals in a class (negative: not that class's own)
const SourceMeta *source_meta(const void *meta) {
    for (int i = 0; i < 8; i++) if (g_srcmeta[i].meta == meta) return &g_srcmeta[i];
    for (int i = 0; i < 8; i++) {
        if (g_srcmeta[i].meta) continue;
        g_srcmeta[i].req_suspend = local_signal(meta, "reqSuspend()");
        g_srcmeta[i].req_resume = local_signal(meta, "reqResume()");
        g_srcmeta[i].res_suspend = local_signal(meta, "resSuspend(bool)");
        g_srcmeta[i].res_resume = local_signal(meta, "resResume(bool)");
        g_srcmeta[i].meta = meta;  // last: another thread reads the indexes once it sees it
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

// The source's answer came (its own, or the hook's)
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

// A signal of an audio source, before it goes on: a request is noted first (a source may answer
// within the emission itself)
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

// On the watchdog's thread: answer "true" for source i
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
    // (the real activate: this wrapper does not see it, so the answer is noted here)
    source_answered(i, t);
    void *args[2] = {nullptr, &yes};
    g_activate(src, sm->meta, kind == 1 ? sm->res_suspend : sm->res_resume, args);
}

void answer_resumes_soon() {
    long due = now_ms() + kHeldBackAnswerMs;
    for (int i = 0; i < g_nsources; i++)
        if (g_pend_kind[i] == 2 && g_pend_stage[i] == 0 && g_pend_due[i] > due) g_pend_due[i] = due;
}

// ---- r49: a memory cleanup while the screen is off ---------------------------------------------
// After the hang of 2026-12-04 (the app at 181 MB). Each time the backlight has been off for 20 s,
// the hook asks for a JavaScript collection ("gc": the top bar's next sample, within 60 s, collects on
// the app's own thread), and at 85 s it gives malloc's free pages back ("trim"). Both go through the
// command FIFO, so the serve thread does them like any other command. Measured on the Walkman
// (2026-12-05, after walking the library): a collection freed 5.7 MB inside malloc, and a trim then
// gave 2.9-6.6 MB back to the system. Once per screen-off; nothing while the screen is on.
const char *const kBacklight = "/sys/class/leds/lcd-backlight/brightness";
const long kCollectAfterMs = 20000, kTrimAfterMs = 85000;
long g_dark_checked = -1;  // now_ms() of the last look at the backlight (once a second)
long g_dark_since = -1;    // when the backlight was first seen off; -1 on
int g_dark_done;           // 0 nothing yet, 1 collection asked, 2 trimmed

bool screen_dark() {
    char b[16];
    int fd = open(kBacklight, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;  // unreadable: counts as on
    int n = read(fd, b, sizeof b - 1);
    close(fd);
    return n > 0 && b[0] == '0' && (n == 1 || b[1] == '\n');
}

void self_command(const char *text) {
    int fd = open(kCmd, O_WRONLY | O_NONBLOCK | O_CLOEXEC);  // the serve thread holds it open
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
        memory_tick(t);  // r49
        for (int i = 0; i < g_nsources; i++) {
            if (!g_pend_kind[i]) continue;
            waiting = true;
            if (t >= g_pend_due[i] && g_pend_stage[i] < 2) answer_for(i);
        }
        usleep(waiting ? 200000 : 1000000);
    }
}

// ---- Qt's messages (r45) -----------------------------------------------------------------------
// The app's stderr is /dev/null, so a QML file of Patchman's that fails to load says nothing (the
// card emulator's splash, 2026-12-03). Sony's app installs its own message handler; the hook's
// qInstallMessageHandler (below) puts this one in front of it: the messages that name Patchman's
// files (/sony-peq/) and those Patchman's QML logs ("patchman: ..."), 300 at most, go to
// /tmp/patchman-app/qt.log, each with the time; every message then goes on to Sony's handler.
typedef void (*MsgHandler)(int, const void *, const void *);
const char *const kQtLog = "/tmp/patchman-app/qt.log";
MsgHandler volatile g_sony_handler;
unsigned g_qt_logs;

// r48 (owner, 2026-12-05: the Walkman lagged, hung and restarted, and qt.log, in /tmp, went with it):
// while debugging (/contents/Nextman-debug or Patchman-debug at the app's start, as the launcher's
// other logs) each line also goes to /data/sony-peq/runtime/qt.log, which outlives a restart: the
// launcher exports it at the next start as /contents/sony_qt.log (and deletes it when not debugging).
// Each line has the time in seconds since 1970 (as netplayd's and wifid's logs) before the time since
// boot; a line marks each start of the app. Not capped by count, so the last lines before a hang are
// there: past 128 KB it becomes qt.log.1 (the one before goes), and at most 60 lines a minute are
// written (a message repeating every frame would otherwise write the flash without end), the next
// line saying how many were left out.
const char *const kQtKeep = "/data/sony-peq/runtime/qt.log";
const char *const kQtKeepOld = "/data/sony-peq/runtime/qt.log.1";
const long kQtKeepMax = 131072;
const int kQtKeepPerMinute = 60;
bool g_keep;
long g_keep_bytes = -1;  // qt.log's size (-1: not read yet)
long g_keep_minute = -1, g_keep_dropped;
int g_keep_count;

long wall_s() {
    long ts[2] = {0, 0};
    clock_gettime(0 /* CLOCK_REALTIME */, ts);
    return ts[0];
}

// line: as qt.log has it, "[ 1234.567] text\n"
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
    // a QString is a pointer to its QArrayData: ref, size, alloc, offset (32-bit), UTF-16 at d + offset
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
            keep(line);  // r48
        }
    }
    MsgHandler sony = g_sony_handler;
    if (sony) sony(type, context, message);
}

// ---- r49: memory -------------------------------------------------------------------------------
// The app grew to 181 MB on 2026-12-04 before the Walkman hung (r49: see also "a memory cleanup
// while the screen is off" above, which sends the last two). "mem" logs what malloc holds (all
// arenas: in use, free inside, mmapped) and what the app has resident (anonymous from smaps);
// "trim" gives malloc's free pages back to the system (malloc_trim(0): the top of each arena and,
// since glibc 2.8, whole free pages inside them) and logs before and after.

long number_after(const char *p) {
    while (*p == ' ' || *p == '\t') p++;
    long n = 0;
    while (*p >= '0' && *p <= '9') n = n * 10 + (*p++ - '0');
    return n;
}

// The sum of the "Anonymous:" lines of /proc/self/smaps, kB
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
        have = rest < (int)sizeof buf - 1 ? rest : 0;  // a line longer than the buffer is dropped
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
    // r49: kept with the player's messages while debugging (sony_qt.log), so a day's memory can be
    // read after a restart: a line at every screen-off cleanup
    char line[300];
    long ms = now_ms();
    snprintf(line, sizeof line, "[%5ld.%03ld] patchman: %s\n", ms / 1000, ms % 1000, m);
    keep(line);
}

// ---- commands ---------------------------------------------------------------------------------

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
    } else if (!strcmp(line, "mem")) {  // r49
        log_memory("mem");
    } else if (!strcmp(line, "gc")) {  // r49: published as "gc N"; the top bar's next sample collects
        g_gc++;
        log_memory("gc: asked; before");
    } else if (!strcmp(line, "trim")) {  // r49
        log_memory("trim: before");
        long t = now_ms();
        int r = malloc_trim(0);
        snprintf(m, sizeof m, "trim: malloc_trim gave back %s, %ld ms", r ? "memory" : "nothing", now_ms() - t);
        log(m);
        log_memory("trim: after");
    } else if (!strcmp(line, "flush")) {
        fflush(nullptr);  // the app's own log (buffered stderr), for reading it while testing
    } else if (!strcmp(line, "reboot")) {
        // r39: the power menu's Restart (ui/net/PowerMenu.qml): Sony's power manager restarts the
        // Walkman (libPowerMgrServiceClient.so: GetPowerMgrServiceClient()->Reboot(), the service
        // runs as root). Never its FactoryReset, next to it.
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
    // O_RDWR: the FIFO never reports end of file between writers.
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
        if (have >= (int)sizeof buf - 1) have = 0;  // an overlong line is dropped
    }
}

// Drop this library from LD_PRELOAD, so the processes the app starts do not load it.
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
    // Only Sony's app; the launcher's shells pass the variable on to it unchanged.
    if (!strstr(exe, "/HgrmMediaPlayerApp")) return;
    forget_preload();
    g_enabled = true;
    g_main = pthread_self();
    g_connect = (ConnectFn)dlsym(RTLD_NEXT, "_ZN7QObject7connectEPKS_PKcS1_S3_N2Qt14ConnectionTypeE");
    g_activate = (ActivateFn)dlsym(RTLD_NEXT, "_ZN11QMetaObject8activateEP7QObjectPKS_iPPv");
    mkdir(kDir, 0770);
    unlink(kLog);
    unlink(kQtLog);  // r45
    // r48: the persistent copy while debugging, and the start of this run in it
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
    if (pthread_create(&t, nullptr, watch, nullptr) == 0) pthread_detach(t);  // r45
}

}  // namespace

// ---- the two wrapped Qt functions (and r39: Sony's analyzer Start, below) ---------------------

// static QMetaObject::Connection QObject::connect(const QObject *, const char *, const QObject *,
//     const char *, Qt::ConnectionType); the Connection comes back through the hidden pointer (r0).
extern "C" void _ZN7QObject7connectEPKS_PKcS1_S3_N2Qt14ConnectionTypeE(void *result, const void *sender, const char *signal,
                                                                     const void *receiver, const char *method, int type) {
    if (g_enabled && sender && signal && method) {
        // r39: AppSystem and HardkeyModel (the one connect of this slot), Sony's Display
        if (!g_appsys && !strcmp(method, "1keyEventSlot(dmpapp::HardKey, dmpapp::HardkeyEventType)")) {
            g_appsys = receiver;
            g_hardkey = sender;
            log("AppSystem found");
        }
        if (!g_display && sender == receiver && !strcmp(signal, "2executeSetLcdValidate(const bool)")) {
            g_display = sender;
            log("Display found");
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
            // r45: an audio source of Sony's sleep sequence (receiver: AudioSourceMgr)
            if (!g_src_meta) g_src_meta = declaring_meta(sender, "resSuspend(bool)");
            g_sources[g_nsources] = sender;
            g_nsources = g_nsources + 1;
            if (g_nsources <= 2 || g_nsources == kMaxSources) {  // (the first ones, and the last room)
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

// static void QMetaObject::activate(QObject *, const QMetaObject *, int local_signal_index, void **)
extern "C" void _ZN11QMetaObject8activateEP7QObjectPKS_iPPv(void *sender, const void *meta, int index, void **argv) {
    // r45: a side button HOLD marked that Buttons Locked by HOLD leaves free goes on unmarked (the
    // arguments copied: Qt copies them itself for a queued receiver while in activate)
    void *unmarked[3];
    int free_key;
    if (sender && sender == g_hardkey && argv && argv[1] && argv[2] && (*(const int *)argv[1] & kHoldMark) &&
        index == key_signal(meta) && hold_lets(*(const int *)argv[1] & ~kHoldMark)) {
        free_key = *(const int *)argv[1] & ~kHoldMark;
        unmarked[0] = argv[0];
        unmarked[1] = &free_key;
        unmarked[2] = argv[2];
        argv = unmarked;
    }
    if (sender && g_nsources && (!g_src_meta || meta == g_src_meta)) {  // r45: Sony's sleep sequence
        int source = source_index(sender);
        if (source >= 0) on_source_signal(source, meta, index);
    }
    if (sender && g_nfacades) {
        int facade = facade_index(sender);
        if (facade >= 0 && on_facade_signal(facade, meta, index)) return;  // held back
    }
    if (sender && g_net_keys && is_key_source(sender) && on_key(meta, index, argv)) return;  // netplayd's key
    if (!g_activate) g_activate = (ActivateFn)dlsym(RTLD_NEXT, "_ZN11QMetaObject8activateEP7QObjectPKS_iPPv");
    // Sony's own vote to PowerSave: logged (the first ones); a "paused" vote while the hook holds
    // the auto-sleep off is answered with the hold again, once it has gone through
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
    // r39: the screen's state, as Sony's Display tells it
    if (sender && sender == g_display && argv && argv[1]) {
        if (g_lcd_meta != meta) { g_lcd_index = local_signal(meta, "notifyLcdValidate(bool)"); g_lcd_meta = meta; }
        if (index == g_lcd_index) {
            int on = *(const bool *)argv[1] ? 1 : 0;
            if (on != g_screen_on) log(on ? "screen: on" : "screen: off");   // (r45)
            g_screen_on = on;
        }
    }
    g_activate(sender, meta, index, argv);
    // r39: a volume key with the screen off while the network player has the track: AppSystem's
    // filter drops it (Sony's player is not playing), so it is passed on as the filter does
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
}

// r45: Qt's message handler (see "Qt's messages"): Sony's goes behind the hook's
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

// ---- Sony's audio analyzer (r39) ---------------------------------------------------------------
// Sony's level meters and spectrum (its Digital Level Meter player screen among them) start Sony's
// AudioAnalyzerService through the wrapper in libAudioAnalyzerServiceClient.so (settings first:
// SetMode, SetCalcSamples, SetPassband, SetUpdateRate; then Start; Stop when the screen goes). The
// service runs one session for every client, shared with Patchman's pmlevel (the network player's
// level meter after Sony's sound processing).
// - While the network player has the track (Sony's player suspended by this hook), Sony's player
//   screen is never what is seen: the network player's page waits over it, or the page's picture
//   stands in it (NetHome). Its meter would only cost the sound service a copy of every packet
//   and the app its drawing, so its calls are answered without being made (2026-11-29: with Sony's
//   Digital Level Meter screen waiting under Now Playing the player grew sluggish); its Stop then
//   leaves pmlevel's session alone, and its settings do not change it.
// - Otherwise Start answers 1, "started already", when pmlevel's session runs, and the app's
//   AudioAnalyzerImpl takes that as a fatal error ("error Start.", ErrorAdmin kMid0152: "An error has
//   occurred. … restart", seen 2026-11-29). Its listener is set before Start is asked, so its meter
//   gets the running session's levels as they are: for the app, "started already" is a start.
namespace {
volatile int g_aa_skipped;  // Sony's last Start was answered without being made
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
// int AudioAnalyzerService::SetMode(mode_t), SetCalcSamples(unsigned), SetPassband(const vector&),
// SetUpdateRate(float): not made while Sony's meter is left off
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

// ---- Sony's function changes (r41) ---------------------------------------------------------------
// The app's FuncControl::setFuncTree (and its EnterInitalMode / ExitInitalMode) asks Sony's function
// manager for a new FuncMode with FuncMgrService::EnterFuncMode(const FuncMode &) (an int; the answer
// 0 when done), and only when GetCurrentFuncMode() says another; the manager then logs "FuncMode
// [UsbDac] transition is completed". The app is the only caller on the Walkman (no other binary or
// library imports it), so this sees every way into a function, however the app gets there: Home's
// tiles, a computer connecting, the function restored at start-up. FuncMode (GetName in
// libFuncMgrServiceFw.so): 0 MediaPlay, 1 UsbDac, 2 Fm, 3 DirectRec, 4 Dmr, 5 Dms, 6 Initial,
// 7 A2dpSink. The app's FunctionId to FuncMode (its QMap, FuncControlImpl): kFuncMusicPlay and
// kFuncLanguageStudy 0, kFuncUsbMusic 1, kFuncFmRadio 2, kFuncDirectRec 3, kFuncDlnaDmp 4,
// kFuncBtReceiver 7, kFuncNone 6 (not in the map). (Read from the ZX300's files.) Modes 1–5 and 7
// take the output (away_command; USB DAC and the Bluetooth receiver as owners of their own, the
// other modes as Sony's player); MediaPlay keeps it, and Initial (no function: the app's USB mass
// storage state) is left alone, as before. A mode the app finds already set when it starts (the app
// restarted inside USB DAC mode: no EnterFuncMode follows) is learnt from GetCurrentFuncMode's first
// answer. The calls are passed on unchanged; what is done around them only writes small files (no
// waiting, no Qt call: a vote it changes is cast at the main thread's next signal).
namespace {
// The app is in a function that takes the output: netplayd pauses where it is (`command`: "usbdac",
// owner "usbdac", "btrx", owner "btrx", or "away", owner "sony"), the side buttons are Sony's at once (netplayd then says
// the same), and a suspension of Sony's player by the hook ends without reqResume, as when the app
// closes the player itself: a later "restore" would reopen Sony's music player inside the other
// function.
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
            // USB DAC mode or the Bluetooth receiver ends (back to music, or Initial): Sony's
            // player's turn, nothing resumed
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
    int st = real ? real(self, mode) : 1;  // (1: what Sony's client answers without its service)
    if (g_enabled && mode) {
        char line[64];
        snprintf(line, sizeof line, "function mode %d: answer %d", m, st);
        log(line);
    }
    return st;
}
// FuncMode FuncMgrService::GetCurrentFuncMode(): the mode before the hook has seen the app enter one
extern "C" int _ZN3pst8services8funcarch7funcmgr14FuncMgrService18GetCurrentFuncModeEv(void *self) {
    typedef int (*Fn)(void *);
    static Fn real = 0;
    if (!real) real = (Fn)dlsym(RTLD_NEXT, "_ZN3pst8services8funcarch7funcmgr14FuncMgrService18GetCurrentFuncModeEv");
    int m = real ? real(self) : 9;  // (9: what Sony's client answers without its service)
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
