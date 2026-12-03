// Host test for the NfcService shim (targets/nw-zx300/native/nfcemu.cpp). This program stands in for
// Sony's NFC stack: it defines the libnfc-nci functions the shim looks up with dlsym, records the
// calls, and delivers the stack's callback events. run-tests.sh builds it with the shim's paths set
// to a scratch directory (-DNFCEMU_UI_DIR=... etc.) and runs it twice: once normally, once with the
// off switch present ("off" argument). No device involved.
#define NFCEMU_HOST_TEST 1
#ifndef NFCEMU_HOST_POLL_MS
#define NFCEMU_HOST_POLL_MS 5
#endif
#include "nfcemu.cpp"

#include <cstdio>
#include <cstdlib>

static pthread_mutex_t fake_mu = PTHREAD_MUTEX_INITIALIZER;
static int fake_active = 0, fake_reg_status = 0;
static int reg_calls = 0, dereg_calls = 0, start_calls = 0, stop_calls = 0, dereg_handle = -1;
static uint16_t reg_sys = 0, next_handle = 0x301;
static uint8_t reg_idm[8];
static uint16_t reg_sys_log[64];            // r43: every registration, in order (one per system)
static uint8_t reg_idm_log[64][8];
static int setcfg_calls = 0, setcfg_param = -1, setcfg_len = -1;
// r43: exclusive control (reading a card): the callback, what was sent to the card, release count
static ConnCback excl_cb = 0;
static int excl_mask = -1, excl_releases = 0, excl_sent_len = -1;
static uint8_t excl_sent[256];
static int disable_poll_calls = 0, enable_poll_calls = 0, enable_poll_mask = -1;
static uint8_t setcfg_data[32];
static ConnCback reg_cb = 0;
static uint8_t sent[256];
static int sent_len = -1;

#define FAKE extern "C" __attribute__((visibility("default"), used))
FAKE uint8_t nfa_dm_is_active(void) {
    pthread_mutex_lock(&fake_mu);
    int a = fake_active;
    pthread_mutex_unlock(&fake_mu);
    return (uint8_t)a;
}
FAKE tNFA_STATUS NFA_CeRegisterFelicaSystemCodeOnDH(uint16_t sc, uint8_t *idm, ConnCback cb) {
    pthread_mutex_lock(&fake_mu);
    reg_calls++;
    reg_sys = sc;
    memcpy(reg_idm, idm, 8);
    if (reg_calls <= 64) { reg_sys_log[reg_calls - 1] = sc; memcpy(reg_idm_log[reg_calls - 1], idm, 8); }
    reg_cb = cb;
    NfaCeRegistered r = {(tNFA_STATUS)fake_reg_status, (tNFA_HANDLE)(fake_reg_status ? 0 : next_handle++)};
    pthread_mutex_unlock(&fake_mu);
    cb(NFA_CE_REGISTERED_EVT, &r);   // the real stack sends it later from its own thread
    return 0;
}
FAKE tNFA_STATUS NFA_CeDeregisterFelicaSystemCodeOnDH(uint16_t h) {
    pthread_mutex_lock(&fake_mu);
    dereg_calls++;
    dereg_handle = h;
    pthread_mutex_unlock(&fake_mu);
    return 0;
}
FAKE tNFA_STATUS NFA_SendRawFrame(uint8_t *d, uint16_t n, uint16_t) {
    pthread_mutex_lock(&fake_mu);
    if (excl_cb) { memcpy(excl_sent, d, n); excl_sent_len = n; }   // to the card being read
    else { memcpy(sent, d, n); sent_len = n; }
    pthread_mutex_unlock(&fake_mu);
    return 0;
}
FAKE tNFA_STATUS NFA_RequestExclusiveRfControl(uint8_t mask, void *, ConnCback cb, ConnCback) {
    pthread_mutex_lock(&fake_mu);
    excl_cb = cb;
    excl_mask = mask;
    pthread_mutex_unlock(&fake_mu);
    uint8_t st = 0;
    cb(19, &st);                      // NFA_EXCLUSIVE_RF_CONTROL_STARTED_EVT
    return 0;
}
FAKE tNFA_STATUS NFA_ReleaseExclusiveRfControl(void) {
    pthread_mutex_lock(&fake_mu);
    ConnCback cb = excl_cb;
    excl_cb = 0;
    excl_releases++;
    pthread_mutex_unlock(&fake_mu);
    uint8_t st = 0;
    if (cb) cb(20, &st);              // NFA_EXCLUSIVE_RF_CONTROL_STOPPED_EVT
    return 0;
}
FAKE tNFA_STATUS NFA_SetConfig(uint8_t param, uint8_t len, uint8_t *data) {
    pthread_mutex_lock(&fake_mu);
    setcfg_calls++;
    setcfg_param = param;
    setcfg_len = len;
    memcpy(setcfg_data, data, len < 32 ? len : 32);
    pthread_mutex_unlock(&fake_mu);
    return 0;
}
FAKE tNFA_STATUS NFA_StartRfDiscovery(void) {
    pthread_mutex_lock(&fake_mu);
    start_calls++;
    pthread_mutex_unlock(&fake_mu);
    return 0;
}
FAKE tNFA_STATUS NFA_StopRfDiscovery(void) {
    pthread_mutex_lock(&fake_mu);
    stop_calls++;
    pthread_mutex_unlock(&fake_mu);
    return 0;
}
FAKE tNFA_STATUS NFA_DisablePolling(void) {
    pthread_mutex_lock(&fake_mu);
    disable_poll_calls++;
    pthread_mutex_unlock(&fake_mu);
    return 0;
}
FAKE tNFA_STATUS NFA_EnablePolling(uint8_t mask) {
    pthread_mutex_lock(&fake_mu);
    enable_poll_calls++;
    enable_poll_mask = mask;
    pthread_mutex_unlock(&fake_mu);
    return 0;
}

