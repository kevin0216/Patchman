// Patchman NW-ZX300 port (r43): the card emulator's pure logic, with no device dependency, so the
// host tests (tests/zx300-nfc), the player helper (pmnfc.cpp) and the NfcService shim (nfcemu.cpp)
// share it.
//
// A FeliCa (NFC-F) card: a FeliCa Lite-S, modelled on a real one the owner scanned with felica-tool.
// felica_handle() answers the commands a reader sends as that card does, and stays silent where it
// does (the engine section). Every length is checked against the frame: the shim runs this inside
// Sony's NFC service on frames from whatever reader is in range. card_from_text() reads the card
// files the owner writes on a computer (format at the end).
//
// A local build may add card models and types of its own: built with -DPMNFC_PERSONAL, this header
// includes pmnfc_personal.h (and its card state, pmnfc_personal_card.h), which are not part of this
// tree, and hands them three things: the cards whose profile is not FeliCa Lite-S (felica_answer),
// the card files of its own types (card_from_text) and the text of its own errors.
#ifndef PMNFC_CORE_H
#define PMNFC_CORE_H
#include <stdint.h>
#ifdef PM_HOST
#include <string.h>
#else           // the player build is freestanding (no libc headers); declare what this header uses
#include <stddef.h>
extern "C" {
void *memcpy(void *, const void *, size_t);
void *memset(void *, int, size_t);
int memcmp(const void *, const void *, size_t);
}
#endif
// ---------------------------------------------------------------------------------------------
// DES and 3DES (ECB, one block), for the FeliCa Lite-S MAC below. Standard FIPS 46-3
// tables; proven in the host test by the textbook known-answer vector.
// ---------------------------------------------------------------------------------------------
namespace pmnfc {

// FIPS 46-3 tables (bit positions are 1-based from the MSB, as in the standard).
static const uint8_t PC1[56] = {57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18, 10, 2, 59, 51, 43, 35, 27, 19,
                                11, 3, 60, 52, 44, 36, 63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22, 14, 6,
                                61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4};
static const uint8_t PC2[48] = {14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10, 23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2,
                                41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48, 44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32};
static const uint8_t IP[64] = {58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4, 62, 54, 46, 38, 30, 22,
                               14, 6, 64, 56, 48, 40, 32, 24, 16, 8, 57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19,
                               11, 3, 61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7};
static const uint8_t FP[64] = {40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31, 38, 6, 46, 14, 54, 22, 62, 30,
                               37, 5, 45, 13, 53, 21, 61, 29, 36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27,
                               34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25};
static const uint8_t E[48] = {32, 1, 2, 3, 4, 5, 4, 5, 6, 7, 8, 9, 8, 9, 10, 11, 12, 13, 12, 13, 14, 15, 16, 17,
                              16, 17, 18, 19, 20, 21, 20, 21, 22, 23, 24, 25, 24, 25, 26, 27, 28, 29, 28, 29, 30, 31, 32, 1};
static const uint8_t P[32] = {16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10,
                              2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25};
static const uint8_t SHIFTS[16] = {1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1};
static const uint8_t SBOX[8][64] = {
    {14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7, 0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8,
     4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0, 15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13},
    {15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10, 3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5,
     0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15, 13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9},
    {10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8, 13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1,
     13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7, 1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12},
    {7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15, 13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9,
     10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4, 3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14},
    {2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9, 14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6,
     4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14, 11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3},
    {12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11, 10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8,
     9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6, 4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13},
    {4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1, 13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6,
     1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2, 6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12},
    {13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7, 1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2,
     7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8, 2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11}};

inline uint64_t des_permute(uint64_t in, const uint8_t *table, int n, int in_bits) {
    uint64_t out = 0;
    for (int i = 0; i < n; i++) {
        out <<= 1;
        out |= (in >> (in_bits - table[i])) & 1ULL;
    }
    return out;
}

struct Des {
    uint64_t ks[16];

    void set_key(uint64_t key) {
        uint64_t k = des_permute(key, PC1, 56, 64);
        uint32_t c = (uint32_t)(k >> 28) & 0x0fffffff, d = (uint32_t)k & 0x0fffffff;
        for (int i = 0; i < 16; i++) {
            int s = SHIFTS[i];
            c = ((c << s) | (c >> (28 - s))) & 0x0fffffff;
            d = ((d << s) | (d >> (28 - s))) & 0x0fffffff;
            uint64_t cd = ((uint64_t)c << 28) | d;
            ks[i] = des_permute(cd, PC2, 48, 56);
        }
    }

