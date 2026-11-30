/* peq-harness.c — drives libsony_peq.so (preloaded, LD_PRELOAD) the way SoundServiceFw does, with
 * deterministic PCM, and records exactly what the shim hands on to ALSA and to the Bluetooth
 * transmitter socket. Run once with the OLD shim and once with the NEW one; compare the files.
 *
 *   SoundServiceFw-harness SoundServiceFw LABEL [SCENARIO...]     (default: every scenario)
 *
 * The process name/arguments contain "SoundServiceFw", so the shim's constructor turns its hooks
 * on. The shim's control files are at /data/sony-peq/runtime (compiled in); the container has them.
 * Outputs go to /out/LABEL/<scenario>.{raw,idx,in}.
 *
 * DETERMINISM. clock_gettime and getpid are defined here and exported (--export-dynamic), so the
 * shim's calls bind to them: time advances by exactly the audio written, the soundscape's seed
 * (clock ^ pid) is the same in every run, and every control-file poll lands on the same buffer.
 * Each scenario runs in its own fork of a process in which the shim has done nothing yet. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "pcm-stub.h"

#define RT "/data/sony-peq/runtime"

/* ── the clock and pid the shim sees ─────────────────────────────────────────────────────────── */
static long long g_ns = 1000LL * 1000000000LL;
int clock_gettime(clockid_t id, struct timespec* ts)
{
    (void)id;
    ts->tv_sec = (time_t)(g_ns / 1000000000LL);
    ts->tv_nsec = (long)(g_ns % 1000000000LL);
    return 0;
}
pid_t getpid(void) { return 4242; }

/* ── what the shim interposes (bound to it at run time) ──────────────────────────────────────── */
int snd_pcm_hw_params_set_format(void*, void*, int);
int snd_pcm_hw_params_set_channels(void*, void*, unsigned);
int snd_pcm_hw_params(void*, void*);
int snd_pcm_hw_params_set_rate_near(void*, void*, unsigned*, int*);
int snd_pcm_hw_params_set_rate(void*, void*, unsigned, int);
int snd_pcm_close(void*);
long snd_pcm_writei(void*, const void*, unsigned long);
#define FC_CREATE "_ZN3pst8services5sound6mobile11FilterChain6CreateEPKNS1_22DynamicAllocPacketPoolERKNSt3__16vectorINS7_12basic_stringIcNS7_11char_traitsIcEENS7_9allocatorIcEEEENSC_ISE_EEEE"
void fc_create(void* self, const void* pool, const void* names) __asm__(FC_CREATE);
int pm_fc_report(void** self, const void** pool, const void** names);

static const char* g_label;
static void die(const char* what) { fprintf(stderr, "harness: %s: %s\n", what, strerror(errno)); _exit(2); }
static void xwrite(int fd, const void* b, size_t n)
{
    const char* p = (const char*)b;
    while (n) { ssize_t r = write(fd, p, n); if (r <= 0) die("write"); p += r; n -= (size_t)r; }
}
static int out_open(const char* scen, const char* ext)
{
    char p[256];
    snprintf(p, sizeof p, "/out/%s/%s.%s", g_label, scen, ext);
    int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) die(p);
    return fd;
}
static void put(const char* name, const char* text)
{
    char p[256];
    snprintf(p, sizeof p, RT "/%s", name);
    int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0666);
    if (fd < 0) die(p);
    xwrite(fd, text, strlen(text));
    close(fd);
}
static void del(const char* name) { char p[256]; snprintf(p, sizeof p, RT "/%s", name); unlink(p); }
static char* slurp(const char* path)
{
    int fd = open(path, O_RDONLY);
    if (fd < 0) die(path);
    static char b[2][24576];
    static int k;
    char* d = b[k++ & 1];
    ssize_t n = read(fd, d, sizeof b[0] - 1);
    close(fd);
    if (n < 0) die(path);
    d[n] = 0;
    return d;
}
static const char* g_eq_fixture;
static const char* g_eq8;

/* ── deterministic test signal: log sweep 20 Hz-20 kHz + noise, full-scale bursts, an impulse,
 *    silence at the end (filter tails) ─────────────────────────────────────────────────────── */
