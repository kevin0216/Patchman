// Patchman NW-ZX300 port (r43): the card emulator's shim (libpm_nfcemu.so), preloaded into Sony's
// NfcService so the Walkman presents the owner's chosen FeliCa card to a reader without taking the
// NFC chip from Sony.
//
// Why inside NfcService: NfcService (init's hagoromo25, `hagodaemon NfcService`) owns the chip, and
// Sony's framework restarts the Walkman when that service stays down (seen 2026-12-01: ~20 s without
// it rebooted the player). So this library is installed as /system/vendor/sony-peq/preload/
// NfcService.so; Patchman's hagodaemon wrapper (third_party/cinder/cinder-home/src/sony-peq-wrap.c)
// preloads preload/<Service>.so into that service. Inside, it uses the libnfc-nci stack NfcService
// already runs and adds one FeliCa (NFC-F) host card emulation entry next to Sony's.
//
// What it does: pmnfc (the helper, `pmnfc serve`) writes the chosen card file to
// /tmp/patchman-nfc/ui/active, or removes it to stop. When it changes, and only while the stack
// says it is active (nfa_dm_is_active), the shim deregisters any card it had, registers the new
// card's system codes and IDms (NFA_CeRegisterFelicaSystemCodeOnDH, one entry per system the card
// has; a FeliCa Lite-S has one) and asks the controller to send the card's
// PMm (NFA_SetConfig, NCI's LF_T3T_PMM), with RF discovery stopped around the change as Android's own
// HCE-F does, and answers every FeliCa command a reader sends to it
// with pmnfc_core.h's felica_handle(), through NFA_SendRawFrame. The controller answers Polling by
// itself. It reports in /tmp/patchman-nfc/shim/status (nfc=on|off, card=<IDm registered>,
// error=<why>), which the helper turns into the panel's state.
//
// Safety:
//   - It does nothing unless this process is NfcService (/proc/self/cmdline), and nothing at all with
//     /data/sony-peq/runtime/nfcemu-off (the wrapper's own preload switches also apply).
//   - It never calls the NFC stack unless a card is chosen and nfa_dm_is_active() (a read of the DM
//     flags, safe at any time) says the stack is up. At boot /tmp is empty, so no card is chosen: a
//     fault after a choice cannot repeat after the restart it would cause.
//   - The card is guarded by a mutex: the NFA thread reads (and Write commands change) it while the
//     watcher may replace it. Frames are checked against their length by felica_handle().
//   - /data/sony-peq/runtime/nfcemu-keep-discovery keeps it from stopping and starting RF discovery
//     around a change (for testing on the player, if Sony's service minds).
//
// The NFC stack's interface, read from the player's own /lib/libnfc-nci.so (BuildID ec4fde65…,
// stripped; Thumb disassembly, 2026-12-01), not from headers:
//   NFA_CeRegisterFelicaSystemCodeOnDH(u16 system_code, u8 nfcid2[8], cback)  — three arguments, no
//       PMm (r3 is never read); copies the IDm into its message before returning.
//   NFA_CeDeregisterFelicaSystemCodeOnDH(u16 handle)  — handle must be 0x3xx.
//   NFA_SendRawFrame(u8 *data, u16 len, u16 presence_check_start_delay)  — copies the frame.
//   NFA_StartRfDiscovery(void), NFA_StopRfDiscovery(void), nfa_dm_is_active(void).
//   NFA_DisablePolling(void), NFA_EnablePolling(u8 tech_mask)  — r43: turn the reader (poll) side off
//       and on, keeping card-emulation listening, so while a card is emulated the Walkman's own NFC
//       receiver (Sony's reader, e.g. its Bluetooth NFC pairing) is off; both need discovery restarted.
//   NFA_SetConfig(u8 param_id, u8 len, u8 *data)  — copies the value (r6 id, r4 len, r5 data; r43);
//       Sony's own JNI code in the same library calls it too (param 0x80), so the DM callback NfcService
//       registered handles its NFA_DM_SET_CONFIG_EVT. The stack never writes LF_T3T_PMM (0x51) itself
//       (nfc_ce_t3t_set_listen_params sets the identifiers and flags only), so the controller keeps
//       what this sets; before r43's second build it sent its default, 02FE FFFFFFFFFFFF (seen with
//       felica-tool on the owner's phone).
//   Callback events: NFA_CE_REGISTERED_EVT = 21 {u8 status @0, u16 handle @2};
//   NFA_CE_DATA_EVT = 23 {u8 status @0, u16 handle @2, u8 *p_data @4, u16 len @8}, sent from
//   nfa_ce_handle_t3t_evt for a registered (non-NDEF) FeliCa entry; the frame is freed when the
//   callback returns, so the answer is made inside it.
//   NFA_RequestExclusiveRfControl(u8 poll_mask, listen_cfg *, conn_cback, ndef_cback)  — r43, for
//       reading a card: the listen configuration is copied (138 bytes) or zeroed when null, the
//       connection callback is required (status 3 without it); NFA_ReleaseExclusiveRfControl(void).
//       While exclusive control is on, nfa_dm_conn_cback_event_notify and the activation notice send
//       every event to that callback (flags bit 2: the exclusive callback at +0x28, Sony's at +0x20):
//       19 started {u8 status}, 5 activated, 9 NFA_DATA_EVT {u8 status @0, u8 *p_data @4, u16 len @8}
//       (strh), 6 deactivated, 20 stopped. The request fails (19 with status 3) unless discovery is
//       stopped first.
// Seen on the player (2026-12-01, felica-tool on the owner's phone): the controller presents the
// registered IDm, and the frames arrive with their length byte (as on Android's HostNfcFService).
//
// r45 (owner's request): emulation with the screen off. When the screen goes off, Sony's player puts
// NFC in power save (its log: "Nfc SetPowerSave:1" at OnEarlySuspend) and NfcService calls the stack's
// NF_end2() (logcat: "calling NF_end2()..."), which is nfcManager_disableDiscovery(): RF discovery
// stops, and with it every card-emulation entry, this shim's card too. At screen on, NF_start2()
// (configureLocalTag, nfcManager_enableDiscovery with Sony's poll mask 0xE7) starts it again. Both are
// imported by Sony's libNfcService.so (with NF_initialize and NF_terminate, its Open and Close) from
// libnfc-nci.so, and this library is preloaded (LD_PRELOAD, before both in the lookup), so NF_end2,
// NF_start2 and NF_terminate below are the ones NfcService's calls reach; each calls the stack's own
// (looked up in libnfc-nci.so itself, so never this one). With NFCEMU_RUNTIME/nfcemu-screen-off
// (pmnfc's `screen-off on`, the card emulator's Options menu) and a card registered, NF_end2 is held
// back: discovery stays on, listening only (the receiver is off while a card is emulated), and the
// kernel wake lock "patchman-nfc" keeps the Walkman from sleeping (Sony's own sleep after the screen
// went off would stop this shim's answers), so a reader is answered with the screen off. The stop
// held back is made after all:
//   - at NF_start2 (the screen on again), just before Sony's start, so the stack sees Sony's order;
//   - from the watcher, once no card is registered or the setting is off (Sony asked for it off).
// NF_terminate (NFC turned off, Sony's recovery) stops discovery itself: the stop held back is gone.
// The wake lock is held exactly while a stop is held back. Sony's NF_start2 also turns its reader
// (polling) on again, so after it the watcher turns it off again while a card is emulated.
#include "pmnfc_core.h"