    static uint32_t feistel(uint32_t r, uint64_t k) {
        uint64_t e = des_permute(r, E, 48, 32) ^ k;
        uint32_t out = 0;
        for (int i = 0; i < 8; i++) {
            uint8_t six = (uint8_t)((e >> (42 - 6 * i)) & 0x3f);
            uint8_t row = ((six & 0x20) >> 4) | (six & 1);
            uint8_t col = (six >> 1) & 0x0f;
            out = (out << 4) | SBOX[i][row * 16 + col];
        }
        return (uint32_t)des_permute(out, P, 32, 32);
    }

    uint64_t crypt(uint64_t block, bool decrypt) const {
        uint64_t ip = des_permute(block, IP, 64, 64);
        uint32_t l = (uint32_t)(ip >> 32), r = (uint32_t)ip;
        for (int i = 0; i < 16; i++) {
            uint64_t k = ks[decrypt ? 15 - i : i];
            uint32_t t = l ^ feistel(r, k);
            l = r;
            r = t;
        }
        uint64_t pre = ((uint64_t)r << 32) | l;
        return des_permute(pre, FP, 64, 64);
    }
};

inline uint64_t be64(const uint8_t *b) {
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) v = (v << 8) | b[i];
    return v;
}
inline void put64(uint8_t *b, uint64_t v) {
    for (int i = 0; i < 8; i++) b[i] = (uint8_t)(v >> (56 - 8 * i));
}

// 3DES EDE, 24-byte key, one 8-byte block.
inline void des3_ecb(const uint8_t key[24], const uint8_t in[8], uint8_t out[8], bool decrypt) {
    Des k1, k2, k3;
    k1.set_key(be64(key));
    k2.set_key(be64(key + 8));
    k3.set_key(be64(key + 16));
    uint64_t b = be64(in);
    if (!decrypt)
        b = k3.crypt(k2.crypt(k1.crypt(b, false), true), false);
    else
        b = k1.crypt(k2.crypt(k3.crypt(b, true), false), true);
    put64(out, b);
}

// ---------------------------------------------------------------------------------------------
// FeliCa Lite-S MAC and MAC_A (r43: a reader writes a challenge to RC and reads blocks such as ID,
// CKV and WCNT with MAC_A, checking it with the card key). The card works
// little-endian in 8-byte units: the challenge rc and the card key are the blocks' 8-byte halves
// reversed. Session key: 2-key 3DES (K1 K2 K1) CBC, IV 0, of rc under the card key. A MAC is that
// session key's 3DES CBC over the data, each 8 bytes reversed, IV rc1, the last block reversed
// (nfcpy's FelicaLite.generate_mac, checked against its test vectors in tst_pmnfc). MAC (0x81, FeliCa
// Lite's) covers the blocks read before it; MAC_A (0x91) first covers 8 bytes of block numbers (each
// as 2 bytes, 0x91's own last, FFh after), then the blocks (Qiita "Felica Lite-S MACつき読み出し").
// ---------------------------------------------------------------------------------------------
inline void rev8(const uint8_t *in, uint8_t *out) {
    for (int i = 0; i < 8; i++) out[i] = in[7 - i];
}
// 2-key 3DES CBC encryption of nblk 8-byte blocks; the last cipher block in last, all in out if given.
inline void des3_cbc(const uint8_t key16[16], const uint8_t iv[8], const uint8_t *in, int nblk,
                     uint8_t *out, uint8_t last[8]) {
    uint8_t k[24], x[8], b[8];
    memcpy(k, key16, 16);
    memcpy(k + 16, key16, 8);
    memcpy(x, iv, 8);
    for (int n = 0; n < nblk; n++) {
        for (int i = 0; i < 8; i++) b[i] = in[8 * n + i] ^ x[i];
        des3_ecb(k, b, x, false);
        if (out) memcpy(out + 8 * n, x, 8);
    }
    memcpy(last, x, 8);
}
// nfcpy's generate_mac: data (len a multiple of 8, at most 64) reversed per 8 bytes, 3DES CBC under key
// with iv, the last block reversed.
inline void lite_mac(const uint8_t *data, int len, const uint8_t key[16], const uint8_t iv[8], uint8_t mac[8]) {
    uint8_t txt[64], last[8];
    int nblk = len / 8;
    for (int n = 0; n < nblk; n++) rev8(data + 8 * n, txt + 8 * n);
    des3_cbc(key, iv, txt, nblk, 0, last);
    rev8(last, mac);
}

