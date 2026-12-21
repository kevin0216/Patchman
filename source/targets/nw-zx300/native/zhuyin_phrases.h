// Zhuyin phrases (zhuyin-phrases.bin from gen-phrases.py)
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace zp {

const int kMaxSyllables = 6;
const int kSlot = 12;

// ================================================================================================= //
//   Table

struct Table {
    const uint8_t *syl;      // sorted toneless syllables, kSlot bytes each
    const uint8_t *rec;      // records, most used first
    const uint8_t *end;
    uint32_t nsyl, nphr;
};

inline uint32_t le32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }

// If the header is ours and the sizes fit, then the table is ready
inline bool open(Table *t, const uint8_t *data, uint32_t size) {
    if (size < 16 || data[0] != 'P' || data[1] != 'M' || data[2] != 'P' || data[3] != 'H' || le32(data + 4) != 1) return false;
    t->nsyl = le32(data + 8);
    t->nphr = le32(data + 12);
    if (t->nsyl == 0 || t->nsyl >= 8192 || 16 + (uint64_t)t->nsyl * kSlot > size) return false;
    t->syl = data + 16;
    t->rec = t->syl + t->nsyl * kSlot;
    t->end = data + size;
    return true;
}

// Slot against len bytes of s: <0, 0 or >0; *starts if the slot begins with them
inline int compareSlot(const uint8_t *slot, const char *s, int len, bool *starts) {
    *starts = false;
    for (int i = 0; i < len; i++) {
        if (i >= kSlot) return -1;
        int a = slot[i], b = (uint8_t)s[i];
        if (a != b) return a - b;
    }
    *starts = true;
    return len < kSlot && slot[len] ? 1 : 0;
}

// ================================================================================================= //
//   Query

// One typed syllable: slots [lo, hi), `exact` the slot equal to it (-1 none), tone 1..5 or 0 for any
struct Want { int lo, hi, exact, tone; };

const char *const kToneMarks[] = { "ˉ", "ˊ", "ˇ", "ˋ", "˙" };   // tones 1..5, two bytes each

// "ㄊㄧㄢ" or "ㄑㄧˋ" (len bytes) into w; a lone initial as the last syllable matches its whole row
inline bool parseWant(const Table *t, const char *s, int len, bool last, Want *w) {
    w->tone = 0;
    for (int k = 0; k < 5; k++) {
        if (len > 2 && (uint8_t)s[len - 2] == (uint8_t)kToneMarks[k][0] && (uint8_t)s[len - 1] == (uint8_t)kToneMarks[k][1]) {
            w->tone = k + 1;
            len -= 2;
            break;
        }
    }
    if (len < 3 || len > 9 || len % 3) return false;
    // U+3105..U+3119 are the initials (ㄅ..ㄙ)
    uint32_t first = ((uint8_t)s[0] & 0x0f) << 12 | ((uint8_t)s[1] & 0x3f) << 6 | ((uint8_t)s[2] & 0x3f);
    bool row = last && len == 3 && first >= 0x3105 && first <= 0x3119 && !w->tone;
    uint32_t a = 0, b = t->nsyl;
    bool starts;
    while (a < b) {
        uint32_t m = (a + b) / 2;
        if (compareSlot(t->syl + m * kSlot, s, len, &starts) < 0) a = m + 1; else b = m;
    }
    w->lo = (int)a;
    w->exact = a < t->nsyl && compareSlot(t->syl + a * kSlot, s, len, &starts) == 0 ? (int)a : -1;
    uint32_t e = a;
    if (row) {
        while (e < t->nsyl) { compareSlot(t->syl + e * kSlot, s, len, &starts); if (!starts) break; e++; }
    } else if (w->exact >= 0) e = a + 1;
    w->hi = (int)e;
    return w->lo < w->hi;
}

// ================================================================================================= //
//   Matching

struct Match { const uint8_t *text; int len, takes; };

// Record at p: syllables in n, next record at *next; false at the end or if damaged
inline bool readRecord(const Table *t, const uint8_t *p, int *n, const uint8_t **syl, const uint8_t **text, int *tlen, const uint8_t **next) {
    if (p >= t->end) return false;
    *n = p[0];
    if (*n < 1 || *n > kMaxSyllables || p + 2 + 2 * *n > t->end) return false;
    *syl = p + 1;
    *tlen = p[1 + 2 * *n];
    *text = p + 2 + 2 * *n;
    if (*text + *tlen > t->end) return false;
    *next = *text + *tlen;
    return true;
}

// Which bucket a record falls in for want[0..k): 2 * n + 1 exact, 2 * n other slots of a row; -1 none
inline int bucketOf(const Want *want, int k, int n, const uint8_t *syl) {
    if (n < 2 || n > k) return -1;
    bool exact = true;
    for (int i = 0; i < n; i++) {
        int v = syl[2 * i] | syl[2 * i + 1] << 8, idx = v >> 3, tone = v & 7;
        const Want &w = want[i];
        if (idx < w.lo || idx >= w.hi || (w.tone && w.tone != tone)) return -1;
        if (idx != w.exact) exact = false;
    }
    return 2 * n + (exact ? 1 : 0);
}

// Phrases for want[0..k): all k syllables (exact, then a lone initial's row), then k-1 down to 2;
// at most `cap` a bucket, each in the table's order (most used first)
inline int match(const Table *t, const Want *want, int k, Match *out, int max, int cap) {
    const int kBuckets = 2 * (kMaxSyllables + 1);
    int per[kBuckets] = {0}, start[kBuckets] = {0};
    for (int pass = 0; pass < 2; pass++) {
        if (pass == 1) {
            int at = 0;
            for (int b = 2 * k + 1; b >= 4; b--) { start[b] = at; at += per[b] < cap ? per[b] : cap; per[b] = 0; }
        }
        const uint8_t *p = t->rec, *syl, *text, *next;
        int n, tlen;
        while (readRecord(t, p, &n, &syl, &text, &tlen, &next)) {
            p = next;
            int b = bucketOf(want, k, n, syl);
            if (b < 0 || per[b] >= cap) continue;
            if (pass == 1 && start[b] + per[b] < max) out[start[b] + per[b]] = Match{text, tlen, n};
            per[b]++;
        }
    }
    int count = 0;
    for (int b = 4; b <= 2 * k + 1; b++) count += per[b];
    return count < max ? count : max;
}

// Longest phrase from want[0..k) (most used of that length): its length, 0 if none
inline int longest(const Table *t, const Want *want, int k, Match *m) {
    int best = 0;
    const uint8_t *p = t->rec, *syl, *text, *next;
    int n, tlen;
    while (readRecord(t, p, &n, &syl, &text, &tlen, &next)) {
        p = next;
        if (n <= best || n > k) continue;
        if (bucketOf(want, n, n, syl) < 0) continue;
        best = n;
        *m = Match{text, tlen, n};
        if (best == k) break;
    }
    return best;
}

} // namespace zp
