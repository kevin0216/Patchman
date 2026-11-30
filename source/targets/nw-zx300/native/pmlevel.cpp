// Patchman NW-ZX300 port r39: pmlevel — the left and right peaks of what the DAC gets, after Sony's
// sound processing (DSEE HX, EQ, DC Phase, Vinyl, Patchman's PEQ), for the network player's digital
// level meter. netplayd's own meter measures its PCM before Sony's sound service.
//
//   pmlevel [DIR]   (DIR: /tmp/patchman-net) reads "on" / "off" lines from DIR/level-cmd (a FIFO)
//                   and, while on, writes DIR/level-dsp: "L R\n" in dBFS, one decimal, -100.0 silence.
//
// Sony's meters (its digital and analog level meters, the spectrum) are fed by Sony's
// AudioAnalyzerService, a daemon of its own (hagodaemon AudioAnalyzerService, init's hagoromo16):
// while it is started, SoundServiceFw's master renderer copies every packet it writes to the DAC to
// libaudiohal-analyzer.so, which streams it to the daemon; in level mode the daemon sends each
// listener the peak |sample| of each channel per 1/rate s (left-justified to 32 bits: full scale
// 2^31 - 1), delayed to match the output's latency (etc/audioanalyzer_params). Clients use the
// app's wrapper, libAudioAnalyzerServiceClient.so (pst::services::audioanalyzerservice::
// AudioAnalyzerService): GetInstance() (first use: GetServiceClient("AudioAnalyzerService") and
// AddListener once), Start(IEventListener*) ("analyzer=on" to the sound service when it started the
// session: 0; already started: 1), SetMode(0 level), SetUpdateRate(Hz), Stop().
//
// The session is shared with Sony's app: listening is for every client, but Start/Stop and the
// settings are one state (anyone's Stop stops it for all), so this process sets the mode and rate
// only when its Start started the session and stops it only then; when Sony's Stop ends it, it is
// started again (no levels for 1.5 s). A listener removed, or a client process ending, makes the
// service drop every result until a listener is added again, which Sony's app does only once: so
// this process adds its listener once and stays for the rest of the session (one per boot, by
// flock), and never calls Terminate (the daemon asserts, and is not restarted). The findings, from
// the libraries and the app: the session notes zx300-audio-analyzer.md (docs/ZX300-PORT.md, r39).
#include "pstapp.h"

extern "C" {
typedef void (*sighandler_t)(int);
sighandler_t signal(int, sighandler_t);
double log10(double);
int mkfifo(const char *, unsigned);
// libAudioAnalyzerServiceClient.so
void *_ZN3pst8services20audioanalyzerservice20AudioAnalyzerService11GetInstanceEv();
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService7SetModeENS1_6mode_tE(void *self, int mode);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService13SetUpdateRateEf(void *self, float hz);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService5StartEPNS1_14IEventListenerE(void *self, void *listener);
void _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService4StopEv(void *self);
}

PM_APP_GLOBALS("pmlevel")
PM_APP_START

using namespace pm;