// ---------------------------------------------------------------------------------------------
// Hex and strings.
// ---------------------------------------------------------------------------------------------
inline int hexval(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// Exactly 2*nbytes hex digits, then the end of the string or of the line. Never reads past the
// first character that is not a hex digit.
inline bool parse_hex(const char *s, uint8_t *out, int nbytes) {
    for (int i = 0; i < nbytes; i++) {
        int hi = hexval(s[2 * i]);
        if (hi < 0) return false;
        int lo = hexval(s[2 * i + 1]);
        if (lo < 0) return false;
        out[i] = (uint8_t)(hi << 4 | lo);
    }
    char t = s[2 * nbytes];
    return t == 0 || t == '\n' || t == '\r';
}

inline bool str_eq(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return *a == *b;
}

// ---------------------------------------------------------------------------------------------
// The FeliCa card and the reader-command engine.
// ---------------------------------------------------------------------------------------------
// The card answers what the real card answers and stays silent where the real card is silent (a
// reader then times out, as it would on the card). The reference is the owner's own scan of a real
// FeliCa Lite-S (RC-S966) with felica-tool (kormax/felica-tool, r43); the scanner's command layouts
// and its probes (felica-tool's felica/*Command.kt, *Response.kt and service/steps/*.kt) are the
// byte-level reference below.
//   - FELICA_PROFILE_LITE_S: one system (88B4 unless the card file names another), Polling, Read and
//     Write Without Encryption and Echo only, the whole Lite-S memory map (S_PAD0..13, REG, and the
//     system blocks RC..CRC_CHECK) read through service 0x000B (every readable block) or 0x0009 (the
//     read/write ones), with the card's MC deciding which S_PAD blocks are read/write and which need
//     authentication to read; a reader's challenge (RC) is answered with MAC/MAC_A under the card key.
// In card emulation the NFC controller answers Polling itself, from the registered system codes and
// IDms and the PMm it is given (nfcemu.cpp); felica_handle() answers Polling too, for the host tests.
const int FELICA_MAX_SYSTEMS = 2;           // (the shim registers each; a Lite-S has one)
const int FELICA_MAX_BLOCKS = 16;           // block[]: S_PAD0..S_PAD13 (0x00..0x0D), REG (0x0E)
const int FELICA_LITE_S_BLOCKS = 14;        // S_PAD0..S_PAD13
const int FELICA_LITE_S_REG = 0x0E;         // REG, in block[14]
const int FELICA_MAX_SERVICE_LIST = 16;     // services named in one Read/Write command
const int FELICA_MAX_READ_BLOCKS = 15;      // 13 + 15 * 16 = 253 bytes: fits the length byte
const int FELICA_MAX_WRITE_BLOCKS = 13;
const uint16_t FELICA_SVC_RO = 0x000B;      // random service, read-only, without encryption
const uint16_t FELICA_SVC_RW = 0x0009;      // random service, read/write, without encryption
const uint8_t FELICA_PROFILE_LITE_S = 0;
const int FELICA_MAX_ANSWER = 251;          // the shim (nfcemu.cpp) sends nothing longer

struct FelicaCard {
    uint8_t idm[8];                         // system 0's IDm (the one Polling FFFF is answered with)
    uint8_t pmm[8];                         // the PMm the controller is asked to send (nfcemu.cpp)
    uint16_t system_code;                   // system 0's code
    int nsystems;                           // 1 (Lite-S)
    uint16_t sys_code[FELICA_MAX_SYSTEMS];  // [0] == system_code
    uint8_t sys_idm[FELICA_MAX_SYSTEMS][8]; // [0] == idm
    uint8_t profile;                        // FELICA_PROFILE_*
    int nblocks;                            // Lite-S: S_PAD0 .. nblocks-1 exist (14)
    bool writable;                          // Write Without Encryption (through 0x0009) allowed
    uint8_t block[FELICA_MAX_BLOCKS][16];   // Lite-S: block[0] = SPAD0 .. block[13] = SPAD13, block[14] = REG
    uint8_t mc[16];                         // Lite-S: the MC block (0x88)
    uint8_t dfc[2];                         // Lite-S: the ID block's data format code (zeros: none)
    uint8_t id_data[6];                     // Lite-S: the ID block's last 6 bytes, after the IDm and DFC (zeros
                                            // unless the card type sets them)
    uint8_t rc[16];                         // Lite-S: the RC block (0x80) as the reader wrote it (r43)
    uint8_t ck[16];                         // Lite-S: the card key as in block 0x87 (card file ck=; else zeros)
    uint8_t wcnt[3];                        // Lite-S: the WCNT block's write count (0x90), little-endian; zeros
                                            // unless the card type sets it
#ifdef PMNFC_PERSONAL
#include "pmnfc_personal_card.h"
#endif
};

inline uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }   // codes are little-endian

// The system a command's IDm names, or -1.
inline int felica_system_of(const FelicaCard *card, const uint8_t *idm) {
    for (int i = 0; i < card->nsystems && i < FELICA_MAX_SYSTEMS; i++)
        if (memcmp(idm, card->sys_idm[i], 8) == 0) return i;
    return -1;
}