static uint32_t g_rng;
static uint32_t rnd(void) { uint32_t x = g_rng; x ^= x << 13; x ^= x >> 17; x ^= x << 5; return g_rng = x; }
static double noise(void) { return (double)(rnd() >> 8) / 8388608.0 - 1.0; }
static void sig(long i, long n, unsigned rate, double* ph, double* l, double* r)
{
    const double frac = (double)i / (double)n;
    double f = 20.0 * pow(1000.0, frac);
    if (f > rate * 0.45) f = rate * 0.45;
    ph[0] += 2.0 * M_PI * f / rate;
    if (ph[0] > 2.0 * M_PI) ph[0] -= 2.0 * M_PI;
    ph[1] += 2.0 * M_PI * (f * 0.75 + 30.0) / rate;
    if (ph[1] > 2.0 * M_PI) ph[1] -= 2.0 * M_PI;
    double L = 0.45 * sin(ph[0]) + 0.12 * noise();
    double R = 0.40 * sin(ph[1]) + 0.12 * noise();
    const long per = (long)rate / 2, pos = i % per;
    if (pos < (long)rate / 100) { const double sq = ((pos / 20) & 1) ? -0.999 : 0.999; L = sq; R = -sq; }
    if (frac > 0.93) L = R = 0.0;
    if (i == 0) { L = 1.0; R = -1.0; }
    *l = L;
    *r = R;
}
static int sbytes(int fmt)
{
    switch (fmt) { case 2: return 2; case 6: return 4; case 10: return 4; case 32: return 3; case 14: return 4; }
    return 0;
}
static void put_sample(uint8_t* p, int fmt, double x)
{
    switch (fmt) {
    case 2: { long v = lrint(x * 32767.0); if (v > 32767) v = 32767; if (v < -32768) v = -32768;
              p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); break; }
    case 6: case 32: { long v = lrint(x * 8388607.0); if (v > 8388607) v = 8388607; if (v < -8388608) v = -8388608;
              p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16);
              if (fmt == 6) p[3] = v < 0 ? 0xFF : 0x00; break; }
    case 10: { double y = x * 2147483647.0; if (y > 2147483647.0) y = 2147483647.0; if (y < -2147483648.0) y = -2147483648.0;
              int32_t v = (int32_t)llrint(y); memcpy(p, &v, 4); break; }
    case 14: { float f = (float)x; memcpy(p, &f, 4); break; }
    }
}
static int dop_at(int fmt) { return fmt == 10 ? 3 : 2; }

/* ── control-file schedules (stream time in seconds; a change lands before the buffer that
 *    contains its time) ──────────────────────────────────────────────────────────────────────── */
static int sc_rg, sc_amb, sc_eqchange, g_stream;
static int crossing(double x, double t0, double t1) { return t0 <= x && x < t1; }
static void sched(double t0, double t1)
{
    if (sc_rg) {
        if (crossing(0.0, t0, t1)) put("cinder_rg", "8388608\n");      /* -6 dB, ramped in */
        if (crossing(0.4, t0, t1)) put("cinder_rg", "26000000\n");     /* +3.8 dB: bursts clamp */
        if (crossing(0.8, t0, t1)) del("cinder_rg");                   /* back to unity */
    }
    if (sc_amb) {
        static const char* lv[] = { "300", "650", "1000", "450" };
        const double at[] = { 0.0, 0.3, 0.6, 0.9 };
        for (int j = 0; j < 4; j++)
            if (crossing(at[j], t0, t1)) {
                char b[32];
                snprintf(b, sizeof b, "%d %s\n", 1 + (g_stream * 4 + j) % 10, lv[(g_stream + j) % 4]);
                put("cinder_ambient", b);
            }
    }
    if (sc_eqchange) {
        if (crossing(0.0, t0, t1)) put("cinder_hpeq", g_eq_fixture);
        if (crossing(0.5, t0, t1)) put("cinder_hpeq", g_eq8);
        if (crossing(0.9, t0, t1)) del("cinder_hpeq");
    }
}

