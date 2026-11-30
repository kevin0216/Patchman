// Patchman NW-ZX300 port: list search helper ("listsearch").
//
// The search bar on the Album, Artist and All Songs lists asks this helper
// instead of reading the list row by row. It is a client of Sony's
// MediaStoreService, like the player (libMediaStoreServiceClient.so):
//
//   * Sony's own keyword search, Search(result type, field, text), finds the
//     matching entries. The service matches its search_str column, so case,
//     full/half width and hiragana/katakana (also half-width kana) are ignored.
//   * Search(result type) gives the whole list in the order the player shows
//     it; an entry's position there is its row on screen.
//
// Every word of the query must match one of the list's fields (an album's
// name, album artist or artist; a song's title, artist or album). Nothing is
// cached: each request reads the live library.
//
// Files (in /data/sony-peq/runtime):
//   search-req.N  (N = 0..7) one request from the UI, text lines:
//                 seq, kind (album | artist | track), rows on screen,
//                 1 if row 0 is Sony's "All" row else 0, query
//   search-result.json   the answer, written atomically:
//                 {"version":1,"seq":S,"ok":true,"total":T,"rows":[..],"ids":[..],"names":[..]}
//                 (names for the first 300 rows only)
//                 or "ok":false with "reason" (the UI then reads the list itself)
//
// Kind "ime" serves the search bar's Zhuyin keyboard instead: the query is a
// pinyin syllable (the keyboard converts Zhuyin to pinyin), with a tone digit
// 1-5 once a tone is typed ("qi4"), and the answer,
// ime-result.json, lists the characters Sony's own Chinese input dictionary
// (/system/vendor/sony/db/ImePinYin.db, read on the device) has for it:
// Big5 level 1 characters first, then Big5 level 2, then the rest (mostly
// simplified-only forms), each by Sony's frequency. Sony's dictionary has no
// tones: with a tone digit, only characters that can take that tone for the
// syllable are kept, from zhuyin-tones.bin (made from Unicode's Unihan by
// gen-tones.py); characters it does not list come last.
//   {"version":1,"seq":S,"ok":true,"pinyin":"zhong","candidates":["中",..]}
//
//   listsearch                                  run as the helper (from the launcher)
//   listsearch --query KIND ROWS ALL TEXT       answer one request on stdout, for testing
//   listsearch --ime PINYIN [TABLE]             one Zhuyin candidate list on stdout
//
// Built without any SDK on the shared base in pstapp.h (see build.sh); the
// type values are from the device's service, see docs/ZX300-PORT.md "Search".

#include "pstapp.h"
#include "big5level.h"

extern "C" {
// libMediaStoreServiceClient.so. Member functions: first argument is `this`;
// GetMediaStoreClient returns a unique_ptr through a hidden first argument.
void *_ZN3pst8services10mediastore17MediaStoreService11GetInstanceEv();
void _ZN3pst8services10mediastore17MediaStoreService19GetMediaStoreClientEv(void **result, void *service);
int _ZN3pst8services10mediastore16MediaStoreClient7ConnectEv(void *client);
int _ZN3pst8services10mediastore16MediaStoreClient6SearchENS_10mediastore13result_type_tERNSt3__110unique_ptrINS1_7IIdListENS5_14default_deleteIS7_EEEE(void *client, int type, void **list);
// std::string by value: the caller passes its address and destroys it afterwards.
int _ZN3pst8services10mediastore16MediaStoreClient6SearchENS_10mediastore13result_type_tENS3_13filter_type_tENSt3__112basic_stringIcNS6_11char_traitsIcEENS6_9allocatorIcEEEERNS6_10unique_ptrINS1_7IIdListENS6_14default_deleteISE_EEEE(void *client, int type, int field, void *text, void **list);
int _ZN3pst8services10mediastore16MediaStoreClient7GetNameEjRNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE(void *client, unsigned id, void *name);
unsigned _ZN3pst8services10mediastore6IdList8GetCountEv(void *list);
int _ZN3pst8services10mediastore6IdList11MoveToFirstEv(void *list);
int _ZN3pst8services10mediastore6IdList10MoveToNextEv(void *list);
unsigned _ZN3pst8services10mediastore6IdList5GetIdEv(void *list);
void _ZN3pst8services10mediastore6IdListD0Ev(void *list);
}