// A response: its command code, then the IDm of the system it is for; returns where the body starts.
inline uint8_t *felica_head(uint8_t *resp, uint8_t code, const FelicaCard *card, int sys = 0) {
    resp[1] = code;
    memcpy(resp + 2, card->sys_idm[sys], 8);
    return resp + 10;
}
inline bool felica_done(uint8_t *resp, const uint8_t *r, int *resplen) {
    resp[0] = (uint8_t)(r - resp);
    *resplen = resp[0];
    return true;
}
inline void put16le(uint8_t *&r, uint16_t v) { *r++ = (uint8_t)v; *r++ = (uint8_t)(v >> 8); }

// One block-list element: 2 bytes (bit 7 set: one-byte block number) or 3 bytes (two-byte block
// number, little-endian). False if it runs past the end of the frame.
inline bool felica_elem(const uint8_t *&p, const uint8_t *end, int *si, int *blk) {
    if (p >= end) return false;
    uint8_t e = *p++;
    *si = e & 0x0f;
    if (e & 0x80) {
        if (p >= end) return false;
        *blk = *p++;
    } else {
        if (end - p < 2) return false;
        *blk = p[0] | p[1] << 8;
        p += 2;
    }
    return true;
}

// Status flag 2 values (FeliCa's; felica-tool's Status.kt names them).
const uint8_t FELICA_ST_NUMBER_OF_SERVICES = 0xA1;
const uint8_t FELICA_ST_NUMBER_OF_BLOCKS = 0xA2;
const uint8_t FELICA_ST_SERVICE_ORDER = 0xA3;
const uint8_t FELICA_ST_ACCESS = 0xA5;          // no write here
const uint8_t FELICA_ST_SERVICE_CODE_LIST = 0xA6;
const uint8_t FELICA_ST_BLOCK_NUMBER = 0xA8;
const uint8_t FELICA_ST_AUTHENTICATION = 0xB1;  // authentication required

// ---- FeliCa Lite-S ----------------------------------------------------------------------------
// PMm: the real card's, 00F1 000000 01 43 00 (owner's choice, 2026-12-01): IC type F1 (RC-S966
// FeliCa Lite-S), then its response-time bytes, which give a reader about 0.9 ms for a one-block
// Read (2.7 ms for four). The Walkman answers through its NFC controller in roughly 3 to 6 ms
// (felica-tool's step times on the player), so a reader that times its commands strictly by the PMm
// may give up first; felica-tool adds 50 ms and reads it. (Before, 00F1 FFFFFFFFFFFF: the longest
// times; Android's HCE-F sends all FFh too.)
static const uint8_t PMM_LITE_S_CARD[8] = {0x00, 0xF1, 0x00, 0x00, 0x00, 0x01, 0x43, 0x00};
const int FELICA_LITE_S_MAX_READ_BLOCKS = 4;    // Read Without Encryption: one service, up to four blocks
const int FELICA_LITE_S_MAX_WRITE_BLOCKS = 2;
const int FELICA_LITE_S_ECHO_MAX = 75;          // Echo payload the real card returns

// A plain Lite-S as shipped: every S_PAD block and REG read/write, nothing restricted.
static const uint8_t MC_LITE_S_PLAIN[16] = {0xFF, 0x7F, 0xFF, 0x00, 0x07, 0x00, 0x00, 0x00,
                                            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00};

