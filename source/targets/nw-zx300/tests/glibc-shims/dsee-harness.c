/* Harness for libpm_dsee.so, driven like Sony's sound service */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define RT "/data/sony-peq/runtime"
int EffectInitDSX(unsigned*, void*, unsigned, void*, unsigned);
int EffectSetParamDSX(unsigned*, const void*, unsigned, unsigned);
int EffectExecuteDSX(unsigned*, void*);
int EffectFinalizeDSX(unsigned*);
int EffectResetDSX(unsigned*);
int pm_dsx_frames(void);
void pm_set_check_audio(int);
void pm_set_setparam(int);
#define CHECK_AUDIO "_ZN3pst8services5sound6mobile12DseeHxCustom14CheckAudioInfoERKNS1_10TrackParamE"
int check_audio(void* self, const unsigned char* tp) __asm__(CHECK_AUDIO);
int pm_filter_report(const char** last, void** self);
#define SET_FILTER "_ZN3pst8services5sound16SoundServiceImpl15SetParamsFilterERKNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE"
int set_filter(void* self, const void* str) __asm__(SET_FILTER);

static const char* g_active;
static int g_fail;
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static void check(int ok, const char* what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what); fflush(stdout); if (!ok) g_fail = 1; }
static void put(const char* path, const char* text)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0666);
    if (fd < 0) { fprintf(stderr, "harness: %s: %s\n", path, strerror(errno)); exit(2); }
    if (write(fd, text, strlen(text)) != (ssize_t)strlen(text)) exit(2);
    close(fd);
}
/* read state file ("-" when missing) */
static const char* state(void)
{
    static char b[64];
    int fd = open(g_active, O_RDONLY);
    if (fd < 0) return "-";
    ssize_t n = read(fd, b, sizeof b - 1);
    close(fd);
    b[n < 0 ? 0 : n] = 0;
    return b;
}
static int threads(void)
{
    DIR* d = opendir("/proc/self/task");
    int n = 0;
    if (!d) return -1;
    for (struct dirent* e; (e = readdir(d));) if (e->d_name[0] != '.') n++;
    closedir(d);
    return n;
}
/* Sony DSEE filter: float stereo, 512 samples, 44.1 -> 176.4 kHz */
static unsigned g_unit[8];
static float g_in[512 * 2], g_out[512 * 4 * 2];
static uint8_t g_work[0x56cc], g_scratch[0x4000];
static int g_blocks;
static void frames(double seconds)
{
    const double step = 512.0 / 44100.0, t0 = now();
    for (int k = 0; now() - t0 < seconds; k++) {
        uint8_t f[0x64];
        memset(f, 0, sizeof f);
        for (int i = 0; i < 512 * 2; i++) g_in[i] = 0.25f * (float)((i * 37 + g_blocks * 11) % 200 - 100) / 100.0f;
        *(float**)f = g_in;
        *(float**)(f + 0x28) = g_out;
        *(uint16_t*)(f + 0x50) = 2; *(uint16_t*)(f + 0x52) = 512 * 4; *(uint16_t*)(f + 0x56) = 512;
        f[0x58] = 32; f[0x59] = 32; f[0x5b] = 1; *(uint16_t*)(f + 0x5c) = 1; *(uint32_t*)(f + 0x60) = 44100;
        int r = EffectExecuteDSX(g_unit, f);
        if (r & 0xffff) { fprintf(stderr, "harness: EffectExecuteDSX = %d\n", r); exit(2); }
        g_blocks++;
        const double wait = t0 + (k + 1) * step - now();
        if (wait > 0) usleep((useconds_t)(wait * 1e6));
    }
}
/* feed frames until state is `want` (seconds taken, or -1) */
static double frames_until(const char* want, double limit)
{
    const double t0 = now();
    while (now() - t0 < limit) {
        frames(0.1);
        if (!strcmp(state(), want)) return now() - t0;
    }
    return -1;
}
/* wait without frames until state is `want` (seconds taken, or -1) */
static double until(const char* want, double limit)
{
    const double t0 = now();
    while (now() - t0 < limit) {
        if (!strcmp(state(), want)) return now() - t0;
        usleep(5000);
    }
    return -1;
}
/* ask CheckAudioInfo about a track (codec 1 = FLAC) */
static int ask(unsigned fs, int codec, int bits)
{
    static uint8_t dc[0x200];
    memset(dc, 0, sizeof dc);
    uint8_t* tp = dc + 0x34;
    *(uint32_t*)tp = fs; *(int32_t*)(tp + 0x34) = codec; *(uint32_t*)(tp + 0x40) = fs; *(int32_t*)(tp + 0x44) = bits;
    *(uint32_t*)(dc + 0xfc) = 2;
    return check_audio((void*)0, tp);
}
/* count log lines starting with `prefix` */
static int log_lines(const char* prefix)
{
    const char* path = getenv("PM_DSEE_LOG");
    FILE* f = path ? fopen(path, "r") : 0;
    if (!f) return -1;
    char line[512];
    int n = 0;
    while (fgets(line, sizeof line, f)) if (!strncmp(line, prefix, strlen(prefix))) n++;
    fclose(f);
    return n;
}