/* ── one stream to the jack ──────────────────────────────────────────────────────────────────── */
static pm_pcm g_pcms[512];
static int g_npcm;
static double g_cpu;
static double cpu_now(void)
{
    struct rusage u;
    getrusage(RUSAGE_SELF, &u);
    return u.ru_utime.tv_sec + u.ru_utime.tv_usec / 1e6 + u.ru_stime.tv_sec + u.ru_stime.tv_usec / 1e6;
}
static void stream(int out, int idx, int in, int fmt, unsigned rate, int ch, double secs, int dop)
{
    pm_pcm* pcm = &g_pcms[g_npcm++];
    pm_params prm = { 0, 0, 0 };
    const int sb = sbytes(fmt), fb = sb * ch;
    pcm->fd = out;
    pcm->frame_bytes = fb;
    snd_pcm_hw_params_set_format(pcm, &prm, fmt);
    snd_pcm_hw_params_set_channels(pcm, &prm, (unsigned)ch);
    unsigned r = rate;
    int dir = 0;
    if (g_npcm & 1) snd_pcm_hw_params_set_rate_near(pcm, &prm, &r, &dir);
    else snd_pcm_hw_params_set_rate(pcm, &prm, rate, 0);
    snd_pcm_hw_params(pcm, &prm);
    const long n = (long)(secs * rate);
    static const int chunks[] = { 1024, 333, 4096, 7, 2048, 1, 940, 512 };
    uint8_t* buf = (uint8_t*)malloc((size_t)4096 * (size_t)fb);
    double ph[2] = { 0, 0 };
    g_rng = 0x1234567u ^ (rate * 31u) ^ ((unsigned)fmt * 7919u) ^ (unsigned)ch;
    long i = 0;
    int k = 0;
    double cpu = 0;
    while (i < n) {
        long c = chunks[k++ % 8];
        if (c > n - i) c = n - i;
        for (long j = 0; j < c; j++) {
            uint8_t* f = buf + j * fb;
            if (dop) {
                for (int b = 0; b < fb; b++) f[b] = (uint8_t)rnd();
                const uint8_t m = ((i + j) & 1) ? 0xFA : 0x05;
                for (int q = 0; q < ch; q++) f[q * sb + dop_at(fmt)] = m;
            } else {
                double L, R;
                sig(i + j, n, rate, ph, &L, &R);
                put_sample(f, fmt, L);
                if (ch == 2) put_sample(f + sb, fmt, R);
            }
        }
        sched((double)i / rate, (double)(i + c) / rate);
        if (in >= 0) xwrite(in, buf, (size_t)(c * fb));
        g_ns += (long long)c * 1000000000LL / rate;
        const double t0 = cpu_now();
        const long w = snd_pcm_writei(pcm, buf, (unsigned long)c);
        cpu += cpu_now() - t0;
        if (w != c) { fprintf(stderr, "harness: writei gave %ld for %ld\n", w, c); _exit(3); }
        i += c;
    }
    snd_pcm_close(pcm);
    free(buf);
    g_cpu += cpu;
    if (idx >= 0) dprintf(idx, "fmt=%d rate=%u ch=%d frames=%ld bytes=%ld\n", fmt, rate, ch, n, n * fb);
    g_stream++;
}

static const int kFmts[] = { 2, 6, 32, 10 };            /* S16_LE, S24_LE, S24_3LE, S32_LE */
static const unsigned kRates[] = { 44100, 48000, 96000 };
static void matrix(const char* scen, int with_in, const int* fmts, int nf, int dop)
{
    int out = out_open(scen, "raw"), idx = out_open(scen, "idx"), in = with_in ? out_open(scen, "in") : -1;
    for (int f = 0; f < nf; f++)
        for (int r = 0; r < 3; r++)
            for (int ch = 2; ch >= 1; ch--) stream(out, idx, in, fmts[f], kRates[r], ch, 1.0, dop);
    close(out); close(idx); if (in >= 0) close(in);
}