enum { LITE_NONE = 0, LITE_READ = 1, LITE_AUTH = 2 };
// What Read Without Encryption finds at block b through service svc: as the owner's Lite-S card
// answered felica-tool. S_PAD/REG by the MC (MC_SP: read/write, MC_SP_REG_R_RESTR: authentication
// to read); the system blocks read through 0x000B, and RC, CKV, CK and STATE through 0x0009 too;
// MAC_A (read only with a MAC), EXKV/EXK (not on an RC-S966) and every other number are not there.
inline int lite_read_access(const FelicaCard *c, uint16_t svc, int b) {
    bool rw = svc == FELICA_SVC_RW;
    if (b < c->nblocks || b == FELICA_LITE_S_REG) {
        uint16_t sp = (uint16_t)(c->mc[0] | c->mc[1] << 8);     // MC_SP: bit set = read/write
        if (rw && !((sp >> b) & 1)) return LITE_NONE;           // a read-only block is not in 0x0009
        uint16_t rr = (uint16_t)(c->mc[6] | c->mc[7] << 8);     // MC_SP_REG_R_RESTR
        return ((rr >> b) & 1) ? LITE_AUTH : LITE_READ;
    }
    switch (b) {
    case 0x80: case 0x86: case 0x87: case 0x92:                 // RC, CKV, CK, STATE
        return LITE_READ;
    case 0x81: case 0x82: case 0x83: case 0x84: case 0x85: case 0x88: case 0x90: case 0xA0:
        return rw ? LITE_NONE : LITE_READ;                      // MAC, ID, D_ID, SER_C, SYS_C, MC, WCNT, CRC_CHECK
    }
    return LITE_NONE;
}
// r43: the session key for the challenge last written to RC.
inline void lite_session_key(const FelicaCard *c, uint8_t sk[16]) {
    uint8_t key[16], rc[16], zero[8] = {0}, last[8];
    rev8(c->ck, key); rev8(c->ck + 8, key + 8);
    rev8(c->rc, rc); rev8(c->rc + 8, rc + 8);
    des3_cbc(key, zero, rc, 2, sk, last);
}
// r43: a read ending with MAC (0x81) or MAC_A (0x91) through 0x000B: that block is the MAC of the
// blocks before it (in out, nb blocks already filled in order), the rest of it zeros.
inline void lite_mac_block(const FelicaCard *c, const int *blk, int nb, uint8_t *data, uint8_t out[16]) {
    uint8_t sk[16], iv[8], buf[64];
    int n = 0;
    lite_session_key(c, sk);
    rev8(c->rc, iv);                                            // rc1
    if (blk[nb - 1] == 0x91) {                                  // MAC_A: the block numbers first
        for (int i = 0; i < 8; i++) buf[i] = 0xFF;
        for (int i = 0; i < nb && 2 * i + 1 < 8; i++) { buf[2 * i] = (uint8_t)blk[i]; buf[2 * i + 1] = 0x00; }
        n = 8;
    }
    memcpy(buf + n, data, (size_t)(16 * (nb - 1)));
    n += 16 * (nb - 1);
    memset(out, 0, 16);
    lite_mac(buf, n, sk, iv, out);
}
// Block b's 16 bytes (b readable). RC, MAC, SER_C, CK, STATE and CRC_CHECK read as zeros, as on the
// owner's card (CK and RC cannot be read back; MAC without a challenge is zero); WCNT is the card's
// write count in its first 3 bytes (zero unless the card type sets one).
inline void lite_block(const FelicaCard *c, int b, uint8_t out[16]) {
    memset(out, 0, 16);
    if (b < c->nblocks || b == FELICA_LITE_S_REG) { memcpy(out, c->block[b], 16); return; }
    switch (b) {
    case 0x82: memcpy(out, c->idm, 8); out[8] = c->dfc[0]; out[9] = c->dfc[1];          // ID
               memcpy(out + 10, c->id_data, 6); break;
    case 0x83: memcpy(out, c->idm, 8); memcpy(out + 8, c->pmm, 8); break;               // D_ID
    case 0x85: out[0] = (uint8_t)(c->system_code >> 8); out[1] = (uint8_t)c->system_code; break;   // SYS_C
    case 0x86: out[1] = 0x01; break;                                                    // CKV 0001
    case 0x88: memcpy(out, c->mc, 16); break;                                           // MC
    case 0x90: memcpy(out, c->wcnt, 3); break;                                          // WCNT
    }
}

// ---- The commands -----------------------------------------------------------------------------
// Polling: system code (big-endian, FFh per byte = any), RC, TSN; the first system that matches.
inline bool felica_polling(const FelicaCard *card, const uint8_t *cmd, int cmdlen, uint8_t *resp, int *resplen) {
    if (cmdlen < 6) return false;
    uint8_t sh = cmd[2], sl = cmd[3], rc = cmd[4];
    for (int i = 0; i < card->nsystems && i < FELICA_MAX_SYSTEMS; i++) {
        uint16_t sc = card->sys_code[i];
        if ((sh != 0xFF && sh != (uint8_t)(sc >> 8)) || (sl != 0xFF && sl != (uint8_t)sc)) continue;
        uint8_t *r = felica_head(resp, 0x01, card, i);
        memcpy(r, card->pmm, 8);
        r += 8;
        if (rc == 0x01) {
            *r++ = (uint8_t)(sc >> 8);
            *r++ = (uint8_t)sc;
        }
        return felica_done(resp, r, resplen);
    }
    return false;
}
// Echo (F000h): the frame back, up to max bytes of payload (the card's own limit).
inline bool felica_echo(const uint8_t *cmd, int cmdlen, int max, uint8_t *resp, int *resplen) {
    if (cmdlen < 3 || cmd[2] != 0x00) return false;
    if (cmdlen - 3 > max) return false;
    memcpy(resp, cmd, cmdlen);
    *resplen = cmdlen;
    return true;
}