// r45: Sony's own NF_ calls, as libnfc-nci.so has them (the shim's NF_end2, NF_start2 and
// NF_terminate are what NfcService calls; each calls these)
static int end2_calls = 0, start2_calls = 0, terminate_calls = 0, nf_seq = 0, end2_seq = 0, start2_seq = 0;
static void *start2_data = 0;
static unsigned start2_len = 0, start2_mode = 0;
FAKE int stack_NF_end2(void) {
    pthread_mutex_lock(&fake_mu);
    end2_calls++;
    end2_seq = ++nf_seq;
    pthread_mutex_unlock(&fake_mu);
    return 0;
}
FAKE int stack_NF_start2(void *data, unsigned len, unsigned mode, unsigned) {
    pthread_mutex_lock(&fake_mu);
    start2_calls++;
    start2_seq = ++nf_seq;
    start2_data = data;
    start2_len = len;
    start2_mode = mode;
    pthread_mutex_unlock(&fake_mu);
    return 0;
}
FAKE int stack_NF_terminate(void) {
    pthread_mutex_lock(&fake_mu);
    terminate_calls++;
    pthread_mutex_unlock(&fake_mu);
    return 0;
}

static int fails = 0;
static void ok(bool c, const char *what) {
    printf("%s  %s\n", c ? "ok   " : "FAIL ", what);
    if (!c) fails++;
}
static int get(int *v) {
    pthread_mutex_lock(&fake_mu);
    int r = *v;
    pthread_mutex_unlock(&fake_mu);
    return r;
}
static void set(int *v, int x) {
    pthread_mutex_lock(&fake_mu);
    *v = x;
    pthread_mutex_unlock(&fake_mu);
}
static bool status_is(const char *want) {
    char buf[256];
    read_text(kStatus, buf, sizeof buf);
    return str_eq(buf, want);
}
template <class F> static bool wait_for(F cond) {
    for (int i = 0; i < 600; i++) {
        if (cond()) return true;
        usleep(5 * 1000);
    }
    return cond();
}
static void put(const char *path, const char *text) {
    char tmp[512];
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    FILE *f = fopen(tmp, "w");
    fputs(text, f);
    fclose(f);
    rename(tmp, path);
}
// A reader's command, delivered as the stack does (NFA_CE_DATA_EVT); returns the answer's length or -1.
static int reader(const uint8_t *frame, int n) {
    set(&sent_len, -1);
    uint8_t *copy = (uint8_t *)malloc(n);
    memcpy(copy, frame, n);
    NfaCeData d = {0, 0x301, copy, (uint16_t)n};
    pthread_mutex_lock(&fake_mu);
    ConnCback cb = reg_cb;
    pthread_mutex_unlock(&fake_mu);
    if (cb) cb(NFA_CE_DATA_EVT, &d);
    free(copy);
    return get(&sent_len);
}
static int read_spad0(const uint8_t idm[8]) {
    uint8_t f[16] = {16, 0x06};
    memcpy(f + 2, idm, 8);
    f[10] = 1; f[11] = 0x0B; f[12] = 0x00;    // one service, 0x000B
    f[13] = 1; f[14] = 0x80; f[15] = 0x00;    // one block: 0
    return reader(f, 16);
}

