// Patchman NW-ZX300 port (r42): the Nextman boot splash, made on the player from its own LOGO
// partition, so nothing of Sony's ships with Patchman.
//
//     pmsplash LOGO_PARTITION OUTPUT
//
// LOGO_PARTITION is MediaTek's LOGO partition (mmcblk0p12; Walkman One's UPG part 5). Only its first
// 3 MB are read, and only Walkman One's own partition is used (sha256 kW1 below): for anything else
// pmsplash writes nothing and exits 2. Otherwise it writes OUTPUT (the new 3 MB partition, through
// OUTPUT.tmp, fsync'd, renamed) and prints its sha256; install.sh writes that to p12 and reads it back.
//
// The partition: a 512-byte MediaTek header (magic 0x58881688, the data size, "LOGO"), then the data:
// a u32 image count (39), the data's size, one u32 offset per image, and the images, each a zlib
// stream of RGB565 (little-endian) pixels; zeros to 3 MB. Image 0 is the boot splash (480 x 854):
// Walkman One's orange W mark (rows 363-448) over the WALKMAN text (rows 468-489). The other 38 (the
// charging screens) are copied unchanged, stream for stream.
//
// The new image 0: the W mark in white (its red channel as coverage, rows 361-450), no WALKMAN text,
// and "POWERED BY" over "nextman" near the bottom, drawn from lines and arcs with distance
// anti-aliasing (no font). tests/zx300-splash/reference.py draws the same in Python; both use only
// +, -, *, / and sqrt in the same order, without fused multiply-add, so their pixels are equal.
//
// install.sh runs it inside Sony's updater, whose /lib is its recovery ramdisk's: glibc 2.23 only.
// So it needs only libc and libm, none of Sony's framework, and reports to stderr. zlib is built in
// (below): the system image's /system/lib/libz.so needs libc++, libcxxrt and Sony's glibc bridge, which
// only the normal boot's /lib has (on the player the updater stopped it at once: "libcxxrt.so.1: cannot
// open shared object file"). Image 0's new stream is one fixed-code block (greedy LZ77, 32 KB window),
// the same bytes on every machine; it is decoded again and compared with the picture before anything is
// written.
#pragma clang fp contract(off)

#ifdef PM_HOST      // the host test (tests/zx300-splash/run-tests.sh) builds it with the system's headers
#include <fcntl.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define PM_RDONLY O_RDONLY
#define PM_WRITE (O_WRONLY | O_CREAT | O_TRUNC)
#else               // the player: glibc 2.23 (ARM EABI hard-float) and libm, declared here
#include <stddef.h>
#include <stdint.h>
extern "C" {
int open(const char *, int, ...);
int read(int, void *, unsigned);
int write(int, const void *, unsigned);
int close(int);
int fsync(int);
int rename(const char *, const char *);
int unlink(const char *);
int snprintf(char *, size_t, const char *, ...);
int dprintf(int, const char *, ...);
size_t strlen(const char *);
int strcmp(const char *, const char *);
void *memcpy(void *, const void *, size_t);
int memcmp(const void *, const void *, size_t);
void *memset(void *, int, size_t);
void *malloc(size_t);
void _exit(int);
void abort();
int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(), void (*)(), void (*)(), void *);
double sqrt(double);
double floor(double);
}
// Process entry without crt1.o, as glibc's ARM start.S (and pstapp.h's PM_APP_START).
extern "C" __attribute__((naked, noreturn)) void _start() {
    __asm__ volatile("mov fp, #0\n"
                     "mov lr, #0\n"
                     "pop {r1}\n"
                     "mov r2, sp\n"
                     "push {r2}\n"
                     "push {r0}\n"
                     "mov r3, #0\n"
                     "mov ip, #0\n"
                     "push {ip}\n"
                     "ldr r0, =main\n"
                     "bl __libc_start_main\n"
                     "bl abort\n");
}
#define PM_RDONLY 0
#define PM_WRITE (01 | 0100 | 01000)       // O_WRONLY | O_CREAT | O_TRUNC
#endif

namespace {

const unsigned kPart = 3145728, kW = 480, kH = 854, kImage = kW * kH * 2;
const char *const kW1 = "069dd51080d5dc16b3f764710953c1709fc1600190766a3b882df5091e88076e";

// ---- zlib streams (RFC 1950 and 1951) ---------------------------------------------------------------
const uint16_t kLBase[29] = {3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258};
const uint8_t kLExtra[29] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0};
const uint16_t kDBase[30] = {1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577};
const uint8_t kDExtra[30] = {0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13};