// Read/Write Without Encryption. Status errors as the real card gives them (and felica-tool reads
// them): too many services FF A1 (checked first: a Lite-S takes one service, so 16 services with 16
// blocks is A1), too many blocks FF A2; an element's error in Status Flag 1 as a bitmask of the
// elements with the first error found, then the error; no block data. Every element is checked
// before anything is written.
inline bool felica_read_write(FelicaCard *card, int sys, bool write, const uint8_t *p, const uint8_t *end,
                              uint8_t *resp, int *resplen) {
    int max_blocks = write ? FELICA_LITE_S_MAX_WRITE_BLOCKS : FELICA_LITE_S_MAX_READ_BLOCKS;
    if (p >= end) return false;
    int ns = *p++, nb = 0;
    uint16_t svc[FELICA_MAX_SERVICE_LIST];
    int si[FELICA_MAX_READ_BLOCKS], blk[FELICA_MAX_READ_BLOCKS];
    uint8_t st[FELICA_MAX_READ_BLOCKS];
    uint8_t sf1 = 0x00, sf2 = 0x00;
    if (ns != 1) {                              // one service per request
        sf1 = 0xFF; sf2 = FELICA_ST_NUMBER_OF_SERVICES;
    } else {
        if (end - p < 2 * ns + 1) return false;
        for (int i = 0; i < ns; i++) { svc[i] = rd16(p); p += 2; }
        nb = *p++;
        if (nb < 1 || nb > max_blocks) {
            sf1 = 0xFF; sf2 = FELICA_ST_NUMBER_OF_BLOCKS;
        } else {
            for (int i = 0; i < nb; i++)
                if (!felica_elem(p, end, &si[i], &blk[i])) return false;
            if (write && end - p < 16 * nb) return false;
            int first = -1;
            for (int i = 0; i < nb; i++) {
                uint8_t s = 0;
                if (si[i] >= ns) {
                    s = FELICA_ST_SERVICE_ORDER;
                } else {
                    uint16_t v = svc[si[i]];
                    if (v != FELICA_SVC_RO && v != FELICA_SVC_RW) {
                        s = FELICA_ST_SERVICE_CODE_LIST;
                    } else if (write) {
                        bool block_rw = (blk[i] < card->nblocks || blk[i] == FELICA_LITE_S_REG) &&
                                        lite_read_access(card, FELICA_SVC_RW, blk[i]) != LITE_NONE;
                        if (blk[i] > 0xFF || lite_read_access(card, FELICA_SVC_RO, blk[i]) == LITE_NONE) s = FELICA_ST_BLOCK_NUMBER;
                        else if (blk[i] == 0x80 && v == FELICA_SVC_RW) s = 0;      // r43: RC, a reader's challenge
                        else if (v != FELICA_SVC_RW || !card->writable || !block_rw) s = FELICA_ST_ACCESS;
                    } else if (blk[i] == 0x91 && i == nb - 1 && i > 0 && v == FELICA_SVC_RO) {
                        s = 0;                                  // r43: MAC_A, last, after the blocks it covers
                    } else {
                        int a = blk[i] > 0xFF ? LITE_NONE : lite_read_access(card, v, blk[i]);
                        if (a == LITE_NONE) s = FELICA_ST_BLOCK_NUMBER;
                        else if (a == LITE_AUTH) s = FELICA_ST_AUTHENTICATION;
                    }
                }
                st[i] = s;
                if (s && first < 0) first = i;
            }
            if (first >= 0) {
                sf2 = st[first];
                for (int i = 0; i < nb && i < 8; i++)
                    if (st[i] == sf2) sf1 |= (uint8_t)(1 << i);
            }
        }
    }
    uint8_t *r = felica_head(resp, write ? 0x09 : 0x07, card, sys);
    *r++ = sf1;
    *r++ = sf2;
    if (!sf1) {
        if (write) {
            for (int i = 0; i < nb; i++) {
                if (blk[i] == 0x80) memcpy(card->rc, p, 16);    // RC (reads back as zeros)
                else memcpy(card->block[blk[i]], p, 16);
                p += 16;
            }
        } else {
            *r++ = (uint8_t)nb;
            uint8_t *data = r;
            for (int i = 0; i < nb; i++) {
                if (i == nb - 1 && i > 0 && (blk[i] == 0x81 || blk[i] == 0x91))
                    lite_mac_block(card, blk, nb, data, r);         // MAC / MAC_A of the blocks before it
                else
                    lite_block(card, blk[i], r);
                r += 16;
            }
        }
    }
    return felica_done(resp, r, resplen);
}