/* ── Bluetooth: the transmitter socket ───────────────────────────────────────────────────────── */
static const char kBt[] = "pst::services::bttransmitterservice";
static int g_sent = -1;
static void relay(int sv, int out, size_t n)
{
    uint8_t b[65536];
    while (n) {
        ssize_t r = read(sv, b, n < sizeof b ? n : sizeof b);
        if (r <= 0) die("bt read");
        xwrite(out, b, (size_t)r);
        n -= (size_t)r;
    }
}
static void le32(uint8_t* p, uint32_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24); }
static void bt_conn(int out, int idx, unsigned rate, double secs)
{
    int srv = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un a;
    memset(&a, 0, sizeof a);
    a.sun_family = AF_UNIX;
    memcpy(a.sun_path + 1, kBt, sizeof kBt - 1);
    if (srv < 0 || bind(srv, (struct sockaddr*)&a, sizeof a) || listen(srv, 4)) die("bt listen");
    int cl = socket(AF_UNIX, SOCK_STREAM, 0);
    if (cl < 0 || connect(cl, (struct sockaddr*)&a, sizeof a)) die("bt connect");
    int sv = accept(srv, NULL, NULL);
    if (sv < 0) die("bt accept");
    /* type-0 frame, type-2 frame (12), the type-1 handshake (28: channels at 4, rate at 24) */
    uint8_t pre[8 + 8 + 12 + 8 + 28];
    memset(pre, 0, sizeof pre);
    le32(pre + 8, 2); le32(pre + 12, 12);
    for (int i = 0; i < 12; i++) pre[16 + i] = (uint8_t)(0x40 + i);
    le32(pre + 28, 1); le32(pre + 32, 28);
    le32(pre + 36 + 4, 2); le32(pre + 36 + 24, rate);
    xwrite(g_sent, pre, sizeof pre);
    xwrite(cl, pre, 5); relay(sv, out, 5);
    if (send(cl, pre + 5, 20, 0) != 20) die("send"); relay(sv, out, 20);
    if (sendto(cl, pre + 25, sizeof pre - 25, 0, NULL, 0) != (ssize_t)(sizeof pre - 25)) die("sendto");
    relay(sv, out, sizeof pre - 25);
    /* S16 stereo PCM in byte counts that split frames, through every call the shim watches */
    const long n = (long)(secs * rate);
    uint8_t* pcm = (uint8_t*)malloc((size_t)n * 4);
    double ph[2] = { 0, 0 };
    g_rng = 0xBEEF00u ^ rate;
    for (long i = 0; i < n; i++) { double L, R; sig(i, n, rate, ph, &L, &R); put_sample(pcm + i * 4, 2, L); put_sample(pcm + i * 4 + 2, 2, R); }
    xwrite(g_sent, pcm, (size_t)n * 4);
    static const int sizes[] = { 4096, 4097, 3, 1023, 8192, 2, 6, 1, 2000, 1, 1, 1, 4100, 333 };
    size_t at = 0, total = (size_t)n * 4;
    int k = 0;
    while (at < total) {
        size_t c = (size_t)sizes[k % 14];
        if (c > total - at) c = total - at;
        const int how = k % 6;
        k++;
        long long adv = (long long)(c / 4) * 1000000000LL / rate;
        if (k % 37 == 0) adv += 120000000LL;            /* a late write, for the timing log */
        g_ns += adv;
        ssize_t w;
        if (how == 0 || how == 3) w = write(cl, pcm + at, c);
        else if (how == 1) w = send(cl, pcm + at, c, 0);
        else if (how == 2) w = sendto(cl, pcm + at, c, 0, NULL, 0);
        else if (how == 4) {
            struct iovec v[2] = { { pcm + at, c / 2 }, { pcm + at + c / 2, c - c / 2 } };
            w = writev(cl, v, 2);
        } else {
            struct iovec v[1] = { { pcm + at, c } };
            struct msghdr m;
            memset(&m, 0, sizeof m);
            m.msg_iov = v; m.msg_iovlen = 1;
            w = sendmsg(cl, &m, 0);
        }
        if (w != (ssize_t)c) die("bt send");
        relay(sv, out, c);
        at += c;
    }
    free(pcm);
    close(cl); close(sv); close(srv);
    dprintf(idx, "bt rate=%u bytes=%zu\n", rate, total + sizeof pre);
    g_ns += 700000000LL;                                 /* let every poll see the next settings */
}

