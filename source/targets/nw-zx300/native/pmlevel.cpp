// L/R peaks and spectrum after Sony's processing, for the net meter
#include "pstapp.h"

extern "C" {
typedef void (*sighandler_t)(int);
sighandler_t signal(int, sighandler_t);
double log10(double);
int mkfifo(const char *, unsigned);
// libAudioAnalyzerServiceClient.so
void *_ZN3pst8services20audioanalyzerservice20AudioAnalyzerService11GetInstanceEv();
double ceil(double);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService7SetModeENS1_6mode_tE(void *self, int mode);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService13SetUpdateRateEf(void *self, float hz);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService5StartEPNS1_14IEventListenerE(void *self, void *listener);
void _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService4StopEv(void *self);
// spectrum set-up
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService14SetCalcSamplesEj(void *self, unsigned samples);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService11SetPassbandERKNSt3__16vectorINS1_8PassbandENS3_9allocatorIS5_EEEE(void *self, const void *bands);
}

PM_APP_GLOBALS("pmlevel")
PM_APP_START

using namespace pm;

namespace {

const int O_RDWR = 02;
const int kModeLevel = 0;            // mode_t: 0 level, 1 spectrum
const int kModeSpectrum = 1;
const float kRate = 20.0f;           // a peak per 50 ms
const int kLevelMs = 50, kSpectrumMs = 25;   // shortest time between two writes
// Sony player's spectrum settings
const float kSpectrumRate = 30.0f;
const unsigned kSpectrumSamples = 2048;
const int kBands = 12;
struct Passband { uint32_t fc; float qf; };
const Passband kPassbands[kBands] = {
    {50, 400}, {100, 400}, {160, 400}, {250, 400}, {500, 400}, {750, 400},
    {1000, 400}, {2000, 400}, {4000, 400}, {8000, 400}, {16000, 400}, {28000, 300},
};
struct PassbandVec { const Passband *begin, *end, *cap; };
char g_cmd[200], g_level[200], g_lock[200], g_spectrum[200];

void log(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vlog(2, fmt, ap);
    va_end(ap);
}

// ================================================================================================= //
//   Listener (IEventListener)
struct IntVec { const int32_t *begin, *end, *cap; };
struct Listener { void *const *vptr; };
int32_t g_peak[2] = {-1, -1};        // highest since the last write (-1 nothing new)
// when each kind last came (watchdog counts only the kind asked for)
int64_t g_lastLevel, g_lastSpectrum;

void lDestroy(Listener *) {}
void lLevel(Listener *, const IntVec *v) {
    if (v->end - v->begin < 2) return;
    for (int c = 0; c < 2; c++) if (v->begin[c] > g_peak[c]) g_peak[c] = v->begin[c];
    g_lastLevel = nowMs();
}
// each band's highest since the last write (-1 nothing new)
int32_t g_band[kBands];
bool g_bandNew;
void lSpectrum(Listener *, const IntVec *v) {
    int n = (int)(v->end - v->begin);
    if (n > kBands) n = kBands;
    for (int b = 0; b < n; b++) if (v->begin[b] > g_band[b]) g_band[b] = v->begin[b];
    g_bandNew = n > 0;
    g_lastSpectrum = nowMs();
}
// Itanium layout: offset to top, RTTI, virtual functions
void *const g_vtable[2 + 4] = {nullptr, nullptr, (void *)lDestroy, (void *)lDestroy, (void *)lLevel, (void *)lSpectrum};
Listener g_listener = {g_vtable + 2};

// tenths of a dB (dBFS of the peak), -1000 for silence
int tenths(int32_t amp) {
    if (amp <= 0) return -1000;
    double db = 20.0 * log10((double)amp / 2147483647.0);
    if (db < -100.0) return -1000;
    if (db > 0.0) db = 0.0;
    return (int)(db * 10.0 - 0.5);
}
void writeLevels(int l, int r) {
    char text[32];
    int al = l < 0 ? -l : l, ar = r < 0 ? -r : r;
    int n = snprintf(text, sizeof text, "%s%d.%d %s%d.%d\n", l < 0 ? "-" : "", al / 10, al % 10, r < 0 ? "-" : "", ar / 10, ar % 10);
    writeAtomic(g_level, text, n);
}
// band amplitude like Sony's player, -81 for nothing
int bandDb(int32_t amp) {
    int a = amp >> 16;
    if (a < 1) return -81;
    int db = (int)ceil(20.0 * log10((double)a / 32767.0));
    return db <= -81 ? -81 : db;
}
uint32_t g_seq;
void writeSpectrum() {
    char text[16 + kBands * 5];
    int n = snprintf(text, sizeof text, "%u", (unsigned)++g_seq);
    for (int b = 0; b < kBands; b++) n += snprintf(text + n, sizeof text - n, " %d", g_band[b] < 0 ? -81 : bandDb(g_band[b]));
    n += snprintf(text + n, sizeof text - n, "\n");
    writeAtomic(g_spectrum, text, n);
    for (int b = 0; b < kBands; b++) g_band[b] = -1;
    g_bandNew = false;
}

void *g_aa;                          // wrapper (process singleton)
int g_mode;                          // 0 nothing, 1 levels, 2 spectrum
bool g_ours, g_writing;              // our session, output file exists
int64_t g_startedAt;

int g_lastStart = -2;
int callStart() { return _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService5StartEPNS1_14IEventListenerE(g_aa, &g_listener); }
// ================================================================================================= //
//   Session
// Never call Terminate (the analyzer daemon asserts)
void start() {
    int st = callStart();
    bool took = false;
    if (st == 1 && !g_ours) {
        _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService4StopEv(g_aa);
        st = callStart();
        took = true;
    }
    if (st == 0) {
        g_ours = true;
        if (g_mode == 2) {
            // same as Sony's spectrum screen
            PassbandVec bands = {kPassbands, kPassbands + kBands, kPassbands + kBands};
            _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService7SetModeENS1_6mode_tE(g_aa, kModeSpectrum);
            _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService14SetCalcSamplesEj(g_aa, kSpectrumSamples);
            _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService11SetPassbandERKNSt3__16vectorINS1_8PassbandENS3_9allocatorIS5_EEEE(g_aa, &bands);
            _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService13SetUpdateRateEf(g_aa, kSpectrumRate);
        } else {
            _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService7SetModeENS1_6mode_tE(g_aa, kModeLevel);
            _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService13SetUpdateRateEf(g_aa, kRate);
        }
    } else if (st != 1) {
        g_ours = false;
    }
    g_startedAt = nowMs();
    if (st != g_lastStart || took) log("start: %d%s%s%s", st, g_ours ? " (ours)" : "", took ? ", taken over" : "", g_mode == 2 ? ", spectrum" : "");
    g_lastStart = st;
}
void stop() {
    if (g_ours) _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService4StopEv(g_aa);
    g_ours = false;
}
// No levels to give, so the meter falls back to netplayd's own
void retire() {
    if (g_writing) { unlink(g_level); unlink(g_spectrum); }
    g_writing = false;
    g_peak[0] = g_peak[1] = -1;
    for (int b = 0; b < kBands; b++) g_band[b] = -1;
    g_bandNew = false;
}

int run(const char *dir) {
    // survive shell exit and a gone reader
    signal(1 /* SIGHUP */, (sighandler_t)1 /* SIG_IGN */);
    signal(13 /* SIGPIPE */, (sighandler_t)1);
    snprintf(g_cmd, sizeof g_cmd, "%s/level-cmd", dir);
    snprintf(g_level, sizeof g_level, "%s/level-dsp", dir);
    snprintf(g_lock, sizeof g_lock, "%s/pmlevel.lock", dir);
    snprintf(g_spectrum, sizeof g_spectrum, "%s/spectrum-dsp", dir);
    int lock = open(g_lock, O_WRONLY | O_CREAT | O_CLOEXEC, 0666);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB) < 0) return 0;     // one per boot
    unlink(g_level);
    unlink(g_spectrum);
    g_seq = (uint32_t)nowMs();                  // differs from a last run's frame numbers
    for (int b = 0; b < kBands; b++) g_band[b] = -1;
    mkfifo(g_cmd, 0666);
    // read-write, so the FIFO never ends when netplayd closes it
    int cmd = open(g_cmd, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (cmd < 0) { log("cannot open %s", g_cmd); return 1; }
    if (startFramework() != 0) { log("framework did not start"); return 1; }
    // Stay from here on (our exit would stop results for every client)
    g_aa = _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService11GetInstanceEv();
    if (!g_aa) { log("no AudioAnalyzerService"); }
    log("ready");
    int64_t lastWrite = 0;
    for (;;) {
        // Nothing to measure: until a command; otherwise until the next write or check
        int wait = -1;
        if (g_mode) {
            bool ready = g_mode == 2 ? g_bandNew : g_peak[0] >= 0;
            int64_t left = lastWrite + (g_mode == 2 ? kSpectrumMs : kLevelMs) - nowMs();
            wait = !ready ? 500 : left > 0 ? (int)left : 0;
        }
        if (g_wake[0] < 0) wait = 50;       // no wake pipe
        pollfd_t p[2] = {{cmd, POLLIN, 0}, {g_wake[0], POLLIN, 0}};
        poll(p, 2, wait);
        if (p[1].revents) { drainWake(); pump(); }
        if (p[0].revents) {
            char line[64];
            int n = read(cmd, line, sizeof line - 1);
            if (n > 0) {
                line[n] = 0;
                // last line written counts
                const char *last = line;
                for (int i = 0; i + 1 < n; i++) if (line[i] == '\n') last = line + i + 1;
                int want = !strncmp(last, "on", 2) ? 1 : !strncmp(last, "spectrum", 8) ? 2 : 0;
                if (!g_aa) want = 0;
                if (want != g_mode) {
                    // mode switch, restart the session for it
                    if (g_mode) { stop(); retire(); g_lastStart = -2; }
                    g_mode = want;
                    if (want) { g_lastLevel = g_lastSpectrum = 0; start(); }
                }
            }
        }
        if (!g_mode) continue;
        int64_t now = nowMs();
        // Spectrum as the analyzer sends it (30 a second)
        if (g_mode == 2 && g_bandNew && now - lastWrite >= kSpectrumMs) {
            writeSpectrum();
            g_writing = true;
            lastWrite = now;
        }
        // Levels, at most every 50 ms
        if (g_mode == 1 && g_peak[0] >= 0 && now - lastWrite >= kLevelMs) {
            writeLevels(tenths(g_peak[0]), tenths(g_peak[1]));
            g_peak[0] = g_peak[1] = -1;
            g_writing = true;
            lastWrite = now;
        }
        // If nothing came for 1.5 s, then restart the session
        int64_t last = g_mode == 2 ? g_lastSpectrum : g_lastLevel;
        if (now - last > 1500 && now - g_startedAt > 1500) {
            stop();
            retire();
            start();
        }
    }
}

} // namespace

// _exit, since Sony's static destructors crash at a normal exit
extern "C" int main(int argc, char **argv, char **) { _exit(run(argc > 1 ? argv[1] : "/tmp/patchman-net")); return 0; }