int main(int argc, char **argv) {
    if (argc > 1 && str_eq(argv[1], "off")) {
        // The off switch existed when the "service" started: no thread, no lookups, no status.
        usleep(300 * 1000);
        ok(!p_is_active && !p_register, "with nfcemu-off the shim resolves nothing");
        ok(access(kStatus, F_OK) != 0, "with nfcemu-off no status is written");
        // r45: Sony's calls still reach the stack, the screen-off setting or not
        put(kScreenOff, "");
        ok(NF_end2() == 0 && get(&end2_calls) == 1, "with nfcemu-off Sony's stop is the stack's");
        uint8_t cfg[4] = {1, 2, 3, 4};
        ok(NF_start2(cfg, 4, 1, 0) == 0 && get(&start2_calls) == 1 && start2_data == cfg, "and Sony's start");
        ok(NF_terminate() == 0 && get(&terminate_calls) == 1, "and Sony's close");
        unlink(kScreenOff);
        printf(fails ? "\nFAILED (%d)\n" : "\nPASS\n", fails);
        return fails ? 1 : 0;
    }

    ok(wait_for([] { return status_is("nfc=off\ncard=\nerror=\n"); }), "stack not active: status nfc=off");
    ok(get(&reg_calls) == 0 && get(&stop_calls) == 0, "stack not active: nothing called");

    set(&fake_active, 1);
    ok(wait_for([] { return status_is("nfc=on\ncard=\nerror=\n"); }), "stack active, no card: status nfc=on");
    ok(get(&reg_calls) == 0 && get(&stop_calls) == 0 && get(&start_calls) == 0, "no card: nothing registered, discovery untouched");

    const char *lite1 = "# the owner's card\nname=Lite\ntype=felica\nidm=0101112233445566\nck=00112233445566778899AABBCCDDEEFF\nsystem=88B4\n";
    put(kActive, lite1);
    ok(wait_for([] { return status_is("nfc=on\ncard=0101112233445566\nerror=\n"); }), "card chosen: status shows its IDm");
    const uint8_t idm[8] = {0x01, 0x01, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66};
    ok(get(&reg_calls) == 1 && reg_sys == 0x88B4 && memcmp(reg_idm, idm, 8) == 0, "registered system code 88B4 and the IDm");
    ok(get(&stop_calls) == 1 && get(&start_calls) == 1, "discovery stopped and started around it");
    {
        static const uint8_t lite_pmm[8] = {0x00, 0xF1, 0x00, 0x00, 0x00, 0x01, 0x43, 0x00};
        ok(get(&setcfg_calls) == 1 && get(&setcfg_param) == 0x51 && get(&setcfg_len) == 8 && memcmp(setcfg_data, lite_pmm, 8) == 0,
           "r43: the controller is told the card's PMm (LF_T3T_PMM 0x51: the real FeliCa Lite-S's)");
    }

    FelicaCard want;
    card_generic(&want, idm, 0x88B4);
    ok(read_spad0(idm) == 29 && sent[1] == 0x07 && sent[10] == 0 && memcmp(sent + 13, want.block[0], 16) == 0,
       "a reader's Read gets SPAD0");
    const uint8_t other[8] = {1, 2, 3, 4, 5, 6, 7, 8};
    ok(read_spad0(other) == -1, "a command for another IDm gets no answer");
    uint8_t cut[] = {12, 0x06, 0x01, 0x01, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x01, 0x0B};
    ok(reader(cut, sizeof cut) == -1, "a cut-short frame gets no answer");
    {
        // r45 (owner: a splash when another reader reads the card): the answered Read was a read by
        // another reader (shim/reads, for state.json "reads"); the commands right after it, the same read
        char r[16];
        read_text(kReads, r, sizeof r);
        ok(str_eq(r, "1\n"), "a reader's answered command counts one read (shim/reads)");
        ok(read_spad0(idm) == 29 && read_text(kReads, r, sizeof r) > 0 && str_eq(r, "1\n"), "another command at once: the same read");
    }

    // Only the system code changes, at the end of a file longer than 64 bytes.
    const char *lite2 = "# the owner's card\nname=Lite\ntype=felica\nidm=0101112233445566\nck=00112233445566778899AABBCCDDEEFF\nsystem=0003\n";
    put(kActive, lite2);
    ok(wait_for([] { return get(&reg_calls) == 2; }), "a change at the end of the file is seen");
    ok(get(&dereg_calls) == 1 && get(&dereg_handle) == 0x301, "the old entry is deregistered first");
    ok(wait_for([] { return status_is("nfc=on\ncard=0101112233445566\nerror=\n"); }) && reg_sys == 0x0003 && read_spad0(idm) == 29,
       "registered again with the new system code, and answering");

    unlink(kActive);
    ok(wait_for([] { return status_is("nfc=on\ncard=\nerror=\n"); }), "stop: status shows no card");
    ok(get(&dereg_calls) == 2 && read_spad0(idm) == -1, "stop: deregistered, and no more answers");

    put(kActive, "idm=0102\n");
    ok(wait_for([] { return status_is("nfc=on\ncard=\nerror=bad-card\n"); }), "a bad card file: error=bad-card");
    ok(get(&reg_calls) == 2, "a bad card file is not registered");

    put(kActive, "idm=0110203040506070\n");
    ok(wait_for([] { return status_is("nfc=on\ncard=0110203040506070\nerror=\n"); }), "a card file with only its IDm: registered");
    const uint8_t eid[8] = {0x01, 0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70};
    ok(read_spad0(eid) == 29, "that card answers a Read");

    set(&fake_active, 0);
    ok(wait_for([] { return status_is("nfc=off\ncard=\nerror=\n"); }), "NFC turned off: status nfc=off");
    ok(read_spad0(eid) == -1, "NFC off: no answers");
    int regs = get(&reg_calls), deregs = get(&dereg_calls);
    set(&fake_active, 1);
    ok(wait_for([] { return status_is("nfc=on\ncard=0110203040506070\nerror=\n"); }), "NFC back on: the chosen card again");
    ok(get(&reg_calls) == regs + 1 && get(&dereg_calls) == deregs + 1, "the old handle is deregistered before registering again");

    // r43 (owner's request): the Walkman's receiver (reader polling) is off while a card is emulated,
    // on otherwise (NFA_DisablePolling / NFA_EnablePolling, Sony's 0xE7 mask). A card is active here.
    {
        int dis = get(&disable_poll_calls), en = get(&enable_poll_calls);
        ok(dis >= 1, "a card is emulated: the receiver was turned off");
        unlink(kActive);
        ok(wait_for([] { return status_is("nfc=on\ncard=\nerror=\n"); }), "stop: no card");
        ok(get(&enable_poll_calls) == en + 1 && get(&enable_poll_mask) == 0xE7 && get(&disable_poll_calls) == dis,
           "stop: the receiver turned back on (Sony's 0xE7 poll mask)");
        en = get(&enable_poll_calls); dis = get(&disable_poll_calls);
        put(kActive, "idm=0102030405060A0B\n");
        ok(wait_for([] { return status_is("nfc=on\ncard=0102030405060A0B\nerror=\n"); }), "a card again");
        ok(get(&disable_poll_calls) == dis + 1 && get(&enable_poll_calls) == en, "a card: the receiver off again");
        dis = get(&disable_poll_calls);
        put(kActive, "idm=0102030405060A0C\n");
        ok(wait_for([] { return status_is("nfc=on\ncard=0102030405060A0C\nerror=\n"); }), "a second card");
        ok(get(&disable_poll_calls) == dis, "the receiver stays off between cards (not toggled)");
        // NFC off then on with a card: the receiver is off again (the flag reset while off)
        set(&fake_active, 0);
        ok(wait_for([] { return status_is("nfc=off\ncard=\nerror=\n"); }), "NFC off");
        en = get(&enable_poll_calls); dis = get(&disable_poll_calls);
        set(&fake_active, 1);
        ok(wait_for([] { return status_is("nfc=on\ncard=0102030405060A0C\nerror=\n"); }), "NFC on, the card again");
        ok(get(&disable_poll_calls) == dis + 1, "NFC off then on: the receiver turned off for the card again");
        unlink(kActive);
        ok(wait_for([] { return status_is("nfc=on\ncard=\nerror=\n"); }), "stop");
    }

    set(&fake_reg_status, 3);
    put(kActive, "idm=0102030405060708\n");
    ok(wait_for([] { return status_is("nfc=on\ncard=\nerror=register-failed\n"); }), "a refused registration: error=register-failed");
    const uint8_t fid[8] = {1, 2, 3, 4, 5, 6, 7, 8};
    ok(read_spad0(fid) == -1, "a refused card is not answered for");
    set(&fake_reg_status, 0);

    put(NFCEMU_RUNTIME "/nfcemu-keep-discovery", "");
    int stops = get(&stop_calls), starts = get(&start_calls);
    put(kActive, "idm=0102030405060709\n");
    ok(wait_for([] { return status_is("nfc=on\ncard=0102030405060709\nerror=\n"); }), "with nfcemu-keep-discovery: still registered");
    ok(get(&stop_calls) == stops && get(&start_calls) == starts, "with nfcemu-keep-discovery: discovery left alone");

    // r43 (owner's request): reading a card held to the N mark (Add a card). The card is played by
    // the engine (a FeliCa Lite-S, something in its S_PAD0); its answers come back with the
    // controller's status byte.
    {
        FelicaCard real;
        const uint8_t rid[8] = {0x01, 0x01, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6};
        card_generic(&real, rid, 0x88B4);
        for (int i = 0; i < 16; i++) real.block[0][i] = (uint8_t)(0x5A ^ i);
        auto answer = [&](void) -> bool {          // the card answers the shim's last frame
            uint8_t f[256], r[256];
            int n = 0, rl = 0;
            for (int i = 0; i < 200 && n <= 0; i++) {
                pthread_mutex_lock(&fake_mu);
                n = excl_sent_len;
                if (n > 0) { memcpy(f, excl_sent, n); excl_sent_len = -1; }
                pthread_mutex_unlock(&fake_mu);
                if (n <= 0) usleep(10 * 1000);
            }
            if (n <= 0 || !felica_handle(&real, f, n, r, &rl)) return false;
            r[rl] = 0x00;                            // the controller's status byte
            NfaRxData rx = {0, r, (uint16_t)(rl + 1)};
            pthread_mutex_lock(&fake_mu);
            ConnCback cb = excl_cb;
            pthread_mutex_unlock(&fake_mu);
            if (cb) cb(9, &rx);
            return true;
        };
        int regs = get(&reg_calls), deregs = get(&dereg_calls), stops = get(&stop_calls), starts = get(&start_calls);
        unlink(NFCEMU_RUNTIME "/nfcemu-keep-discovery");
        char out[512];
        put(kReadReq, "seq=7\n");
        ok(wait_for([] { char o[512]; read_text(kReadOut, o, sizeof o); return strstr(o, "seq=7\nstate=waiting") != 0; }),
           "read: waiting for a card");
        ok(wait_for([] { return get(&excl_mask) == 0x04; }), "read: exclusive control, FeliCa polling only");
        ok(get(&stop_calls) == stops + 1, "read: Sony's discovery stopped first");
        pthread_mutex_lock(&fake_mu);
        ConnCback cb = excl_cb;
        pthread_mutex_unlock(&fake_mu);
        uint8_t act[64] = {0};
        cb(5, act);                                  // NFA_ACTIVATED_EVT: a card is held to the N mark
        ok(answer(), "read: the shim polls the card (system code asked)");
        ok(answer(), "read: and reads its block 0 (S_PAD0) through 0x000B");
        ok(wait_for([] { char o[512]; read_text(kReadOut, o, sizeof o); return strstr(o, "state=done") != 0; }), "read: done");
        read_text(kReadOut, out, sizeof out);
        char want_spad[33];
        hex(real.block[0], 16, want_spad);
        ok(strstr(out, "seq=7\nstate=done\nidm=0101A1B2C3D4E5F6\n") && strstr(out, "pmm=00F1000000014300\n") &&
               strstr(out, "system=88B4\n") && strstr(out, want_spad),
           "read: the IDm, PMm, system code and S_PAD0 are written for pmnfc");
        // the reader is kept while the card answers the shim's presence Pollings (still held), so
        // Sony's own reader never meets it ...
        bool kept = true;
        for (int i = 0; i < 6; i++) kept = answer() && kept;
        ok(kept && get(&excl_releases) == 0, "read: the reader kept while the card answers (still held)");
        // ... and given back once it stops answering (two Pollings unanswered: taken away)
        int st0 = starts;
        ok(wait_for([] { return get(&excl_releases) >= 1; }) && wait_for([&] { return get(&start_calls) == st0 + 1; }),
           "read: taken away: exclusive control released, Sony's discovery started again");
        ok(get(&reg_calls) == regs && get(&dereg_calls) == deregs, "read: the chosen card stays registered");
        // the same request again does nothing; a new one, then taken back: cancelled
        usleep(100 * 1000);
        ok(get(&excl_releases) == 1, "read: a request is handled once");
        put(kReadReq, "seq=8\n");
        ok(wait_for([] { char o[512]; read_text(kReadOut, o, sizeof o); return strstr(o, "seq=8\nstate=waiting") != 0; }),
           "read: a second request waits");
        unlink(kReadReq);
        ok(wait_for([] { char o[512]; read_text(kReadOut, o, sizeof o); return strstr(o, "seq=8\nstate=cancelled") != 0; }) &&
               wait_for([] { return get(&excl_releases) == 2; }),
           "read: taken back (the page left): cancelled, the reader given back");
        // Read from a card again while the card read is still held: the hold ends at once and the new
        // read starts without giving Sony the field in between
        set(&excl_mask, -1);                         // (the next request sets it again)
        put(kReadReq, "seq=9\n");
        ok(wait_for([] { char o[512]; read_text(kReadOut, o, sizeof o); return strstr(o, "seq=9\nstate=waiting") != 0; }),
           "read again: waiting");
        ok(wait_for([] { return get(&excl_mask) == 0x04 && get(&excl_releases) == 2; }), "read again: the reader taken");
        usleep(300 * 1000);                          // (the shim's request settled)
        pthread_mutex_lock(&fake_mu);
        excl_sent_len = -1;                          // (the last read's last presence Polling)
        pthread_mutex_unlock(&fake_mu);
        cb(5, act);
        ok(answer() && answer() && wait_for([] { char o[512]; read_text(kReadOut, o, sizeof o); return strstr(o, "seq=9\nstate=done") != 0; }),
           "read again: done");
        ok(answer() && answer(), "read again: the card still held");
        int starts9 = get(&start_calls);
        put(kReadReq, "seq=10\n");
        ok(wait_for([] { char o[512]; read_text(kReadOut, o, sizeof o); return strstr(o, "seq=10\nstate=waiting") != 0; }) &&
               get(&excl_releases) == 3 && get(&start_calls) == starts9,
           "a third read while it is held: the hold ends at once, Sony's discovery not started in between");
        unlink(kReadReq);
        ok(wait_for([] { char o[512]; read_text(kReadOut, o, sizeof o); return strstr(o, "seq=10\nstate=cancelled") != 0; }),
           "and that one taken back");
    }

    // r45 (owner's request): emulation with the screen off. NfcService's NF_end2 (the screen going
    // off), NF_start2 (on again) and NF_terminate (NFC off) reach the shim, which calls the stack's.
    {
        auto wake = [](const char *path) -> bool {   // the wake lock file was written; emptied again
            char b[64];
            read_text(path, b, sizeof b);
            bool w = str_eq(b, "patchman-nfc");
            put(path, "");
            return w;
        };
        unlink(NFCEMU_RUNTIME "/nfcemu-keep-discovery");
        unlink(kScreenOff);
        put(kActive, "idm=0102030405060A0D\n");
        ok(wait_for([] { return status_is("nfc=on\ncard=0102030405060A0D\nerror=\n"); }), "screen off: a card emulated");
        const uint8_t sid[8] = {0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x0A, 0x0D};
        put(kWakeLock, "");
        put(kWakeUnlock, "");
        // without the setting: Sony's stop and start are the stack's, as before
        int e = get(&end2_calls), s = get(&start2_calls);
        ok(NF_end2() == 0 && get(&end2_calls) == e + 1, "no setting: Sony's stop is the stack's");
        int dis = get(&disable_poll_calls);
        uint8_t cfg[4] = {9, 8, 7, 6};
        ok(NF_start2(cfg, 4, 2, 0) == 0 && get(&start2_calls) == s + 1 && start2_data == cfg && start2_len == 4 && start2_mode == 2,
           "Sony's start is the stack's, with Sony's arguments");
        ok(wait_for([&] { return get(&disable_poll_calls) == dis + 1; }),
           "after Sony's start (its reader on again) the receiver is turned off again for the card");
        ok(!wake(kWakeLock), "no setting: no wake lock");
        // the setting on: Sony's stop held back, the card answers, the Walkman kept awake
        put(kScreenOff, "");
        e = get(&end2_calls);
        ok(NF_end2() == 0 && get(&end2_calls) == e, "the setting on: Sony's stop held back");
        ok(wake(kWakeLock), "the wake lock taken");
        ok(read_spad0(sid) == 29, "the card still answers a reader");
        ok(NF_end2() == 0 && get(&end2_calls) == e && !wake(kWakeLock), "a second stop: still held, nothing more");
        usleep(50 * 1000);
        ok(get(&end2_calls) == e, "held while the card and the setting stay");
        // the screen on: Sony's start: its stop made first, then the start; the wake lock given back
        s = get(&start2_calls);
        ok(NF_start2(cfg, 4, 1, 0) == 0 && get(&end2_calls) == e + 1 && get(&start2_calls) == s + 1 && end2_seq < start2_seq,
           "Sony's start: the stop held back made first, then the start");
        ok(wake(kWakeUnlock), "the wake lock given back");
        // held, then the card stopped: the watcher makes the stop (Sony asked for it)
        ok(NF_end2() == 0 && get(&end2_calls) == e + 1 && wake(kWakeLock), "held again");
        unlink(kActive);
        ok(wait_for([] { return status_is("nfc=on\ncard=\nerror=\n"); }), "the card stopped");
        ok(wait_for([&] { return get(&end2_calls) == e + 2; }) && wake(kWakeUnlock), "no card: the stop made, the wake lock given back");
        ok(NF_end2() == 0 && get(&end2_calls) == e + 3, "no card: Sony's stop is the stack's");
        // held, then the setting off: likewise
        put(kActive, "idm=0102030405060A0D\n");
        ok(wait_for([] { return status_is("nfc=on\ncard=0102030405060A0D\nerror=\n"); }), "a card again");
        ok(NF_end2() == 0 && get(&end2_calls) == e + 3, "held");
        unlink(kScreenOff);
        ok(wait_for([&] { return get(&end2_calls) == e + 4; }) && wait_for([&] { return wake(kWakeUnlock); }),
           "the setting off: the stop made, the wake lock given back");
        // held, then NFC closed (Sony's switch, its recovery): the stack stops on its own
        put(kScreenOff, "");
        put(kWakeLock, "");
        ok(NF_end2() == 0 && get(&end2_calls) == e + 4 && wake(kWakeLock), "held");
        int t = get(&terminate_calls);
        ok(NF_terminate() == 0 && get(&terminate_calls) == t + 1 && get(&end2_calls) == e + 4 && wake(kWakeUnlock),
           "Sony's close: no stop of the shim's, the close is the stack's, the wake lock given back");
        // held, then the stack off: let go without a stop
        ok(NF_end2() == 0 && get(&end2_calls) == e + 4 && wake(kWakeLock), "held");
        set(&fake_active, 0);
        ok(wait_for([] { return status_is("nfc=off\ncard=\nerror=\n"); }) && wait_for([&] { return wake(kWakeUnlock); }) &&
               get(&end2_calls) == e + 4,
           "NFC off while held: let go, no stop");
        set(&fake_active, 1);
        ok(wait_for([] { return status_is("nfc=on\ncard=0102030405060A0D\nerror=\n"); }), "NFC on: the card again");
        unlink(kScreenOff);
        unlink(kActive);
        ok(wait_for([] { return status_is("nfc=on\ncard=\nerror=\n"); }), "stop");
    }

    char log[4096];
    read_text(NFCEMU_LOG, log, sizeof log);
    ok(strstr(log, "registered 0101112233445566") && strstr(log, "frame "), "the log records registrations and the first frames");
    ok(strstr(log, "PMm 00F1000000014300"), "the log records the PMm");
    ok(strstr(log, "screen-off hold: Sony's stop held back") && strstr(log, "screen-off hold: Sony's start, its stop made first"),
       "r45: the log records the screen-off hold");

    printf(fails ? "\nFAILED (%d)\n" : "\nPASS\n", fails);
    return fails ? 1 : 0;
}