namespace {

const int O_RDWR = 02;
const int kModeLevel = 0;            // mode_t: 0 level, 1 spectrum
const float kRate = 20.0f;           // a peak per 50 ms of sound
char g_cmd[200], g_level[200], g_lock[200];

void log(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vlog(2, fmt, ap);
    va_end(ap);
}

// ---- the listener (IEventListener) ------------------------------------------------
// Slot 2 OnLevelUpdate, slot 3 OnSpectrumUpdate, each with a libc++ std::vector<int> by reference;
// never deleted by the library. Called as a framework job, inside pump() on this thread.
struct IntVec { const int32_t *begin, *end, *cap; };
struct Listener { void *const *vptr; };
int32_t g_peak[2] = {-1, -1};        // the highest since the last write; -1: nothing new
int64_t g_lastUpdate;

void lDestroy(Listener *) {}
void lLevel(Listener *, const IntVec *v) {
    if (v->end - v->begin < 2) return;
    for (int c = 0; c < 2; c++) if (v->begin[c] > g_peak[c]) g_peak[c] = v->begin[c];
    g_lastUpdate = nowMs();
}
void lSpectrum(Listener *, const IntVec *) {}
// Itanium layout: offset to top, RTTI, then the virtual functions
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

void *g_aa;                          // the wrapper (process singleton)
bool g_on, g_ours, g_writing;        // asked to measure; our Start started the session; level-dsp is there
int64_t g_startedAt;

int g_lastStart = -2;
// (again while nothing plays: "started already" (1) leaves a session of ours ours)
void start() {
    int st = _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService5StartEPNS1_14IEventListenerE(g_aa, &g_listener);
    if (st == 0) {
        g_ours = true;
        _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService7SetModeENS1_6mode_tE(g_aa, kModeLevel);
        _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService13SetUpdateRateEf(g_aa, kRate);
    } else if (st != 1) {
        g_ours = false;
    }
    g_startedAt = nowMs();
    if (st != g_lastStart) log("start: %d%s", st, g_ours ? " (ours)" : "");
    g_lastStart = st;
}
void stop() {
    if (g_ours) _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService4StopEv(g_aa);
    g_ours = false;
}
// no levels to give (off, or none for a while): the meter reads netplayd's own
void retire() {
    if (g_writing) unlink(g_level);
    g_writing = false;
    g_peak[0] = g_peak[1] = -1;
}

int run(const char *dir) {
    // (started from a shell, its end must not end this; nor a reader gone)
    signal(1 /* SIGHUP */, (sighandler_t)1 /* SIG_IGN */);
    signal(13 /* SIGPIPE */, (sighandler_t)1);
    snprintf(g_cmd, sizeof g_cmd, "%s/level-cmd", dir);
    snprintf(g_level, sizeof g_level, "%s/level-dsp", dir);
    snprintf(g_lock, sizeof g_lock, "%s/pmlevel.lock", dir);
    int lock = open(g_lock, O_WRONLY | O_CREAT | O_CLOEXEC, 0666);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB) < 0) return 0;     // one per boot
    unlink(g_level);
    mkfifo(g_cmd, 0666);
    // read and write: the FIFO never reads as ended when netplayd closes it
    int cmd = open(g_cmd, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (cmd < 0) { log("cannot open %s", g_cmd); return 1; }
    if (startFramework() != 0) { log("framework did not start"); return 1; }
    // From here on this process stays: its end would take its listener away, and the service would
    // stop sending to every client (Sony's own meters too) until one is added again.
    g_aa = _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService11GetInstanceEv();
    if (!g_aa) { log("no AudioAnalyzerService"); }
    log("ready");
    int64_t lastWrite = 0;
    for (;;) {
        pollfd_t p[2] = {{cmd, POLLIN, 0}, {g_wake[0], POLLIN, 0}};
        poll(p, 2, 50);
        if (p[1].revents) { drainWake(); pump(); }
        if (p[0].revents) {
            char line[64];
            int n = read(cmd, line, sizeof line - 1);
            if (n > 0) {
                line[n] = 0;
                // the last line written counts
                const char *last = line;
                for (int i = 0; i + 1 < n; i++) if (line[i] == '\n') last = line + i + 1;
                bool on = !strncmp(last, "on", 2);
                if (on && !g_on && g_aa) { g_on = true; g_lastUpdate = 0; start(); }
                else if (!on && g_on) { g_on = false; stop(); retire(); g_lastStart = -2; }
            }
        }
        if (!g_on) continue;
        int64_t now = nowMs();
        // levels: at most every 50 ms; none for 1.5 s (Sony's Stop ended the session, Bluetooth,
        // USB, 352.8 kHz and up: nothing reaches the analyzer): start again, the meter on netplayd's
        if (g_peak[0] >= 0 && now - lastWrite >= 50) {
            writeLevels(tenths(g_peak[0]), tenths(g_peak[1]));
            g_peak[0] = g_peak[1] = -1;
            g_writing = true;
            lastWrite = now;
        }
        if (now - g_lastUpdate > 1500 && now - g_startedAt > 1500) {
            retire();
            start();
        }
    }
}

} // namespace

// _exit as sstrack does (Sony's static destructors crashed at a normal exit)
extern "C" int main(int argc, char **argv, char **) { _exit(run(argc > 1 ? argv[1] : "/tmp/patchman-net")); return 0; }
