/* years-harness.c — runs libalbum_years.so (LD_PRELOAD) through the repository's two device-
 * independent test drivers (tests/native-order-driver.c and tests/sorting.c), adapted to the
 * DEVICE build of the shim (no PM_YEAR_TEST: the list must carry Sony's real IdList vtable and
 * GetCount is Sony's own code from libMediaStoreServiceClient.so), plus a bulk ordering run whose
 * results are written out for an old/new comparison and a reference check.
 *
 *   years-harness LABEL          every part, each in its own fork (the cache loads once per process)
 *
 * Files: /data/sony-peq/runtime/album-years.bin, album-sort.txt (compiled into the shim);
 * the cache images come from /h/years/; results go to /out/LABEL/. */
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include "symbols.h"
#include "list-layout.h"

pid_t getpid(void) { return 4243; }   /* the shim's log line carries it: same in every run */

void* ctor(void*, int, void*, int) __asm__(SYM_FILTER_CTOR);
int clear(void*) __asm__(SYM_FILTER_CLEAR);
int set(void*, int, unsigned) __asm__(SYM_SET_FILTER);
int full(void*, int, void**, void**) __asm__(SYM_SEARCH_FILTER);
int range(void*, int, void**, unsigned, unsigned, void**) __asm__(SYM_SEARCH_RANGE);
void* d1(void*) __asm__("_ZN3pst8services10mediastore6FilterD1Ev");
void mock_mode(int);
void mock_bulk(const uint32_t*, const uint32_t*, unsigned);

#define RT "/data/sony-peq/runtime"
#define SORT RT "/album-sort.txt"
#define CACHE RT "/album-years.bin"
static const char* g_label;
#define check(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); _exit(1); } } while (0)