#ifdef NFCEMU_HOST_TEST
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#define NFCEMU_RTLD_DEFAULT RTLD_DEFAULT
#else
#include <stddef.h>
extern "C" {
void *dlsym(void *, const char *);
void *dlopen(const char *, int);
int open(const char *, int, ...);
int read(int, void *, size_t);
int write(int, const void *, size_t);
int close(int);
int rename(const char *, const char *);
int access(const char *, int);
int usleep(unsigned);
int dprintf(int, const char *, ...);
int pthread_create(unsigned long *, const void *, void *(*)(void *), void *);
int pthread_detach(unsigned long);
int pthread_mutex_lock(void *);
int pthread_mutex_unlock(void *);
int inotify_init1(int);
int inotify_add_watch(int, const char *, unsigned);
struct pollfd { int fd; short events, revents; };
int poll(struct pollfd *, unsigned long, int);
int clock_gettime(int, void *);   // r45 (the reads' count)
}
#define NFCEMU_RTLD_DEFAULT ((void *)0)    // glibc's RTLD_DEFAULT
#define RTLD_NOW 2
#define RTLD_NOLOAD 4
#define O_RDONLY 0
#define O_WRONLY 01
#define O_CREAT 0100
#define O_TRUNC 01000
#define O_APPEND 02000
#define O_NONBLOCK 04000
#define O_CLOEXEC 02000000
#define F_OK 0
#define POLLIN 1
#define IN_CLOSE_WRITE 0x00000008
#define IN_MOVED_FROM 0x00000040
#define IN_MOVED_TO 0x00000080
#define IN_DELETE 0x00000200
#define IN_CREATE 0x00000100
#endif

#ifndef NFCEMU_UI_DIR
#define NFCEMU_UI_DIR "/tmp/patchman-nfc/ui"
#endif
#ifndef NFCEMU_SHIM_DIR
#define NFCEMU_SHIM_DIR "/tmp/patchman-nfc/shim"
#endif
#ifndef NFCEMU_LOG
#define NFCEMU_LOG "/tmp/patchman-log/nfcemu.log"
#endif
#ifndef NFCEMU_RUNTIME
#define NFCEMU_RUNTIME "/data/sony-peq/runtime"
#endif
#ifndef NFCEMU_WAKE_LOCK
#define NFCEMU_WAKE_LOCK "/sys/power/wake_lock"
#endif
#ifndef NFCEMU_WAKE_UNLOCK
#define NFCEMU_WAKE_UNLOCK "/sys/power/wake_unlock"
#endif

using namespace pmnfc;

// ---- the NFC stack (resolved at run time from the loaded libnfc-nci.so) -------------------------
typedef uint8_t tNFA_STATUS;
typedef uint16_t tNFA_HANDLE;
struct NfaCeRegistered {                 // NFA_CE_REGISTERED_EVT
    tNFA_STATUS status;
    tNFA_HANDLE handle;
};
struct NfaCeData {                       // NFA_CE_DATA_EVT
    tNFA_STATUS status;
    tNFA_HANDLE handle;
    uint8_t *p_data;
    uint16_t len;
};
#ifndef NFCEMU_HOST_TEST
static_assert(sizeof(void *) == 4, "the player is 32-bit ARM");
static_assert(__builtin_offsetof(NfaCeRegistered, handle) == 2, "handle at +2");
static_assert(__builtin_offsetof(NfaCeData, handle) == 2 && __builtin_offsetof(NfaCeData, p_data) == 4 &&
                  __builtin_offsetof(NfaCeData, len) == 8,
              "tNFA_CE_DATA as nfa_ce_handle_t3t_evt stores it");
#endif
static const uint8_t NFA_CE_REGISTERED_EVT = 21, NFA_CE_DATA_EVT = 23;
typedef void (*ConnCback)(uint8_t event, void *data);

static uint8_t (*p_is_active)(void);
static tNFA_STATUS (*p_register)(uint16_t, uint8_t *, ConnCback);
static tNFA_STATUS (*p_deregister)(tNFA_HANDLE);
static tNFA_STATUS (*p_send_raw)(uint8_t *, uint16_t, uint16_t);
static tNFA_STATUS (*p_start_discovery)(void);
static tNFA_STATUS (*p_stop_discovery)(void);
static tNFA_STATUS (*p_set_config)(uint8_t, uint8_t, uint8_t *);
static tNFA_STATUS (*p_req_excl)(uint8_t, void *, ConnCback, ConnCback);
static tNFA_STATUS (*p_rel_excl)(void);
static tNFA_STATUS (*p_disable_poll)(void);
static tNFA_STATUS (*p_enable_poll)(uint8_t);
static const uint8_t kPollTechMask = 0xE7;      // Sony's POLLING_TECH_MASK (libnfc-nci.conf)
static const uint8_t NFA_ACTIVATED_EVT = 5, NFA_DEACTIVATED_EVT = 6, NFA_DATA_EVT = 9,
                     NFA_EXCL_STARTED_EVT = 19, NFA_EXCL_STOPPED_EVT = 20;
static const uint8_t NFA_TECHNOLOGY_MASK_F = 0x04;
struct NfaRxData {                       // NFA_DATA_EVT (nfa_rw's raw data path stores it so)
    tNFA_STATUS status;
    uint8_t *p_data;
    uint16_t len;
};
#ifndef NFCEMU_HOST_TEST
static_assert(__builtin_offsetof(NfaRxData, p_data) == 4 && __builtin_offsetof(NfaRxData, len) == 8, "tNFA_RX_DATA");
#endif
static const uint8_t NCI_PARAM_LF_T3T_PMM = 0x51;   // NCI 1.0: the PMm the controller answers Polling with