// The device's /lib/libsqlite3.so (symbols versioned SQLITE_3).
struct sqlite3;
struct sqlite3_stmt;
extern "C" {
int sqlite3_open_v2(const char *, sqlite3 **, int, const char *);
int sqlite3_prepare_v2(sqlite3 *, const char *, int, sqlite3_stmt **, const char **);
int sqlite3_bind_text(sqlite3_stmt *, int, const char *, int, void (*)(void *));
int sqlite3_step(sqlite3_stmt *);
const unsigned char *sqlite3_column_text(sqlite3_stmt *, int);
int sqlite3_column_int(sqlite3_stmt *, int);
int sqlite3_finalize(sqlite3_stmt *);
int sqlite3_close(sqlite3 *);
}

PM_APP_GLOBALS("listsearch")

namespace {
using namespace pm;

const char *const kDir = "/data/sony-peq/runtime";
const char *const kResult = "/data/sony-peq/runtime/search-result.json";
const char *const kImeResult = "/data/sony-peq/runtime/ime-result.json";
const char *const kImeDb = "/system/vendor/sony/db/ImePinYin.db";
const char *kTones = "/system/vendor/patchman/zhuyin-tones.bin";
const char *const kRequestPrefix = "search-req.";
const char *const kLock = "/data/sony-peq/runtime/listsearch.lock";

// pst::mediastore::result_type_t and filter_type_t as the service answers them
// (NW-ZX300, Walkman One 01.10): 4 artists (0x82...), 5 album artists
// (0x84...), 6 albums (0x81...), 7 songs (0x10...). A keyword search on a list
// accepts the fields 4 artist, 5 album artist, 6 album, 7 title, 8 composer.
const int TYPE_ARTIST = 4, TYPE_ALBUM_ARTIST = 5, TYPE_ALBUM = 6, TYPE_TRACK = 7;
const int FIELD_ARTIST = 4, FIELD_ALBUM_ARTIST = 5, FIELD_ALBUM = 6, FIELD_TITLE = 7;

const unsigned kMaxRows = 65536;    // larger lists are left to the UI
const unsigned kMaxNames = 300;     // names sent with the first results; the UI reads the rest
const int kMaxWords = 8;

bool g_test = false;
void *g_client = nullptr;

void note(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vlog(2, fmt, ap);
    va_end(ap);
}

// ---- Sony's IdList -------------------------------------------------------------

// Layout pinned in Patchman's native-years shim (list-layout.h): the IDs are a
// vector at offset 12. Checked against GetCount; otherwise read with the cursor.
struct NativeList {
    void *vtable; uint32_t owner; uint8_t type, pad[3];
    uint32_t *begin, *end, *capacity, *initial, *initialEnd, *initialCapacity, *cursor;
};
static_assert(sizeof(void *) != 4 || sizeof(NativeList) == 40, "Sony IdList size");

struct Ids { uint32_t *id; unsigned count; };

// Takes the IDs out of a result and deletes it. False if the call failed.
bool takeIds(int rc, void *list, Ids *out) {
    out->id = nullptr;
    out->count = 0;
    if (!list) return false;
    bool ok = rc == 0;
    unsigned count = ok ? _ZN3pst8services10mediastore6IdList8GetCountEv(list) : 0;
    if (ok && count > kMaxRows) ok = false;
    if (ok && count) {
        out->id = (uint32_t *)malloc(count * sizeof(uint32_t));
        if (!out->id) ok = false;
    }
    if (ok && count) {
        NativeList *n = (NativeList *)list;
        if (n->begin && n->end >= n->begin && (unsigned)(n->end - n->begin) == count) {
            memcpy(out->id, n->begin, count * sizeof(uint32_t));
        } else {
            unsigned i = 0;
            if (_ZN3pst8services10mediastore6IdList11MoveToFirstEv(list) == 0) {
                do out->id[i++] = _ZN3pst8services10mediastore6IdList5GetIdEv(list);
                while (i < count && _ZN3pst8services10mediastore6IdList10MoveToNextEv(list) == 0);
            }
            if (i != count) ok = false;
        }
    }
    _ZN3pst8services10mediastore6IdListD0Ev(list);
    if (!ok) { free(out->id); out->id = nullptr; return false; }
    out->count = count;
    return true;
}
bool wholeList(int type, Ids *out) {
    void *list = nullptr;
    int rc = _ZN3pst8services10mediastore16MediaStoreClient6SearchENS_10mediastore13result_type_tERNSt3__110unique_ptrINS1_7IIdListENS5_14default_deleteIS7_EEEE(g_client, type, &list);
    return takeIds(rc, list, out);
}
bool keyword(int type, int field, const char *word, int size, Ids *out) {
    String text;
    makeString(&text, word, (uint32_t)size);
    void *list = nullptr;
    int rc = _ZN3pst8services10mediastore16MediaStoreClient6SearchENS_10mediastore13result_type_tENS3_13filter_type_tENSt3__112basic_stringIcNS6_11char_traitsIcEENS6_9allocatorIcEEEERNS6_10unique_ptrINS1_7IIdListENS6_14default_deleteISE_EEEE(g_client, type, field, &text, &list);
    freeString(&text);
    return takeIds(rc, list, out);
}

// ---- output buffer ---------------------------------------------------------------

struct Out { char *data; int size, cap; bool failed; };
void put(Out *o, const char *s, int n) {
    if (o->failed) return;
    if (o->size + n + 1 > o->cap) {
        int cap = o->cap ? o->cap : 4096;
        while (o->size + n + 1 > cap) cap *= 2;
        char *grown = (char *)realloc(o->data, cap);
        if (!grown) { o->failed = true; return; }
        o->data = grown;
        o->cap = cap;
    }
    memcpy(o->data + o->size, s, n);
    o->size += n;
    o->data[o->size] = 0;
}
void puts_(Out *o, const char *s) { put(o, s, (int)strlen(s)); }
void putf(Out *o, const char *fmt, ...) {
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    put(o, buf, n < (int)sizeof buf ? n : (int)sizeof buf - 1);
}
void putJson(Out *o, const char *s, int len) {
    char buf[1100];
    if (len > 512) len = 512;
    put(o, buf, jsonString(buf, sizeof buf, s, len));
}

// ---- one search ------------------------------------------------------------------

// Splits the query on ASCII and ideographic spaces. Full-width % and _ become
// ASCII first: the service escapes ASCII LIKE wildcards but would turn the
// full-width ones into wildcards after escaping.
int splitWords(const char *query, char words[][96], int *sizes) {
    int count = 0, n = 0;
    const uint8_t *p = (const uint8_t *)query;
    for (;;) {
        int skip = 1;
        bool space = *p == ' ' || *p == '\t' || *p == '\r' || *p == '\n';
        if (p[0] == 0xe3 && p[1] == 0x80 && p[2] == 0x80) { space = true; skip = 3; }   // U+3000
        if (!*p || space) {
            if (n && count < kMaxWords) { words[count][n] = 0; sizes[count++] = n; }
            n = 0;
            if (!*p) return count;
            p += skip;
            continue;
        }
        char c = (char)p[0];
        if (p[0] == 0xef && p[1] == 0xbc && p[2] == 0x85) { c = '%'; skip = 3; }      // U+FF05
        else if (p[0] == 0xef && p[1] == 0xbc && p[2] == 0xbf) { c = '_'; skip = 3; } // U+FF3F
        if (count < kMaxWords && n < 94) words[count][n++] = c;
        p += skip;
    }
}

int compareId(const void *a, const void *b) {
    uint32_t x = ((const uint32_t *)a)[0], y = ((const uint32_t *)b)[0];
    return (x > y) - (x < y);
}
extern "C" void qsort(void *, size_t, size_t, int (*)(const void *, const void *));

// Row of an ID in the whole list (index into `order`, sorted pairs id,row).
int rowOf(const uint32_t *order, unsigned count, uint32_t id) {
    unsigned lo = 0, hi = count;
    while (lo < hi) {
        unsigned mid = lo + (hi - lo) / 2;
        if (order[mid * 2] < id) lo = mid + 1; else hi = mid;
    }
    return lo < count && order[lo * 2] == id ? (int)order[lo * 2 + 1] : -1;
}

void fail(Out *o, int seq, const char *reason) {
    putf(o, "{\"version\":1,\"seq\":%d,\"ok\":false,\"reason\":\"%s\"}\n", seq, reason);
}

void answer(Out *o, int seq, const char *kind, int shown, bool allRow, const char *query) {
    int fields[3], fieldCount = 0;
    int types[2], typeCount = 0;
    if (!strcmp(kind, "album")) {
        types[typeCount++] = TYPE_ALBUM;
        fields[fieldCount++] = FIELD_ALBUM; fields[fieldCount++] = FIELD_ALBUM_ARTIST; fields[fieldCount++] = FIELD_ARTIST;
    } else if (!strcmp(kind, "track")) {
        types[typeCount++] = TYPE_TRACK;
        fields[fieldCount++] = FIELD_TITLE; fields[fieldCount++] = FIELD_ARTIST; fields[fieldCount++] = FIELD_ALBUM;
    } else if (!strcmp(kind, "artist")) {
        // Sony's Artist list is album artists or artists, by a player setting:
        // the one with the screen's row count is used.
        types[typeCount++] = TYPE_ALBUM_ARTIST;
        types[typeCount++] = TYPE_ARTIST;
    } else { fail(o, seq, "bad-request"); return; }

    char words[kMaxWords][96];
    int sizes[kMaxWords];
    int wordCount = splitWords(query, words, sizes);
    if (!wordCount) { fail(o, seq, "bad-request"); return; }

    // The whole list, in screen order; it must have exactly the screen's rows.
    Ids all = {nullptr, 0};
    int type = -1;
    unsigned expect = (unsigned)(shown - (allRow ? 1 : 0));
    for (int t = 0; t < typeCount && type < 0; t++) {
        if (!wholeList(types[t], &all)) continue;
        if (all.count == expect && shown > 0) type = types[t];
        else { free(all.id); all.id = nullptr; all.count = 0; }
    }
    if (type < 0) { fail(o, seq, "list-mismatch"); return; }
    if (!strcmp(kind, "artist")) fields[fieldCount++] = type == TYPE_ARTIST ? FIELD_ARTIST : FIELD_ALBUM_ARTIST;

    uint32_t *order = (uint32_t *)malloc(all.count * 2 * sizeof(uint32_t) + 4);
    uint8_t *hits = (uint8_t *)malloc(all.count + 1);
    if (!order || !hits) { free(order); free(hits); free(all.id); fail(o, seq, "memory"); return; }
    for (unsigned i = 0; i < all.count; i++) { order[i * 2] = all.id[i]; order[i * 2 + 1] = i; }
    qsort(order, all.count, 2 * sizeof(uint32_t), compareId);
    memset(hits, 0, all.count);

    // hits[row] counts the words that matched the row in at least one field.
    bool serviceOk = true;
    for (int w = 0; w < wordCount && serviceOk; w++) {
        for (int f = 0; f < fieldCount; f++) {
            Ids found;
            if (!keyword(type, fields[f], words[w], sizes[w], &found)) {
                if (f == 0) serviceOk = false;   // the list's own name field must work
                continue;
            }
            for (unsigned i = 0; i < found.count; i++) {
                int row = rowOf(order, all.count, found.id[i]);
                if (row >= 0 && hits[row] == w) hits[row] = (uint8_t)(w + 1);
            }
            free(found.id);
        }
    }
    if (!serviceOk) { free(order); free(hits); free(all.id); fail(o, seq, "service"); return; }

    unsigned total = 0;
    for (unsigned i = 0; i < all.count; i++) if (hits[i] == wordCount) total++;
    putf(o, "{\"version\":1,\"seq\":%d,\"ok\":true,\"type\":%d,\"total\":%u,\"rows\":[", seq, type, total);
    unsigned k = 0;
    for (unsigned i = 0; i < all.count; i++)
        if (hits[i] == wordCount) putf(o, k++ ? ",%u" : "%u", i + (allRow ? 1 : 0));
    // Entry IDs, which Sony's rows show as MainCoverArtRole: the UI checks them.
    puts_(o, "],\"ids\":[");
    k = 0;
    for (unsigned i = 0; i < all.count; i++)
        if (hits[i] == wordCount) putf(o, k++ ? ",%u" : "%u", all.id[i]);
    puts_(o, "],\"names\":[");
    k = 0;
    for (unsigned i = 0; i < all.count && k < kMaxNames; i++) {
        if (hits[i] != wordCount) continue;
        String name;
        memset(&name, 0, sizeof name);
        _ZN3pst8services10mediastore16MediaStoreClient7GetNameEjRNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE(g_client, all.id[i], &name);
        uint32_t size;
        const char *data = stringData(&name, &size);
        if (k++) puts_(o, ",");
        putJson(o, data, (int)size);
        freeString(&name);
    }
    puts_(o, "]}\n");
    free(order);
    free(hits);
    free(all.id);
}

// ---- Zhuyin candidates ------------------------------------------------------------

const int SQLITE_OPEN_READONLY = 1, SQLITE_ROW = 100;
const int kMaxCandidates = 200;
sqlite3 *g_ime = nullptr;

struct Candidate { char text[8]; int toneRank, level, freq, id; };
int compareCandidate(const void *a, const void *b) {
    const Candidate *x = (const Candidate *)a, *y = (const Candidate *)b;
    if (x->toneRank != y->toneRank) return x->toneRank - y->toneRank;
    if (x->level != y->level) return x->level - y->level;
    if (x->freq != y->freq) return y->freq - x->freq;
    return x->id - y->id;
}
// First UTF-8 character of s as a code point; its length in *len (0 if invalid).
uint32_t firstChar(const unsigned char *s, int *len) {
    *len = 0;
    if (!s || !s[0]) return 0;
    if (s[0] < 0x80) { *len = 1; return s[0]; }
    int n = s[0] >= 0xf0 ? 4 : s[0] >= 0xe0 ? 3 : s[0] >= 0xc0 ? 2 : 0;
    if (!n) return 0;
    uint32_t cp = s[0] & (0x7f >> n);
    for (int i = 1; i < n; i++) {
        if ((s[i] & 0xc0) != 0x80) return 0;
        cp = cp << 6 | (s[i] & 0x3f);
    }
    *len = n;
    return cp;
}
// Sony's tables are split by the first letter (no i, u or v); ü is written v.
bool validPinyin(const char *p) {
    int n = (int)strlen(p);
    if (n < 1 || n > 6) return false;
    for (int i = 0; i < n; i++) if (p[i] < 'a' || p[i] > 'z') return false;
    for (const char *t = "abcdefghjklmnopqrstwxyz"; *t; t++) if (*t == p[0]) return true;
    return false;
}

// The tone table (see gen-tones.py), loaded on the first toned request.
struct ToneEntry { uint32_t cp; uint16_t syllable; uint8_t mask, pad; };
static_assert(sizeof(ToneEntry) == 8, "tone entry size");
uint8_t *g_tones = nullptr;
uint32_t g_toneSyllables = 0, g_toneEntries = 0;
bool g_tonesTried = false;
void loadTones() {
    if (g_tonesTried) return;
    g_tonesTried = true;
    int fd = open(kTones, O_RDONLY | O_CLOEXEC);
    if (fd < 0) { note("no tone table (%s)", kTones); return; }
    uint8_t head[16];
    uint32_t v[4];
    if (read(fd, head, 16) != 16 || memcmp(head, "PMTN", 4)) { close(fd); note("bad tone table"); return; }
    memcpy(v, head, 16);
    if (v[1] != 1 || v[2] > 1000 || v[3] > 200000) { close(fd); note("bad tone table"); return; }
    uint32_t size = 8 * (v[2] + v[3]);
    uint8_t *data = (uint8_t *)malloc(size);
    uint32_t at = 0;
    while (data && at < size) {
        int n = read(fd, data + at, size - at);
        if (n <= 0) break;
        at += n;
    }
    close(fd);
    if (!data || at != size) { free(data); note("short tone table"); return; }
    g_tones = data;
    g_toneSyllables = v[2];
    g_toneEntries = v[3];
}
int toneSyllable(const char *p) {
    uint32_t lo = 0, hi = g_toneSyllables;
    while (lo < hi) {
        uint32_t mid = (lo + hi) / 2;
        int c = strncmp((const char *)g_tones + 8 * mid, p, 8);
        if (!c) return (int)mid;
        if (c < 0) lo = mid + 1; else hi = mid;
    }
    return -1;
}
// The tones a character can take for a syllable; -1 if the table does not list it.
int toneMask(uint32_t cp, int syllable) {
    const ToneEntry *e = (const ToneEntry *)(g_tones + 8 * g_toneSyllables);
    uint32_t lo = 0, hi = g_toneEntries;
    while (lo < hi) {
        uint32_t mid = (lo + hi) / 2;
        if (e[mid].cp < cp || (e[mid].cp == cp && e[mid].syllable < syllable)) lo = mid + 1; else hi = mid;
    }
    return lo < g_toneEntries && e[lo].cp == cp && e[lo].syllable == syllable ? e[lo].mask : -1;
}

void imeAnswer(Out *o, int seq, const char *query) {
    // "qi4": the syllable and the tone (0 none yet).
    char pinyin[16];
    int qlen = (int)strlen(query), tone = 0;
    if (qlen < 1 || qlen > 7) { fail(o, seq, "bad-request"); return; }
    memcpy(pinyin, query, qlen + 1);
    if (pinyin[qlen - 1] >= '1' && pinyin[qlen - 1] <= '5') { tone = pinyin[qlen - 1] - '0'; pinyin[qlen - 1] = 0; }
    if (!validPinyin(pinyin)) { fail(o, seq, "bad-request"); return; }
    int syllable = -1;
    if (tone) {
        loadTones();
        if (g_tones) syllable = toneSyllable(pinyin);
    }
    if (!g_ime && sqlite3_open_v2(kImeDb, &g_ime, SQLITE_OPEN_READONLY, nullptr) != 0) {
        if (g_ime) sqlite3_close(g_ime);
        g_ime = nullptr;
        fail(o, seq, "dictionary");
        return;
    }
    char sql[96];
    snprintf(sql, sizeof sql, "SELECT chsChar, cFreq, id FROM IMEChsChar%c WHERE cPY = ?1", pinyin[0]);
    sqlite3_stmt *st = nullptr;
    if (sqlite3_prepare_v2(g_ime, sql, -1, &st, nullptr) != 0 || !st) { fail(o, seq, "dictionary"); return; }
    sqlite3_bind_text(st, 1, pinyin, -1, nullptr);
    Candidate *c = (Candidate *)malloc(sizeof(Candidate) * 600);
    int count = 0;
    while (c && count < 600 && sqlite3_step(st) == SQLITE_ROW) {
        int len;
        uint32_t cp = firstChar(sqlite3_column_text(st, 0), &len);
        if (!len || len > 4) continue;
        int toneRank = 0;
        if (syllable >= 0) {
            int mask = toneMask(cp, syllable);
            if (mask >= 0 && !(mask & (1 << tone))) continue;   // cannot take this tone
            toneRank = mask < 0 ? 1 : 0;                        // not in the table: after the rest
        }
        memcpy(c[count].text, sqlite3_column_text(st, 0), len);
        c[count].text[len] = 0;
        c[count].toneRank = toneRank;
        c[count].level = big5Level(cp);
        c[count].freq = sqlite3_column_int(st, 1);
        c[count].id = sqlite3_column_int(st, 2);
        count++;
    }
    sqlite3_finalize(st);
    if (!c) { fail(o, seq, "memory"); return; }
    qsort(c, count, sizeof(Candidate), compareCandidate);
    putf(o, "{\"version\":1,\"seq\":%d,\"ok\":true,\"pinyin\":\"%s\",\"candidates\":[", seq, query);
    for (int i = 0; i < count && i < kMaxCandidates; i++) {
        if (i) puts_(o, ",");
        putJson(o, c[i].text, (int)strlen(c[i].text));
    }
    puts_(o, "]}\n");
    free(c);
}

void imeRespond(int seq, const char *pinyin) {
    int64_t start = nowMs();
    Out o = {nullptr, 0, 0, false};
    imeAnswer(&o, seq, pinyin);
    if (o.failed) { free(o.data); o = Out{nullptr, 0, 0, false}; fail(&o, seq, "memory"); }
    if (g_test) write(1, o.data, o.size);
    else writeAtomic(kImeResult, o.data, o.size);
    note("seq %d ime %s: %d ms", seq, pinyin, (int)(nowMs() - start));
    free(o.data);
}

void respond(int seq, const char *kind, int shown, bool allRow, const char *query) {
    if (!strcmp(kind, "ime")) { imeRespond(seq, query); return; }
    int64_t start = nowMs();
    Out o = {nullptr, 0, 0, false};
    answer(&o, seq, kind, shown, allRow, query);
    if (o.failed) { free(o.data); o = Out{nullptr, 0, 0, false}; fail(&o, seq, "memory"); }
    if (g_test) write(1, o.data, o.size);
    else writeAtomic(kResult, o.data, o.size);
    note("seq %d %s: %d ms", seq, kind, (int)(nowMs() - start));
    free(o.data);
}

// "seq\nkind\nrows\nall\nquery\n"
void readRequest(const char *name) {
    char path[128], buf[1024];
    if (strncmp(name, kRequestPrefix, strlen(kRequestPrefix)) || strlen(name) > 40) return;
    if (strlen(name) > 4 && !strcmp(name + strlen(name) - 4, ".tmp")) return;
    snprintf(path, sizeof path, "%s/%s", kDir, name);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return;
    int n = read(fd, buf, sizeof buf - 1);
    close(fd);
    unlink(path);
    if (n <= 0) return;
    buf[n] = 0;
    char *line[5] = {nullptr};
    int count = 0;
    for (char *p = buf; count < 5 && p && *p; ) {
        line[count++] = p;
        char *nl = p;
        while (*nl && *nl != '\n') nl++;
        if (*nl) { *nl = 0; p = nl + 1; } else p = nullptr;
    }
    for (int i = 0; i < count; i++) {
        int len = (int)strlen(line[i]);
        if (len && line[i][len - 1] == '\r') line[i][len - 1] = 0;
    }
    if (count < 5) {
        Out o = {nullptr, 0, 0, false};
        fail(&o, count ? atoi(line[0]) : 0, "bad-request");
        writeAtomic(kResult, o.data, o.size);
        free(o.data);
        return;
    }
    respond(atoi(line[0]), line[1], atoi(line[2]), atoi(line[3]) != 0, line[4]);
}

int run(int argc, char **argv) {
    if ((argc == 3 || argc == 4) && !strcmp(argv[1], "--ime")) {   // no service needed
        g_test = true;
        if (argc == 4) kTones = argv[3];
        imeRespond(0, argv[2]);
        _exit(0);
    }
    g_test = argc > 1 && !strcmp(argv[1], "--query");
    if (g_test && argc < 6) { note("usage: listsearch --query KIND ROWS ALL TEXT"); _exit(2); }
    // One helper per boot: the launcher starts one with every player start.
    if (!g_test) {
        int lock = open(kLock, O_WRONLY | O_CREAT | O_CLOEXEC, 0666);
        if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB) < 0) { note("already running"); return 0; }
    }
    int started = startFramework();
    if (started != 0) { note("framework start failed (%d)", started); return 1; }
    void *service = _ZN3pst8services10mediastore17MediaStoreService11GetInstanceEv();
    if (service) _ZN3pst8services10mediastore17MediaStoreService19GetMediaStoreClientEv(&g_client, service);
    if (!g_client) { note("no MediaStoreService client"); _exit(1); }
    int connected = _ZN3pst8services10mediastore16MediaStoreClient7ConnectEv(g_client);
    note("started: Connect -> %d", connected);

    if (g_test) {
        respond(0, argv[2], atoi(argv[3]), atoi(argv[4]) != 0, argv[5]);
        // Leave without static destructors: Sony's framework threads still run.
        _exit(0);
    }

    int in = inotify_init1(O_NONBLOCK | O_CLOEXEC);
    if (in < 0 || inotify_add_watch(in, kDir, IN_CLOSE_WRITE | IN_MOVED_TO) < 0) { note("inotify failed"); _exit(1); }
    for (;;) {
        pollfd_t p[2] = {{g_wake[0], POLLIN, 0}, {in, POLLIN, 0}};
        poll(p, 2, -1);
        if (p[0].revents) { drainWake(); pump(); }
        if (p[1].revents) {
            char events[1024];
            int n;
            while ((n = read(in, events, sizeof events)) > 0) {
                for (int off = 0; off + (int)sizeof(inotify_event_t) <= n;) {
                    inotify_event_t *e = (inotify_event_t *)(events + off);
                    if (e->len) readRequest(e->name);
                    off += sizeof(inotify_event_t) + e->len;
                }
            }
        }
    }
}

} // namespace

extern "C" int main(int argc, char **argv, char **) { return run(argc, argv); }

PM_APP_START