#ifdef PMNFC_PERSONAL
// A local build's own card models (pmnfc_personal.h): every card whose profile is not Lite-S.
inline bool personal_answer(FelicaCard *card, const uint8_t *cmd, int cmdlen, uint8_t *resp, int *resplen);
#endif

// Answers one FeliCa command frame. cmd[0] is the length byte (the whole frame, itself included),
// cmd[1] the command code. Writes the response (with its own length byte) to resp, which must hold
// 256 bytes, and sets *resplen. Returns false for a frame that is not for this card, is cut short or
// is a command the modelled card does not answer: a real card stays silent then. Every length is
// checked against the frame (this runs inside Sony's NFC service, on frames from any reader in range),
// and no answer is longer than FELICA_MAX_ANSWER. A write and a reader's challenge (RC) change the
// card, so the shim calls this under its card lock.
inline bool felica_answer(FelicaCard *card, const uint8_t *cmd, int cmdlen, uint8_t *resp, int *resplen) {
    if (cmdlen < 2 || cmdlen > 255 || cmd[0] != cmdlen) return false;
#ifdef PMNFC_PERSONAL
    if (card->profile != FELICA_PROFILE_LITE_S) return personal_answer(card, cmd, cmdlen, resp, resplen);
#endif
    uint8_t code = cmd[1];
    if (code == 0x00) return felica_polling(card, cmd, cmdlen, resp, resplen);
    if (code == 0xF0) return felica_echo(cmd, cmdlen, FELICA_LITE_S_ECHO_MAX, resp, resplen);   // no IDm
    // Every other command carries an IDm at cmd[2..9]; it names one of the card's systems.
    if (cmdlen < 10) return false;
    int sys = felica_system_of(card, cmd + 2);
    if (sys < 0) return false;
    if (code == 0x06 || code == 0x08) return felica_read_write(card, sys, code == 0x08, cmd + 10, cmd + cmdlen, resp, resplen);
    return false;   // a Lite-S answers nothing else (Request Service, Request Response, Request System Code, ...)
}
inline bool felica_handle(FelicaCard *card, const uint8_t *cmd, int cmdlen, uint8_t *resp, int *resplen) {
    *resplen = 0;
    if (!felica_answer(card, cmd, cmdlen, resp, resplen)) return false;
    return *resplen >= 2 && *resplen <= FELICA_MAX_ANSWER;   // (every answer is shorter; a guard)
}

// ---------------------------------------------------------------------------------------------
// The card.
// ---------------------------------------------------------------------------------------------
inline void card_systems_one(FelicaCard *c) {
    c->nsystems = 1;
    c->sys_code[0] = c->system_code;
    memcpy(c->sys_idm[0], c->idm, 8);
}

// A FeliCa Lite-S card: this IDm and system code, a plain Lite-S's MC, S_PAD0..13 empty, REG all
// FFh, the card key zeros (a factory Lite-S's), read-only (writes refused unless `writable` is set).
inline void card_generic(FelicaCard *c, const uint8_t idm[8], uint16_t system_code) {
    memset(c, 0, sizeof *c);
    memcpy(c->idm, idm, 8);
    memcpy(c->pmm, PMM_LITE_S_CARD, 8);
    c->system_code = system_code;
    card_systems_one(c);
    c->profile = FELICA_PROFILE_LITE_S;
    c->nblocks = FELICA_LITE_S_BLOCKS;
    memset(c->block[FELICA_LITE_S_REG], 0xFF, 16);
    memcpy(c->mc, MC_LITE_S_PLAIN, 16);
    c->writable = false;
}

inline bool starts_with(const char *s, const char *prefix) {
    for (; *prefix; s++, prefix++)
        if (*s != *prefix) return false;            // stops at the end of a shorter s
    return true;
}

// ---------------------------------------------------------------------------------------------
// The card file, as the owner writes it on a computer: key=value lines; a line starting with '#' is
// a comment; spaces around keys and values are ignored, and so are keys not listed here.
//   type=felica                       optional (FeliCa Lite-S, the one type)
//   idm=0123456789ABCDEF              the 8-byte card ID as 16 hex digits
//   system=88B4                       optional; default 88B4 (FeliCa Lite-S)
//   ck=0123456789ABCDEF0123456789ABCDEF  r43: the card key (CK) as written to block 0x87, optional: a
//                                     reader's challenge (RC) is answered with MAC/MAC_A under it;
//                                     without it, under zeros (a factory Lite-S's). The card itself
//                                     never gives it out.
// ---------------------------------------------------------------------------------------------
enum CardError {
    CARD_OK = 0,
    CARD_NO_ID,         // no idm=
    CARD_BAD_IDM,       // idm= is not 16 hex digits
    CARD_BAD_SYSTEM,    // system= is not 4 hex digits
    CARD_BAD_TYPE,      // type= is not felica
    CARD_TOO_LONG,      // a value longer than any valid one
    CARD_BAD_CK,        // r43: ck= is not 32 hex digits, or given for a card that is not a Lite-S
};

