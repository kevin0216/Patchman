// Patchman NW-ZX300 port: Bluetooth receiver bridge ("btrx").
//
// When the Walkman is a Bluetooth receiver (A2DP sink) for a phone, Sony's
// BtPlayerService already speaks AVRCP to the phone: track title/artist/album,
// play status, play/pause/next/previous and absolute volume. Sony's player never
// shows any of it. This helper is a client of that service, exactly like the
// service's own client class (libBtPlayerService.so: BtPlayerServiceClient),
// and bridges it to Patchman's QML through two files:
//
//   /data/sony-peq/runtime/btrx.json   state, rewritten atomically on change
//   /data/sony-peq/runtime/btrx-cmd.N  one command per file (N = 0..7), from the UI:
//       play | pause | next | prev | volup | voldown | vol N (0..127) | refresh | watch
//       seek MS   (to a position: AVRCP has no seek, so fast-forward or rewind
//                  presses are sent until the phone reports a position past it)
//
// Built without any SDK on the shared base in pstapp.h (see build.sh). ABI
// facts (vtable slots, enum values) are from the device libraries; see
// docs/ZX300-PORT.md "Bluetooth receiver".
//
//   btrx            run as the bridge (started by Patchman's launcher)
//   btrx --probe    print every service event to stdout for 20 s, for testing
//   btrx --probe CMD   same, after sending one command (e.g. play)

#include "pstapp.h"

extern "C" {
// libBtPlayerService.so (client side). Member functions: first argument is `this`.
void *_ZN3pst8services28BtPlayerServiceClientFactory14CreateInstanceEv(void *factory);
int _ZN3pst8services21BtPlayerServiceClient11AddListenerEPNS0_16IBtPlayerService16IServiceListenerERKNSt3__112basic_stringIcNS5_11char_traitsIcEENS5_9allocatorIcEEEE(void *client, void *listener, const void *name);
int _ZN3pst8services21BtPlayerServiceClient24GetAvrcpConnectionStatusEv(void *client);
int _ZN3pst8services21BtPlayerServiceClient24GetAvSnkConnectionStatusEv(void *client);
int _ZN3pst8services21BtPlayerServiceClient8GetMediaERKNS0_16IBtPlayerService14BtMetadataTypeE(void *client, const int *type);
int _ZN3pst8services21BtPlayerServiceClient13GetPlayStatusEv(void *client);
int _ZN3pst8services21BtPlayerServiceClient11SendCommandERKhRKb(void *client, const uint8_t *op, const bool *pressed);
int _ZN3pst8services21BtPlayerServiceClient16SetCurrentVolumeERKh(void *client, const uint8_t *volume);
}

PM_APP_GLOBALS("btrx")