/* libc++ long string (32-bit): {capacity | 1, size, data} */
static int send_filter(const char* text)
{
    uint32_t s[3] = { (uint32_t)(strlen(text) + 1) | 1, (uint32_t)strlen(text), (uint32_t)(uintptr_t)text };
    return set_filter((void*)0x5ead, s);
}
static int filter_is(const char* want, double limit)
{
    const double t0 = now();
    while (now() - t0 < limit) {
        const char* last; void* self;
        if (pm_filter_report(&last, &self) && !strcmp(last, want) && self == (void*)0x5ead) return 1;
        usleep(50000);
    }
    return 0;
}

int main(int argc, char** argv)
{
    (void)argc; (void)argv;
    g_active = getenv("PM_DSEE_ACTIVE");
    if (!g_active) { fprintf(stderr, "harness: PM_DSEE_ACTIVE not set\n"); return 2; }
    umask(077);                                        /* state file must still be 644 */
    put(RT "/dsee-ultimate.txt", "0\n");
    unlink(RT "/bt-effects.txt");                      /* no file means BT effects on */
    put(g_active, "ultimate\n");                       /* stale state from a restarted service */
    const int t_before = threads();

    /* Watcher start (clears old state) */
    int r = EffectInitDSX(g_unit, g_work, sizeof g_work, g_scratch, sizeof g_scratch);
    check(r == 0, "EffectInitDSX passes on Sony's result");
    double t0 = now();
    while (now() - t0 < 2 && strcmp(state(), "")) usleep(20000);
    check(!strcmp(state(), ""), "watcher started by EffectInitDSX: the old state is cleared (0 bytes)");
    check(threads() == t_before + 1, "one watcher thread");
    struct stat st;
    check(stat(g_active, &st) == 0 && (st.st_mode & 0777) == 0644, "state file mode 644 (umask 077)");

    /* DSEE Ultimate off, Sony's DSEE HX takes the frames */
    uint8_t param[0x648];
    memset(param, 0, sizeof param);
    int32_t* p = (int32_t*)param;
    p[0] = 3; p[1] = 2; p[2] = 44100; p[3] = 44100 * 4; p[4] = -1; p[5] = 44100; p[7] = 320; p[12] = 1; p[13] = 2;
    r = EffectSetParamDSX(g_unit, param, sizeof param, 1);
    check(r == 0, "EffectSetParamDSX passes on Sony's result");
    int sony0 = pm_dsx_frames(), blocks0 = g_blocks;
    double took = frames_until("hx\n", 3);
    check(took >= 0 && took <= 0.35, "frames through Sony's DSEE HX -> \"hx\" within a tick");
    printf("     (hx after %.2f s, %d Sony frames)\n", took, pm_dsx_frames() - sony0);
    check(pm_dsx_frames() - sony0 == g_blocks - blocks0 && g_blocks > blocks0, "every frame reached Sony's engine");

    /* Gap under 1 s keeps the state */
    t0 = now();
    int kept = 1;
    while (now() - t0 < 0.8) { if (strcmp(state(), "hx\n")) kept = 0; usleep(50000); }
    check(kept, "0.8 s without frames: still \"hx\"");
    frames(0.5);
    check(!strcmp(state(), "hx\n"), "frames again: \"hx\"");

    /* DSEE Ultimate on while playing (taken over at next 64-block recheck) */
    put(RT "/dsee-ultimate.txt", "1\n");
    sony0 = pm_dsx_frames();
    took = frames_until("ultimate\n", 20);
    check(took >= 0, "frames through DSEE Ultimate -> \"ultimate\"");
    printf("     (ultimate after %.2f s, %d blocks)\n", took, g_blocks);
    const int sony1 = pm_dsx_frames();
    frames(1.2);
    check(pm_dsx_frames() == sony1 && !strcmp(state(), "ultimate\n"), "DSEE Ultimate keeps the frames from Sony's engine");

    /* No frames for a second, then empty (1-2 s after last frame) */
    t0 = now();
    while (now() - t0 < 0.9 && !strcmp(state(), "ultimate\n")) usleep(10000);
    check(now() - t0 >= 0.9, "no frames: \"ultimate\" kept for 0.9 s");
    while (now() - t0 < 4 && strcmp(state(), "")) usleep(10000);
    const double gone = now() - t0;
    check(!strcmp(state(), "") && gone <= 2.25, "no frames: the state is empty within 2 ticks");
    printf("     (empty %.2f s after the last frame)\n", gone);

    /* Back to Sony's engine while playing (latest frame wins) */
    frames(0.3);
    check(!strcmp(state(), "ultimate\n") || frames_until("ultimate\n", 2) >= 0, "frames again: \"ultimate\"");
    put(RT "/dsee-ultimate.txt", "0\n");
    took = frames_until("hx\n", 4);
    check(took >= 0 && took <= 2.8, "DSEE Ultimate off while playing: \"hx\" at the next tick");

    /* Written only on change, by rename (inode stays) */
    struct stat a, b;
    stat(g_active, &a);
    frames(2.2);
    stat(g_active, &b);
    check(a.st_ino == b.st_ino && !strcmp(state(), "hx\n"), "unchanged state: the file is not rewritten");
    char tmp[300];
    snprintf(tmp, sizeof tmp, "%s.new", g_active);
    check(access(tmp, F_OK) != 0, "no temporary file left");

    /* Hi-res track refused by DSEE Ultimate, empty at once */
    put(RT "/dsee-ultimate.txt", "1\n");
    took = frames_until("ultimate\n", 4);
    check(took >= 0, "DSEE Ultimate on again: \"ultimate\"");
    t0 = now();
    r = ask(96000, 1, 24);
    took = until("", 1);
    check(r == 0 && took >= 0 && took <= 0.25, "hi-res refused (DSEE Ultimate): empty within a tick");
    printf("     (empty %.2f s after the refusal)\n", took);

    /* Track refused by Sony's DSEE */
    put(RT "/dsee-ultimate.txt", "0\n");
    EffectSetParamDSX(g_unit, param, sizeof param, 1);
    check(frames_until("hx\n", 1) >= 0, "configured again: \"hx\"");
    pm_set_check_audio(0);
    r = ask(44100, 1, 16);
    took = until("", 1);
    check(r == 0 && took >= 0 && took <= 0.25, "refused by Sony: empty within a tick");
    pm_set_check_audio(1);

    /* First frame of a configured track, published within a tick */
    EffectSetParamDSX(g_unit, param, sizeof param, 1);
    frames(0.02);
    took = until("hx\n", 1);
    check(took >= 0 && took <= 0.25, "the first frame after SetParam: \"hx\" within a tick");

    /* Refusal while frames still come, frames win */
    r = ask(44100, 1, 16);                          /* Sony takes it, nothing changes */
    pm_set_check_audio(0);
    r = ask(44100, 1, 16);
    pm_set_check_audio(1);
    kept = 1;
    for (int k = 0; k < 8; k++) { frames(0.05); if (strcmp(state(), "hx\n")) kept = 0; }
    check(r == 0 && kept, "refused while frames go on: still \"hx\"");

    /* Sony's SetParam fails, empty at once */
    pm_set_setparam(1);
    EffectSetParamDSX(g_unit, param, sizeof param, 1);
    pm_set_setparam(0);
    took = until("", 1);
    check(took >= 0 && took <= 0.25, "Sony's SetParam failed: empty within a tick");

    /* Finalize empties at once, new unit's first frame shows at once */
    EffectSetParamDSX(g_unit, param, sizeof param, 1);
    check(frames_until("hx\n", 1) >= 0, "configured again: \"hx\"");
    EffectResetDSX(g_unit);
    EffectFinalizeDSX(g_unit);
    took = until("", 1);
    check(took >= 0 && took <= 0.25, "EffectFinalizeDSX: empty within a tick");
    EffectInitDSX(g_unit, g_work, sizeof g_work, g_scratch, sizeof g_scratch);
    EffectSetParamDSX(g_unit, param, sizeof param, 1);
    frames(0.02);
    took = until("hx\n", 1);
    check(took >= 0 && took <= 0.25, "Init + SetParam + a frame: \"hx\" within a tick");

    /* Call log (one line per Init/SetParam/Reset/Finalize, never a frame) */
    usleep(300000);
    const int inits = log_lines("call: EffectInitDSX"), sets = log_lines("call: EffectSetParamDSX");
    const int resets = log_lines("call: EffectResetDSX"), fins = log_lines("call: EffectFinalizeDSX");
    printf("     (log: %d Init, %d SetParam, %d Reset, %d Finalize lines)\n", inits, sets, resets, fins);
    check(inits == 2 && sets == 6 && resets == 1 && fins == 1, "call log: one line per call");
    check(log_lines("call: EffectExecute") == 0 && log_lines("call: ") == inits + sets + resets + fins, "call log: no frame logged");

    /* Bluetooth switch (sent after the app's first filter parameter) */
    check(send_filter("filter::master:set:eqtone,type=1,centerfreq=2") == 0, "the app's filter parameter passes");
    check(filter_is("filter::master:set:btaudiosoundeffect=on", 2.5), "Bluetooth sound effects sent on (watcher already running)");
    put(RT "/bt-effects.txt", "0\n");
    check(filter_is("filter::master:set:btaudiosoundeffect=off", 2.5), "bt-effects.txt 0: sent off");
    EffectInitDSX(g_unit, g_work, sizeof g_work, g_scratch, sizeof g_scratch);
    check(threads() == t_before + 1, "still one watcher thread");

    printf("%s\n", g_fail ? "DSEE SHIM: FAIL" : "DSEE SHIM: PASS");
    return g_fail;
}