uint32_t adler32(const unsigned char *p, unsigned n) {
    uint32_t a = 1, b = 0;
    while (n) {
        unsigned k = n < 5552 ? n : 5552;     // zlib's NMAX: b stays within 32 bits
        n -= k;
        while (k--) {
            a += *p++;
            b += a;
        }
        a %= 65521;
        b %= 65521;
    }
    return b << 16 | a;
}

struct BitIn { const unsigned char *p; unsigned n, pos; uint32_t buf; unsigned cnt; bool bad; };
unsigned bits(BitIn &s, unsigned k) {       // k <= 16, first bit lowest
    while (s.cnt < k) {
        if (s.pos >= s.n) {
            s.bad = true;
            return 0;
        }
        s.buf |= (uint32_t)s.p[s.pos++] << s.cnt;
        s.cnt += 8;
    }
    unsigned v = s.buf & ((1u << k) - 1);
    s.buf >>= k;
    s.cnt -= k;
    return v;
}
struct Huff { uint16_t count[16]; uint16_t sym[288]; };
bool huff(Huff &h, const unsigned char *len, unsigned n) {   // canonical code; false if over-subscribed
    memset(h.count, 0, sizeof h.count);
    for (unsigned i = 0; i < n; i++) h.count[len[i]]++;
    h.count[0] = 0;
    int left = 1;
    for (unsigned b = 1; b < 16; b++) {
        left = 2 * left - h.count[b];
        if (left < 0) return false;
    }
    uint16_t at[16];
    at[1] = 0;
    for (unsigned b = 1; b < 15; b++) at[b + 1] = at[b] + h.count[b];
    for (unsigned i = 0; i < n; i++)
        if (len[i]) h.sym[at[len[i]]++] = (uint16_t)i;
    return true;
}
int symbol(BitIn &s, const Huff &h) {        // as zlib's puff.c
    int code = 0, first = 0, index = 0;
    for (unsigned b = 1; b < 16; b++) {
        code |= bits(s, 1);
        if (s.bad) return -1;
        int c = h.count[b];
        if (code - c < first) return h.sym[index + (code - first)];
        index += c;
        first = (first + c) << 1;
        code <<= 1;
    }
    return -1;
}
// One whole zlib stream that makes exactly OUT_LEN bytes, its Adler-32 checked; false otherwise.
bool inflateZ(unsigned char *out, unsigned outLen, const unsigned char *in, unsigned inLen) {
    if (inLen < 6 || (in[0] & 15) != 8 || (in[0] >> 4) > 7 || ((unsigned)in[0] << 8 | in[1]) % 31 || (in[1] & 32)) return false;
    BitIn s = {in, inLen - 4, 2, 0, 0, false};
    static Huff lit, dist, lens;
    unsigned char l[320];
    unsigned o = 0, last;
    do {
        last = bits(s, 1);
        unsigned type = bits(s, 2);
        if (s.bad) return false;
        if (type == 0) {                    // stored: from the next byte
            s.buf = 0;
            s.cnt = 0;
            if (s.pos + 4 > s.n) return false;
            unsigned len = s.p[s.pos] | s.p[s.pos + 1] << 8, nlen = s.p[s.pos + 2] | s.p[s.pos + 3] << 8;
            s.pos += 4;
            if (len != (~nlen & 0xffff) || s.pos + len > s.n || o + len > outLen) return false;
            memcpy(out + o, s.p + s.pos, len);
            s.pos += len;
            o += len;
            continue;
        }
        if (type == 1) {                    // fixed codes
            for (unsigned i = 0; i < 288; i++) l[i] = i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8;
            for (unsigned i = 0; i < 30; i++) l[288 + i] = 5;
            huff(lit, l, 288);
            huff(dist, l + 288, 30);
        } else if (type == 2) {             // dynamic codes
            static const uint8_t order[19] = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15};
            unsigned nlit = bits(s, 5) + 257, ndist = bits(s, 5) + 1, ncode = bits(s, 4) + 4;
            if (s.bad || nlit > 286 || ndist > 30) return false;
            unsigned char cl[19];
            memset(cl, 0, sizeof cl);
            for (unsigned i = 0; i < ncode; i++) cl[order[i]] = (unsigned char)bits(s, 3);
            if (s.bad || !huff(lens, cl, 19)) return false;
            unsigned i = 0;
            while (i < nlit + ndist) {
                int sym = symbol(s, lens);
                if (sym < 0) return false;
                if (sym < 16) {
                    l[i++] = (unsigned char)sym;
                    continue;
                }
                unsigned rep, v = 0;
                if (sym == 16) {
                    if (i == 0) return false;
                    v = l[i - 1];
                    rep = 3 + bits(s, 2);
                } else {
                    rep = sym == 17 ? 3 + bits(s, 3) : 11 + bits(s, 7);
                }
                if (s.bad || i + rep > nlit + ndist) return false;
                while (rep--) l[i++] = (unsigned char)v;
            }
            if (l[256] == 0 || !huff(lit, l, nlit) || !huff(dist, l + nlit, ndist)) return false;
        } else {
            return false;
        }
        for (;;) {
            int sym = symbol(s, lit);
            if (sym < 0) return false;
            if (sym < 256) {
                if (o >= outLen) return false;
                out[o++] = (unsigned char)sym;
                continue;
            }
            if (sym == 256) break;
            sym -= 257;
            if (sym >= 29) return false;
            unsigned len = kLBase[sym] + bits(s, kLExtra[sym]);
            int ds = symbol(s, dist);
            if (ds < 0 || ds >= 30) return false;
            unsigned d = kDBase[ds] + bits(s, kDExtra[ds]);
            if (s.bad || d > o || len > outLen - o) return false;
            for (; len; len--, o++) out[o] = out[o - d];
        }
    } while (!last);
    const unsigned char *t = in + inLen - 4;
    return o == outLen && s.pos == s.n && adler32(out, outLen) == ((uint32_t)t[0] << 24 | t[1] << 16 | t[2] << 8 | t[3]);
}