namespace {
using namespace pm;

// ---- constants -----------------------------------------------------------

const char *const kDir = "/data/sony-peq/runtime";
const char *const kState = "/data/sony-peq/runtime/btrx.json";
const char *const kCommandPrefix = "btrx-cmd";
const char *const kLock = "/data/sony-peq/runtime/btrx.lock";

// AVRCP pass-through operation IDs (libBtCompIf.so maps AvrcpButton to these).
const uint8_t OP_VOL_UP = 0x41, OP_VOL_DOWN = 0x42, OP_PLAY = 0x44, OP_PAUSE = 0x46, OP_REWIND = 0x48, OP_FAST_FORWARD = 0x49,
              OP_NEXT = 0x4b, OP_PREV = 0x4c;
// IBtPlayerService::BtMetadataType: 0 title, 1 artist, 2 album (AVRCP attributes 1, 2, 3).
const int MEDIA_TITLE = 0, MEDIA_ARTIST = 1, MEDIA_ALBUM = 2;

// ---- state ---------------------------------------------------------------

struct State {
    int avrcp;          // GetAvrcpConnectionStatus / OnNotifyAvrcpConnectionStatus
    int avsnk;          // A2DP sink status
    int play;           // AVRCP play status: 0 stopped, 1 playing, 2 paused, 3/4 seeking
    uint32_t length;    // ms, from the phone
    uint32_t position;  // ms, from the phone
    int64_t positionAt; // monotonic ms when position was received
    int volume;         // 0..127 absolute volume from the phone, -1 unknown
    bool absVolume;     // phone registered for absolute volume
    uint32_t track;     // incremented on every track change
    char title[256], artist[256], album[256];
};

uint32_t g_lock[8];             // pthread_mutex_t (24 bytes), zero = PTHREAD_MUTEX_INITIALIZER
State g_state;
uint32_t g_written = 0xffffffff; // checksum of the last state written
volatile int g_wantMedia = 0, g_wantStatus = 0;
bool g_probe = false;
void *g_client = nullptr;
int64_t g_watchUntil = 0;

// A seek in progress. Most phones move by a fixed step per fast-forward or
// rewind press (often 10-15 s), so one press is sent per step, each followed
// by a play-status request, until the reported position passes the target.
struct Seek {
    bool active;
    uint32_t target;      // ms
    int direction;        // +1 fast forward, -1 rewind
    int presses, stalled;
    int64_t lastPosition; // ms, as reported after the previous press (-1 none)
    int64_t nextAt, until;
    bool holding;         // fallback: the key held down (some apps only react to holding)
    int64_t holdSince, holdStart;
};
Seek g_seek;
int64_t g_seekRefusedUntil = 0;   // the phone ignored the last seek: the UI says so for a few seconds

// Service events: all of them with --probe; the bridge logs only the first 64
// (start-up diagnostics), so its log stays small during long listening.
int g_events = 0;
void say(const char *fmt, ...) {
    if (!g_probe && g_events >= 64) return;
    g_events++;
    va_list ap;
    va_start(ap, fmt);
    vlog(g_probe ? 1 : 2, fmt, ap);
    va_end(ap);
}
// Start-up, commands and failures: always (stderr, the launcher's btrx.log).
void note(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vlog(g_probe ? 1 : 2, fmt, ap);
    va_end(ap);
}

// ---- JSON state file ------------------------------------------------------

void writeState(bool force) {
    char body[1400];
    pthread_mutex_lock(g_lock);
    State s = g_state;
    pthread_mutex_unlock(g_lock);
    int64_t now = nowMs();
    uint32_t pos = s.position;
    if (s.play == 1 && s.positionAt) pos += (uint32_t)(now - s.positionAt); // phone does not push position
    int n = snprintf(body, sizeof body,
                     "{\"version\":1,\"avrcp\":%d,\"avsnk\":%d,\"play\":%d,\"length\":%u,\"position\":%u,"
                     "\"volume\":%d,\"absVolume\":%s,\"track\":%u,\"seeking\":%s,\"seekRefused\":%s,\"title\":",
                     s.avrcp, s.avsnk, s.play, s.length, pos, s.volume, s.absVolume ? "true" : "false", s.track,
                     g_seek.active ? "true" : "false", now < g_seekRefusedUntil ? "true" : "false");
    n += jsonString(body + n, sizeof body - n, s.title);
    n += snprintf(body + n, sizeof body - n, ",\"artist\":");
    n += jsonString(body + n, sizeof body - n, s.artist);
    n += snprintf(body + n, sizeof body - n, ",\"album\":");
    n += jsonString(body + n, sizeof body - n, s.album);
    n += snprintf(body + n, sizeof body - n, "}\n");
    uint32_t sum = 2166136261u;
    for (int i = 0; i < n; i++) sum = (sum ^ (uint8_t)body[i]) * 16777619u;
    if (!force && sum == g_written) return;
    g_written = sum;
    writeAtomic(kState, body, n);
}

// ---- listener (IBtPlayerService::IServiceListener) ------------------------
//
// Sony's BtPlayerServiceListenerProxy calls these through the vtable on its IPC
// thread, each argument by const reference (a pointer here). Slot order from
// the proxy's dispatch code: 0/1 destructors, then 2..18 as below.

struct Listener { void **vptr; };

void lDestroy(Listener *) {}
void lAvSnk(Listener *, const int *status) {
    say("event: AvSnkConnectionStatus %d", *status);
    pthread_mutex_lock(g_lock); g_state.avsnk = *status; pthread_mutex_unlock(g_lock);
    g_wantStatus = 1; wake();
}
void lAvrcp(Listener *, const int *status) {
    say("event: AvrcpConnectionStatus %d", *status);
    pthread_mutex_lock(g_lock);
    g_state.avrcp = *status;
    if (*status != 2) {
        g_state.play = 0; g_state.title[0] = g_state.artist[0] = g_state.album[0] = 0;
        g_state.length = g_state.position = 0; g_state.positionAt = 0;
    }
    pthread_mutex_unlock(g_lock);
    g_wantMedia = g_wantStatus = 1; wake();
}
void lConnectInfo(Listener *) { say("event: ConnectInformation"); }
void lMedia(Listener *, const int *type, const void *value) {
    char text[256];
    copyString(value, text, sizeof text);
    say("event: ReceiveMedia type=%d \"%s\"", *type, text);
    pthread_mutex_lock(g_lock);
    char *dst = *type == MEDIA_TITLE ? g_state.title : *type == MEDIA_ARTIST ? g_state.artist : *type == MEDIA_ALBUM ? g_state.album : nullptr;
    if (dst) memcpy(dst, text, strlen(text) + 1);
    pthread_mutex_unlock(g_lock);
    wake();
}
void lPlayStatus(Listener *, const int *status, const uint32_t *a, const uint32_t *b) {
    say("event: PlayStatus status=%d a=%u b=%u", *status, *a, *b);
    pthread_mutex_lock(g_lock);
    g_state.play = *status;
    g_state.length = *a;     // AVRCP GetPlayStatus reply: song length, then position (ms)
    g_state.position = *b;
    g_state.positionAt = nowMs();
    pthread_mutex_unlock(g_lock);
    wake();
}
void lTrack(Listener *, const void *value) {
    char text[64];
    copyString(value, text, sizeof text);
    say("event: TrackNumber \"%s\"", text);
    pthread_mutex_lock(g_lock); g_state.track++; pthread_mutex_unlock(g_lock);
    g_wantMedia = g_wantStatus = 1; wake();
}
void lVolumeDown(Listener *) { say("event: VolumeDown"); }
void lVolumeUp(Listener *) { say("event: VolumeUp"); }
void lChangeVolume(Listener *, const uint8_t *volume) {
    say("event: ChangeVolume %u", *volume);
    pthread_mutex_lock(g_lock); g_state.volume = *volume; pthread_mutex_unlock(g_lock);
    wake();
}
void lRemoteVersion(Listener *) { say("event: RemoteVersion"); }
void lSoundStatus(Listener *) { say("event: SoundStatus"); }
void lBitrate(Listener *) { say("event: Bitrate"); }
void lError(Listener *) { say("event: Error"); }
void lAudioSetting(Listener *) { say("event: AudioSetting"); }
void lMediaComplete(Listener *) { say("event: ReceiveMediaComplete"); wake(); }
void lAudioState(Listener *, const int *state) {
    say("event: AudioState %d", *state);
    g_wantStatus = 1; wake();
}
void lAbsVolume(Listener *) {
    say("event: RegisterForAbsVolume");
    pthread_mutex_lock(g_lock); g_state.absVolume = true; pthread_mutex_unlock(g_lock);
    wake();
}

// Itanium layout: offset-to-top, RTTI (none), then the virtual functions.
void *g_vtable[2 + 19] = {
    nullptr, nullptr,
    (void *)lDestroy, (void *)lDestroy, (void *)lAvSnk, (void *)lAvrcp, (void *)lConnectInfo,
    (void *)lMedia, (void *)lPlayStatus, (void *)lTrack, (void *)lVolumeDown, (void *)lVolumeUp,
    (void *)lChangeVolume, (void *)lRemoteVersion, (void *)lSoundStatus, (void *)lBitrate,
    (void *)lError, (void *)lAudioSetting, (void *)lMediaComplete, (void *)lAudioState, (void *)lAbsVolume,
};
Listener g_listener = {g_vtable + 2};

// ---- requests to the service (main thread only) ---------------------------

void requestMedia() {
    for (int type = MEDIA_TITLE; type <= MEDIA_ALBUM; type++) {
        int rc = _ZN3pst8services21BtPlayerServiceClient8GetMediaERKNS0_16IBtPlayerService14BtMetadataTypeE(g_client, &type);
        if (g_probe) say("GetMedia(%d) -> %d (error %d)", type, rc, lastError());
    }
}
void requestStatus() {
    int rc = _ZN3pst8services21BtPlayerServiceClient13GetPlayStatusEv(g_client);
    if (g_probe) say("GetPlayStatus -> %d (error %d)", rc, lastError());
}
void press(uint8_t op) {
    bool down = true, up = false;
    int a = _ZN3pst8services21BtPlayerServiceClient11SendCommandERKhRKb(g_client, &op, &down);
    int b = _ZN3pst8services21BtPlayerServiceClient11SendCommandERKhRKb(g_client, &op, &up);
    note("SendCommand 0x%02x -> %d/%d", op, a, b);
}
void setVolume(int v) {
    if (v < 0) v = 0;
    if (v > 127) v = 127;
    uint8_t vol = (uint8_t)v;
    int rc = _ZN3pst8services21BtPlayerServiceClient16SetCurrentVolumeERKh(g_client, &vol);
    note("SetCurrentVolume %d -> %d", v, rc);
    pthread_mutex_lock(g_lock); g_state.volume = v; pthread_mutex_unlock(g_lock);
}
int currentVolume() {
    pthread_mutex_lock(g_lock);
    int v = g_state.volume;
    pthread_mutex_unlock(g_lock);
    return v;
}

// Current position (ms), with play time since the phone's last report.
int64_t currentPosition(uint32_t *length) {
    pthread_mutex_lock(g_lock);
    State s = g_state;
    pthread_mutex_unlock(g_lock);
    int64_t pos = s.position;
    if (s.play == 1 && s.positionAt) pos += nowMs() - s.positionAt;
    if (length) *length = s.length;
    return pos;
}
void startSeek(int64_t target) {
    uint32_t length;
    int64_t pos = currentPosition(&length);
    if (!length || target < 0) return;
    if (target > (int64_t)length) target = length;
    int64_t diff = target - pos;
    if (diff > -1500 && diff < 1500) return;
    g_seek.active = true;
    g_seek.target = (uint32_t)target;
    g_seek.direction = diff > 0 ? 1 : -1;
    g_seek.presses = g_seek.stalled = 0;
    g_seek.lastPosition = -1;
    g_seek.nextAt = nowMs();
    g_seek.until = nowMs() + 20000;
    g_seek.holding = false;
    note("seek %lld -> %u ms", (long long)pos, g_seek.target);
}
void seekKey(bool down) {
    uint8_t op = g_seek.direction > 0 ? OP_FAST_FORWARD : OP_REWIND;
    _ZN3pst8services21BtPlayerServiceClient11SendCommandERKhRKb(g_client, &op, &down);
}
void endSeek(int64_t pos, const char *why) {
    if (g_seek.holding) seekKey(false);
    if (!strcmp(why, " (the phone did not move)")) g_seekRefusedUntil = nowMs() + 6000;
    note("seek done at %lld ms after %d presses%s%s", (long long)pos, g_seek.presses, g_seek.holding ? " and a hold" : "", why);
    g_seek.active = g_seek.holding = false;
}
// One step: stop if the target is reached, else press once more. If three
// presses do not move the phone, hold the key instead until the target is
// passed; if holding does not move it within 3 s either, give up.
void stepSeek() {
    int64_t now = nowMs();
    if (!g_seek.active || now < g_seek.nextAt) return;
    int64_t pos = currentPosition(nullptr);
    int64_t left = (int64_t)g_seek.target - pos;
    bool passed = g_seek.direction > 0 ? left <= 1000 : left >= -1000;
    if (passed) { endSeek(pos, ""); return; }
    if (now > g_seek.until) { endSeek(pos, " (time limit)"); return; }
    if (g_seek.holding) {
        int64_t moved = (pos - g_seek.holdStart) * g_seek.direction;
        if (now - g_seek.holdSince > 3000 && moved < 3000) { endSeek(pos, " (the phone did not move)"); return; }
        requestStatus();
        g_seek.nextAt = now + 250;
        return;
    }
    if (g_seek.lastPosition >= 0) {
        int64_t moved = (pos - g_seek.lastPosition) * g_seek.direction;
        g_seek.stalled = moved < 2000 ? g_seek.stalled + 1 : 0;   // ~0.4 s of playing is not a step
    }
    if (g_seek.stalled >= 3 || g_seek.presses >= 60) {
        note("seek: presses do not move the phone; holding the key");
        g_seek.holding = true;
        g_seek.holdSince = now;
        g_seek.holdStart = pos;
        seekKey(true);
        requestStatus();
        g_seek.nextAt = now + 250;
        return;
    }
    g_seek.lastPosition = pos;
    seekKey(true);
    seekKey(false);
    g_seek.presses++;
    requestStatus();
    g_seek.nextAt = now + 400;
}

void command(const char *cmd) {
    if (strcmp(cmd, "watch")) note("command: %s", cmd);
    if (!strcmp(cmd, "play")) press(OP_PLAY);
    else if (!strcmp(cmd, "pause")) press(OP_PAUSE);
    else if (!strcmp(cmd, "next")) press(OP_NEXT);
    else if (!strcmp(cmd, "prev")) press(OP_PREV);
    // Phone volume: absolute volume when the phone registered for it (the phone
    // then follows the level we report); otherwise the AVRCP volume keys.
    else if (!strcmp(cmd, "volup") || !strcmp(cmd, "voldown")) {
        bool upKey = cmd[3] == 'u';
        int v = currentVolume();
        pthread_mutex_lock(g_lock);
        bool abs = g_state.absVolume;
        pthread_mutex_unlock(g_lock);
        if (abs && v >= 0) setVolume(v + (upKey ? 8 : -8));
        else press(upKey ? OP_VOL_UP : OP_VOL_DOWN);
    } else if (!strncmp(cmd, "vol ", 4)) setVolume(atoi(cmd + 4));
    else if (!strncmp(cmd, "seek ", 5)) { g_watchUntil = nowMs() + 12000; startSeek(atoi(cmd + 5)); }
    else if (!strcmp(cmd, "refresh")) { requestMedia(); requestStatus(); }
    else if (!strcmp(cmd, "watch")) { g_watchUntil = nowMs() + 12000; requestStatus(); }
    if (!strcmp(cmd, "play") || !strcmp(cmd, "pause") || !strcmp(cmd, "next") || !strcmp(cmd, "prev"))
        g_wantStatus = 1;
}

void readCommand(const char *name) {
    char path[128], buf[64];
    if (strncmp(name, kCommandPrefix, strlen(kCommandPrefix)) || strlen(name) > 40) return;
    snprintf(path, sizeof path, "%s/%s", kDir, name);
    int fd = open(path, O_CLOEXEC);
    if (fd < 0) return;
    int n = read(fd, buf, sizeof buf - 1);
    close(fd);
    unlink(path);
    if (n <= 0) return;
    buf[n] = 0;
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r' || buf[n - 1] == ' ')) buf[--n] = 0;
    if (n) command(buf);
}

// ---- main ------------------------------------------------------------------

int run(int argc, char **argv) {
    g_probe = argc > 1 && !strcmp(argv[1], "--probe");
    // One bridge per boot: the launcher starts one with every player start.
    if (!g_probe) {
        int lock = open(kLock, O_WRONLY | O_CREAT | O_CLOEXEC, 0666);
        if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB) < 0) { note("already running"); return 0; }
    }
    memset(&g_state, 0, sizeof g_state);
    g_state.volume = -1;

    // Start Sony's framework as an application, like the player does.
    int started = startFramework();
    if (started != 0) { note("framework start failed (%d)", started); return 1; }

    char factory[4] = {0};
    g_client = _ZN3pst8services28BtPlayerServiceClientFactory14CreateInstanceEv(factory);
    if (!g_client) { note("no BtPlayerService client"); _exit(1); }
    // Listener name as a short libc++ string (up to 10 characters).
    uint8_t name[12] = {0};
    const char *id = "pm-btrx";
    name[0] = (uint8_t)(strlen(id) << 1);
    memcpy(name + 1, id, strlen(id));
    int rc = _ZN3pst8services21BtPlayerServiceClient11AddListenerEPNS0_16IBtPlayerService16IServiceListenerERKNSt3__112basic_stringIcNS5_11char_traitsIcEENS5_9allocatorIcEEEE(g_client, &g_listener, name);
    int avrcp = _ZN3pst8services21BtPlayerServiceClient24GetAvrcpConnectionStatusEv(g_client);
    int avrcpError = lastError();
    int avsnk = _ZN3pst8services21BtPlayerServiceClient24GetAvSnkConnectionStatusEv(g_client);
    int avsnkError = lastError();
    note("started: AddListener -> %d, AVRCP status %d (error %d), A2DP sink status %d (error %d)",
         rc, avrcp, avrcpError, avsnk, avsnkError);
    pthread_mutex_lock(g_lock); g_state.avrcp = avrcp; g_state.avsnk = avsnk; pthread_mutex_unlock(g_lock);
    requestMedia();
    requestStatus();

    if (g_probe) {
        // The command runs once the phone has answered (a seek needs the track length).
        const char *pending = argc > 2 ? argv[2] : nullptr;
        int64_t commandAt = nowMs() + 3000;
        int64_t end = nowMs() + 20000;
        while (nowMs() < end || g_seek.active) {      // a seek ("--probe 'seek MS'") runs to its end
            pollfd_t p = {g_wake[0], POLLIN, 0};
            poll(&p, 1, g_seek.active ? 100 : 500);
            drainWake();
            pump();
            if (g_wantMedia) { g_wantMedia = 0; requestMedia(); }
            if (g_wantStatus) { g_wantStatus = 0; requestStatus(); }
            if (pending) {
                pthread_mutex_lock(g_lock);
                bool answered = g_state.length > 0;
                pthread_mutex_unlock(g_lock);
                if (answered || nowMs() > commandAt) { command(pending); pending = nullptr; }
            }
            stepSeek();
        }
        writeState(true);
        note("probe finished; state in %s", kState);
        // Leave without static destructors: Sony's framework is still running
        // its threads, and tearing it down aborts.
        _exit(0);
    }

    int in = inotify_init1(O_NONBLOCK | O_CLOEXEC);
    if (in >= 0) inotify_add_watch(in, kDir, IN_CLOSE_WRITE | IN_MOVED_TO);
    writeState(true);
    int64_t nextStatus = 0;
    for (;;) {
        pthread_mutex_lock(g_lock);
        bool connected = g_state.avrcp == 2, playing = g_state.play == 1;
        pthread_mutex_unlock(g_lock);
        int64_t now = nowMs();
        // Position is not pushed by AVRCP: ask once a second only while the
        // receiver panel is on screen (it sends "watch") and music plays.
        bool watching = connected && playing && now < g_watchUntil;
        int timeout = -1;
        if (watching) timeout = nextStatus > now ? (int)(nextStatus - now) : 0;
        if (g_seek.active && !connected) endSeek(0, " (disconnected)");
        if (g_seek.active) {
            int wait = g_seek.nextAt > now ? (int)(g_seek.nextAt - now) : 0;
            if (timeout < 0 || wait < timeout) timeout = wait;
        }
        pollfd_t p[2] = {{g_wake[0], POLLIN, 0}, {in, POLLIN, 0}};
        poll(p, 2, timeout);
        char drain[512];
        if (p[0].revents) while (read(g_wake[0], drain, sizeof drain) > 0) {}
        pump();
        if (in >= 0 && p[1].revents) {
            int n;
            while ((n = read(in, drain, sizeof drain)) > 0) {
                for (int off = 0; off + (int)sizeof(inotify_event_t) <= n;) {
                    inotify_event_t *e = (inotify_event_t *)(drain + off);
                    if (e->len) readCommand(e->name);
                    off += sizeof(inotify_event_t) + e->len;
                }
            }
        }
        if (g_wantMedia) { g_wantMedia = 0; requestMedia(); }
        stepSeek();
        now = nowMs();
        if (g_wantStatus || (watching && now >= nextStatus)) {
            g_wantStatus = 0;
            requestStatus();
            nextStatus = now + 1000;
        }
        writeState(false);
    }
}

} // namespace

extern "C" int main(int argc, char **argv, char **) { return run(argc, argv); }

PM_APP_START
