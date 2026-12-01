// Host test for the card emulator's pure logic (targets/nw-zx300/native/pmnfc_core.h): DES, the
// FeliCa command engine (answers, status errors, cut-short frames, and a random-frame fuzz run that
// run-tests.sh also builds with AddressSanitizer), and the card-file parser. No device, no NFC chip.
// r43: the FeliCa Lite-S model as the owner's felica-tool scan of a real Lite-S shows it: the memory
// map and its errors, the commands it answers and those it leaves unanswered. Synthetic IDms only.
// (The MAC and MAC_A answers are checked by run-tests.sh against lite-mac-ref.py.)
//   c++ -std=c++11 -DPM_HOST -I<native> tst_pmnfc.cpp -o tst && ./tst
#include "pmnfc_core.h"
#include <cstdio>
#include <cstdlib>
#include <initializer_list>
#include <cstring>
#include <sys/mman.h>
#include <unistd.h>

using namespace pmnfc;

static int fails = 0;
static void ok(bool c, const char *what) {
    printf("%s  %s\n", c ? "ok   " : "FAIL ", what);
    if (!c) fails++;
}

// The frame is copied so that it ends exactly where an unreadable page begins: any read past the
// frame stops the test with a fault, deterministically (AddressSanitizer does not start on every host).
static uint8_t *guard_end() {
    static uint8_t *end = 0;
    if (!end) {
        long page = sysconf(_SC_PAGESIZE);
        uint8_t *base = (uint8_t *)mmap(0, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (base == MAP_FAILED || mprotect(base + page, page, PROT_NONE) != 0) { perror("guard page"); exit(2); }
        end = base + page;
    }
    return end;
}
static bool handle_exact(FelicaCard *c, const uint8_t *frame, int n, uint8_t *resp, int *rl) {
    uint8_t *copy = guard_end() - n;
    memcpy(copy, frame, n);
    return felica_handle(c, copy, n, resp, rl);
}

// A Read/Write frame: [len][code][IDm][ns][svc...][nb][elements...][data...]
static int frame(uint8_t *f, uint8_t code, const uint8_t idm[8], int ns, const uint16_t *svc, int nb,
                 const uint8_t *elems, int elen, const uint8_t *data, int dlen) {
    int n = 1;
    f[n++] = code;
    memcpy(f + n, idm, 8); n += 8;
    f[n++] = (uint8_t)ns;
    for (int i = 0; i < ns; i++) { f[n++] = (uint8_t)svc[i]; f[n++] = (uint8_t)(svc[i] >> 8); }
    f[n++] = (uint8_t)nb;
    if (elen) { memcpy(f + n, elems, elen); n += elen; }
    if (dlen) { memcpy(f + n, data, dlen); n += dlen; }
    f[0] = (uint8_t)n;
    return n;
}

// A Read Without Encryption of one block through one service; returns Status Flag 2 (0 = read, the
// block in out) and checks Status Flag 1's bitmask for the one element.
static int read1(FelicaCard *c, const uint8_t idm[8], uint16_t svc, int blk, uint8_t out[16]) {
    uint8_t f[32], resp[256];
    int rl;
    uint8_t e[3] = {0x80, (uint8_t)blk, 0};
    int elen = 2;
    if (blk > 0xFF) { e[0] = 0x00; e[1] = (uint8_t)blk; e[2] = (uint8_t)(blk >> 8); elen = 3; }
    int n = frame(f, 0x06, idm, 1, &svc, 1, e, elen, 0, 0);
    if (!handle_exact(c, f, n, resp, &rl)) return -1;
    if (resp[10] == 0 && resp[11] == 0) {
        if (rl != 29 || resp[12] != 1) return -2;
        memcpy(out, resp + 13, 16);
        return 0;
    }
    if (rl != 12 || resp[10] != 0x01) return -3;
    return resp[11];
}
static bool hexeq(const uint8_t *b, const char *hex) {
    uint8_t want[64];
    int n = (int)strlen(hex) / 2;
    return parse_hex(hex, want, n) && memcmp(b, want, n) == 0;
}

int main() {
    // 1. DES known-answer vector: key 133457799BBCDFF1, pt 0123456789ABCDEF -> 85E813540F0AB405
    {
        Des d;
        d.set_key(0x133457799BBCDFF1ULL);
        uint64_t ct = d.crypt(0x0123456789ABCDEFULL, false);
        ok(ct == 0x85E813540F0AB405ULL, "DES known-answer vector");
        ok(d.crypt(ct, true) == 0x0123456789ABCDEFULL, "DES decrypt round-trip");
    }

    // 2. 3DES EDE with K1 = K2 = K3 equals single DES.
    {
        uint8_t key[24];
        for (int i = 0; i < 3; i++) put64(key + 8 * i, 0x133457799BBCDFF1ULL);
        uint8_t in[8], out[8], back[8];
        put64(in, 0x0123456789ABCDEFULL);
        des3_ecb(key, in, out, false);
        ok(be64(out) == 0x85E813540F0AB405ULL, "3DES EDE with equal keys == single DES");
        des3_ecb(key, out, back, true);
        ok(be64(back) == 0x0123456789ABCDEFULL, "3DES decrypt round-trip");
    }

    // 6. The FeliCa engine, on a Lite-S whose MC makes S_PAD0 read-only and S_PAD1..4 readable only
    //    after authentication (MC_SP FE7F, MC_SP_REG_R_RESTR 1E00), as a real card's may.
    static const uint8_t MC_RESTRICTED[16] = {0xFE, 0x7F, 0x00, 0x00, 0x07, 0x01, 0x1E, 0x00,
                                              0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00};
    uint8_t idm[8] = {0x01, 0x01, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66};
    FelicaCard c;
    card_generic(&c, idm, 0x88B4);
    memcpy(c.mc, MC_RESTRICTED, 16);
    for (int i = 0; i < 16; i++) c.block[0][i] = (uint8_t)(0xA0 + i);
    ok(c.system_code == 0x88B4 && c.nblocks == FELICA_LITE_S_BLOCKS && c.nsystems == 1 && c.sys_code[0] == 0x88B4 &&
           memcmp(c.sys_idm[0], idm, 8) == 0 && c.profile == FELICA_PROFILE_LITE_S,
       "system code 0x88B4, S_PAD0..13, one system");
    {
        static const uint8_t real[8] = {0x00, 0xF1, 0x00, 0x00, 0x00, 0x01, 0x43, 0x00};
        ok(memcmp(c.pmm, real, 8) == 0, "PMm: the real Lite-S's (RC-S966, its response times)");
    }
    uint8_t resp[256];
    int rl;
    {
        uint8_t poll[] = {0x06, 0x00, 0xFF, 0xFF, 0x00, 0x00};
        ok(handle_exact(&c, poll, 6, resp, &rl) && rl == 18 && resp[1] == 0x01 && memcmp(resp + 2, idm, 8) == 0 &&
               memcmp(resp + 10, PMM_LITE_S_CARD, 8) == 0,
           "Polling (wildcard) returns IDm and PMm");
        uint8_t poll2[] = {0x06, 0x00, 0x00, 0x03, 0x00, 0x00};
        ok(!handle_exact(&c, poll2, 6, resp, &rl), "Polling for another system code is ignored");
        uint8_t poll3[] = {0x06, 0x00, 0x88, 0xB4, 0x01, 0x00};
        ok(handle_exact(&c, poll3, 6, resp, &rl) && rl == 20 && resp[18] == 0x88 && resp[19] == 0xB4,
           "Polling (RC 01) appends the system code");
        uint8_t poll4[] = {0x06, 0x00, 0x88, 0xFF, 0x00, 0x00};
        ok(handle_exact(&c, poll4, 6, resp, &rl), "Polling with a one-byte wildcard (88FF) matches");
        uint8_t poll5[] = {0x05, 0x00, 0xFF, 0xFF, 0x00};
        ok(!handle_exact(&c, poll5, 5, resp, &rl), "a Polling frame without its TSN byte is ignored");
    }
    const uint16_t ro = FELICA_SVC_RO, rw = FELICA_SVC_RW;
    uint8_t f[256];
    {
        uint8_t e0[] = {0x80, 0x00};
        int n = frame(f, 0x06, idm, 1, &ro, 1, e0, 2, 0, 0);
        ok(handle_exact(&c, f, n, resp, &rl) && rl == 29 && resp[1] == 0x07 && resp[10] == 0 && resp[11] == 0 && resp[12] == 1 &&
               memcmp(resp + 13, c.block[0], 16) == 0,
           "Read Without Encryption (0x000B) returns SPAD0");
        n = frame(f, 0x06, idm, 1, &rw, 1, e0, 2, 0, 0);
        ok(handle_exact(&c, f, n, resp, &rl) && rl == 12 && resp[10] == 0x01 && resp[11] == 0xA8,
           "a read-only SPAD0 (MC_SP) is not in 0x0009 (01 A8)");
        uint8_t e3[] = {0x80, 0x00, 0x80, 0x0D, 0x00, 0x05, 0x00};   // block 0, block 13, block 5 (3-byte element)
        n = frame(f, 0x06, idm, 1, &ro, 3, e3, 7, 0, 0);
        ok(handle_exact(&c, f, n, resp, &rl) && rl == 13 + 48 && resp[12] == 3, "Read of three blocks (2- and 3-byte elements)");
        uint8_t eb[] = {0x80, 0x0F};
        n = frame(f, 0x06, idm, 1, &ro, 1, eb, 2, 0, 0);
        ok(handle_exact(&c, f, n, resp, &rl) && rl == 12 && resp[10] == 0x01 && resp[11] == 0xA8,
           "a missing block: 01 A8, no count, no data");
        const uint16_t other = 0x1234;
        n = frame(f, 0x06, idm, 1, &other, 1, e0, 2, 0, 0);
        ok(handle_exact(&c, f, n, resp, &rl) && rl == 12 && resp[10] == 0x01 && resp[11] == 0xA6, "an unknown service: 01 A6");
        uint8_t e1[] = {0x81, 0x00};
        n = frame(f, 0x06, idm, 1, &ro, 1, e1, 2, 0, 0);
        ok(handle_exact(&c, f, n, resp, &rl) && rl == 12 && resp[10] == 0x01 && resp[11] == 0xA3,
           "an element naming service 2 of 1: 01 A3");
        n = frame(f, 0x06, idm, 0, 0, 1, e0, 2, 0, 0);
        ok(handle_exact(&c, f, n, resp, &rl) && rl == 12 && resp[10] == 0xFF && resp[11] == 0xA1, "no services: FF A1");
        n = frame(f, 0x06, idm, 1, &ro, 0, 0, 0, 0, 0);
        ok(handle_exact(&c, f, n, resp, &rl) && rl == 12 && resp[10] == 0xFF && resp[11] == 0xA2, "no blocks: FF A2");
        n = frame(f, 0x06, idm, 1, &ro, 1, e0, 2, 0, 0);
        f[2] ^= 0xFF;
        ok(!handle_exact(&c, f, n, resp, &rl), "a command for another IDm is ignored");
    }
    {
        // Every cut-short prefix of a valid Read, with its length byte saying so, is ignored (and,
        // under AddressSanitizer, read only inside its bytes).
        uint8_t e3[] = {0x80, 0x00, 0x80, 0x0D, 0x00, 0x05, 0x00};
        int n = frame(f, 0x06, idm, 1, &ro, 3, e3, 7, 0, 0);
        bool all = true;
        for (int k = 2; k < n; k++) {
            uint8_t g[256];
            memcpy(g, f, k);
            g[0] = (uint8_t)k;
            if (handle_exact(&c, g, k, resp, &rl)) all = false;
        }
        ok(all, "every cut-short Read is ignored");
    }
    {
        // A real Lite-S answers none of these (felica-tool: request_service, request_response,
        // request_system_code ... absent from the Lite-S's scan); nor does the emulated one.
        static const uint8_t silent[] = {0x02, 0x04, 0x0A, 0x0C, 0x0E, 0x10, 0x1A, 0x1E, 0x20, 0x22, 0x24,
                                         0x28, 0x32, 0x34, 0x38, 0x3A, 0x3C, 0x3E, 0x40};
        bool none = true;
        for (unsigned i = 0; i < sizeof silent; i++) {
            uint8_t g[40] = {0};
            g[0] = 30; g[1] = silent[i];
            memcpy(g + 2, idm, 8);
            g[10] = 1;
            if (handle_exact(&c, g, 30, resp, &rl)) { none = false; printf("      answered %02X\n", silent[i]); }
        }
        uint8_t gcp[] = {0x04, 0x2E, 0x00, 0x00}, gci[] = {0x04, 0x70, 0x00, 0x00};
        ok(none && !handle_exact(&c, gcp, 4, resp, &rl) && !handle_exact(&c, gci, 4, resp, &rl),
           "Lite-S: Request Service/Response/System Code and the container commands get no answer");
    }

    // 7. Write Without Encryption.
    {
        uint8_t wid[8] = {0x01, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07};
        FelicaCard w;
        card_generic(&w, wid, 0x88B4);
        uint8_t data[32];
        for (int i = 0; i < 32; i++) data[i] = (uint8_t)(0xA0 + i);
        uint8_t e0[] = {0x80, 0x02};
        int n = frame(f, 0x08, wid, 1, &rw, 1, e0, 2, data, 16);
        ok(handle_exact(&w, f, n, resp, &rl) && rl == 12 && resp[1] == 0x09 && resp[10] == 0x01 && resp[11] == 0xA5,
           "a read-only card refuses writes (01 A5)");
        w.writable = true;
        ok(handle_exact(&w, f, n, resp, &rl) && resp[10] == 0 && memcmp(w.block[2], data, 16) == 0,
           "a writable card takes a write through 0x0009");
        n = frame(f, 0x08, wid, 1, &ro, 1, e0, 2, data, 16);
        ok(handle_exact(&w, f, n, resp, &rl) && resp[10] == 0x01 && resp[11] == 0xA5, "no writes through read-only 0x000B");
        uint8_t e2[] = {0x80, 0x03, 0x80, 0x0F};   // block 3 fine, block 15 missing
        n = frame(f, 0x08, wid, 1, &rw, 2, e2, 4, data, 32);
        ok(handle_exact(&w, f, n, resp, &rl) && resp[10] == 0x02 && resp[11] == 0xA8 && w.block[3][0] == 0,
           "a write with one bad element writes nothing (02 A8: the second element, as a bitmask)");
        n = frame(f, 0x08, wid, 1, &rw, 1, e0, 2, data, 15);
        ok(!handle_exact(&w, f, n, resp, &rl), "a write with its data cut short is ignored");
    }

    // 7b. The Lite-S memory map, as felica-tool reads the owner's Lite-S: through 0x000B every readable
    //     block, through 0x0009 the read/write ones; S_PAD1..4 "authentication required" (B1: the
    //     scan's empty entries), the rest "illegal block number" (A8: not listed).
    {
        uint8_t aid[8] = {0x01, 0x01, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6};
        FelicaCard a;
        card_generic(&a, aid, 0x88B4);
        memcpy(a.mc, MC_RESTRICTED, 16);
        uint8_t b[16];
        bool ro_ok = true, rw_ok = true;
        for (int blk = 0; blk < 0x100; blk++) {
            bool spad = blk <= 0x0E;
            bool auth = blk >= 1 && blk <= 4;
            bool sys_ro = blk == 0x81 || blk == 0x82 || blk == 0x83 || blk == 0x84 || blk == 0x85 || blk == 0x88 ||
                          blk == 0x90 || blk == 0xA0;
            bool sys_rw = blk == 0x80 || blk == 0x86 || blk == 0x87 || blk == 0x92;
            int want_ro = auth ? 0xB1 : (spad || sys_ro || sys_rw) ? 0 : 0xA8;
            int want_rw = auth ? 0xB1 : ((spad && blk != 0) || sys_rw) ? 0 : 0xA8;
            int got = read1(&a, aid, FELICA_SVC_RO, blk, b);
            if (got != want_ro) { ro_ok = false; printf("      0B00 block %02X: %d, want %d\n", blk, got, want_ro); }
            got = read1(&a, aid, FELICA_SVC_RW, blk, b);
            if (got != want_rw) { rw_ok = false; printf("      0900 block %02X: %d, want %d\n", blk, got, want_rw); }
        }
        ok(ro_ok, "Lite-S: 0x000B reads S_PAD0, S_PAD5..13, REG, RC..MC, WCNT, STATE, CRC_CHECK; S_PAD1..4 need authentication");
        ok(rw_ok, "Lite-S: 0x0009 reads S_PAD5..13, REG, RC, CKV, CK, STATE; not S_PAD0 or the read-only system blocks");
        ok(read1(&a, aid, FELICA_SVC_RO, 0x0191, b) == 0xA8 && read1(&a, aid, FELICA_SVC_RO, 0x0182, b) == 0xA8,
           "Lite-S: a two-byte block number past 0xFF is not there");
        bool vals = read1(&a, aid, FELICA_SVC_RO, 0x00, b) == 0 && memcmp(b, a.block[0], 16) == 0;
        vals = vals && read1(&a, aid, FELICA_SVC_RO, 0x0E, b) == 0 && hexeq(b, "ffffffffffffffffffffffffffffffff");
        vals = vals && read1(&a, aid, FELICA_SVC_RO, 0x82, b) == 0 && hexeq(b, "0101a1b2c3d4e5f60000000000000000");
        vals = vals && read1(&a, aid, FELICA_SVC_RO, 0x83, b) == 0 && hexeq(b, "0101a1b2c3d4e5f600f1000000014300");
        vals = vals && read1(&a, aid, FELICA_SVC_RO, 0x85, b) == 0 && hexeq(b, "88b40000000000000000000000000000");
        vals = vals && read1(&a, aid, FELICA_SVC_RO, 0x86, b) == 0 && hexeq(b, "00010000000000000000000000000000");
        vals = vals && read1(&a, aid, FELICA_SVC_RO, 0x88, b) == 0 && hexeq(b, "fe7f000007011e000000000000000000");
        static const int zero[] = {0x05, 0x0D, 0x80, 0x81, 0x84, 0x87, 0x90, 0x92, 0xA0};
        for (unsigned i = 0; i < sizeof zero / sizeof zero[0]; i++)
            vals = vals && read1(&a, aid, FELICA_SVC_RO, zero[i], b) == 0 && hexeq(b, "00000000000000000000000000000000");
        ok(vals, "Lite-S: the blocks' values as on the owner's card (REG, ID, D_ID with the PMm, SYS_C, CKV, MC)");
        FelicaCard pl;
        uint8_t pid[8] = {0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08};
        card_generic(&pl, pid, 0x88B4);
        ok(read1(&pl, pid, FELICA_SVC_RW, 0x00, b) == 0 && read1(&pl, pid, FELICA_SVC_RO, 0x02, b) == 0 &&
               read1(&pl, pid, FELICA_SVC_RO, 0x82, b) == 0 && hexeq(b, "01020304050607080000000000000000"),
           "a plain FeliCa card: every S_PAD block read/write and readable, no DFC");

        // felica-tool's probes, and what the owner's Lite-S answered them.
        const uint16_t ro = FELICA_SVC_RO, rw = FELICA_SVC_RW, sysc = 0xFFFF;
        uint8_t f[256], resp[256];
        int rl;
        uint8_t ei[] = {0x80, 0x92, 0x80, 0x92, 0x80, 0x7F};
        int n = frame(f, 0x06, aid, 1, &ro, 3, ei, 6, 0, 0);
        ok(handle_exact(&a, f, n, resp, &rl) && rl == 12 && resp[10] == 0x04 && resp[11] == 0xA8,
           "error location: a bitmask (blocks 92, 92, 7F: 04 A8)");
        uint16_t svcs[16];
        uint8_t many[32];
        for (int i = 0; i < 16; i++) { svcs[i] = ro; many[2 * i] = (uint8_t)(0x80 | i); many[2 * i + 1] = 0x92; }
        n = frame(f, 0x06, aid, 16, svcs, 15, many, 30, 0, 0);
        ok(handle_exact(&a, f, n, resp, &rl) && rl == 12 && resp[10] == 0xFF && resp[11] == 0xA1,
           "16 services and 15 blocks: FF A1 (the services' limit first)");
        n = frame(f, 0x06, aid, 2, svcs, 2, many, 4, 0, 0);
        ok(handle_exact(&a, f, n, resp, &rl) && rl == 12 && resp[10] == 0xFF && resp[11] == 0xA1, "two services: FF A1 (one per request)");
        uint8_t four[] = {0x80, 0x92, 0x80, 0x92, 0x80, 0x92, 0x80, 0x92, 0x80, 0x92};
        n = frame(f, 0x06, aid, 1, &ro, 4, four, 8, 0, 0);
        bool four_ok = handle_exact(&a, f, n, resp, &rl) && rl == 13 + 64 && resp[10] == 0 && resp[12] == 4;
        n = frame(f, 0x06, aid, 1, &ro, 5, four, 10, 0, 0);
        ok(four_ok && handle_exact(&a, f, n, resp, &rl) && rl == 12 && resp[10] == 0xFF && resp[11] == 0xA2,
           "four blocks per read; five: FF A2");
        uint8_t e0[] = {0x80, 0x00};
        n = frame(f, 0x06, aid, 1, &sysc, 1, e0, 2, 0, 0);
        ok(handle_exact(&a, f, n, resp, &rl) && rl == 12 && resp[10] == 0x01 && resp[11] == 0xA6,
           "service code addressing: service FFFF is 01 A6");
        uint8_t ext[] = {0x00, 0x92, 0x00};
        n = frame(f, 0x06, aid, 1, &rw, 1, ext, 3, 0, 0);
        ok(handle_exact(&a, f, n, resp, &rl) && rl == 29 && resp[10] == 0, "a three-byte element (STATE through 0x0009)");
        uint8_t mixed[] = {0x80, 0x01, 0x80, 0x02, 0x80, 0x05, 0x80, 0x03};
        n = frame(f, 0x06, aid, 1, &ro, 4, mixed, 8, 0, 0);
        ok(handle_exact(&a, f, n, resp, &rl) && rl == 12 && resp[10] == 0x0B && resp[11] == 0xB1,
           "S_PAD1, 2, 5, 3: 0B B1 (each element needing authentication)");
        uint8_t mixed2[] = {0x80, 0x00, 0x80, 0x01};
        n = frame(f, 0x06, aid, 1, &rw, 2, mixed2, 4, 0, 0);
        ok(handle_exact(&a, f, n, resp, &rl) && rl == 12 && resp[10] == 0x01 && resp[11] == 0xA8,
           "S_PAD0, S_PAD1 through 0x0009: 01 A8 (the first error only)");

        // Echo (F000h): the frame back, up to 75 bytes of payload.
        uint8_t echo[256] = {3, 0xF0, 0x00};
        ok(handle_exact(&a, echo, 3, resp, &rl) && rl == 3 && memcmp(resp, echo, 3) == 0, "Echo, no payload");
        for (int i = 0; i < 76; i++) echo[3 + i] = (uint8_t)i;
        echo[0] = 78;
        bool e75 = handle_exact(&a, echo, 78, resp, &rl) && rl == 78 && memcmp(resp, echo, 78) == 0;
        echo[0] = 79;
        ok(e75 && !handle_exact(&a, echo, 79, resp, &rl), "Echo: 75 bytes back, 76 unanswered (as the RC-S966)");
        echo[0] = 4; echo[2] = 0x01;
        ok(!handle_exact(&a, echo, 4, resp, &rl), "F001 is not Echo");
    }

    // 8. Random frames: no crash, no read outside the frame (AddressSanitizer in run-tests.sh), and
    //    every answer fits its length byte; every command either answers.
    {
        static const uint8_t codes[] = {0x00, 0x06, 0x08, 0x02, 0x0C, 0x04, 0x0A, 0x0E, 0x1A, 0x1E, 0x20,
                                        0x22, 0x24, 0x2E, 0x32, 0x38, 0x3A, 0x3C, 0x3E, 0x70, 0xF0, 0x10, 0x40};
        unsigned seed = 12345;
        bool sane = true;
        for (int it = 0; it < 200000; it++) {
            seed = seed * 1103515245u + 12345u;
            int n = 2 + (int)((seed >> 16) % 60);
            uint8_t g[64];
            for (int i = 0; i < n; i++) { seed = seed * 1103515245u + 12345u; g[i] = (uint8_t)(seed >> 16); }
            g[0] = (uint8_t)n;
            FelicaCard t = c;
            if (it & 1) memcpy(g + 2, idm, n >= 10 ? 8 : n - 2);   // half of them for the card
            g[1] = codes[(it >> 3) % sizeof codes];
            if (g[1] == 0xF0 && n > 2 && (it & 1)) g[2] = 0x00;
            t.writable = (it & 4) != 0;
            if (handle_exact(&t, g, n, resp, &rl) && (rl < 3 || rl > FELICA_MAX_ANSWER || rl != resp[0])) sane = false;
        }
        ok(sane, "200000 random frames: answers well-formed");
    }

    // 9. Card files.
    {
        FelicaCard k;
        char type[16];
        ok(card_from_text("idm=0102030405060708\n", &k, type) == CARD_OK && str_eq(type, "felica") && k.idm[7] == 8 &&
               k.system_code == 0x88B4 && k.profile == FELICA_PROFILE_LITE_S,
           "card file: a FeliCa (Lite-S) card");
        ok(card_from_text("# my card\r\n type = felica \r\n idm = 0102030405060708 \r\n", &k, type) == CARD_OK && k.idm[0] == 1,
           "card file: CRLF, a comment, spaces around keys and values");
        static const uint8_t zero[16] = {0};
        ok(memcmp(k.ck, zero, 16) == 0, "card file: no ck=: the card key is zeros (a factory Lite-S's)");
        ok(card_from_text("idm=0102030405060708\nck=00112233445566778899AABBCCDDEEFF\n", &k, type) == CARD_OK &&
               hexeq(k.ck, "00112233445566778899aabbccddeeff"),
           "card file: ck= is the card key");
        ok(card_from_text("idm=0102030405060708\nck=0011\n", &k, type) == CARD_BAD_CK, "card file: a short ck= -> CARD_BAD_CK");
        ok(card_from_text("type=felica\nidm=0102030405060708\nsystem=0003\n", &k, type) == CARD_OK && k.system_code == 0x0003,
           "card file: system= overrides the system code");
        ok(card_from_text("name=x\nidm=0102030405060708\naccess=12345678901234567890\n", &k, type) == CARD_OK,
           "card file: keys it does not know are ignored");
        ok(card_from_text("idm=0102030405060708\nidm=0807060504030201\n", &k, type) == CARD_OK && k.idm[0] == 8,
           "card file: the last line of a key counts");
        ok(card_from_text("type=felica\n", &k, type) == CARD_NO_ID, "card file: no ID -> CARD_NO_ID");
        ok(card_from_text("number=S6E523E30ZK7ML1P\n", &k, type) == CARD_NO_ID, "card file: only number= -> CARD_NO_ID");
        ok(card_from_text("idm=01020304050607\n", &k, type) == CARD_BAD_IDM, "card file: short idm -> CARD_BAD_IDM");
        ok(card_from_text("idm=0102030405060708\nsystem=88B\n", &k, type) == CARD_BAD_SYSTEM, "card file: bad system=");
        ok(card_from_text("type=suica\nidm=0102030405060708\n", &k, type) == CARD_BAD_TYPE &&
               card_from_text("type=lite\nidm=0102030405060708\n", &k, type) == CARD_BAD_TYPE,
           "card file: a type= other than felica -> CARD_BAD_TYPE");
        ok(card_from_text("idm=0102030405060708090A0B0C0D0E0F10\n", &k, type) == CARD_TOO_LONG, "card file: overlong value");
        ok(str_eq(card_error_text(CARD_BAD_TYPE), "type= must be felica") && str_eq(card_error_text(99), "?"),
           "card file: the errors' text");
    }

    printf(fails ? "\nFAILED (%d)\n" : "\nPASS\n", fails);
    return fails ? 1 : 0;
}