#ifdef PMNFC_PERSONAL
// A local build's own card types (pmnfc_personal.h).
inline const char *personal_card_error_text(int e);
#endif

inline const char *card_error_text(int e) {
    switch (e) {
    case CARD_OK: return "ok";
    case CARD_NO_ID: return "no idm=";
    case CARD_BAD_IDM: return "idm= must be 16 hex digits";
    case CARD_BAD_SYSTEM: return "system= must be 4 hex digits";
    case CARD_BAD_TYPE: return "type= must be felica";
    case CARD_TOO_LONG: return "a value is too long";
    case CARD_BAD_CK: return "ck= must be 32 hex digits, for a FeliCa Lite-S card only";
    }
#ifdef PMNFC_PERSONAL
    return personal_card_error_text(e);
#else
    return "?";
#endif
}

inline bool card_key(const char *k, int n, const char *name) {
    for (int i = 0; i < n; i++)
        if (name[i] != k[i]) return false;       // stops at the end of a shorter name
    return name[n] == 0;
}
inline bool card_value(const char *v, int n, char *out, int max) {
    if (n >= max) return false;
    for (int i = 0; i < n; i++) out[i] = v[i];
    out[n] = 0;
    return true;
}

// The value of key in a card file (its last line with it), in out ("" when the file has none).
// False when a line's value for it does not fit (max - 1 characters).
inline bool card_field(const char *text, const char *key, char *out, int max) {
    out[0] = 0;
    bool fits = true;
    for (const char *line = text; *line;) {
        const char *eol = line;
        while (*eol && *eol != '\n') eol++;
        const char *s = line;
        while (s < eol && (*s == ' ' || *s == '\t')) s++;
        const char *eq = s;
        while (eq < eol && *eq != '=') eq++;
        if (s < eol && *s != '#' && eq < eol) {
            const char *ke = eq, *v = eq + 1, *ve = eol;
            while (ke > s && (ke[-1] == ' ' || ke[-1] == '\t')) ke--;
            while (v < ve && (*v == ' ' || *v == '\t')) v++;
            while (ve > v && (ve[-1] == ' ' || ve[-1] == '\t' || ve[-1] == '\r')) ve--;
            if (card_key(s, (int)(ke - s), key) && !card_value(v, (int)(ve - v), out, max)) fits = false;
        }
        line = *eol ? eol + 1 : eol;
    }
    return fits;
}

#ifdef PMNFC_PERSONAL
inline bool personal_card(const char *text, char type[16], FelicaCard *c, int *err);
#endif

// Builds the card a card file describes. type_out (16 bytes) gets the resolved type. Returns CARD_OK
// or a CardError.
inline int card_from_text(const char *text, FelicaCard *c, char type_out[16]) {
    char type[16], idm[20], sys[8], ck[40];
    if (!card_field(text, "type", type, sizeof type) || !card_field(text, "idm", idm, sizeof idm) ||
        !card_field(text, "system", sys, sizeof sys) || !card_field(text, "ck", ck, sizeof ck))
        return CARD_TOO_LONG;
    int e = CARD_OK;
#ifdef PMNFC_PERSONAL
    bool own = personal_card(text, type, c, &e);     // a local build's own card types
#else
    bool own = false;
#endif
    if (!own) {
        if (type[0] && !str_eq(type, "felica")) return CARD_BAD_TYPE;
        static const char felica[] = "felica";
        for (int i = 0; i < (int)sizeof felica; i++) type[i] = felica[i];
        uint8_t id[8];
        if (!idm[0]) return CARD_NO_ID;
        if (!parse_hex(idm, id, 8)) return CARD_BAD_IDM;
        uint16_t sc = 0x88B4;
        if (sys[0]) {
            uint8_t b[2];
            if (!parse_hex(sys, b, 2)) return CARD_BAD_SYSTEM;
            sc = (uint16_t)(b[0] << 8 | b[1]);
        }
        card_generic(c, id, sc);
    }
    if (e != CARD_OK) return e;
    if (ck[0]) {       // the card key (a type of a local build may have set one of its own)
        if (c->profile != FELICA_PROFILE_LITE_S || !parse_hex(ck, c->ck, 16)) return CARD_BAD_CK;
    }
    for (int i = 0; i < 16; i++) type_out[i] = type[i];
    return CARD_OK;
}

}  // namespace pmnfc

#ifdef PMNFC_PERSONAL
#include "pmnfc_personal.h"
#endif

#endif
