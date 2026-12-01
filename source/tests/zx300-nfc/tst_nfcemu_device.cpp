// Player-build test for the NfcService shim: the real libpm_nfcemu.so, preloaded into this program,
// which stands in for NfcService and its libnfc-nci (the six functions the shim looks up, exported
// with --export-dynamic so dlsym finds them as it would in the service). run-device-tests.sh builds it
// for the player and runs it in an ARMv7 Linux with the player's glibc 2.23:
//     LD_PRELOAD=libpm_nfcemu.so tst_nfcemu_device NfcService       the full run
//     LD_PRELOAD=libpm_nfcemu.so tst_nfcemu_device OtherService     must stay inert (not NfcService)
//     LD_PRELOAD=libpm_nfcemu.so tst_nfcemu_device NfcService off   must stay inert (nfcemu-off)
// It uses the shim's built-in paths (/tmp/patchman-nfc/..., /data/sony-peq/runtime).
#include "pmnfc_core.h"

#include <stddef.h>
extern "C" {
int open(const char *, int, ...);
int read(int, void *, size_t);
int write(int, const void *, size_t);
int close(int);
int rename(const char *, const char *);
int unlink(const char *);
int mkdir(const char *, unsigned);
int access(const char *, int);
int usleep(unsigned);
int dprintf(int, const char *, ...);
void _exit(int);
void abort();
int pthread_mutex_lock(void *);
int pthread_mutex_unlock(void *);
int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(), void (*)(), void (*)(), void *);
}
extern "C" __attribute__((naked, noreturn)) void _start() {
    __asm__ volatile("mov fp, #0\nmov lr, #0\npop {r1}\nmov r2, sp\npush {r2}\npush {r0}\n"
                     "mov r3, #0\nmov ip, #0\npush {ip}\nldr r0, =main\nbl __libc_start_main\nbl abort\n");
}
#define O_RDONLY 0
#define O_WRONLY 01
#define O_CREAT 0100
#define O_TRUNC 01000

using namespace pmnfc;

struct NfaCeRegistered { uint8_t status; uint16_t handle; };
struct NfaCeData { uint8_t status; uint16_t handle; uint8_t *p_data; uint16_t len; };
static_assert(__builtin_offsetof(NfaCeData, p_data) == 4 && __builtin_offsetof(NfaCeData, len) == 8, "32-bit layout");
typedef void (*ConnCback)(uint8_t, void *);

static long long mu[5];     // a glibc mutex, statically initialised (zeros)
static int fake_active, reg_calls, dereg_calls, dereg_handle = -1, start_calls, stop_calls, sent_len = -1;
static uint16_t reg_sys;
static uint8_t reg_idm[8], sent[256];
static ConnCback reg_cb;

static int get(int *v) { pthread_mutex_lock(mu); int r = *v; pthread_mutex_unlock(mu); return r; }
static void set(int *v, int x) { pthread_mutex_lock(mu); *v = x; pthread_mutex_unlock(mu); }

#define FAKE extern "C" __attribute__((visibility("default"), used))
FAKE uint8_t nfa_dm_is_active(void) { return (uint8_t)get(&fake_active); }
FAKE uint8_t NFA_CeRegisterFelicaSystemCodeOnDH(uint16_t sc, uint8_t *idm, ConnCback cb) {
    pthread_mutex_lock(mu);
    reg_calls++;
    reg_sys = sc;
    memcpy(reg_idm, idm, 8);
    reg_cb = cb;
    pthread_mutex_unlock(mu);
    NfaCeRegistered r = {0, 0x301};
    cb(21, &r);
    return 0;
}
FAKE uint8_t NFA_CeDeregisterFelicaSystemCodeOnDH(uint16_t h) {
    pthread_mutex_lock(mu); dereg_calls++; dereg_handle = h; pthread_mutex_unlock(mu);
    return 0;
}
FAKE uint8_t NFA_SendRawFrame(uint8_t *d, uint16_t n, uint16_t) {
    pthread_mutex_lock(mu); memcpy(sent, d, n); sent_len = n; pthread_mutex_unlock(mu);
    return 0;
}
FAKE uint8_t NFA_StartRfDiscovery(void) { pthread_mutex_lock(mu); start_calls++; pthread_mutex_unlock(mu); return 0; }
FAKE uint8_t NFA_StopRfDiscovery(void) { pthread_mutex_lock(mu); stop_calls++; pthread_mutex_unlock(mu); return 0; }