struct BitOut { unsigned char *p; unsigned cap, pos; uint32_t buf; unsigned cnt; bool full; };
void put(BitOut &w, uint32_t v, unsigned k) {   // k <= 16, first bit lowest
    w.buf |= v << w.cnt;
    w.cnt += k;
    for (; w.cnt >= 8; w.cnt -= 8, w.buf >>= 8) {
        if (w.pos < w.cap) w.p[w.pos++] = (unsigned char)w.buf;
        else w.full = true;
    }
}
void putCode(BitOut &w, unsigned code, unsigned len) {   // a Huffman code goes out from its top bit
    unsigned r = 0;
    for (unsigned i = 0; i < len; i++) r |= ((code >> i) & 1) << (len - 1 - i);
    put(w, r, len);
}
void putLit(BitOut &w, unsigned v) {        // the fixed literal/length code
    if (v < 144) putCode(w, 0x30 + v, 8);
    else if (v < 256) putCode(w, 0x190 + v - 144, 9);
    else if (v < 280) putCode(w, v - 256, 7);
    else putCode(w, 0xc0 + v - 280, 8);
}
unsigned hash3(const unsigned char *p) { return ((unsigned)p[0] << 10 ^ (unsigned)p[1] << 5 ^ p[2]) & 0x7fff; }
// IN as a zlib stream: one block with the fixed codes, greedy LZ77 over a 32 KB window (the nearest
// longest match among 128 candidates). Its length, or 0 if CAP is short.
unsigned deflateZ(unsigned char *out, unsigned cap, const unsigned char *in, unsigned n) {
    static int32_t head[32768], prev[32768];
    for (unsigned k = 0; k < 32768; k++) head[k] = -1;
    BitOut w = {out, cap, 0, 0, 0, false};
    put(w, 0x78, 8);                        // deflate, 32 KB window
    put(w, 0xda, 8);                        // (0x78da % 31 == 0)
    put(w, 1, 1);                           // the last block,
    put(w, 1, 2);                           // fixed codes
    unsigned i = 0;
    while (i < n) {
        unsigned best = 0, bestD = 0;
        if (i + 2 < n) {
            unsigned most = n - i < 258 ? n - i : 258, tries = 128;
            for (int32_t j = head[hash3(in + i)]; j >= 0 && i - (unsigned)j <= 32768 && tries; j = prev[j & 32767], tries--) {
                unsigned len = 0;
                while (len < most && in[j + len] == in[i + len]) len++;
                if (len > best) {
                    best = len;
                    bestD = i - (unsigned)j;
                    if (len == most) break;
                }
            }
        }
        unsigned step = 1;
        if (best >= 3) {
            unsigned a = 28, b = 29;
            while (kLBase[a] > best) a--;
            while (kDBase[b] > bestD) b--;
            putLit(w, 257 + a);
            put(w, best - kLBase[a], kLExtra[a]);
            putCode(w, b, 5);
            put(w, bestD - kDBase[b], kDExtra[b]);
            step = best;
        } else {
            putLit(w, in[i]);
        }
        for (; step; step--, i++)           // every position goes into the chains (prev[] of one within
            if (i + 2 < n) {                // the window is not overwritten before it leaves it)
                unsigned h = hash3(in + i);
                prev[i & 32767] = head[h];
                head[h] = (int32_t)i;
            }
    }
    putLit(w, 256);
    if (w.cnt) put(w, 0, 8 - w.cnt);
    uint32_t a = adler32(in, n);
    for (int k = 24; k >= 0; k -= 8) put(w, (a >> k) & 255, 8);
    return w.full ? 0 : w.pos;
}

