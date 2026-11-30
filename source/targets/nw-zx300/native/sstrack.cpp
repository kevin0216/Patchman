// Play raw PCM from stdin as a Sony "music" track

// Every exit path deletes the track (an undeleted one blocks music)
#include "pstapp.h"

extern "C" {
typedef void (*sighandler_t)(int);
sighandler_t signal(int, sighandler_t);
int getpid();
int kill(int, int);


// libSoundService.so
void *_ZN3pst8services5sound12SoundServiceC1Ev(void *self);
// CreateTrack returns unique_ptr<AudioTrack> via the hidden result pointer
void _ZN3pst8services5sound12SoundService11CreateTrackENS1_9TrackTypeERKNS1_10TrackParamEPNS1_3ErrERKNSt3__16vectorINS9_12basic_stringIcNS9_11char_traitsIcEENS9_9allocatorIcEEEENSE_ISG_EEEE(
    void **track, void *self, int type, const void *param, int *err, const void *strings);
}

PM_APP_GLOBALS("sstrack")
PM_APP_START

using namespace pm;

namespace {

const int SIGHUP = 1, SIGINT = 2, SIGILL = 4, SIGABRT = 6, SIGBUS = 7, SIGFPE = 8, SIGUSR1 = 10, SIGSEGV = 11,
          SIGPIPE = 13, SIGTERM = 15;
sighandler_t const SIG_DFL = (sighandler_t)0, SIG_IGN = (sighandler_t)1;

// AudioTrack virtual functions (offsets from the vtable pointer)
const int kDelete = 0x04, kInit = 0x08, kGetEnvironment = 0x0c, kStart = 0x10, kWrite = 0x14,
          kDrop = 0x2c, kStop = 0x30;
struct TrackBuffer { const void *data; unsigned size; };

void *g_track = nullptr;
volatile int g_stop = 0;
volatile int g_down = 0;

void *slot(void *track, int offset) {
    void *const *vtable = *(void *const *const *)track;
    return vtable[offset / 4];
}
int call0(void *track, int offset) { return ((int (*)(void *))slot(track, offset))(track); }

void log(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vlog(2, fmt, ap);
    va_end(ap);
}

// Drop, stop and delete one track (half-made too)
void deleteTrack(void *t) {
    call0(t, kDrop);
    call0(t, kStop);
    ((void (*)(void *))slot(t, kDelete))(t);
}


// Drop the queue, stop, delete (track free again for any player)
void teardown() {
    if (g_down) return;
    g_down = 1;
    void *t = g_track;
    g_track = nullptr;
    if (t) deleteTrack(t);
}

void onStop(int) {
    g_stop = 1;
    wake();
}
// SIGUSR1 = flush on skip or seek (drop the pipe and the track queue)
volatile int g_flush = 0;
void onFlush(int) {
    g_flush = 1;
    wake();
}
void onCrash(int sig) {
    teardown();
    signal(sig, SIG_DFL);
    kill(getpid(), sig);
    _exit(128 + sig);
}

bool knownRate(int r) {
    return r == 44100 || r == 48000 || r == 88200 || r == 96000 || r == 176400 || r == 192000;
}

int run(int argc, char **argv) {
    if (argc < 2) { log("usage: sstrack RATE [BITS [CHANNELS]] < pcm"); return 64; }
    int rate = atoi(argv[1]);
    int bits = argc > 2 ? atoi(argv[2]) : 16;
    int channels = argc > 3 ? atoi(argv[3]) : 2;
    if (!knownRate(rate) || (bits != 16 && bits != 24 && bits != 32) || (channels != 1 && channels != 2)) {
        log("unsupported format %d Hz, %d bit, %d channels", rate, bits, channels);
        return 64;
    }
    int bytes = bits == 16 ? 2 : bits == 24 ? 3 : 4;
    int frame = bytes * channels;

    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, onStop);
    signal(SIGINT, onStop);
    signal(SIGHUP, onStop);
    signal(SIGUSR1, onFlush);
    signal(SIGSEGV, onCrash);
    signal(SIGBUS, onCrash);
    signal(SIGILL, onCrash);
    signal(SIGFPE, onCrash);
    signal(SIGABRT, onCrash);

    if (startFramework() != 0) log("framework: start answered %d", lastError());

