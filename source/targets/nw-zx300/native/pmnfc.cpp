// Patchman NW-ZX300 port (r43): the card emulator's helper. The emulation itself runs inside Sony's
// NfcService (nfcemu.cpp, preload/NfcService.so); this program is everything around it.
//
//     pmnfc serve [CARD-DIR [UI-DIR [SHIM-DIR [RUNTIME-DIR [BACKLIGHT [KEY-DEVICE [MASS-STORAGE [APP-DIR]]]]]]]]   the bridge, started by the launcher (one per boot)
//     pmnfc card <CARD-FILE>                        check a card file: the card it describes
//     pmnfc felica <CARD-FILE> <FRAME-HEX>...       answer FeliCa frames in turn as that card would
//     pmnfc selftest                                a quick proof the engine works on this build
//
// serve: the owner puts card files (pmnfc_core.h, "The card file") in CARD-DIR, /contents/NFC by
// default: the Walkman's storage, which a computer sees over USB; a card's name is its file name
// without ".txt". The panel (ui/nfc, NfcState.qml) reads UI-DIR/state.json and writes one command per
// file, UI-DIR/cmd.0 .. cmd.7: `refresh`, `emulate <name>`, `stop`, and (r43) `add <name>` followed by
// the card file's lines (a card made on the Walkman), `open <name>` (the card file's text, for the
// page's edit form), `edit <old>` followed by the new name and the card's lines, and `remove
// <name>`. serve reads and deletes each
// command (as btrx does), writes the chosen card's file to UI-DIR/active for the shim (or deletes it
// to stop), reads the shim's SHIM-DIR/status, and rewrites state.json (through a rename, only on a
// change). It sleeps in poll() on inotify, so it costs nothing while nothing happens. Cards are only
// ever opened by the names serve found in CARD-DIR itself, so a command cannot name another file.
// Defaults: UI-DIR /tmp/patchman-nfc/ui, SHIM-DIR /tmp/patchman-nfc/shim (made mode 1777 here, since
// NfcService may run as another user than the launcher's helpers).
//
// Emulation with the screen off (r45, owner's request: the page's Options menu): `screen-off on` makes
// RUNTIME-DIR/nfcemu-screen-off (/data/sony-peq/runtime by default: kept across restarts), which the
// shim looks at when Sony's service stops NFC as the screen goes off, `screen-off off` deletes it;
// state.json "screenOff" says whether it is there.
//
// A read with the screen off (r45, owner: "card emulator scanned screen, when screen is off, wake it
// up and show that screen", "only when keep emulating while screen is off is enabled"): when the
// shim's count of reads by other readers (SHIM-DIR/reads) goes up while RUNTIME-DIR/nfcemu-screen-off
// is there and the backlight (BACKLIGHT, /sys/class/leds/lcd-backlight/brightness) is 0, serve
// presses the power button once (a press and its release written to its input device, KEY-DEVICE: by
// default the one named mtk-kpd, MediaTek's keypad driver, event0 on the ZX300, as its driver reports one), which wakes the screen as the button does; the
// card emulator's splash (ui/nfc/NfcSplash.qml) waits for the screen and shows the read. Never with
// the screen on, where the press would turn it off; a count from before serve started wakes nothing.
//
// USB mass storage (r45, owner: "stop NFC Emulation when Mass Storage is on"): while the kernel's USB
// gadget shares a disk with a computer (MASS-STORAGE: by default the Walkman's LUN files, LUN 0 its
// storage, 1 its SD card), the emulated card stops (state.json's message "Stopped for USB mass
// storage") and `emulate` starts none. What wakes serve for it is the app hook's state in APP-DIR
// (/tmp/patchman-app/state, renamed into place as the app changes Sony's function: "func 6" is its
// mass storage mode); while a card is on in that mode the LUNs are looked at once a second.
//
// Reading a card (r43, owner's request: Add a card's Read from a card): `read` asks the shim to read
// the next card held to the N mark (UI-DIR/read, "seq=N"); the shim answers in SHIM-DIR/read (state,
// IDm, PMm, system code, SPAD0). serve turns that into state.json "read": its number, its state
// (waiting, done, cancelled, nfc-off, busy, timeout, unavailable) and, when done, the card's IDm
// (a FeliCa card). `read-stop` takes the request back.
//
// A local build (-DPMNFC_PERSONAL) adds its own card types' part of this program from
// pmnfc_personal_helper.h, which is not part of this tree (see pmnfc_core.h).
//
// The card / felica / selftest modes need only libc and are the same on the Mac (the host test
// builds this file with -DPM_HOST) and on the player.
#include "pmnfc_core.h"