// ---- SHA-256 -----------------------------------------------------------------------------------
const uint32_t kK[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};

inline uint32_t ror(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

void sha256Block(uint32_t *h, const unsigned char *p) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ror(w[i - 15], 7) ^ ror(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = ror(w[i - 2], 17) ^ ror(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], k = h[7];
    for (int i = 0; i < 64; i++) {
        uint32_t t1 = k + (ror(e, 6) ^ ror(e, 11) ^ ror(e, 25)) + ((e & f) ^ (~e & g)) + kK[i] + w[i];
        uint32_t t2 = (ror(a, 2) ^ ror(a, 13) ^ ror(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
        k = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += k;
}

void sha256Hex(const unsigned char *data, unsigned n, char *hex) {     // n: a multiple of 64 here (3 MB)
    uint32_t h[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    unsigned i = 0;
    for (; i + 64 <= n; i += 64) sha256Block(h, data + i);
    unsigned char last[128];
    unsigned rest = n - i;
    memset(last, 0, sizeof last);
    memcpy(last, data + i, rest);
    last[rest] = 0x80;
    unsigned blocks = rest + 9 <= 64 ? 1 : 2;
    uint64_t bits = (uint64_t)n * 8;
    for (int b = 0; b < 8; b++) last[blocks * 64 - 1 - b] = (unsigned char)(bits >> (8 * b));
    for (unsigned b = 0; b < blocks; b++) sha256Block(h, last + 64 * b);
    const char *digits = "0123456789abcdef";
    for (int j = 0; j < 32; j++) {
        unsigned char v = (unsigned char)(h[j / 4] >> (24 - 8 * (j % 4)));
        hex[2 * j] = digits[v >> 4];
        hex[2 * j + 1] = digits[v & 15];
    }
    hex[64] = 0;
}

// ---- lettering -------------------------------------------------------------------------------
// Sectors of an arc in screen coordinates (y down), as reference.py's.
enum Sector { FULL, TOP, RIGHT, E_OPEN, FOOT };
const double kC42 = 0.74314482547739424, kS42 = 0.66913060635885824;     // cos, sin 42 degrees

struct Shape { bool arc; double a, b, c, d; Sector kind; };     // segment a,b-c,d or arc centre a,b radius c

const int kMaxShapes = 64;
struct Shapes { Shape s[kMaxShapes]; int n; };

void seg(Shapes &l, double ax, double ay, double bx, double by) { l.s[l.n++] = Shape{false, ax, ay, bx, by, FULL}; }
void arc(Shapes &l, double cx, double cy, double r, Sector k) { l.s[l.n++] = Shape{true, cx, cy, r, 0, k}; }

bool inSector(Sector k, double dx, double dy) {
    switch (k) {
    case TOP: return dy <= 0;
    case RIGHT: return dx >= 0;
    case E_OPEN: return !(dx > 0 && dy > 0 && dy * kC42 < dx * kS42);
    case FOOT: return dx <= 0 && dy >= 0;
    default: return true;
    }
}

double segDistance(double px, double py, double ax, double ay, double bx, double by) {
    double dx = bx - ax;
    double dy = by - ay;
    double l2 = dx * dx + dy * dy;
    double t = l2 > 0 ? ((px - ax) * dx + (py - ay) * dy) / l2 : 0.0;
    t = t < 0 ? 0.0 : t > 1 ? 1.0 : t;
    double ex = px - ax - t * dx;
    double ey = py - ay - t * dy;
    return sqrt(ex * ex + ey * ey);
}

double pointDistance(double px, double py, double ex, double ey) {
    double fx = px - ex;
    double fy = py - ey;
    return sqrt(fx * fx + fy * fy);
}

double arcDistance(double px, double py, double cx, double cy, double r, Sector k) {
    double dx = px - cx;
    double dy = py - cy;
    if (inSector(k, dx, dy)) {
        double v = sqrt(dx * dx + dy * dy) - r;
        return v < 0 ? -v : v;
    }
    double e1x, e1y, e2x, e2y;
    if (k == TOP) { e1x = cx - r; e1y = cy; e2x = cx + r; e2y = cy; }
    else if (k == RIGHT) { e1x = cx; e1y = cy - r; e2x = cx; e2y = cy + r; }
    else if (k == E_OPEN) { e1x = cx + r; e1y = cy; e2x = cx + r * kC42; e2y = cy + r * kS42; }
    else { e1x = cx - r; e1y = cy; e2x = cx; e2y = cy + r; }    // FOOT
    double d1 = pointDistance(px, py, e1x, e1y), d2 = pointDistance(px, py, e2x, e2y);
    return d2 < d1 ? d2 : d1;
}

int toInt(double v) { return (int)v; }     // Python's int(): toward zero

void draw(unsigned char *cov, const Shapes &l, double width) {
    double half = width / 2.0;
    for (int i = 0; i < l.n; i++) {
        const Shape &s = l.s[i];
        double x0, x1, y0, y1;
        if (!s.arc) {
            x0 = s.a < s.c ? s.a : s.c; x1 = s.a < s.c ? s.c : s.a;
            y0 = s.b < s.d ? s.b : s.d; y1 = s.b < s.d ? s.d : s.b;
        } else {
            x0 = s.a - s.c; x1 = s.a + s.c; y0 = s.b - s.c; y1 = s.b + s.c;
        }
        int ya = toInt(y0 - half) - 2, yb = toInt(y1 + half) + 3, xa = toInt(x0 - half) - 2, xb = toInt(x1 + half) + 3;
        if (ya < 0) ya = 0;
        if (yb > (int)kH) yb = kH;
        if (xa < 0) xa = 0;
        if (xb > (int)kW) xb = kW;
        for (int py = ya; py < yb; py++)
            for (int px = xa; px < xb; px++) {
                double cx = px + 0.5, cy = py + 0.5;
                double d = s.arc ? arcDistance(cx, cy, s.a, s.b, s.c, s.kind) : segDistance(cx, cy, s.a, s.b, s.c, s.d);
                double a = half + 0.5 - d;
                if (a > 0) {
                    int g = (int)floor((a < 1 ? a : 1.0) * 255.0 + 0.5);
                    if (g > cov[py * kW + px]) cov[py * kW + px] = (unsigned char)g;
                }
            }
    }
}

// nextman: stroke 4 on integer centre lines, x-height 28, baseline (the stroke's bottom) on row 760.
const double kWK = 4.0, kWYB = 758.0, kWYT = 734.0, kWYM = 746.0, kWR = 12.0, kWordX0 = 138.0, kWordStep = 9.0;

void letterN(Shapes &l, double x, double r) {
    seg(l, x, kWYB, x, kWYT + r);
    arc(l, x + r, kWYT + r, r, TOP);
    seg(l, x + 2 * r, kWYT + r, x + 2 * r, kWYB);
}

void word(Shapes &l) {
    double x = kWordX0, w = 0;
    for (const char *p = "nextman"; *p; p++) {
        switch (*p) {
        case 'n': letterN(l, x, 10.0); w = 20.0; break;
        case 'e': seg(l, x, kWYM, x + 2 * kWR, kWYM); arc(l, x + kWR, kWYM, kWR, E_OPEN); w = 2 * kWR; break;
        case 'x': seg(l, x, kWYT, x + 19, kWYB); seg(l, x, kWYB, x + 19, kWYT); w = 19.0; break;
        case 't': seg(l, x + 4, kWYT - 9, x + 4, kWYB - 6); arc(l, x + 10, kWYB - 6, 6.0, FOOT); seg(l, x, kWYT, x + 12, kWYT); w = 12.0; break;
        case 'm':
            letterN(l, x, 7.5);
            arc(l, x + 22.5, kWYT + 7.5, 7.5, TOP);
            seg(l, x + 30, kWYT + 7.5, x + 30, kWYB);
            w = 30.0;
            break;
        case 'a': arc(l, x + kWR, kWYM, kWR, FULL); seg(l, x + 2 * kWR, kWYT, x + 2 * kWR, kWYB); w = 2 * kWR; break;
        }
        x += w + kWordStep;
    }
}

// POWERED BY: capitals 10 px high outside a 2 px stroke (centre lines on integer rows 709-717).
const double kCK = 2.0, kCYT = 709.0, kCYB = 717.0, kCYM = 713.0, kCapsX0 = 192.0, kCapsTrack = 4.5, kCapsSpace = 5.0;

void bowlP(Shapes &l, double x) {     // P and R: stem, top bar, middle bar, bowl
    seg(l, x, kCYT, x, kCYB);
    seg(l, x, kCYT, x + 2.5, kCYT);
    seg(l, x, kCYT + 5, x + 2.5, kCYT + 5);
    arc(l, x + 2.5, kCYT + 2.5, 2.5, RIGHT);
}

void caps(Shapes &l) {
    double x = kCapsX0, w = 0;
    for (const char *p = "POWERED BY"; *p; p++) {
        switch (*p) {
        case ' ': x += kCapsSpace; continue;
        case 'P': bowlP(l, x); w = 5.0; break;
        case 'O': arc(l, x + 4, kCYM, 4.0, FULL); w = 8.0; break;
        case 'W':
            seg(l, x, kCYT, x + 2.5, kCYB); seg(l, x + 2.5, kCYB, x + 5, kCYT);
            seg(l, x + 5, kCYT, x + 7.5, kCYB); seg(l, x + 7.5, kCYB, x + 10, kCYT);
            w = 10.0;
            break;
        case 'E':
            seg(l, x, kCYT, x, kCYB); seg(l, x, kCYT, x + 5, kCYT); seg(l, x, kCYM, x + 4.5, kCYM); seg(l, x, kCYB, x + 5, kCYB);
            w = 5.0;
            break;
        case 'R': bowlP(l, x); seg(l, x + 2.5, kCYT + 5, x + 5, kCYB); w = 5.0; break;
        case 'D':
            seg(l, x, kCYT, x, kCYB); seg(l, x, kCYT, x + 2, kCYT); seg(l, x, kCYB, x + 2, kCYB); arc(l, x + 2, kCYM, 4.0, RIGHT);
            w = 6.0;
            break;
        case 'B':
            seg(l, x, kCYT, x, kCYB); seg(l, x, kCYT, x + 2.5, kCYT); seg(l, x, kCYM, x + 3, kCYM); seg(l, x, kCYB, x + 3, kCYB);
            arc(l, x + 2.5, kCYT + 2, 2.0, RIGHT); arc(l, x + 3, kCYM + 2, 2.0, RIGHT);
            w = 5.0;
            break;
        case 'Y': seg(l, x, kCYT, x + 3, kCYM); seg(l, x + 6, kCYT, x + 3, kCYM); seg(l, x + 3, kCYM, x + 3, kCYB); w = 6.0; break;
        }
        x += w + kCapsTrack;
    }
}

// ---- the partition -----------------------------------------------------------------------------
uint32_t le32(const unsigned char *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }
void put32(unsigned char *p, uint32_t v) { p[0] = (unsigned char)v; p[1] = (unsigned char)(v >> 8); p[2] = (unsigned char)(v >> 16); p[3] = (unsigned char)(v >> 24); }

bool readAll(const char *path, unsigned char *buf, unsigned n) {
    int fd = open(path, PM_RDONLY);
    if (fd < 0) return false;
    unsigned got = 0;
    while (got < n) {
        long r = read(fd, buf + got, n - got);
        if (r <= 0) break;
        got += (unsigned)r;
    }
    close(fd);
    return got == n;
}

bool writeAll(const char *path, const unsigned char *buf, unsigned n) {
    char tmp[512];
    if (strlen(path) + 5 > sizeof tmp) return false;
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    int fd = open(tmp, PM_WRITE, 0644);
    if (fd < 0) return false;
    unsigned done = 0;
    while (done < n) {
        long w = write(fd, buf + done, n - done);
        if (w <= 0) break;
        done += (unsigned)w;
    }
    bool ok = done == n && fsync(fd) == 0;
    ok = close(fd) == 0 && ok;
    if (!ok || rename(tmp, path) != 0) {
        unlink(tmp);
        return false;
    }
    return true;
}

int run(int argc, char **argv) {
    if (argc != 3) {
        dprintf(2, "usage: pmsplash LOGO_PARTITION OUTPUT\n");
        return 1;
    }
    unsigned char *in = (unsigned char *)malloc(kPart), *out = (unsigned char *)malloc(kPart);
    unsigned char *image = (unsigned char *)malloc(kImage), *cov = (unsigned char *)malloc(kW * kH);
    const unsigned bound = 2 * kImage;     // the fixed codes' worst case is under 11 bits a byte
    unsigned char *stream = (unsigned char *)malloc(bound), *again = (unsigned char *)malloc(kImage);
    if (!in || !out || !image || !cov || !stream || !again) return 1;
    if (!readAll(argv[1], in, kPart)) {
        dprintf(2, "pmsplash: cannot read 3 MB from %s\n", argv[1]);
        return 2;
    }
    char hex[65];
    sha256Hex(in, kPart, hex);
    if (strcmp(hex, kW1) != 0) {
        dprintf(2, "pmsplash: %s is not Walkman One's LOGO partition (%s); nothing written\n", argv[1], hex);
        return 2;
    }
    // Walkman One's partition is known (its hash), so these hold; they are checked all the same.
    uint32_t size = le32(in + 4), count = le32(in + 512), total = le32(in + 516);
    if (le32(in) != 0x58881688 || memcmp(in + 8, "LOGO", 4) != 0 || size != total || 512 + size > kPart || count < 1 || count > 64 ||
        8 + 4 * count > size)
        return 3;
    const unsigned char *body = in + 512;
    uint32_t offs[65];
    for (uint32_t k = 0; k < count; k++) offs[k] = le32(body + 8 + 4 * k);
    offs[count] = total;
    for (uint32_t k = 0; k < count; k++)
        if (offs[k] > offs[k + 1] || offs[k + 1] > total) return 3;
    if (!inflateZ(image, kImage, body + offs[0], offs[1] - offs[0])) return 3;

    // the new image 0
    memset(cov, 0, kW * kH);
    for (unsigned y = 361; y < 451; y++)
        for (unsigned x = 0; x < kW; x++) {
            unsigned v = image[2 * (y * kW + x)] | image[2 * (y * kW + x) + 1] << 8;
            cov[y * kW + x] = (unsigned char)(((v >> 11) * 255 + 15) / 31);
        }
    static Shapes l;
    l.n = 0;
    word(l);
    draw(cov, l, kWK);
    l.n = 0;
    caps(l);
    draw(cov, l, kCK);
    for (unsigned i = 0; i < kW * kH; i++) {
        unsigned g = cov[i];
        unsigned c = ((g * 31 + 127) / 255) << 11 | ((g * 63 + 127) / 255) << 5 | ((g * 31 + 127) / 255);
        image[2 * i] = (unsigned char)c;
        image[2 * i + 1] = (unsigned char)(c >> 8);
    }
    unsigned zn = deflateZ(stream, bound, image, kImage);
    if (zn == 0 || !inflateZ(again, kImage, stream, zn) || memcmp(again, image, kImage) != 0) {
        dprintf(2, "pmsplash: the new splash did not decode back to itself; nothing written\n");
        return 3;
    }

    // the new partition: the header, the table, image 0's new stream, the others as they were
    memset(out, 0, kPart);
    memcpy(out, in, 512);
    unsigned char *nb = out + 512;
    uint32_t o = 8 + 4 * count;
    for (uint32_t k = 0; k < count; k++) {
        uint32_t len = k == 0 ? (uint32_t)zn : offs[k + 1] - offs[k];
        if (512 + o + len > kPart) return 3;
        put32(nb + 8 + 4 * k, o);
        memcpy(nb + o, k == 0 ? stream : body + offs[k], len);
        o += len;
    }
    put32(nb, count);
    put32(nb + 4, o);
    put32(out + 4, o);
    if (!writeAll(argv[2], out, kPart)) {
        dprintf(2, "pmsplash: cannot write %s\n", argv[2]);
        return 1;
    }
    sha256Hex(out, kPart, hex);
    dprintf(1, "%s\n", hex);
    return 0;
}

}  // namespace

#ifdef PM_HOST
int main(int argc, char **argv) { return run(argc, argv); }
#else
extern "C" int main(int argc, char **argv, char **) {
    _exit(run(argc, argv));
    return 0;
}
#endif