/* ── scenarios ───────────────────────────────────────────────────────────────────────────────── */
static void clear_controls(void)
{
    del("cinder_mono"); del("cinder_crossfeed"); del("cinder_rg"); del("cinder_ambient"); del("cinder_hpeq");
}
static void bench(const char* name, int fmt, unsigned rate, double secs, int effects)
{
    if (effects) { put("cinder_hpeq", g_eq8); put("cinder_crossfeed", ""); put("cinder_rg", "12000000\n"); put("cinder_ambient", "4 400\n"); }
    int out = open("/dev/null", O_WRONLY);
    g_cpu = 0;
    const double t0 = cpu_now();
    stream(out, -1, -1, fmt, rate, 2, secs, 0);
    printf("bench %-10s %s fmt=%d rate=%u %.0fs audio: cpu in snd_pcm_writei %.3f s (whole stream %.3f s)\n",
           name, g_label, fmt, rate, secs, g_cpu, cpu_now() - t0);
}
static void run(const char* s)
{
    clear_controls();
    if (!strcmp(s, "pass")) matrix(s, 1, kFmts, 4, 0);
    else if (!strcmp(s, "float")) {                      /* FLOAT_LE: not a format the shim changes */
        static const int f14[] = { 14 };
        put("cinder_mono", ""); put("cinder_rg", "8388608\n"); put("cinder_hpeq", g_eq8); put("cinder_ambient", "4 500\n");
        matrix(s, 1, f14, 1, 0);
    } else if (!strcmp(s, "dop")) {                      /* DSD over PCM: never touched */
        static const int fd[] = { 6, 32, 10 };
        put("cinder_mono", ""); put("cinder_rg", "8388608\n"); put("cinder_hpeq", g_eq8); put("cinder_ambient", "4 500\n");
        matrix(s, 1, fd, 3, 1);
    } else if (!strcmp(s, "eqfix")) { put("cinder_hpeq", g_eq_fixture); matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "eq8")) { put("cinder_hpeq", g_eq8); matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "eqchange")) { sc_eqchange = 1; matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "mono")) { put("cinder_mono", ""); matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "xfeed")) { put("cinder_crossfeed", ""); matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "rg")) { sc_rg = 1; matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "amb")) { sc_amb = 1; matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "all")) { sc_rg = sc_amb = 1; put("cinder_hpeq", g_eq8); put("cinder_crossfeed", ""); matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "monoall")) { sc_rg = sc_amb = 1; put("cinder_mono", ""); put("cinder_crossfeed", ""); put("cinder_hpeq", g_eq8); matrix(s, 0, kFmts, 4, 0); }
    else if (!strcmp(s, "bt")) {
        int out = out_open(s, "raw"), idx = out_open(s, "idx");
        g_sent = out_open(s, "sent");
        put("cinder_mono", ""); put("cinder_rg", "12000000\n"); put("cinder_hpeq", g_eq8); put("cinder_ambient", "6 400\n");
        bt_conn(out, idx, 44100, 1.5);
        del("cinder_mono"); put("cinder_crossfeed", ""); put("cinder_ambient", "2 300\n"); put("cinder_rg", "20000000\n");
        bt_conn(out, idx, 48000, 1.5);
        clear_controls();                                 /* everything off: the gain ramps back and */
        bt_conn(out, idx, 96000, 0.5);                    /* the soundscape fades out (0.35 s) here, */
        bt_conn(out, idx, 44100, 0.5);                    /* and from here on bytes pass bit for bit */
        close(out); close(idx); close(g_sent);
    } else if (!strcmp(s, "fc")) {
        static int self, pool;
        static size_t names[3];
        fc_create(&self, &pool, names);
        void* gs; const void* gp; const void* gn;
        const int calls = pm_fc_report(&gs, &gp, &gn);
        int out = out_open(s, "raw");
        dprintf(out, "FilterChain::Create calls=%d self=%s pool=%s names=%s\n", calls,
                gs == &self ? "same" : "DIFFERENT", gp == &pool ? "same" : "DIFFERENT", gn == names ? "same" : "DIFFERENT");
        close(out);
    } else if (!strcmp(s, "bench32")) bench("eq8+xf+rg+amb", 10, 96000, 8.0, 1);
    else if (!strcmp(s, "bench16")) bench("eq8+xf+rg+amb", 2, 44100, 8.0, 1);
    else if (!strcmp(s, "benchpass")) bench("nothing on", 10, 96000, 8.0, 0);
    else { fprintf(stderr, "harness: no scenario %s\n", s); _exit(2); }
}

int main(int argc, char** argv)
{
    if (argc < 3 || strcmp(argv[1], "SoundServiceFw")) { fprintf(stderr, "usage: %s SoundServiceFw LABEL [SCENARIO...]\n", argv[0]); return 2; }
    g_label = argv[2];
    char d[128];
    snprintf(d, sizeof d, "/out/%s", g_label);
    mkdir(d, 0755);
    static char fx[24576], e8[24576];
    strcpy(fx, slurp("/h/eq/hpeq_fixture.txt"));
    strcpy(e8, slurp("/h/eq/eq8.txt"));
    g_eq_fixture = fx;
    g_eq8 = e8;
    if (access(RT "/cinder_mono_shim", F_OK)) { fprintf(stderr, "harness: the shim did not turn on (no cinder_mono_shim)\n"); return 4; }
    static const char* all[] = { "pass", "float", "dop", "eqfix", "eq8", "eqchange", "mono", "xfeed", "rg", "amb", "all", "monoall", "bt", "fc" };
    const int n = argc > 3 ? argc - 3 : (int)(sizeof all / sizeof all[0]);
    for (int i = 0; i < n; i++) {
        const char* s = argc > 3 ? argv[3 + i] : all[i];
        fflush(stdout);
        pid_t p = fork();
        if (p < 0) die("fork");
        if (p == 0) { run(s); fflush(stdout); _exit(0); }
        int st = 0;
        waitpid(p, &st, 0);
        if (!WIFEXITED(st) || WEXITSTATUS(st)) { fprintf(stderr, "harness: scenario %s failed (status 0x%x)\n", s, st); return 1; }
        printf("scenario %-9s done (%s)\n", s, g_label);
    }
    clear_controls();
    return 0;
}