#ifdef PM_HOST
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#ifndef PMNFC_HOST_POLL_MS
#define PMNFC_HOST_POLL_MS 20
#endif
#else
#include <stddef.h>
#include <stdint.h>
extern "C" {
int open(const char *, int, ...);
int read(int, void *, size_t);
int write(int, const void *, size_t);
int close(int);
int rename(const char *, const char *);
int unlink(const char *);
int mkdir(const char *, unsigned);
int chmod(const char *, unsigned);
int dprintf(int, const char *, ...);
int usleep(unsigned);                   // r45 (the power button's press and release)
size_t strlen(const char *);
int strcmp(const char *, const char *);
int strncmp(const char *, const char *, size_t);
void _exit(int);
void abort();
struct pm_dirent64 {                    // glibc's struct dirent64 (d_name at offset 19)
    uint64_t d_ino;
    int64_t d_off;
    unsigned short d_reclen;
    unsigned char d_type;
    char d_name[256];
};
void *opendir(const char *);
pm_dirent64 *readdir64(void *);
int closedir(void *);
int socket(int, int, int);
int bind(int, const void *, unsigned);
int inotify_init1(int);
int inotify_add_watch(int, const char *, unsigned);
struct pollfd { int fd; short events, revents; };
int poll(struct pollfd *, unsigned long, int);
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
#define O_APPEND 02000
#define O_NONBLOCK 04000
#define O_CLOEXEC 02000000
#define POLLIN 1
#define IN_CLOSE_WRITE 0x00000008
#define IN_MOVED_FROM 0x00000040
#define IN_MOVED_TO 0x00000080
#define IN_DELETE 0x00000200
#endif

using namespace pmnfc;

namespace {

void to_hex(const uint8_t *b, int n, char *out) {
    static const char H[] = "0123456789ABCDEF";
    for (int i = 0; i < n; i++) { out[2 * i] = H[b[i] >> 4]; out[2 * i + 1] = H[b[i] & 15]; }
    out[2 * n] = 0;
}

void copy_str(char *dst, const char *src, int max) {
    int i = 0;
    for (; src[i] && i < max - 1; i++) dst[i] = src[i];
    dst[i] = 0;
}

// The whole file into buf (NUL-terminated). -1 if it cannot be opened, else its length; with strict,
// a file longer than the buffer counts as unreadable (-1).
int read_text(const char *path, char *buf, int max, bool strict = false) {
    buf[0] = 0;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    int n = 0, r;
    while (n < max - 1 && (r = (int)read(fd, buf + n, (size_t)(max - 1 - n))) > 0) n += r;
    char extra;
    bool more = n == max - 1 && read(fd, &extra, 1) > 0;
    close(fd);
    buf[n] = 0;
    return (strict && more) ? -1 : n;
}

// Writes text to path through path.tmp and a rename, so a reader never sees half of it.
bool write_atomic(const char *path, const char *text, int n) {
    char tmp[256];
    int pl = (int)strlen(path);
    if (pl + 5 > (int)sizeof tmp) return false;
    for (int i = 0; i < pl; i++) tmp[i] = path[i];
    copy_str(tmp + pl, ".tmp", 5);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return false;
    bool ok = write(fd, text, (size_t)n) == n;
    close(fd);
    return ok && rename(tmp, path) == 0;
}

// mkdir -p, then the mode asked for (umask does not apply to chmod).
void make_dir(const char *path, unsigned mode) {
    char p[256];
    copy_str(p, path, sizeof p);
    for (char *s = p + 1; *s; s++)
        if (*s == '/') { *s = 0; mkdir(p, 0755); *s = '/'; }
    mkdir(p, mode);
    chmod(p, mode);
}

struct Json {                          // plain data: no constructor (the player build has no C++ runtime)
    char d[16384];
    int n;
    bool full;
    void put(char c) {
        if (n < (int)sizeof d - 1) d[n++] = c;
        else full = true;
    }
    void raw(const char *s) { while (*s) put(*s++); }
    void str(const char *s) {
        static const char H[] = "0123456789abcdef";
        put('"');
        for (; *s; s++) {
            unsigned char c = (unsigned char)*s;
            if (c == '"' || c == '\\') { put('\\'); put((char)c); }
            else if (c < 0x20) { raw("\\u00"); put(H[c >> 4]); put(H[c & 15]); }
            else put((char)c);
        }
        put('"');
    }
};

Json g_json;

// A `key=value` line's value, or "" if absent.
void line_value(const char *text, const char *key, char *out, int max) {
    out[0] = 0;
    int kl = (int)strlen(key);
    for (const char *l = text; *l;) {
        if (!strncmp(l, key, (size_t)kl) && l[kl] == '=') {
            int i = 0;
            for (const char *v = l + kl + 1; *v && *v != '\n' && *v != '\r' && i < max - 1; v++) out[i++] = *v;
            out[i] = 0;
            return;
        }
        while (*l && *l != '\n') l++;
        if (*l) l++;
    }
}

#ifdef PMNFC_PERSONAL
#include "pmnfc_personal_helper.h"   // a local build's own card types' part (not in this tree)
#endif

// --- one-shot modes -------------------------------------------------------------------------

// A card file's text as the engine should see it (a local build may resolve its own types' IDm).
int card_from_file_text(const char *text, FelicaCard *c, char type[16]) {
#ifdef PMNFC_PERSONAL
    return personal_from_file_text(text, c, type);
#else
    return card_from_text(text, c, type);
#endif
}

bool load_card(const char *path, FelicaCard *c, char type[16]) {
    char buf[4096];
    if (read_text(path, buf, sizeof buf, true) < 0) { dprintf(2, "pmnfc: cannot read %s\n", path); return false; }
    int e = card_from_file_text(buf, c, type);
    if (e != CARD_OK) { dprintf(2, "pmnfc: %s: %s\n", path, card_error_text(e)); return false; }
    return true;
}

int cmd_card(const char *path) {
    FelicaCard c;
    char type[16], idm[17];
    if (!load_card(path, &c, type)) return 1;
    to_hex(c.idm, 8, idm);
    dprintf(1, "type: %s\nidm: %s\nsystem: %04X\n", type, idm, c.system_code);
    if (c.profile == FELICA_PROFILE_LITE_S) { char k[33]; to_hex(c.ck, 16, k); dprintf(1, "card key: %s\n", k); }
#ifdef PMNFC_PERSONAL
    personal_card_info(&c, type, idm);
#endif
    return 0;
}

// Answers each FRAME in turn as one card would (one session: r43, a challenge written to RC is
// there for the MAC_A read after it): a "response:" line per frame.
int cmd_felica(const char *path, int nframes, char **frames) {
    FelicaCard c;
    char type[16];
    if (!load_card(path, &c, type)) return 1;
    for (int f = 0; f < nframes; f++) {
        const char *framehex = frames[f];
        int hl = (int)strlen(framehex), fl = hl / 2;
        uint8_t frame[256];
        if (fl < 2 || fl > 255 || hl != 2 * fl) { dprintf(2, "pmnfc: bad FRAME\n"); return 1; }
        for (int i = 0; i < fl; i++) {
            int hi = hexval(framehex[2 * i]), lo = hexval(framehex[2 * i + 1]);
            if (hi < 0 || lo < 0) { dprintf(2, "pmnfc: bad FRAME hex\n"); return 1; }
            frame[i] = (uint8_t)(hi << 4 | lo);
        }
        uint8_t resp[256];
        int rl = 0;
        if (felica_handle(&c, frame, fl, resp, &rl)) {
            char hex[2 * 256 + 1];
            to_hex(resp, rl, hex);
            dprintf(1, "response: %s\n", hex);
        } else {
            dprintf(1, "response: (none: not for this card, or cut short)\n");
        }
    }
    return 0;
}

int cmd_selftest() {
    static const uint8_t idm[8] = {0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08};
    FelicaCard c;
    char type[16];
    bool ok = card_from_text("idm=0102030405060708\n", &c, type) == CARD_OK && c.system_code == 0x88B4;
    uint8_t poll[] = {0x06, 0x00, 0xFF, 0xFF, 0x00, 0x00}, resp[256];
    int rl;
    ok = ok && felica_handle(&c, poll, sizeof poll, resp, &rl) && resp[1] == 0x01 && memcmp(resp + 2, idm, 8) == 0;
    // the ID block (0x82) through 0x000B: the IDm, then zeros
    uint8_t rd[] = {16, 0x06, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x01, 0x0B, 0x00, 0x01, 0x80, 0x82};
    ok = ok && felica_handle(&c, rd, sizeof rd, resp, &rl) && rl == 29 && resp[10] == 0 && memcmp(resp + 13, idm, 8) == 0;
#ifdef PMNFC_PERSONAL
    ok = ok && personal_selftest();
#endif
    dprintf(1, ok ? "selftest: PASS\n" : "selftest: FAIL\n");
    return ok ? 0 : 1;
}

// --- serve ------------------------------------------------------------------------------------

const int MAX_CARDS = 32;
const int MAX_NAME = 64;

struct Card {
    char name[MAX_NAME + 1];
    char file[MAX_NAME + 6];             // the name as found, with its extension
    char type[16];                       // "invalid" for a file card_from_text refused
    char idm[17];
};

struct Serve {
    const char *card_dir, *ui_dir, *shim_dir, *runtime_dir;
    char state_path[200], active_path[200], status_path[200];
    char screen_off_path[200];           // r45: emulation with the screen off (the shim reads it)
    char reads_path[200];                // r45: the shim's count of reads by other readers
    const char *backlight, *key_device;  // r45: the screen's backlight, the power button's input device
    int last_reads;                      // r45: the count serve last saw (-1 before the first)
    const char *mass_storage;            // r45: a file the kernel fills while USB mass storage is on ("": the Walkman's)
    const char *app_dir;                 // r45: the hook's folder (its state's "func 6": Sony's mass storage)
    char app_state[200];
    bool in_mass_storage;
    Card cards[MAX_CARDS];
    int ncards;
    char active[MAX_NAME + 1];           // the chosen card's name, "" for none
    char active_idm[17];
    char message[64];                    // a key the panel translates (NfcText.js)
    char add_result[64];                 // r43: the last add's result (a key; "Card added"), its own
    int add_seq;                         // field, whatever the emulator's state says; counted per add
    int next_cmd;
    int read_seq;                        // r43: the last read asked for
    char read_state[16];                 // "" (none), waiting, done, cancelled, nfc-off, busy, timeout, unavailable
    char read_idm[17], read_type[16], read_system[8], read_path[200], read_out_path[200];
    int open_seq;                        // r43: the last `open` (the edit form's card), counted
    char open_name[MAX_NAME + 1];
    char open_text[2048];                // its file's text ("" when it was not there)
    char written[16384];                 // the state.json last written
};

bool ends_txt(const char *name, int n) {
    if (n < 5) return false;
    const char *e = name + n - 4;
    return e[0] == '.' && (e[1] | 32) == 't' && (e[2] | 32) == 'x' && (e[3] | 32) == 't';
}

int name_cmp(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return (unsigned char)*a - (unsigned char)*b;
}

void path_join(char *out, int max, const char *dir, const char *name) {
    int n = 0;
    for (const char *s = dir; *s && n < max - 2; s++) out[n++] = *s;
    out[n++] = '/';
    for (const char *s = name; *s && n < max - 1; s++) out[n++] = *s;
    out[n] = 0;
}

void scan_cards(Serve *sv) {
    sv->ncards = 0;
#ifdef PM_HOST
    DIR *d = opendir(sv->card_dir);
#else
    void *d = opendir(sv->card_dir);
#endif
    if (!d) return;
    for (;;) {
#ifdef PM_HOST
        struct dirent *e = readdir(d);
#else
        pm_dirent64 *e = readdir64(d);
#endif
        if (!e) break;
        const char *fn = e->d_name;
        int n = (int)strlen(fn);
        // Skip hidden files (a Mac leaves "._name.txt" beside each file it copies to a FAT drive).
        if (fn[0] == '.' || !ends_txt(fn, n) || n - 4 > MAX_NAME || sv->ncards == MAX_CARDS) continue;
        Card *c = &sv->cards[sv->ncards];
        copy_str(c->file, fn, sizeof c->file);
        copy_str(c->name, fn, n - 4 + 1);
        char path[512], text[4096];
        path_join(path, sizeof path, sv->card_dir, fn);
        FelicaCard fc;
        char type[16];
        if (read_text(path, text, sizeof text, true) >= 0 && card_from_file_text(text, &fc, type) == CARD_OK) {
            copy_str(c->type, type, sizeof c->type);
            to_hex(fc.idm, 8, c->idm);
        } else {
            copy_str(c->type, "invalid", sizeof c->type);
            c->idm[0] = 0;
        }
        sv->ncards++;
    }
    closedir(d);
    for (int i = 1; i < sv->ncards; i++)                       // by name
        for (int j = i; j > 0 && name_cmp(sv->cards[j - 1].name, sv->cards[j].name) > 0; j--) {
            Card t = sv->cards[j];
            sv->cards[j] = sv->cards[j - 1];
            sv->cards[j - 1] = t;
        }
}

void stop_card(Serve *sv) {
    unlink(sv->active_path);
    sv->active[0] = 0;
    sv->active_idm[0] = 0;
}

void emulate(Serve *sv, const char *name) {
    if (sv->in_mass_storage) { copy_str(sv->message, "Stopped for USB mass storage", sizeof sv->message); return; }   // r45
    scan_cards(sv);
    const Card *c = 0;
    for (int i = 0; i < sv->ncards; i++)
        if (str_eq(sv->cards[i].name, name)) c = &sv->cards[i];
    if (!c) { copy_str(sv->message, "Card not found", sizeof sv->message); return; }
    if (str_eq(c->type, "invalid")) { copy_str(sv->message, "Not a valid card file", sizeof sv->message); return; }
    char path[512], text[4096 + MAX_NAME + 160];   // the file, then name=, idm= and a local build's lines (< 96)
    path_join(path, sizeof path, sv->card_dir, c->file);
    int n = read_text(path, text, 4096, true);
    if (n < 0) { copy_str(sv->message, "Card not found", sizeof sv->message); return; }
    // The card file as it is, then its name (card_from_text ignores the name= line) and its IDm as
    // pmnfc resolved it (after the file's lines, so it is the one used; the same as the file's own,
    // unless a local build's card type has its IDm from pmnfc).
    const char *extra = "";
#ifdef PMNFC_PERSONAL
    extra = personal_active_extra();         // a local build's own lines for the shim
#endif
    const char *parts[] = {"\nname=", c->name, "\nidm=", c->idm, "\n", extra};
    for (const char *p : parts)
        for (int i = 0; p[i]; i++) text[n++] = p[i];
    text[n] = 0;
    if (!write_atomic(sv->active_path, text, n)) { copy_str(sv->message, "Could not start the card", sizeof sv->message); return; }
    copy_str(sv->active, c->name, sizeof sv->active);
    copy_str(sv->active_idm, c->idm, sizeof sv->active_idm);
    sv->message[0] = 0;
}

// r43 (owner's request): a card added on the Walkman (the page's Add a card): "add NAME", then the
// card file's own lines. It is checked as a card file is (card_from_text) and written as
// CARD-DIR/NAME.txt (through NAME.txt.tmp and a rename), never over a card that is there (names
// compared without case, as the storage's FAT does); NAME is a plain file name. The message says
// why a card was not added (keys the page translates, NfcText.js), or "Card added": state.json's
// "add", with "addSeq" counting the adds, apart from "message" (which the emulator's state sets).
const char *add_error_key(int e) {
    switch (e) {
    case CARD_NO_ID: return "Enter the card's ID";
    case CARD_BAD_IDM: return "A card ID is 16 hex digits";
    case CARD_BAD_CK: return "A card key is 32 hex digits";
    }
#ifdef PMNFC_PERSONAL
    if (const char *k = personal_add_error_key(e)) return k;
#endif
    return "Not a valid card";
}
bool card_name_ok(const char *s) {
    int n = (int)strlen(s);
    if (n < 1 || n > 40 || s[0] == '.' || s[0] == ' ' || s[n - 1] == ' ' || s[n - 1] == '.') return false;
    const char *bad = "/\\:*?\"<>|";
    for (int i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (c < 0x20 || c == 0x7f) return false;
        for (int k = 0; bad[k]; k++)
            if (c == (unsigned char)bad[k]) return false;
    }
    return true;
}
bool same_name(const char *a, const char *b) {
    for (;; a++, b++) {
        char x = *a >= 'A' && *a <= 'Z' ? (char)(*a + 32) : *a, y = *b >= 'A' && *b <= 'Z' ? (char)(*b + 32) : *b;
        if (x != y) return false;
        if (!x) return true;
    }
}
void add_card(Serve *sv, char *rest) {
    sv->add_seq++;
    int nl = 0;
    while (rest[nl] && rest[nl] != '\n') nl++;
    if (!rest[nl]) { copy_str(sv->add_result, "Not a valid card", sizeof sv->message); return; }
    rest[nl] = 0;
    if (nl > 0 && rest[nl - 1] == '\r') rest[nl - 1] = 0;
    const char *name = rest, *body = rest + nl + 1;
    if (!card_name_ok(name)) { copy_str(sv->add_result, "Not a valid card name", sizeof sv->message); return; }
    FelicaCard c;
    char type[16];
    int e = card_from_file_text(body, &c, type);
    if (e != CARD_OK) { copy_str(sv->add_result, add_error_key(e), sizeof sv->message); return; }
    scan_cards(sv);
    for (int i = 0; i < sv->ncards; i++)
        if (same_name(sv->cards[i].name, name)) { copy_str(sv->add_result, "A card with this name already exists", sizeof sv->message); return; }
    char file[MAX_NAME + 6], path[512];
    int k = 0;
    for (const char *p = name; *p && k < MAX_NAME; p++) file[k++] = *p;
    for (const char *p = ".txt"; *p; p++) file[k++] = *p;
    file[k] = 0;
    path_join(path, sizeof path, sv->card_dir, file);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd >= 0) { close(fd); copy_str(sv->add_result, "A card with this name already exists", sizeof sv->message); return; }
    if (!write_atomic(path, body, (int)strlen(body))) { copy_str(sv->add_result, "Could not save the card", sizeof sv->message); return; }
    scan_cards(sv);
    copy_str(sv->add_result, "Card added", sizeof sv->message);
}

// r43 (owner's request): a card's file, for the page's edit form: "open NAME" -> state.json "open"
// {seq, name, text}, text "" when there is no such card.
void open_card(Serve *sv, const char *name) {
    scan_cards(sv);
    sv->open_seq++;
    copy_str(sv->open_name, name, sizeof sv->open_name);
    sv->open_text[0] = 0;
    for (int i = 0; i < sv->ncards; i++) {
        if (!str_eq(sv->cards[i].name, name)) continue;
        char path[512];
        path_join(path, sizeof path, sv->card_dir, sv->cards[i].file);
        if (read_text(path, sv->open_text, sizeof sv->open_text, true) < 0) sv->open_text[0] = 0;
    }
}

const Card *find_card(Serve *sv, const char *name) {
    scan_cards(sv);
    for (int i = 0; i < sv->ncards; i++)
        if (str_eq(sv->cards[i].name, name)) return &sv->cards[i];
    return 0;
}

// r43 (owner's request): "edit OLD", then the new name and the card file's lines: the card OLD saved
// again as NEW (which may be OLD), checked as an add is; a name another card has is refused. The old
// file goes when the name changed (not when only its case did: FAT sees one file). The emulated card
// follows its new name and lines. The answer is the add's ("Card saved", or why not).
void edit_card(Serve *sv, char *rest) {
    sv->add_seq++;
    char *old_name = rest;
    char *nl = old_name;
    while (*nl && *nl != '\n') nl++;
    if (!*nl) { copy_str(sv->add_result, "Not a valid card", sizeof sv->add_result); return; }
    *nl = 0;
    char *name = nl + 1;
    char *nl2 = name;
    while (*nl2 && *nl2 != '\n') nl2++;
    if (!*nl2) { copy_str(sv->add_result, "Not a valid card", sizeof sv->add_result); return; }
    *nl2 = 0;
    const char *body = nl2 + 1;
    if (!card_name_ok(name)) { copy_str(sv->add_result, "Not a valid card name", sizeof sv->add_result); return; }
    FelicaCard c;
    char type[16];
    int e = card_from_file_text(body, &c, type);
    if (e != CARD_OK) { copy_str(sv->add_result, add_error_key(e), sizeof sv->add_result); return; }
    const Card *old = find_card(sv, old_name);
    if (!old) { copy_str(sv->add_result, "Card not found", sizeof sv->add_result); return; }
    char old_file[MAX_NAME + 6];
    copy_str(old_file, old->file, sizeof old_file);
    for (int i = 0; i < sv->ncards; i++)
        if (same_name(sv->cards[i].name, name) && !str_eq(sv->cards[i].name, old_name)) {
            copy_str(sv->add_result, "A card with this name already exists", sizeof sv->add_result);
            return;
        }
    char file[MAX_NAME + 6], path[512], old_path[512];
    int k = 0;
    for (const char *p = name; *p && k < MAX_NAME; p++) file[k++] = *p;
    for (const char *p = ".txt"; *p; p++) file[k++] = *p;
    file[k] = 0;
    path_join(path, sizeof path, sv->card_dir, file);
    path_join(old_path, sizeof old_path, sv->card_dir, old_file);
    if (!write_atomic(path, body, (int)strlen(body))) { copy_str(sv->add_result, "Could not save the card", sizeof sv->add_result); return; }
    if (!same_name(old_name, name)) unlink(old_path);
    bool was_active = str_eq(sv->active, old_name);
    scan_cards(sv);
    if (was_active) emulate(sv, name);
    copy_str(sv->add_result, "Card saved", sizeof sv->add_result);
}

// r43 (owner's request): "remove NAME": its file deleted; if it is the emulated card, emulation stops.
void remove_card(Serve *sv, const char *name) {
    sv->add_seq++;
    const Card *c = find_card(sv, name);
    if (!c) { copy_str(sv->add_result, "Card not found", sizeof sv->add_result); return; }
    char path[512];
    path_join(path, sizeof path, sv->card_dir, c->file);
    if (unlink(path) != 0) { copy_str(sv->add_result, "Could not remove the card", sizeof sv->add_result); return; }
    if (str_eq(sv->active, name)) stop_card(sv);
    scan_cards(sv);
    copy_str(sv->add_result, "Card removed", sizeof sv->add_result);
}

void line_value(const char *text, const char *key, char *out, int max);   // (below)

void read_request(Serve *sv) {
    sv->read_seq++;
    char text[32] = "seq=";
    int n = 4, v = sv->read_seq;
    char d[12];
    int k = 0;
    do { d[k++] = (char)('0' + v % 10); v /= 10; } while (v && k < 11);
    while (k) text[n++] = d[--k];
    text[n++] = '\n';
    text[n] = 0;
    sv->read_idm[0] = sv->read_type[0] = sv->read_system[0] = 0;
#ifdef PMNFC_PERSONAL
    personal_read_reset();
#endif
    copy_str(sv->read_state, write_atomic(sv->read_path, text, n) ? "waiting" : "unavailable", sizeof sv->read_state);
}
void read_stop(Serve *sv) {
    unlink(sv->read_path);
    if (str_eq(sv->read_state, "waiting")) copy_str(sv->read_state, "cancelled", sizeof sv->read_state);
}
// The shim's answer to the request asked last, if it has one.
void read_poll(Serve *sv) {
    if (!str_eq(sv->read_state, "waiting")) return;
    char text[512], seq[16], state[16], want[16];
    if (read_text(sv->read_out_path, text, sizeof text) < 0) return;
    line_value(text, "seq", seq, sizeof seq);
    int n = 0, v = sv->read_seq;
    char d[12];
    int k = 0;
    do { d[k++] = (char)('0' + v % 10); v /= 10; } while (v && k < 11);
    while (k) want[n++] = d[--k];
    want[n] = 0;
    if (!str_eq(seq, want)) return;
    line_value(text, "state", state, sizeof state);
    if (!state[0] || str_eq(state, "waiting")) return;
    unlink(sv->read_path);                     // answered: the request is done
    if (str_eq(state, "done")) {
        char idm[20];
        uint8_t id[8];
        line_value(text, "idm", idm, sizeof idm);
        if (!parse_hex(idm, id, 8)) { copy_str(sv->read_state, "unavailable", sizeof sv->read_state); return; }
        to_hex(id, 8, sv->read_idm);
        copy_str(sv->read_type, "felica", sizeof sv->read_type);
        line_value(text, "system", sv->read_system, sizeof sv->read_system);
#ifdef PMNFC_PERSONAL
        personal_read(id, text, sv->read_type, state);   // a local build's own types (type, or another state)
#endif
    }
    copy_str(sv->read_state, state, sizeof sv->read_state);
}

void command(Serve *sv, char *cmd) {
    int n = (int)strlen(cmd);
    while (n > 0 && (cmd[n - 1] == '\n' || cmd[n - 1] == '\r' || cmd[n - 1] == ' ')) cmd[--n] = 0;
    int first = 0;                       // the first line only (an add's card lines are the owner's)
    while (cmd[first] && cmd[first] != '\n') first++;
    dprintf(1, "pmnfc: command: %.*s\n", first, cmd);
    if (str_eq(cmd, "refresh")) scan_cards(sv);
    else if (str_eq(cmd, "stop")) { stop_card(sv); sv->message[0] = 0; }
    else if (!strncmp(cmd, "emulate ", 8)) emulate(sv, cmd + 8);
    else if (!strncmp(cmd, "add ", 4)) add_card(sv, cmd + 4);
    else if (str_eq(cmd, "read")) read_request(sv);
    else if (str_eq(cmd, "read-stop")) read_stop(sv);
    else if (!strncmp(cmd, "open ", 5)) open_card(sv, cmd + 5);
    else if (!strncmp(cmd, "edit ", 5)) edit_card(sv, cmd + 5);
    else if (!strncmp(cmd, "remove ", 7)) remove_card(sv, cmd + 7);
    else if (str_eq(cmd, "screen-off on")) write_atomic(sv->screen_off_path, "", 0);    // r45
    else if (str_eq(cmd, "screen-off off")) unlink(sv->screen_off_path);
#ifdef PMNFC_PERSONAL
    else if (personal_command(cmd, sv->card_dir)) scan_cards(sv);   // a local build's own commands
#endif
}

// Commands are cmd.0 .. cmd.7, written in turn; read from the one after the last taken, so that
// they are taken in the order written even across the wrap from 7 to 0.
void read_commands(Serve *sv) {
    for (int k = 0; k < 8; k++) {
        int idx = (sv->next_cmd + k) % 8;
        char path[220], name[8] = "cmd.0", buf[512];
        name[4] = (char)('0' + idx);
        path_join(path, sizeof path, sv->ui_dir, name);
        int n = read_text(path, buf, sizeof buf);
        if (n < 0) continue;
        unlink(path);
        sv->next_cmd = idx + 1;
        if (n > 0) command(sv, buf);
    }
}

// r45: the shim's count of reads by other readers (0 before the first)
int reads_count(const Serve *sv) {
    char r[16];
    int v = 0;
    if (read_text(sv->reads_path, r, sizeof r) > 0)
        for (int i = 0; i < 9 && r[i] >= '0' && r[i] <= '9'; i++) v = v * 10 + (r[i] - '0');
    return v;
}

// r45: a new read: with the screen off and emulation with the screen off on, the power button's
// press and release (struct input_event: the time, which the kernel sets itself, then type, code,
// value; EV_KEY 1, KEY_POWER 116, EV_SYN 0)
struct KeyEvent { long sec, usec; unsigned short type, code; int value; };
void wake_for_read(const Serve *sv) {
    char b[8];
    if (read_text(sv->screen_off_path, b, sizeof b) < 0) return;            // the option is off
    int n = read_text(sv->backlight, b, sizeof b);
    if (n <= 0 || b[0] != '0' || (b[1] >= '0' && b[1] <= '9')) return;     // lit (or not known)
    int fd = open(sv->key_device, O_WRONLY | O_APPEND | O_CLOEXEC);
    if (fd < 0) { dprintf(1, "pmnfc: a read with the screen off: cannot open %s\n", sv->key_device); return; }
    KeyEvent e[2];
    for (int k = 0; k < 2; k++) { e[k].sec = 0; e[k].usec = 0; }
    e[0].type = 1; e[0].code = 116; e[0].value = 1;
    e[1].type = 0; e[1].code = 0; e[1].value = 0;
    bool ok = write(fd, e, sizeof e) == (int)sizeof e;
    usleep(60000);
    e[0].value = 0;
    ok = write(fd, e, sizeof e) == (int)sizeof e && ok;
    close(fd);
    dprintf(1, "pmnfc: a read with the screen off: %s\n", ok ? "the screen woken" : "the press was refused");
}

// r45 (owner: "stop NFC Emulation when Mass Storage is on"): Sony's USB mass storage is on when the
// kernel's USB gadget shares a disk with the computer (a LUN's file names it; the Walkman's storage
// and its SD card are LUNs 0 and 1). The app's own mode for it (FuncMode 6, Initial: the hook's state
// says "func 6") is what wakes serve (its folder is watched); the LUN files say whether it is on.
bool mass_storage_on(const Serve *sv) {
    static const char *const luns[] = {"/sys/class/android_usb/android0/f_mass_storage/lun/file",
                                       "/sys/class/android_usb/android0/f_mass_storage/lun1/file"};
    char b[8];
    if (sv->mass_storage[0]) return read_text(sv->mass_storage, b, sizeof b) > 0 && b[0] != '\n';
    for (int i = 0; i < 2; i++)
        if (read_text(luns[i], b, sizeof b) > 0 && b[0] != '\n') return true;
    return false;
}

#ifndef PM_HOST
// the hook's FuncMode (its state's "func N"), -1 when not known (the host build looks every tick)
int app_func(const Serve *sv) {
    char s[160];
    int n = read_text(sv->app_state, s, sizeof s);
    for (int i = 0; i + 5 < n; i++) {
        if (s[i] != 'f' || s[i + 1] != 'u' || s[i + 2] != 'n' || s[i + 3] != 'c' || s[i + 4] != ' ') continue;
        int v = 0, k = i + 5;
        if (s[k] < '0' || s[k] > '9') return -1;
        while (k < n && s[k] >= '0' && s[k] <= '9') v = v * 10 + (s[k++] - '0');
        return v;
    }
    return -1;
}
#endif

// mass storage on: the emulated card stops (with a message for the page), and none starts meanwhile
void check_mass_storage(Serve *sv) {
    bool on = mass_storage_on(sv);
    if (on != sv->in_mass_storage) {
        sv->in_mass_storage = on;
        dprintf(1, "pmnfc: USB mass storage %s\n", on ? "on" : "off");
    }
    if (on && sv->active[0]) {
        stop_card(sv);
        copy_str(sv->message, "Stopped for USB mass storage", sizeof sv->message);
        dprintf(1, "pmnfc: USB mass storage is on: the card stopped\n");
    }
}

void write_state(Serve *sv) {
    char status[256], nfc[8], card[24], error[32];
    bool have_shim = read_text(sv->status_path, status, sizeof status) >= 0;
    line_value(status, "nfc", nfc, sizeof nfc);
    line_value(status, "card", card, sizeof card);
    line_value(status, "error", error, sizeof error);
    const char *phase = "idle", *message = sv->message;
    if (!have_shim || str_eq(error, "no-nfa")) {
        phase = "error";
        message = "Card emulator unavailable";
    } else if (!str_eq(nfc, "on")) {
        phase = "off";
    } else if (sv->active[0]) {
        if (str_eq(card, sv->active_idm)) phase = "emulating";
        else if (str_eq(error, "bad-card")) { phase = "error"; message = "Not a valid card file"; }
        else if (str_eq(error, "register-failed")) { phase = "error"; message = "Could not start the card"; }
    }
    Json &j = g_json;
    j.n = 0;
    j.full = false;
    j.raw("{\"nfc\":");
    j.str(phase);
    j.raw(",\"active\":");
    j.str(sv->active);
    j.raw(",\"message\":");
    j.str(message);
    j.raw(",\"add\":");
    j.str(sv->add_result);
    j.raw(",\"addSeq\":");
    char seq[12];
    int sn = 0, sq = sv->add_seq;
    do { seq[sn++] = (char)('0' + sq % 10); sq /= 10; } while (sq && sn < 11);
    for (int a = 0; a < sn / 2; a++) { char x = seq[a]; seq[a] = seq[sn - 1 - a]; seq[sn - 1 - a] = x; }
    seq[sn] = 0;
    j.raw(seq);
    read_poll(sv);
    j.raw(",\"read\":{\"seq\":");
    {
        char d[12], s[12];
        int k = 0, n = 0, v = sv->read_seq;
        do { d[k++] = (char)('0' + v % 10); v /= 10; } while (v && k < 11);
        while (k) s[n++] = d[--k];
        s[n] = 0;
        j.raw(s);
    }
    j.raw(",\"state\":");
    j.str(sv->read_state);
    j.raw(",\"idm\":");
    j.str(sv->read_idm);
    j.raw(",\"type\":");
    j.str(sv->read_type);
    j.raw(",\"system\":");
    j.str(sv->read_system);
#ifdef PMNFC_PERSONAL
    personal_read_json(j);
#endif
    j.put('}');
    j.raw(",\"open\":{\"seq\":");
    {
        char d[12], s[12];
        int k = 0, n = 0, v = sv->open_seq;
        do { d[k++] = (char)('0' + v % 10); v /= 10; } while (v && k < 11);
        while (k) s[n++] = d[--k];
        s[n] = 0;
        j.raw(s);
    }
    j.raw(",\"name\":");
    j.str(sv->open_name);
    j.raw(",\"text\":");
    j.str(sv->open_text);
    j.put('}');
    {
        char none[2];
        j.raw(read_text(sv->screen_off_path, none, sizeof none) >= 0 ? ",\"screenOff\":true" : ",\"screenOff\":false");   // r45
    }
    {
        // r45 (owner: a splash on the Walkman when another reader reads the card): how many times a
        // reader has read the emulated card (the shim's count, SHIM-DIR/reads; 0 before the first)
        int v = reads_count(sv);
        char d[12], s[12];
        int k = 0, n = 0;
        do { d[k++] = (char)('0' + v % 10); v /= 10; } while (v && k < 11);
        while (k) s[n++] = d[--k];
        s[n] = 0;
        j.raw(",\"reads\":");
        j.raw(s);
    }
#ifdef PMNFC_PERSONAL
    personal_state_json(j);
#endif
    j.raw(",\"cards\":[");
    for (int i = 0; i < sv->ncards; i++) {
        if (i) j.put(',');
        j.raw("{\"name\":");
        j.str(sv->cards[i].name);
        j.raw(",\"type\":");
        j.str(sv->cards[i].type);
        j.raw(",\"id\":");
        j.str(sv->cards[i].idm);
        j.put('}');
    }
    j.raw("]}\n");
    j.d[j.n] = 0;
    if (j.full || str_eq(j.d, sv->written)) return;
    if (write_atomic(sv->state_path, j.d, j.n)) copy_str(sv->written, j.d, sizeof sv->written);
}

#ifndef PM_HOST
// One serve per boot (the launcher starts helpers again with the player): an abstract socket name
// is free again when its owner exits.
bool first_instance() {
    int fd = socket(1 /*AF_UNIX*/, 2 /*SOCK_DGRAM*/ | 02000000 /*SOCK_CLOEXEC*/, 0);
    if (fd < 0) return true;
    struct { unsigned short family; char path[108]; } sa = {1, {0}};
    static const char name[] = "patchman-pmnfc";
    for (int i = 0; name[i]; i++) sa.path[1 + i] = name[i];
    return bind(fd, &sa, (unsigned)(2 + 1 + sizeof name - 1)) == 0;   // the socket stays open
}
#endif

int cmd_serve(int argc, char **argv) {
    static Serve sv;
    sv.card_dir = argc > 2 ? argv[2] : "/contents/NFC";
    sv.ui_dir = argc > 3 ? argv[3] : "/tmp/patchman-nfc/ui";
    sv.shim_dir = argc > 4 ? argv[4] : "/tmp/patchman-nfc/shim";
    sv.runtime_dir = argc > 5 ? argv[5] : "/data/sony-peq/runtime";
    sv.backlight = argc > 6 ? argv[6] : "/sys/class/leds/lcd-backlight/brightness";   // r45
    sv.mass_storage = argc > 8 ? argv[8] : "";                                       // r45
    sv.app_dir = argc > 9 ? argv[9] : "/tmp/patchman-app";
    static char key_device[32] = "/dev/input/event0";
    if (argc > 7) {
        sv.key_device = argv[7];
    } else {
        // the power button's: the input device MediaTek's keypad driver made (event0 on the ZX300)
        for (int i = 0; i < 16; i++) {
            char ev[12] = "event", dir[48], path[64], name[24];
            int n = 5;
            if (i >= 10) ev[n++] = '1';
            ev[n++] = (char)('0' + i % 10);
            ev[n] = 0;
            path_join(dir, sizeof dir, "/sys/class/input", ev);
            path_join(path, sizeof path, dir, "device/name");
            n = read_text(path, name, sizeof name);
            if (n >= 7 && !strncmp(name, "mtk-kpd", 7) && (n == 7 || name[7] == '\n')) {
                path_join(key_device, sizeof key_device, "/dev/input", ev);
                break;
            }
        }
        sv.key_device = key_device;
    }
#ifndef PM_HOST
    if (!first_instance()) { dprintf(1, "pmnfc: serve is already running\n"); return 0; }
#endif
    make_dir(sv.ui_dir, 0755);
    make_dir(sv.shim_dir, 01777);
    path_join(sv.state_path, sizeof sv.state_path, sv.ui_dir, "state.json");
    path_join(sv.active_path, sizeof sv.active_path, sv.ui_dir, "active");
    path_join(sv.status_path, sizeof sv.status_path, sv.shim_dir, "status");
    path_join(sv.reads_path, sizeof sv.reads_path, sv.shim_dir, "reads");
    path_join(sv.read_path, sizeof sv.read_path, sv.ui_dir, "read");
    path_join(sv.read_out_path, sizeof sv.read_out_path, sv.shim_dir, "read");
    path_join(sv.screen_off_path, sizeof sv.screen_off_path, sv.runtime_dir, "nfcemu-screen-off");
    path_join(sv.app_state, sizeof sv.app_state, sv.app_dir, "state");
    unlink(sv.read_path);                        // (a request left from before is not acted on)
    for (int i = 0; i < 8; i++) {                // commands left from before are not acted on
        char path[220], name[8] = "cmd.0";
        name[4] = (char)('0' + i);
        path_join(path, sizeof path, sv.ui_dir, name);
        unlink(path);
    }
#ifdef PMNFC_PERSONAL
    personal_serve_init(sv.card_dir);
#endif
    scan_cards(&sv);
    // A card still chosen (the player restarted, not the Walkman): keep it.
    static char text[4096 + MAX_NAME + 16];
    char name[MAX_NAME + 1];
    if (read_text(sv.active_path, text, sizeof text) > 0) {
        line_value(text, "name", name, sizeof name);
        FelicaCard c;
        char type[16];
        if (name[0] && card_from_text(text, &c, type) == CARD_OK) {
            copy_str(sv.active, name, sizeof sv.active);
            to_hex(c.idm, 8, sv.active_idm);
        } else {
            unlink(sv.active_path);
        }
    }
    dprintf(1, "pmnfc: serving cards from %s (%d), state in %s\n", sv.card_dir, sv.ncards, sv.state_path);
    check_mass_storage(&sv);
    write_state(&sv);
    sv.last_reads = reads_count(&sv);

#ifndef PM_HOST
    int in = inotify_init1(O_NONBLOCK | O_CLOEXEC);
    if (in >= 0) {
        inotify_add_watch(in, sv.ui_dir, IN_CLOSE_WRITE | IN_MOVED_TO);
        inotify_add_watch(in, sv.shim_dir, IN_CLOSE_WRITE | IN_MOVED_TO | IN_MOVED_FROM | IN_DELETE);
    }
    // r45: the hook's state, renamed into place when the app changes FuncMode (mass storage); its
    // folder may come after serve (the app makes it), so it is watched once there
    int app_watch = in >= 0 ? inotify_add_watch(in, sv.app_dir, IN_MOVED_TO) : -1;
#endif
    for (;;) {
#ifdef PM_HOST
        usleep(PMNFC_HOST_POLL_MS * 1000);
#else
        if (in >= 0) {
            if (app_watch < 0) app_watch = inotify_add_watch(in, sv.app_dir, IN_MOVED_TO);
            // r45: a card on while the app is in Sony's mass storage mode: the LUNs looked at once a
            // second (the kernel's files say nothing to inotify) until the card stops
            struct pollfd p = {in, POLLIN, 0};
            poll(&p, 1, sv.active[0] && app_func(&sv) == 6 ? 1000 : -1);
            char drain[1024];
            while (read(in, drain, sizeof drain) > 0) {}
        } else {
            poll(0, 0, 1000);                    // no inotify: look once a second
        }
#endif
        check_mass_storage(&sv);                     // r45
        read_commands(&sv);
        write_state(&sv);
        int reads = reads_count(&sv);                // r45: a read with the screen off wakes it
        if (reads > sv.last_reads) wake_for_read(&sv);
        sv.last_reads = reads;
    }
}

}  // namespace

#ifdef PM_HOST
int main(int argc, char **argv)
#else
extern "C" int main(int argc, char **argv, char **)
#endif
{
    int rc;
    if (argc >= 3 && !strcmp(argv[1], "card")) rc = cmd_card(argv[2]);
    else if (argc >= 4 && !strcmp(argv[1], "felica")) rc = cmd_felica(argv[2], argc - 3, argv + 3);
    else if (argc >= 2 && !strcmp(argv[1], "selftest")) rc = cmd_selftest();
    else if (argc >= 2 && !strcmp(argv[1], "serve")) rc = cmd_serve(argc, argv);
#ifdef PMNFC_PERSONAL
    else if (personal_main(argc, argv, &rc)) {}
#endif
    else {
        dprintf(2, "usage: pmnfc serve [CARD-DIR [UI-DIR [SHIM-DIR [RUNTIME-DIR [BACKLIGHT [KEY-DEVICE [MASS-STORAGE [APP-DIR]]]]]]]] | card FILE | felica FILE FRAME... | selftest\n");
        rc = 1;
    }
#ifdef PM_HOST
    return rc;
#else
    _exit(rc);
    return rc;
#endif
}