namespace {

const char kActive[] = NFCEMU_UI_DIR "/active";
const char kStatus[] = NFCEMU_SHIM_DIR "/status";
const char kStatusTmp[] = NFCEMU_SHIM_DIR "/.status.tmp";
const char kOff[] = NFCEMU_RUNTIME "/nfcemu-off";
const char kKeepDiscovery[] = NFCEMU_RUNTIME "/nfcemu-keep-discovery";
const char kKeepReceiver[] = NFCEMU_RUNTIME "/nfcemu-keep-receiver";   // r43: don't turn the reader off while emulating
const char kScreenOff[] = NFCEMU_RUNTIME "/nfcemu-screen-off";         // r45: emulate with the screen off (pmnfc)
const char kWakeLock[] = NFCEMU_WAKE_LOCK;
const char kWakeUnlock[] = NFCEMU_WAKE_UNLOCK;
const char kWakeName[] = "patchman-nfc";
const char kReadReq[] = NFCEMU_UI_DIR "/read";          // r43: "seq=N": read the next card held to the N mark
const char kReadOut[] = NFCEMU_SHIM_DIR "/read";        // what was read (seq, state, idm, pmm, system, spad0, idblock)
const char kReadTmp[] = NFCEMU_SHIM_DIR "/.read.tmp";
// r45 (owner: a splash on the Walkman when another reader reads the card): how many times a reader
// has read the emulated card since NfcService started, for the helper (state.json "reads"): a read
// is a run of answered commands, a new one after kReadGapMs without any
const char kReads[] = NFCEMU_SHIM_DIR "/reads";
const char kReadsTmp[] = NFCEMU_SHIM_DIR "/.reads.tmp";
#ifndef NFCEMU_READ_GAP_MS
#define NFCEMU_READ_GAP_MS 2000
#endif
const long kReadGapMs = NFCEMU_READ_GAP_MS;
long g_last_answer_ms = -1;        // NFA thread only
int g_reads = 0;                   // NFA thread only
const int kMaxAnswer = 251;        // bytes, the length byte included (the longest seen to arrive)

// glibc's PTHREAD_MUTEX_INITIALIZER is all zeros; 40 bytes covers its 24-byte pthread_mutex_t.
#ifdef NFCEMU_HOST_TEST
pthread_mutex_t g_lock_obj = PTHREAD_MUTEX_INITIALIZER;
pthread_mutex_t *const g_lock = &g_lock_obj;
pthread_mutex_t g_sony_lock_obj = PTHREAD_MUTEX_INITIALIZER;   // r45: Sony's NF_ calls and the watcher's
pthread_mutex_t *const g_sony_lock = &g_sony_lock_obj;
#else
long long g_lock_obj[5];
void *const g_lock = g_lock_obj;
long long g_sony_lock_obj[5];
void *const g_sony_lock = g_sony_lock_obj;
#endif
FelicaCard g_card;                 // guarded by g_lock
bool g_have_card = false;          // guarded by g_lock
int g_handles[FELICA_MAX_SYSTEMS] = {-1, -1};   // the registered entries, one per system (atomic)
int g_reg_index = 0;               // the system being registered (atomic); its handle goes there
int g_poll_off = 0;                // atomic: the reader (poll) side is off (a card is emulated)
int g_reg_state = 0;               // 0 waiting, 1 registered, 2 refused (atomic)
int g_log_lines = 0;
int g_frames_logged = 0;           // atomic; the first frames after each registration
int g_big_logged = 0;              // atomic; frames of 200 bytes or more, and what became of them
int g_events_logged = 0;           // atomic; the stack's other events (activation, deactivation)
int g_shim_on = 0;                 // r45 (atomic): the watcher runs (this is NfcService, not switched off)
int g_held = 0;                    // r45 (atomic, changed under g_sony_lock): Sony's NF_end2 held back
int g_receiver_again = 0;          // r45 (atomic): Sony's NF_start2 ran: the receiver off again if a card is emulated
int g_screen_notes = 0;            // r45: notes about it, the first few only

void note(const char *fmt, const char *a = "", int n = 0) {
    if (g_log_lines >= 200) return;
    int fd = open(NFCEMU_LOG, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
    if (fd < 0) return;
    g_log_lines++;
    dprintf(fd, "nfcemu: ");
    dprintf(fd, fmt, a, n);
    dprintf(fd, "\n");
    close(fd);
}

int slen(const char *s) {
    int n = 0;
    while (s[n]) n++;
    return n;
}

// The whole file into buf (NUL-terminated; empty if it is missing). Returns its length.
int read_text(const char *path, char *buf, int max) {
    buf[0] = 0;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    int n = 0, r;
    while (n < max - 1 && (r = (int)read(fd, buf + n, (size_t)(max - 1 - n))) > 0) n += r;
    close(fd);
    buf[n] = 0;
    return n;
}

void hex(const uint8_t *b, int n, char *out) {
    static const char H[] = "0123456789ABCDEF";
    for (int i = 0; i < n; i++) { out[2 * i] = H[b[i] >> 4]; out[2 * i + 1] = H[b[i] & 15]; }
    out[2 * n] = 0;
}

// The status for the helper, in NFCEMU_SHIM_DIR/status: written through a rename (never read half
// written) and only when it changes. The helper makes that directory after boot, later than
// NfcService starts, so a status that could not be written yet is written at the next wake.
char g_status_want[128], g_status_written[128];
void flush_status() {
    if (!g_status_want[0] || str_eq(g_status_want, g_status_written)) return;
    int n = slen(g_status_want);
    int fd = open(kStatusTmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return;
    bool ok = write(fd, g_status_want, (size_t)n) == n;
    close(fd);
    if (ok && rename(kStatusTmp, kStatus) == 0)
        for (int i = 0; i <= n; i++) g_status_written[i] = g_status_want[i];
}
void set_status(bool nfc_on, const char *card_idm, const char *error) {
    int n = 0;
    const char *parts[] = {"nfc=", nfc_on ? "on" : "off", "\ncard=", card_idm, "\nerror=", error, "\n"};
    for (const char *p : parts)
        for (int i = 0; p[i] && n < (int)sizeof g_status_want - 1; i++) g_status_want[n++] = p[i];
    g_status_want[n] = 0;
    flush_status();
}

}  // namespace

namespace {
long mono_ms() {
#ifdef NFCEMU_HOST_TEST
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
#else
    long ts[2] = {0, 0};  // struct timespec on 32-bit Android: tv_sec, tv_nsec
    clock_gettime(1 /* CLOCK_MONOTONIC */, ts);
    return ts[0] * 1000 + ts[1] / 1000000;
#endif
}
// r45: an answer sent: a new read when the last answer was kReadGapMs or more ago (the count's file
// rewritten then, through a rename; nothing written for the answers within a read)
void answered() {
    long now = mono_ms();
    bool fresh = g_last_answer_ms < 0 || now - g_last_answer_ms >= kReadGapMs;
    g_last_answer_ms = now;
    if (!fresh) return;
    g_reads++;
    char b[16], d[12];
    int k = 0, v = g_reads;
    do { d[k++] = (char)('0' + v % 10); v /= 10; } while (v && k < 11);
    int n = 0;
    while (k) b[n++] = d[--k];
    b[n++] = '\n';
    int fd = open(kReadsTmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return;
    bool ok = n > 0 && write(fd, b, (size_t)n) == n;
    close(fd);
    if (ok) rename(kReadsTmp, kReads);
}
}  // namespace

// The NFA connection callback for our entry, on the NFA thread.
extern "C" void nfcemu_cback(uint8_t event, void *data) {
    if (!data) return;
    if (event == NFA_CE_REGISTERED_EVT) {
        const NfaCeRegistered *r = (const NfaCeRegistered *)data;
        int i = __atomic_load_n(&g_reg_index, __ATOMIC_SEQ_CST);
        if (r->status == 0 && i >= 0 && i < FELICA_MAX_SYSTEMS) __atomic_store_n(&g_handles[i], (int)r->handle, __ATOMIC_SEQ_CST);
        __atomic_store_n(&g_reg_state, r->status == 0 ? 1 : 2, __ATOMIC_SEQ_CST);
        return;
    }
    if (event != NFA_CE_DATA_EVT) {
        if (__atomic_fetch_add(&g_events_logged, 1, __ATOMIC_SEQ_CST) < 40) note("event %s%d", "", event);
        return;
    }
    const NfaCeData *d = (const NfaCeData *)data;
    bool big = d->len >= 200;
    if (big && __atomic_fetch_add(&g_big_logged, 1, __ATOMIC_SEQ_CST) < 40) note("big frame: %s%d bytes", "", d->len);
    if (d->status != 0 || !d->p_data || d->len < 2 || d->len > 255) {
        if (big) note("big frame refused (status %s%d)", "", d->status);
        return;
    }
    if (__atomic_fetch_add(&g_frames_logged, 1, __ATOMIC_SEQ_CST) < 3) {
        char h[2 * 12 + 1];
        hex(d->p_data, d->len < 12 ? d->len : 12, h);
        note("frame %s… (%d bytes)", h, d->len);
    }
    uint8_t resp[256];
    int rl = 0;
    bool answer = false;
    pthread_mutex_lock(g_lock);
    if (g_have_card) answer = felica_handle(&g_card, d->p_data, d->len, resp, &rl);
    pthread_mutex_unlock(g_lock);
    // No answer longer than kMaxAnswer is sent. Seen on the player (felica-tool's Echo search on an
    // emulated card, 2026-12-01, this log): answers of 223, 239, 247 and 251 bytes reached the
    // phone; one of 253 bytes, queued without error, never did (three tries, then "card lost"), and a
    // 255-byte one lost the card the same way. Likely the stack splits an answer longer than the
    // controller's data packet into two and the controller, wanting the whole frame, never takes the
    // second. Silence instead reads as "too long" to a reader, as on a card with a smaller limit.
    // Only Echo answers come near it (a Lite-S's other answers are at most 77 bytes).
    if (answer && rl > kMaxAnswer) {
        if (big) note("big frame: no answer (%s%d bytes would be too long)", "", rl);
        return;
    }
    if (answer && p_send_raw) {
        tNFA_STATUS st = p_send_raw(resp, (uint16_t)rl, 0);
        if (big || st != 0) note("answered %s%d bytes", st != 0 ? "(NOT SENT) " : "", rl);
        if (st == 0) answered();
    } else if (big) {
        note("big frame: no answer%s", "", 0);
    }
}

// ---- r43 (owner's request): reading a card held to the N mark, to fill in Add a card ---------------
// The watcher asks the stack for exclusive control with FeliCa polling only (Sony's discovery stopped
// first); this callback, on the NFA thread, gets the card's activation and answers: it sends a
// Polling with a system code request (IDm, PMm, system code), then, for a FeliCa Lite-S (system
// 88B4, or a card that did not say), a Read Without Encryption of S_PAD0 (block 0) and the ID block
// (0x82: the IDm and the issuer's data format code) through 0x000B, handed to the helper with the
// rest, and marks the read done. Then it waits for the card to be taken away, so that Sony's reader,
// given the field back, never meets it (its pairing would say "cannot connect: incompatible device"):
// it polls the card every 300 ms, and two Pollings unanswered (or the stack's deactivation) mean it
// is gone. (On the player the stack never reports a card taken away under exclusive control: the
// first builds of this waited for that and kept the reader 30 s after every read, so a second Read
// from a card seemed dead.) A new read asked for meanwhile ends the wait at once. Frames carry their
// length byte both ways; a response may end with the controller's status byte after the frame.
namespace {
int g_rd_step = 0;                 // atomic: 0 waiting for a card, 1 polled, 2 reading SPAD0, 3 done
int g_rd_gone = 0;                 // atomic: the card read was taken away (deactivated after done)
int g_rd_seen = 0;                 // atomic: the card's answers to the presence Pollings after done
int g_rd_excl = 0;                 // atomic: 0 asked, 1 started, 2 refused, 3 stopped
uint8_t g_rd_idm[8], g_rd_pmm[8], g_rd_spad0[16], g_rd_idblock[16];
int g_rd_sc = -1, g_rd_have_spad0 = 0;
void rd_send(const uint8_t *f, int n) {
    uint8_t b[32];
    memcpy(b, f, (size_t)n);
    if (p_send_raw) p_send_raw(b, (uint16_t)n, 0);
}
void rd_poll() {
    static const uint8_t poll[] = {0x06, 0x00, 0xFF, 0xFF, 0x01, 0x00};   // any system, ask its code
    __atomic_store_n(&g_rd_step, 1, __ATOMIC_SEQ_CST);
    rd_send(poll, sizeof poll);
}
}  // namespace

extern "C" void nfcemu_read_cback(uint8_t event, void *data) {
    if (event == NFA_EXCL_STARTED_EVT) {
        __atomic_store_n(&g_rd_excl, data && *(const uint8_t *)data == 0 ? 1 : 2, __ATOMIC_SEQ_CST);
        return;
    }
    if (event == NFA_EXCL_STOPPED_EVT) { __atomic_store_n(&g_rd_excl, 3, __ATOMIC_SEQ_CST); return; }
    int step = __atomic_load_n(&g_rd_step, __ATOMIC_SEQ_CST);
    if (event == NFA_ACTIVATED_EVT) {
        if (step != 3) rd_poll();
        return;
    }
    if (event == NFA_DEACTIVATED_EVT) {
        if (step != 3) __atomic_store_n(&g_rd_step, 0, __ATOMIC_SEQ_CST);   // taken away early: wait again
        else __atomic_store_n(&g_rd_gone, 1, __ATOMIC_SEQ_CST);             // read, then taken away
        return;
    }
    if (event != NFA_DATA_EVT || !data) return;
    const NfaRxData *d = (const NfaRxData *)data;
    if (d->status != 0 || !d->p_data || d->len < 2) return;
    const uint8_t *f = d->p_data;
    int n = f[0];
    if (n < 2 || n > d->len) return;
    if (step == 1 && f[1] == 0x01 && n >= 18) {
        memcpy(g_rd_idm, f + 2, 8);
        memcpy(g_rd_pmm, f + 10, 8);
        g_rd_sc = n >= 20 ? (f[18] << 8 | f[19]) : -1;
        g_rd_have_spad0 = 0;
        if (g_rd_sc == 0x88B4 || g_rd_sc < 0) {
            uint8_t rd[18] = {18, 0x06};
            memcpy(rd + 2, g_rd_idm, 8);
            rd[10] = 1; rd[11] = 0x0B; rd[12] = 0x00;     // one service, 0x000B (read-only)
            rd[13] = 2; rd[14] = 0x80; rd[15] = 0x00;     // two blocks: 0 (S_PAD0)
            rd[16] = 0x80; rd[17] = 0x82;                 // and 0x82 (ID)
            __atomic_store_n(&g_rd_step, 2, __ATOMIC_SEQ_CST);
            rd_send(rd, sizeof rd);
        } else {
            __atomic_store_n(&g_rd_step, 3, __ATOMIC_SEQ_CST);
        }
        return;
    }
    if (step == 3 && f[1] == 0x01 && n >= 18 && memcmp(f + 2, g_rd_idm, 8) == 0) {   // still there
        __atomic_add_fetch(&g_rd_seen, 1, __ATOMIC_SEQ_CST);
        return;
    }
    if (step == 2 && f[1] == 0x07 && n >= 13 && memcmp(f + 2, g_rd_idm, 8) == 0) {
        if (f[10] == 0 && f[12] >= 2 && n >= 45) {
            memcpy(g_rd_spad0, f + 13, 16);
            memcpy(g_rd_idblock, f + 29, 16);
            g_rd_have_spad0 = 1;
        }
        __atomic_store_n(&g_rd_step, 3, __ATOMIC_SEQ_CST);
    }
}
extern "C" void nfcemu_read_ndef_cback(uint8_t, void *) {}

namespace {

void drop_card() {
    pthread_mutex_lock(g_lock);
    g_have_card = false;
    pthread_mutex_unlock(g_lock);
}

// r43 (owner's request): the Walkman's own NFC receiver (Sony's reader polling) is off while a card
// is emulated, on otherwise. Needs discovery restarted, so the caller stops it first (*stopped) and
// starts it after. Best-effort: without the two calls, or with the keep-receiver switch, nothing is
// changed, and Sony's service may re-enable polling on its own events.
void set_receiver(bool on, bool *stopped) {
    if (!p_disable_poll || !p_enable_poll) return;
    if (access(kKeepReceiver, F_OK) == 0 || access(kKeepDiscovery, F_OK) == 0) return;   // needs a discovery restart
    bool off_now = __atomic_load_n(&g_poll_off, __ATOMIC_SEQ_CST) != 0;
    if (on != off_now) return;                   // already in the wanted state
    if (!*stopped) { p_stop_discovery(); usleep(200 * 1000); *stopped = true; }
    if (on) { p_enable_poll(kPollTechMask); __atomic_store_n(&g_poll_off, 0, __ATOMIC_SEQ_CST); note("receiver on"); }
    else { p_disable_poll(); __atomic_store_n(&g_poll_off, 1, __ATOMIC_SEQ_CST); note("receiver off"); }
    usleep(100 * 1000);
}

// Make the stack's state match `want` (a card file, or empty for none), with the stack active.
void apply(const char *want) {
    bool touch_discovery = access(kKeepDiscovery, F_OK) != 0;
    bool stopped = false;
    bool had = false;
    for (int i = 0; i < FELICA_MAX_SYSTEMS; i++) {
        int h = __atomic_load_n(&g_handles[i], __ATOMIC_SEQ_CST);
        if (h < 0) continue;
        if (touch_discovery && !stopped) { p_stop_discovery(); usleep(200 * 1000); stopped = true; }
        p_deregister((tNFA_HANDLE)h);
        __atomic_store_n(&g_handles[i], -1, __ATOMIC_SEQ_CST);
        usleep(100 * 1000);
        had = true;
    }
    if (had) note("deregistered");
    drop_card();
    if (!want[0]) {
        set_receiver(true, &stopped);            // no card: the receiver on
        if (stopped) p_start_discovery();
        set_status(true, "", "");
        return;
    }
    FelicaCard card;
    char type[16], idm[17];
    int e = card_from_text(want, &card, type);
    if (e != CARD_OK) {
        set_receiver(true, &stopped);
        if (stopped) p_start_discovery();
        note("card file refused: %s", card_error_text(e));
        set_status(true, "", "bad-card");
        return;
    }
    hex(card.idm, 8, idm);
    pthread_mutex_lock(g_lock);
    g_card = card;
    g_have_card = true;
    pthread_mutex_unlock(g_lock);
    if (touch_discovery && !stopped) { p_stop_discovery(); usleep(200 * 1000); stopped = true; }
    // One entry per system, system 0 first (the controller answers a wildcard Polling with the first).
    tNFA_STATUS st = 0;
    int state = 1, n = card.nsystems < 1 ? 1 : card.nsystems > FELICA_MAX_SYSTEMS ? FELICA_MAX_SYSTEMS : card.nsystems;
    for (int s = 0; s < n && st == 0 && state == 1; s++) {
        __atomic_store_n(&g_reg_index, s, __ATOMIC_SEQ_CST);
        __atomic_store_n(&g_reg_state, 0, __ATOMIC_SEQ_CST);
        st = p_register(card.sys_code[s], card.sys_idm[s], nfcemu_cback);
        state = 0;
        for (int i = 0; st == 0 && i < 75 && (state = __atomic_load_n(&g_reg_state, __ATOMIC_SEQ_CST)) == 0; i++)
            usleep(20 * 1000);
    }
    // The card's PMm (IC type and response times) instead of the controller's default; a failure
    // here leaves the default and the card still works.
    if (st == 0 && state == 1 && p_set_config) {
        uint8_t pmm[8];
        memcpy(pmm, card.pmm, 8);
        tNFA_STATUS ps = p_set_config(NCI_PARAM_LF_T3T_PMM, 8, pmm);
        char ph[17];
        hex(pmm, 8, ph);
        if (ps == 0) note("PMm %s", ph);
        else note("PMm not accepted (status %d)", "", ps);
        usleep(100 * 1000);
    }
    bool card_ok = (st == 0 && state == 1);
    if (!card_ok) {
        // undo the systems that did register, before discovery is started again
        for (int i = 0; i < FELICA_MAX_SYSTEMS; i++) {
            int h = __atomic_load_n(&g_handles[i], __ATOMIC_SEQ_CST);
            if (h < 0) continue;
            p_deregister((tNFA_HANDLE)h);
            __atomic_store_n(&g_handles[i], -1, __ATOMIC_SEQ_CST);
        }
        drop_card();
    }
    set_receiver(!card_ok, &stopped);            // the receiver off while a card is emulated
    if (stopped) p_start_discovery();
    if (card_ok) {
        __atomic_store_n(&g_frames_logged, 0, __ATOMIC_SEQ_CST);   // this card's first frames
        if (n > 1) note("registered %s and its second system", idm);
        else note("registered %s", idm);
        set_status(true, idm, "");
    } else {
        if (st != 0) note("registration not accepted%s (status %d)", "", st);
        else if (state == 2) note("registration refused by the stack");
        else note("no answer to the registration");
        set_status(true, "", "register-failed");
    }
}

// ---- r45: emulation with the screen off (see the top) --------------------------------------------
typedef int (*NfVoid)(void);
typedef int (*NfStart2)(void *, unsigned, unsigned, unsigned);
// The stack's own NF_ function (never this library's). The host test's stand-ins are "stack_<name>".
void *stack_fn(const char *name) {
#ifdef NFCEMU_HOST_TEST
    char full[64] = "stack_";
    int n = 6;
    for (int i = 0; name[i] && n < 63; i++) full[n++] = name[i];
    full[n] = 0;
    return dlsym(NFCEMU_RTLD_DEFAULT, full);
#else
    void *lib = dlopen("libnfc-nci.so", RTLD_NOW | RTLD_NOLOAD);
    return lib ? dlsym(lib, name) : 0;
#endif
}
NfVoid g_real_end2, g_real_terminate;
NfStart2 g_real_start2;
void wake_lock(bool on) {
    int fd = open(on ? kWakeLock : kWakeUnlock, O_WRONLY | O_CLOEXEC);
    if (fd < 0) return;
    (void)!write(fd, kWakeName, sizeof kWakeName - 1);
    close(fd);
}
void screen_note(const char *what) {
    if (__atomic_add_fetch(&g_screen_notes, 1, __ATOMIC_SEQ_CST) <= 20) note("%s", what);
}
// A card registered and answered for (the handles stay while NFC is off, for the next registration).
bool card_registered() {
    if (__atomic_load_n(&g_handles[0], __ATOMIC_SEQ_CST) < 0) return false;
    pthread_mutex_lock(g_lock);
    bool have = g_have_card;
    pthread_mutex_unlock(g_lock);
    return have;
}
// Whether Sony's stop is held back now: the shim running, the setting on, a card registered.
bool hold_wanted() {
    return __atomic_load_n(&g_shim_on, __ATOMIC_SEQ_CST) && card_registered() && access(kScreenOff, F_OK) == 0;
}
// The stop held back, made now (under g_sony_lock): `stop` false when the stack stopped on its own.
void unhold(bool stop, const char *why) {
    if (!__atomic_load_n(&g_held, __ATOMIC_SEQ_CST)) return;
    __atomic_store_n(&g_held, 0, __ATOMIC_SEQ_CST);
    if (stop && g_real_end2) g_real_end2();
    wake_lock(false);
    screen_note(why);
}
// The watcher's turn: the stop held back, once no card is registered or the setting is off (the
// stack off: nothing to stop). Then the receiver off again after Sony's start, if a card is emulated.
void screen_watch(bool active) {
    if (__atomic_load_n(&g_held, __ATOMIC_SEQ_CST)) {
        pthread_mutex_lock(g_sony_lock);
        if (!active) unhold(false, "screen-off hold: NFC went off");
        else if (!card_registered() || access(kScreenOff, F_OK) != 0) unhold(true, "screen-off hold: stopped as Sony asked (no card, or the setting off)");
        pthread_mutex_unlock(g_sony_lock);
    }
    if (__atomic_exchange_n(&g_receiver_again, 0, __ATOMIC_SEQ_CST) && active && card_registered()) {
        pthread_mutex_lock(g_sony_lock);      // (not while Sony stops or starts discovery)
        bool stopped = false;
        if (!__atomic_load_n(&g_held, __ATOMIC_SEQ_CST)) set_receiver(false, &stopped);
        if (stopped) p_start_discovery();
        pthread_mutex_unlock(g_sony_lock);
    }
}

// The read's result for pmnfc, through a rename: seq, state (waiting, done, cancelled, nfc-off, busy,
// timeout, unavailable), and when done the IDm, PMm, system code, S_PAD0 and the ID block (if read).
void read_result(const char *seq, const char *state) {
    char out[256], h[33];
    int n = 0;
    auto add = [&](const char *s) { for (int i = 0; s[i] && n < (int)sizeof out - 1; i++) out[n++] = s[i]; };
    add("seq="); add(seq); add("\nstate="); add(state); add("\n");
    if (str_eq(state, "done")) {
        hex(g_rd_idm, 8, h); add("idm="); add(h); add("\n");
        hex(g_rd_pmm, 8, h); add("pmm="); add(h); add("\n");
        if (g_rd_sc >= 0) { uint8_t s[2] = {(uint8_t)(g_rd_sc >> 8), (uint8_t)g_rd_sc}; hex(s, 2, h); add("system="); add(h); add("\n"); }
        if (g_rd_have_spad0) {
            hex(g_rd_spad0, 16, h); add("spad0="); add(h); add("\n");
            hex(g_rd_idblock, 16, h); add("idblock="); add(h); add("\n");
        }
    }
    out[n] = 0;
    int fd = open(kReadTmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return;
    bool ok = write(fd, out, (size_t)n) == n;
    close(fd);
    if (ok) rename(kReadTmp, kReadOut);
}
// "seq=N" from the request file ("" when there is none)
void read_seq(char *seq, int max) {
    char req[64];
    read_text(kReadReq, req, sizeof req);
    seq[0] = 0;
    const char *v = req;
    while (*v && !(v[0] == 's' && v[1] == 'e' && v[2] == 'q' && v[3] == '=')) v++;
    if (!*v) return;
    v += 4;
    int i = 0;
    while (v[i] >= '0' && v[i] <= '9' && i < max - 1) { seq[i] = v[i]; i++; }
    seq[i] = 0;
}
#ifdef NFCEMU_HOST_TEST
const int kReadHoldMs = 3000, kReadPollHoldMs = 200, kPresenceMs = 60;
#else
const int kReadHoldMs = 15000;       // a read card is waited for to be taken away, at most this long
const int kReadPollHoldMs = 5000;    // then Sony's polling stays off this long more
const int kPresenceMs = 300;         // a presence Polling this often; two unanswered: the card is gone
#endif
bool wait_for(int *flag, int want_min, int ms) {
    for (int t = 0; t < ms; t += 20) {
        if (__atomic_load_n(flag, __ATOMIC_SEQ_CST) >= want_min) return true;
        usleep(20 * 1000);
    }
    return false;
}
// Reads one card (30 s at most; the request file gone or renumbered cancels), says what it read,
// waits up to 15 s more for the card to be taken away (presence Pollings; a new request ends it),
// then gives the reader back: exclusive control released, Sony's discovery started again (the chosen
// card's emulation entries stay registered and listen again with it), unless the new request takes
// it at once. A card still held then: Sony's polling stays off a few seconds more.
void read_card(const char *seq) {
    if (!p_req_excl || !p_rel_excl) { read_result(seq, "unavailable"); return; }
    read_result(seq, "waiting");
    note("read: waiting for a card");
    p_stop_discovery();
    usleep(200 * 1000);
    __atomic_store_n(&g_rd_step, 0, __ATOMIC_SEQ_CST);
    __atomic_store_n(&g_rd_gone, 0, __ATOMIC_SEQ_CST);
    __atomic_store_n(&g_rd_excl, 0, __ATOMIC_SEQ_CST);
    tNFA_STATUS st = p_req_excl(NFA_TECHNOLOGY_MASK_F, 0, nfcemu_read_cback, nfcemu_read_ndef_cback);
    if (st != 0 || !wait_for(&g_rd_excl, 1, 2000) || __atomic_load_n(&g_rd_excl, __ATOMIC_SEQ_CST) != 1) {
        note("read: the reader was not given (status %s%d)", "", st);
        if (st == 0) p_rel_excl();
        usleep(200 * 1000);
        p_start_discovery();
        read_result(seq, "busy");
        return;
    }
    const char *state = "timeout";
    char now[24];
    for (int t = 0; t < 30000; t += 100) {
        if (__atomic_load_n(&g_rd_step, __ATOMIC_SEQ_CST) == 3) { state = "done"; break; }
        read_seq(now, sizeof now);
        if (!str_eq(now, seq)) { state = "cancelled"; break; }
        usleep(100 * 1000);
    }
    bool held = false, next = false;
    if (str_eq(state, "done")) {
        char h[17];
        hex(g_rd_idm, 8, h);
        note(g_rd_have_spad0 ? "read: %s, with S_PAD0 and ID" : "read: %s", h);
        read_result(seq, state);                 // the form fills in now; the reader is kept a while
        static const uint8_t poll[] = {0x06, 0x00, 0xFF, 0xFF, 0x00, 0x00};
        int misses = 0;
        held = true;
        for (int t = 0; t < kReadHoldMs; t += kPresenceMs) {
            if (__atomic_load_n(&g_rd_gone, __ATOMIC_SEQ_CST)) { held = false; break; }
            read_seq(now, sizeof now);
            if (now[0] && !str_eq(now, seq)) { next = true; held = false; break; }   // read again: at once
            int before = __atomic_load_n(&g_rd_seen, __ATOMIC_SEQ_CST);
            rd_send(poll, sizeof poll);
            usleep(kPresenceMs * 1000);
            if (__atomic_load_n(&g_rd_seen, __ATOMIC_SEQ_CST) != before) misses = 0;
            else if (++misses >= 2) { held = false; break; }
        }
        note(next ? "read: another read asked for" : held ? "read: the card is still held" : "read: the card was taken away");
    }
    p_rel_excl();
    wait_for(&g_rd_excl, 3, 2000);
    usleep(200 * 1000);
    if (next) return;                            // the watcher takes the new request (discovery still stopped)
    bool stopped = true;                         // (discovery is stopped here)
    if (held) set_receiver(false, &stopped);     // Sony's polling off a while: the card may still be there
    p_start_discovery();
    if (held) {
        usleep(kReadPollHoldMs * 1000);
        pthread_mutex_lock(g_lock);
        bool emulating = g_have_card;            // (then the receiver stays off anyway)
        pthread_mutex_unlock(g_lock);
        stopped = false;
        if (!emulating) set_receiver(true, &stopped);
        if (stopped) p_start_discovery();
    }
    if (!str_eq(state, "done")) {
        note("read: %s", state);
        read_result(seq, state);
    }
}

bool is_nfc_service() {
#ifdef NFCEMU_HOST_TEST
    return true;
#else
    char buf[256];
    int n = read_text("/proc/self/cmdline", buf, sizeof buf);
    int a1 = 0;
    while (a1 < n && buf[a1]) a1++;          // argv[0]
    return a1 + 1 < n && str_eq(buf + a1 + 1, "NfcService");
#endif
}

// The NFC stack. On the player hagodaemon does not link it: Sony's framework (libpstcore) loads
// libNfcService.so, and with it libnfc-nci.so, after NfcService starts and into that library's own
// scope, so a global lookup at start finds nothing (seen on the player, r43's first install: the
// shim stayed inert). So: the loaded libnfc-nci.so by name (RTLD_NOLOAD: never loads it), else the
// global scope (the host test's stand-in), retried once a second until the stack is there.
void *nfa_sym(void *lib, const char *name) {
    void *p = lib ? dlsym(lib, name) : 0;
    return p ? p : dlsym(NFCEMU_RTLD_DEFAULT, name);
}
bool find_nfa() {
#ifdef NFCEMU_HOST_TEST
    void *lib = 0;
#else
    void *lib = dlopen("libnfc-nci.so", RTLD_NOW | RTLD_NOLOAD);
#endif
    p_is_active = (uint8_t(*)(void))nfa_sym(lib, "nfa_dm_is_active");
    p_register = (tNFA_STATUS(*)(uint16_t, uint8_t *, ConnCback))nfa_sym(lib, "NFA_CeRegisterFelicaSystemCodeOnDH");
    p_deregister = (tNFA_STATUS(*)(tNFA_HANDLE))nfa_sym(lib, "NFA_CeDeregisterFelicaSystemCodeOnDH");
    p_send_raw = (tNFA_STATUS(*)(uint8_t *, uint16_t, uint16_t))nfa_sym(lib, "NFA_SendRawFrame");
    p_start_discovery = (tNFA_STATUS(*)(void))nfa_sym(lib, "NFA_StartRfDiscovery");
    p_stop_discovery = (tNFA_STATUS(*)(void))nfa_sym(lib, "NFA_StopRfDiscovery");
    p_set_config = (tNFA_STATUS(*)(uint8_t, uint8_t, uint8_t *))nfa_sym(lib, "NFA_SetConfig");   // optional
    p_req_excl = (tNFA_STATUS(*)(uint8_t, void *, ConnCback, ConnCback))nfa_sym(lib, "NFA_RequestExclusiveRfControl");   // optional
    p_rel_excl = (tNFA_STATUS(*)(void))nfa_sym(lib, "NFA_ReleaseExclusiveRfControl");
    p_disable_poll = (tNFA_STATUS(*)(void))nfa_sym(lib, "NFA_DisablePolling");   // optional
    p_enable_poll = (tNFA_STATUS(*)(uint8_t))nfa_sym(lib, "NFA_EnablePolling");
    return p_is_active && p_register && p_deregister && p_send_raw && p_start_discovery && p_stop_discovery;
}

void *watcher(void *) {
#ifdef NFCEMU_HOST_TEST
    const int kNfaTries = 1;
#else
    const int kNfaTries = 300;               // 5 minutes
#endif
    int tries = 0;
    while (!find_nfa()) {
        if (++tries >= kNfaTries) {
            note("libnfc-nci functions not found; staying inert");
            set_status(false, "", "no-nfa");
            // (the status folder may not be there yet: pmnfc makes it after boot)
            for (;;) {
                flush_status();
#ifdef NFCEMU_HOST_TEST
                return 0;
#else
                usleep(5000 * 1000);
#endif
            }
        }
        usleep(1000 * 1000);
    }
    bool said_watching = false;

    int in = -1, wd = -1;
#ifndef NFCEMU_HOST_TEST
    in = inotify_init1(O_NONBLOCK | O_CLOEXEC);
#endif
    static char want[2048], applied[2048];
    bool have_applied = false, applied_active = false;
    char read_done[24] = "";              // the last read request handled
    for (;;) {
#ifndef NFCEMU_HOST_TEST
        if (in >= 0 && wd < 0)                // the helper makes the directory after boot
            wd = inotify_add_watch(in, NFCEMU_UI_DIR, IN_CLOSE_WRITE | IN_MOVED_TO | IN_MOVED_FROM | IN_DELETE | IN_CREATE);
        if (wd < 0) { usleep(5000 * 1000); continue; }
#endif
        if (!said_watching) {                 // (the launcher has made the log folder by now)
            note("watching %s", kActive);
            said_watching = true;
        }
        read_text(kActive, want, sizeof want);
        bool active = p_is_active() != 0;
        if (!have_applied || active != applied_active || !str_eq(want, applied)) {
            if (!active) {
                // NFC off, or not up yet: nothing is called. The handle is kept: when the stack is active
                // again, apply() deregisters it first (a no-op if the stack forgot it, as a full disable
                // does; the stack takes its messages in order) and registers the chosen card again.
                if (have_applied && applied_active) note("NFC went off");
                drop_card();
                __atomic_store_n(&g_poll_off, 0, __ATOMIC_SEQ_CST);   // a full NFC disable resets the poll config
                set_status(false, "", "");
            } else {
                apply(want);
            }
            for (int i = 0; i < (int)sizeof applied; i++) { applied[i] = want[i]; if (!want[i]) break; }
            applied_active = active;
            have_applied = true;
        }
        screen_watch(active);                  // r45
        // r43: a card to read (Add a card's Read from a card)
        char seq[24];
        read_seq(seq, sizeof seq);
        if (!seq[0]) read_done[0] = 0;         // (pmnfc took it back: the next request is new, whatever its number)
        if (seq[0] && !str_eq(seq, read_done)) {
            for (int i = 0; i < (int)sizeof read_done; i++) { read_done[i] = seq[i]; if (!seq[i]) break; }
            if (!active) read_result(seq, "nfc-off");
            else read_card(seq);
        }
        flush_status();
        // Sleep until the UI directory changes, at most 2 s while a card is chosen (to notice the
        // stack going off and on) and 30 s otherwise.
        int timeout = want[0] ? 2000 : 30000;
#ifdef NFCEMU_HOST_TEST
        (void)in; (void)wd; (void)timeout;
        usleep(NFCEMU_HOST_POLL_MS * 1000);
#else
        struct pollfd p = {in, POLLIN, 0};
        if (poll(&p, 1, timeout) > 0) {
            char drain[1024];
            while (read(in, drain, sizeof drain) > 0) {}
            usleep(50 * 1000);                // let a rename settle
        }
#endif
    }
    return 0;
}

}  // namespace

// r45: NfcService's calls into the stack, through here (see the top). Any process, the shim on or not:
// without the setting, a card or the stack's own function, each is the stack's call as it was.
extern "C" __attribute__((visibility("default"))) int NF_end2(void) {
    if (!g_real_end2) g_real_end2 = (NfVoid)stack_fn("NF_end2");
    if (!g_real_end2) return -2;              // (the stack's own answer when it cannot stop)
    pthread_mutex_lock(g_sony_lock);
    int r = 0;
    if (__atomic_load_n(&g_held, __ATOMIC_SEQ_CST)) {
        // (held already: Sony stopping again without a start between)
    } else if (hold_wanted()) {
        __atomic_store_n(&g_held, 1, __ATOMIC_SEQ_CST);
        wake_lock(true);
        screen_note("screen-off hold: Sony's stop held back, the card stays");
    } else {
        r = g_real_end2();
    }
    pthread_mutex_unlock(g_sony_lock);
    return r;
}
extern "C" __attribute__((visibility("default"))) int NF_start2(void *data, unsigned len, unsigned mode, unsigned r3) {
    if (!g_real_start2) g_real_start2 = (NfStart2)stack_fn("NF_start2");
    if (!g_real_end2) g_real_end2 = (NfVoid)stack_fn("NF_end2");
    if (!g_real_start2) return -2;
    pthread_mutex_lock(g_sony_lock);
    unhold(true, "screen-off hold: Sony's start, its stop made first");
    int r = g_real_start2(data, len, mode, r3);
    pthread_mutex_unlock(g_sony_lock);
    __atomic_store_n(&g_poll_off, 0, __ATOMIC_SEQ_CST);        // Sony's start turned its reader on
    __atomic_store_n(&g_receiver_again, 1, __ATOMIC_SEQ_CST);
    return r;
}
extern "C" __attribute__((visibility("default"))) int NF_terminate(void) {
    if (!g_real_terminate) g_real_terminate = (NfVoid)stack_fn("NF_terminate");
    if (!g_real_terminate) return -2;
    pthread_mutex_lock(g_sony_lock);
    unhold(false, "screen-off hold: NFC closed");
    int r = g_real_terminate();
    pthread_mutex_unlock(g_sony_lock);
    return r;
}

// Loaded into NfcService by the preload wrapper. The watcher thread does all the work.
__attribute__((constructor)) static void nfcemu_init() {
    if (!is_nfc_service()) return;
    if (access(kOff, F_OK) == 0) return;
    __atomic_store_n(&g_shim_on, 1, __ATOMIC_SEQ_CST);
#ifdef NFCEMU_HOST_TEST
    pthread_t th;
    if (pthread_create(&th, 0, watcher, 0) == 0) pthread_detach(th);
#else
    unsigned long th;
    if (pthread_create(&th, 0, watcher, 0) == 0) pthread_detach(th);
#endif
}
