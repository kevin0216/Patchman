// Patchman NW-ZX300 port r39: pmlevel — the left and right peaks of what the DAC gets, after Sony's
// sound processing (DSEE HX, EQ, DC Phase, Vinyl, Patchman's PEQ), for the network player's digital
// level meter. netplayd's own meter measures its PCM before Sony's sound service. r41: also Sony's
// spectrum of it, for the network player's spectrum analyzer.
//
//   pmlevel [DIR]   (DIR: /tmp/patchman-net) reads "on" / "spectrum" / "off" lines from DIR/level-cmd
//                   (a FIFO) and, while on, writes DIR/level-dsp: "L R\n" in dBFS, one decimal, -100.0
//                   silence; r41: while "spectrum", DIR/spectrum-dsp: "SEQ L1 ... L12\n", a frame
//                   number and the 12 bands of Sony's spectrum analyzer as Sony's player takes them
//                   (whole dB of the band, rounded up, -81 for nothing; netplayd spectrum.rs).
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
// r41: spectrum mode (SetMode(1)), set up as Sony's player sets it up for its Spectrum Analyzer
// screen from its built-in AudioAnalyzerSettings ("Spectrum" ▸ "Model"): SetCalcSamples(2048),
// SetPassband (12 x {fc, qf}: 50 Hz to 16 kHz with qf 400, and 28 kHz, the gold HIGH band, with
// 300), SetUpdateRate(30). The listener's OnSpectrumUpdate then gets each band's amplitude (full
// scale 2^31 - 1, delayed to match the output as the levels are); Sony's player takes it as
// ceil(20 log10((a >> 16) / 32767)), -81 and below for nothing (AudioAnalyzerImpl), and so does
// this. A band above half the output's rate stays 0 (the service designs no filter for it).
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
double ceil(double);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService7SetModeENS1_6mode_tE(void *self, int mode);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService13SetUpdateRateEf(void *self, float hz);
int _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService5StartEPNS1_14IEventListenerE(void *self, void *listener);
void _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService4StopEv(void *self);
// r41: the spectrum's set-up (std::vector<Passband> by reference: libc++'s begin, end, capacity)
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
const float kRate = 20.0f;           // a peak per 50 ms of sound
// r41: Sony's player's spectrum (its built-in AudioAnalyzerSettings, "Spectrum" ▸ "Model")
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

// ---- the listener (IEventListener) ------------------------------------------------
// Slot 2 OnLevelUpdate, slot 3 OnSpectrumUpdate, each with a libc++ std::vector<int> by reference;
// never deleted by the library. Called as a framework job, inside pump() on this thread.
struct IntVec { const int32_t *begin, *end, *cap; };
struct Listener { void *const *vptr; };
int32_t g_peak[2] = {-1, -1};        // the highest since the last write; -1: nothing new
// r41: when each kind last came (the watchdog counts only the kind asked for: a session in level mode
// sends levels, and they must not hide that no spectrum comes)
int64_t g_lastLevel, g_lastSpectrum;

void lDestroy(Listener *) {}
void lLevel(Listener *, const IntVec *v) {
    if (v->end - v->begin < 2) return;
    for (int c = 0; c < 2; c++) if (v->begin[c] > g_peak[c]) g_peak[c] = v->begin[c];
    g_lastLevel = nowMs();
}
// r41: each band's highest since the last write; -1: nothing new
int32_t g_band[kBands];
bool g_bandNew;
void lSpectrum(Listener *, const IntVec *v) {
    int n = (int)(v->end - v->begin);
    if (n > kBands) n = kBands;
    for (int b = 0; b < n; b++) if (v->begin[b] > g_band[b]) g_band[b] = v->begin[b];
    g_bandNew = n > 0;
    g_lastSpectrum = nowMs();
}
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
// r41: a band's amplitude as Sony's player takes it (AudioAnalyzerImpl): whole dB of the top 16 bits
// against 32767, rounded up; -81 for nothing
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

void *g_aa;                          // the wrapper (process singleton)
int g_mode;                          // r41: asked to measure: 0 nothing, 1 the levels, 2 the spectrum
bool g_ours, g_writing;              // our Start started the session; level-dsp (or spectrum-dsp) is there
int64_t g_startedAt;

int g_lastStart = -2;
int callStart() { return _ZN3pst8services20audioanalyzerservice20AudioAnalyzerService5StartEPNS1_14IEventListenerE(g_aa, &g_listener); }
// (again while nothing plays: "started already" (1) leaves a session of ours ours)
// r41: "started already" by someone else (Sony's app starts the session for its own meters, in a mode
// of its own: on a first play after boot it was in level mode, so the spectrum never came) is taken
// over: Stop ends it (for every client; Sony's app starts it again when it needs it) and our Start
// sets it up for what is asked.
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
            // r41: as Sony's player for its spectrum screen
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
// no levels to give (off, or none for a while): the meter (r41: the spectrum) reads netplayd's own
void retire() {
    if (g_writing) { unlink(g_level); unlink(g_spectrum); }
    g_writing = false;
    g_peak[0] = g_peak[1] = -1;
    for (int b = 0; b < kBands; b++) g_band[b] = -1;
    g_bandNew = false;
}

int run(const char *dir) {
    // (started from a shell, its end must not end this; nor a reader gone)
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
    g_seq = (uint32_t)nowMs();                  // (unlike a last run's frame numbers)
    for (int b = 0; b < kBands; b++) g_band[b] = -1;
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
                int want = !strncmp(last, "on", 2) ? 1 : !strncmp(last, "spectrum", 8) ? 2 : 0;
                if (!g_aa) want = 0;
                if (want != g_mode) {
                    // (r41: from one mode to the other: the session again, set up for it)
                    if (g_mode) { stop(); retire(); g_lastStart = -2; }
                    g_mode = want;
                    if (want) { g_lastLevel = g_lastSpectrum = 0; start(); }
                }
            }
        }
        if (!g_mode) continue;
        int64_t now = nowMs();
        // r41: the spectrum, as the analyzer sends it (30 a second)
        if (g_mode == 2 && g_bandNew && now - lastWrite >= 25) {
            writeSpectrum();
            g_writing = true;
            lastWrite = now;
        }
        // levels: at most every 50 ms; none for 1.5 s (Sony's Stop ended the session, Bluetooth,
        // USB, 352.8 kHz and up: nothing reaches the analyzer): start again, the meter on netplayd's
        if (g_mode == 1 && g_peak[0] >= 0 && now - lastWrite >= 50) {
            writeLevels(tenths(g_peak[0]), tenths(g_peak[1]));
            g_peak[0] = g_peak[1] = -1;
            g_writing = true;
            lastWrite = now;
        }
        // r41: none of the kind asked for in 1.5 s: the session again, ours and set up for it (a
        // session of ours that lost its settings is stopped first; Start alone left it as it was)
        int64_t last = g_mode == 2 ? g_lastSpectrum : g_lastLevel;
        if (now - last > 1500 && now - g_startedAt > 1500) {
            stop();
            retire();
            start();
        }
    }
}

} // namespace

// _exit as sstrack does (Sony's static destructors crashed at a normal exit)
extern "C" int main(int argc, char **argv, char **) { _exit(run(argc > 1 ? argv[1] : "/tmp/patchman-net")); return 0; }