static int fails;
static void ok(bool c, const char *what) {
    dprintf(1, "%s  %s\n", c ? "ok   " : "FAIL ", what);
    if (!c) fails++;
}
static int slen(const char *s) { int n = 0; while (s[n]) n++; return n; }
static void put(const char *path, const char *text) {
    char tmp[128];
    int n = slen(path);
    memcpy(tmp, path, (size_t)n);
    memcpy(tmp + n, ".t", 3);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    write(fd, text, (size_t)slen(text));
    close(fd);
    rename(tmp, path);
}
static bool status_is(const char *want) {
    char buf[256];
    int fd = open("/tmp/patchman-nfc/shim/status", O_RDONLY);
    if (fd < 0) return false;
    int n = (int)read(fd, buf, sizeof buf - 1);
    close(fd);
    buf[n < 0 ? 0 : n] = 0;
    return str_eq(buf, want);
}
template <class F> static bool within(int ms, F cond) {
    for (int t = 0; t < ms; t += 20) {
        if (cond()) return true;
        usleep(20 * 1000);
    }
    return cond();
}
static int reader(const uint8_t *frame, int n) {
    set(&sent_len, -1);
    uint8_t copy[64];
    memcpy(copy, frame, (size_t)n);
    NfaCeData d = {0, 0x301, copy, (uint16_t)n};
    pthread_mutex_lock(mu);
    ConnCback cb = reg_cb;
    pthread_mutex_unlock(mu);
    if (cb) cb(23, &d);
    return get(&sent_len);
}
static int read_spad0(const uint8_t idm[8]) {
    uint8_t f[16] = {16, 0x06};
    memcpy(f + 2, idm, 8);
    f[10] = 1; f[11] = 0x0B; f[12] = 0x00; f[13] = 1; f[14] = 0x80; f[15] = 0x00;
    return reader(f, 16);
}

extern "C" int main(int argc, char **argv, char **) {
    bool full = argc > 1 && str_eq(argv[1], "NfcService") && !(argc > 2 && str_eq(argv[2], "off"));
    if (!full) {
        // Folders, a chosen card and an active stack: a live shim would register within 2 s.
        mkdir("/tmp/patchman-nfc", 0755); mkdir("/tmp/patchman-nfc/ui", 0755); mkdir("/tmp/patchman-nfc/shim", 01777);
        set(&fake_active, 1);
        put("/tmp/patchman-nfc/ui/active", "idm=0102030405060708\n");
        usleep(2500 * 1000);
        ok(get(&reg_calls) == 0 && access("/tmp/patchman-nfc/shim/status", 0) != 0, "the shim stays inert");
        dprintf(1, fails ? "FAILED (%d)\n" : "PASS\n", fails);
        _exit(fails ? 1 : 0);
    }

    // NfcService starts before the helper has made its folders (as at boot): make them a moment later.
    usleep(500 * 1000);
    mkdir("/tmp/patchman-nfc", 0755); mkdir("/tmp/patchman-nfc/ui", 0755); mkdir("/tmp/patchman-nfc/shim", 01777);
    set(&fake_active, 1);
    put("/tmp/patchman-nfc/ui/active", "name=Lite\ntype=felica\nidm=0101112233445566\nsystem=88B4\n");
    ok(within(9000, [] { return status_is("nfc=on\ncard=0101112233445566\nerror=\n"); }),
       "folders made after the service started: the card is registered");
    const uint8_t idm[8] = {0x01, 0x01, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66};
    ok(get(&reg_calls) == 1 && reg_sys == 0x88B4 && memcmp(reg_idm, idm, 8) == 0, "registered 88B4 and the IDm (dlsym through the global scope)");
    ok(get(&stop_calls) == 1 && get(&start_calls) == 1, "discovery stopped and started around it");
    FelicaCard want;
    card_generic(&want, idm, 0x88B4);
    ok(read_spad0(idm) == 29 && memcmp(sent + 13, want.block[0], 16) == 0, "a reader's Read is answered with SPAD0");

    put("/tmp/patchman-nfc/ui/active", "name=Lite\ntype=felica\nidm=0101112233445566\nsystem=0003\n");
    ok(within(2000, [] { return get(&reg_calls) == 2; }), "inotify: a change is taken at once");
    ok(get(&dereg_calls) == 1 && get(&dereg_handle) == 0x301, "the old entry is deregistered first");

    unlink("/tmp/patchman-nfc/ui/active");
    ok(within(2000, [] { return status_is("nfc=on\ncard=\nerror=\n"); }) && get(&dereg_calls) == 2 && read_spad0(idm) == -1,
       "stop: deregistered, no more answers");

    set(&fake_active, 0);
    put("/tmp/patchman-nfc/ui/cmd.0", "refresh");      // what the panel writes when it opens
    ok(within(2000, [] { return status_is("nfc=off\ncard=\nerror=\n"); }), "NFC off is reported when the panel looks");

    dprintf(1, fails ? "FAILED (%d)\n" : "PASS\n", fails);
    _exit(fails ? 1 : 0);
    return 0;
}