static void copy(const char* from, const char* to)
{
    char b[262144];
    int i = open(from, O_RDONLY), o = open(to, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    check(i >= 0 && o >= 0);
    ssize_t n;
    while ((n = read(i, b, sizeof b)) > 0) check(write(o, b, (size_t)n) == n);
    close(i); close(o);
}
static void preference(const char* v)
{
    int fd = open(SORT, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    check(fd >= 0);
    check(write(fd, v, strlen(v)) == (ssize_t)strlen(v));
    close(fd);
}

static int client, object;
static void* filter = &object;

/* tests/native-order-driver.c */
static struct NativeList* query(int type) { void* out = 0; check(full(&client, type, &filter, &out) == 0); return out; }
static void choose(unsigned artist) { check(ctor(filter, 0, 0, 0) == filter); check(set(filter, 5, artist) == 0); }
static void driver(int fallback)
{
    choose(0x84000019); struct NativeList* p = query(6);
    if (fallback) { check(p->begin[0] == 0x81000001); puts("PASS driver fallback (invalid cache: Sony order kept)"); return; }
    check(p->begin[0] == 0x81000002 && p->begin[1] == 0x81000001 && p->begin[2] == 0x81000003);
    check(p->initial[0] == 'B' && p->initial[1] == 'A' && p->initial[2] == 'C' && p->cursor == p->begin);
    choose(0x8400001a); p = query(6); check(p->begin[0] == 0x81000001);
    choose(0x8400001b); p = query(6); check(p->begin[0] == 0x81000001 && p->begin[1] == 0x81000002);
    choose(0x84000019); p = query(7); check(p->begin[0] == 0x81000001);
    check(set(filter, 6, 0x81000001) == 0); p = query(6); check(p->begin[0] == 0x81000001);
    check(clear(filter) == 0); check(set(filter, 4, 0x82000019) == 0); p = query(6); check(p->begin[0] == 0x81000001);
    choose(0x84000019); check(set(filter, 31, 0) == 9); p = query(6); check(p->begin[0] == 0x81000002);
    choose(0x84000019); void* out = 0; check(range(&client, 6, &filter, 5, 9, &out) == 0); p = out; check(p->begin[0] == 0x81000001);
    for (int m = 1; m <= 3; m++) {
        mock_mode(m); choose(0x84000019); p = query(6); check(p->begin[0] == 0x81000001);
        if (m == 3) check(p->cursor == p->begin + 1);
    }
    mock_mode(9); check(full(&client, 6, &filter, &out) == 9); mock_mode(0);
    static int many[700];
    for (int i = 0; i < 700; i++) { filter = &many[i]; choose(0x84000019); p = query(6); check(p->begin[0] == 0x81000002); check(d1(filter) == filter); }
    filter = &object;
    puts("PASS driver: sorted before return, paired initials, artist-scoped dates, non-album/composite/range untouched, "
         "duplicates/foreign vtable/moved cursor rejected, statuses preserved, 700 filter objects");
}

/* tests/sorting.c */
static void sorted(unsigned artist, int a, int b, int c)
{
    check(ctor(filter, 0, 0, 0) == filter); check(!set(filter, 5, artist));
    void* out = 0; check(!full(&client, 6, &filter, &out)); struct NativeList* p = out;
    const int e[] = { a, b, c };
    for (unsigned i = 0; i < 3; i++) { check(p->begin[i] == 0x81000000u + (unsigned)e[i]); check(p->initial[i] == (unsigned)('A' + e[i] - 1)); }
    check(p->cursor == p->begin);
}
static void sorting(int nocache)
{
    if (nocache) { preference("az\n"); sorted(0x84000019, 1, 2, 3); preference("za\n"); sorted(0x84000019, 3, 2, 1); puts("PASS sorting without a cache: A-Z, Z-A"); return; }
    unlink(SORT); sorted(0x84000019, 2, 1, 3);
    preference("oldest\n"); sorted(0x84000019, 1, 2, 3);
    preference("newest\n"); sorted(0x84000019, 2, 1, 3);
    preference("az\n"); sorted(0x84000019, 1, 2, 3);
    preference("za\n"); sorted(0x84000019, 3, 2, 1);
    preference("oldest\r\n"); sorted(0x8400001a, 2, 1, 3);
    preference("newest\n"); sorted(0x8400001a, 1, 2, 3);
    preference("oldest\n"); sorted(0x8400001b, 1, 2, 3);
    preference("newest\n"); sorted(0x8400001b, 1, 2, 3);
    preference("oldest\n"); sorted(0x8400001c, 1, 2, 3);
    const char* invalid[] = { "", "wrong\n", "za\nnewest", "too-long-unknown-preference-value", "$(false)" };
    for (unsigned i = 0; i < sizeof invalid / sizeof invalid[0]; i++) { preference(invalid[i]); sorted(0x84000019, 2, 1, 3); }
    unlink(SORT); check(!symlink("/dev/zero", SORT)); sorted(0x84000019, 2, 1, 3); unlink(SORT);
    puts("PASS four sort modes: repeated queries, missing/invalid preference, unknown years last, ties stable, paired IDs/initials, cursor kept");
}

/* bulk: 1000 albums of one artist (ids and initials from /h/years/bulk-list.bin) in all four modes */
static void bulk(void)
{
    static uint32_t ids[1000], ini[1000];
    int fd = open("/h/years/bulk-list.bin", O_RDONLY);
    check(fd >= 0 && read(fd, ids, sizeof ids) == (ssize_t)sizeof ids && read(fd, ini, sizeof ini) == (ssize_t)sizeof ini);
    close(fd);
    mock_bulk(ids, ini, 1000);
    const char* modes[] = { "newest", "oldest", "az", "za" };
    for (int m = 0; m < 4; m++) {
        char v[16]; snprintf(v, sizeof v, "%s\n", modes[m]); preference(v);
        check(ctor(filter, 0, 0, 0) == filter); check(!set(filter, 5, 0x84000030));
        void* out = 0; check(!full(&client, 6, &filter, &out)); struct NativeList* p = out;
        char path[128]; snprintf(path, sizeof path, "/out/%s/years-bulk-%s.txt", g_label, modes[m]);
        FILE* f = fopen(path, "w"); check(f);
        for (unsigned i = 0; i < 1000; i++) fprintf(f, "%08x %u\n", p->begin[i], p->initial[i]);
        fclose(f);
        check(p->cursor == p->begin);
    }
    mock_bulk(0, 0, 0);
    puts("PASS bulk: 1000 albums ordered in four modes (written for comparison)");
}

static void part(const char* name)
{
    if (!strcmp(name, "driver")) { copy("/h/years/album-years.bin", CACHE); unlink(SORT); driver(0); }
    else if (!strcmp(name, "fallback")) { copy("/h/years/bad.bin", CACHE); unlink(SORT); driver(1); }
    else if (!strcmp(name, "sorting")) { copy("/h/years/album-years.bin", CACHE); sorting(0); }
    else if (!strcmp(name, "nocache")) { unlink(CACHE); sorting(1); }
    else if (!strcmp(name, "bulk")) { copy("/h/years/album-years.bin", CACHE); bulk(); }
}

int main(int argc, char** argv)
{
    check(argc == 2);
    g_label = argv[1];
    char d[128]; snprintf(d, sizeof d, "/out/%s", g_label); mkdir(d, 0755);
    const char* parts[] = { "driver", "fallback", "sorting", "nocache", "bulk" };
    for (unsigned i = 0; i < 5; i++) {
        fflush(stdout);
        pid_t p = fork();
        if (p == 0) { part(parts[i]); fflush(stdout); _exit(0); }
        int st = 0; waitpid(p, &st, 0);
        if (!WIFEXITED(st) || WEXITSTATUS(st)) { fprintf(stderr, "years part %s FAILED (0x%x)\n", parts[i], st); return 1; }
    }
    unlink(SORT); unlink(CACHE);
    return 0;
}