    // SoundService: 32 bytes (constructor zeroes 0x00-0x17, sets 0x18, 0x1c)
    void *service = _Znwj(64);
    memset(service, 0, 64);
    _ZN3pst8services5sound12SoundServiceC1Ev(service);

    // TrackParam: 0x64 bytes, filled like AudioInPlayerExhal::MakeTrackParam
    uint32_t param[0x64 / 4];
    memset(param, 0, sizeof param);
    param[0x00 / 4] = (uint32_t)rate;
    param[0x04 / 4] = (uint32_t)bits;
    param[0x08 / 4] = (uint32_t)channels;
    param[0x0c / 4] = 2;
    param[0x28 / 4] = 1;
    param[0x2c / 4] = (uint32_t)bytes;
    param[0x30 / 4] = 1;
    param[0x34 / 4] = 1;
    param[0x38 / 4] = 3;
    uint32_t noStrings[3] = {0, 0, 0}; // empty std::vector<std::string>
    int err = 0;
    void *track = nullptr;
    _ZN3pst8services5sound12SoundService11CreateTrackENS1_9TrackTypeERKNS1_10TrackParamEPNS1_3ErrERKNSt3__16vectorINS9_12basic_stringIcNS9_11char_traitsIcEENS9_9allocatorIcEEEENSE_ISG_EEEE(
        &track, service, 0, param, &err, noStrings);
    if (!track || err != 0) {
        log("refused: CreateTrack err %d, track %s", err, track ? "made" : "none");
        if (track) deleteTrack(track);
        return 2;
    }
    g_track = track;
    int r = call0(track, kInit);
    if (r != 0) { log("Init answered %d", r); teardown(); return 3; }
    uint32_t env[32];
    memset(env, 0, sizeof env);
    r = ((int (*)(const void *, void *))slot(track, kGetEnvironment))(track, env);
    // period in bytes, written one at a time
    unsigned period = 8192u * (unsigned)frame / 4u;
    if (rate > 48000) period *= (unsigned)(rate / 44100);
    log("environment %d: %u %u %u %u %u %u %u %u", r, env[0], env[1], env[2], env[3], env[4], env[5], env[6], env[7]);
    r = call0(track, kStart);
    if (r != 0) { log("Start answered %d", r); teardown(); return 3; }
    dprintf(1, "ready\n");

    uint8_t *buf = (uint8_t *)malloc(period);
    unsigned have = 0;
    bool eof = false;
    int code = 0;
    while (!g_stop && !eof) {
        pollfd_t p[2] = {{0, POLLIN, 0}, {g_wake[0], POLLIN, 0}};
        int n = poll(p, g_wake[0] >= 0 ? 2 : 1, 1000);
        if (n < 0) continue;
        if (g_wake[0] >= 0 && p[1].revents) { drainWake(); pump(); }
        if (g_flush) {
            g_flush = 0;
            // Pipe holds the old song, read it away without waiting
            for (;;) {
                pollfd_t q = {0, POLLIN, 0};
                if (poll(&q, 1, 0) <= 0 || !q.revents) break;
                int got = read(0, buf, period);
                if (got <= 0) { eof = true; break; }
            }
            have = 0;
            int dropped = call0(track, kDrop);
            int started = call0(track, kStart);
            dprintf(1, "flushed %d %d\n", dropped, started);
            continue;
        }
        if (!p[0].revents) continue;
        int got = read(0, buf + have, period - have);
        if (got <= 0) { eof = true; got = 0; }
        have += (unsigned)got;
        bool full = have == period;
        if (!full && !(eof && have > 0)) continue;
        unsigned whole = have - have % (unsigned)frame;
        unsigned at = 0;
        while (at < whole && !g_stop) {
            TrackBuffer b = {buf + at, whole - at};
            unsigned written = 0;
            r = ((int (*)(void *, const TrackBuffer *, unsigned *))slot(track, kWrite))(track, &b, &written);
            if (r != 0) { log("Write answered %d", r); code = 4; g_stop = 1; break; }
            static bool noted = false;
            if (!written && !noted) { noted = true; log("Write took %u bytes and reported 0", whole - at); }
            at += written ? written : whole - at;
        }
        have = 0;
    }
    teardown();
    return code;
}

} // namespace

// Ends with _exit (a normal exit crashes in Sony's threads)
extern "C" int main(int argc, char **argv, char **) {
    _exit(run(argc, argv));
    return 0;
}
