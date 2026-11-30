/* libctest.c: deterministic libc-heavy checks; the output of a stock-musl build and a
 * Cortex-A7 musl build must be identical. Prints results, never timings or addresses. */
#define _GNU_SOURCE
#include <errno.h>
#include <fenv.h>
#include <inttypes.h>
#include <locale.h>
#include <math.h>
#include <pthread.h>
#include <regex.h>
#include <setjmp.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wchar.h>

static uint64_t rs = 0x9E3779B97F4A7C15ull;
static uint64_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return rs; }
static uint32_t h32 = 2166136261u;
static void hb(const void *p, size_t n) { const unsigned char *c = p; while (n--) { h32 ^= *c++; h32 *= 16777619u; } }
static void hs(const char *s) { hb(s, strlen(s)); }

static int cmpint(const void *a, const void *b) { int x = *(const int *)a, y = *(const int *)b; return (x > y) - (x < y); }
struct rec { int key; int id; };
static int cmprec(const void *a, const void *b) { const struct rec *x = a, *y = b; return (x->key > y->key) - (x->key < y->key); }
static int cmpmod(const void *a, const void *b, void *m) { int k = *(int *)m; return (*(const int *)a % k) - (*(const int *)b % k); }
static int cmpstr(const void *a, const void *b) { return strcmp(*(char *const *)a, *(char *const *)b); }

static void t_printf(void) {
    static const double d[] = { 0.0, -0.0, 1.0, -1.5, 0.1, 1.0/3, 2.0/3, 123456789.125, 1e300, 1e-300,
        4.9406564584124654e-324, 2.2250738585072014e-308, 1.7976931348623157e308, 9007199254740993.0,
        3.141592653589793, 2.718281828459045, 1e21, 1e22, 1e23, 5e-324, 0.5, 0.25, 1e15, 123.456 };
    char b[512];
    for (size_t i = 0; i < sizeof d / sizeof *d; i++) {
        snprintf(b, sizeof b, "%a|%e|%.17g|%g|%.3f|%.0f|%+.10e|%#g|%12.4G", d[i], d[i], d[i], d[i], d[i], d[i], d[i], d[i], d[i]);
        printf("printf %2zu %s\n", i, b);
    }
    snprintf(b, sizeof b, "%f %F %e %g %a", INFINITY, -INFINITY, NAN, -NAN, INFINITY); printf("printf special %s\n", b);
    snprintf(b, sizeof b, "%d %i %u %x %X %o %#x %#o %5d|%-5d|%05d %hhd %hd %ld %lld %llu %jd %zu %td %c %s %.3s %10s|%-10s|%%",
             -42, 2147483647, 4294967295u, 0xdeadbeef, 0xcafe, 0755, 255, 8, 7, 7, 7, (signed char)200, (short)70000,
             -2147483647L - 1, (long long)-9223372036854775807LL - 1, 18446744073709551615ULL, (intmax_t)-1, (size_t)123,
             (ptrdiff_t)-5, 'Z', "str", "abcdef", "right", "left");
    printf("printf ints %s\n", b);
    snprintf(b, sizeof b, "%*d|%-*d|%.*f|%n", 6, 42, 6, 42, 2, 3.14159, (int *)&(int){0}); printf("printf star %s\n", b);
    int n = snprintf(b, 8, "%s", "truncated output"); printf("printf trunc %d '%s'\n", n, b);
    /* 20000 random doubles: printf %.17g then strtod must give the same bits */
    unsigned bad = 0; uint32_t h0 = h32; h32 = 2166136261u;
    for (int i = 0; i < 20000; i++) {
        uint64_t u = rnd(); double x; memcpy(&x, &u, 8);
        if (isnan(x)) continue;
        snprintf(b, sizeof b, "%.17g", x); hs(b);
        double y = strtod(b, 0); if (memcmp(&x, &y, 8)) bad++;
        snprintf(b, sizeof b, "%.6e %g %a", x, x, x); hs(b);
    }
    printf("printf roundtrip bad=%u hash=%08x\n", bad, h32); h32 ^= h0;
}

static void t_strtod(void) {
    static const char *s[] = { "0", "-0", "1", "0.1", "1e23", "8.98846567431158e307", "1.7976931348623158e308",
        "1.7976931348623159e308", "2.2250738585072011e-308", "2.2250738585072012e-308", "4.9e-324", "2.4703282292062327e-324",
        "2.4703282292062328e-324", "1e-400", "1e400", "0x1.fffffffffffffp1023", "0x1p-1074", "0x1.8p1", "  -12.5e+2xyz",
        "inf", "-Infinity", "nan", "nan(123)", "123456789012345678901234567890", "3.14159265358979323846264338327950288419716939937510",
        "9007199254740993", "9007199254740992.5000000000000000001", ".5", "5.", "e5", "", "+", "0x", "1e", "1e+", "000000000000000000001.25",
        "7.2057594037927933e16", "1.00000000000000011102230246251565404236316680908203125",
        "1.00000000000000011102230246251565404236316680908203124", "1.00000000000000011102230246251565404236316680908203126" };
    for (size_t i = 0; i < sizeof s / sizeof *s; i++) {
        char *e; errno = 0; double d = strtod(s[i], &e); int er = errno;
        errno = 0; float f = strtof(s[i], 0); int erf = errno;
        long double l = strtold(s[i], 0);
        printf("strtod %-56s -> %a %.17g end=%td errno=%d | f=%a errno=%d | ld=%La\n", s[i], d, d, e - s[i], er, f, erf, l);
    }
    static const char *is[] = { "0", "-1", "2147483647", "2147483648", "-2147483649", "0x7fffffff", "0777", "z", "  +99bottles",
        "18446744073709551615", "18446744073709551616", "-9223372036854775808", "1010", "zz" };
    for (size_t i = 0; i < sizeof is / sizeof *is; i++) {
        char *e; errno = 0; long a = strtol(is[i], &e, 0); int e1 = errno;
        errno = 0; unsigned long long b = strtoull(is[i], 0, 0); int e2 = errno;
        errno = 0; long long c = strtoll(is[i], 0, 36); int e3 = errno;
        long bin = strtol(is[i], 0, 2);
        printf("strtol %-22s -> %ld end=%td e=%d | ull=%llu e=%d | b36=%lld e=%d | b2=%ld | atoi=%d\n",
               is[i], a, e - is[i], e1, b, e2, c, e3, bin, atoi(is[i]));
    }
    double v; int k; char w[32]; int r = sscanf("3.25e2 77 word 0x1F", "%lf %d %31s %x", &v, &k, w, (unsigned *)&k);
    printf("sscanf %d %g %d %s\n", r, v, k, w);
}

static void t_qsort(void) {
    enum { N = 100000 };
    int *a = malloc(N * sizeof *a); struct rec *rc = malloc(N * sizeof *rc);
    for (int i = 0; i < N; i++) a[i] = (int)(rnd() % 2000001) - 1000000;
    qsort(a, N, sizeof *a, cmpint);
    int sorted = 1; for (int i = 1; i < N; i++) if (a[i - 1] > a[i]) sorted = 0;
    h32 = 2166136261u; hb(a, N * sizeof *a);
    printf("qsort int sorted=%d min=%d max=%d med=%d hash=%08x\n", sorted, a[0], a[N - 1], a[N / 2], h32);
    for (int i = 0; i < N; i++) { rc[i].key = (int)(rnd() % 1000); rc[i].id = i; }
    qsort(rc, N, sizeof *rc, cmprec);
    h32 = 2166136261u; hb(rc, N * sizeof *rc); /* includes the order of equal keys: same algorithm, same order */
    printf("qsort rec hash=%08x first=(%d,%d) last=(%d,%d)\n", h32, rc[0].key, rc[0].id, rc[N - 1].key, rc[N - 1].id);
    for (int i = 0; i < N; i++) a[i] = (int)(rnd() % 100000);
    int m = 97; qsort_r(a, N, sizeof *a, cmpmod, &m);
    h32 = 2166136261u; hb(a, N * sizeof *a); printf("qsort_r mod97 hash=%08x\n", h32);
    for (int i = 0; i < 1000; i++) a[i] = i;
    qsort(a, 1000, sizeof *a, cmpint);           /* already sorted */
    for (int i = 0; i < 1000; i++) a[i] = 1000 - i;
    qsort(a, 1000, sizeof *a, cmpint);           /* reversed */
    h32 = 2166136261u; hb(a, 1000 * sizeof *a); printf("qsort rev hash=%08x\n", h32);
    static char *words[] = { "pear", "apple", "fig", "banana", "kiwi", "date", "cherry", "grape", "lemon", "lime" };
    qsort(words, 10, sizeof *words, cmpstr);
    printf("qsort str"); for (int i = 0; i < 10; i++) printf(" %s", words[i]); printf("\n");
    int key = 500; int *f = bsearch(&key, a, 1000, sizeof *a, cmpint); printf("bsearch %td\n", f ? f - a : -1);
    free(a); free(rc);
}

static void t_mem(void) {
    enum { L = 600, G = 64 };
    static unsigned char src[L + 2 * G], dst[L + 2 * G], ref[L + 2 * G];
    unsigned long errs = 0, cases = 0;
    for (int i = 0; i < L + 2 * G; i++) src[i] = (unsigned char)(rnd() >> 24);
    for (int sa = 0; sa < 16; sa++) for (int da = 0; da < 16; da++) for (int n = 0; n <= 520; n += (n < 80 ? 1 : 13)) {
        memset(dst, 0xA5, sizeof dst); memset(ref, 0xA5, sizeof ref);
        for (int i = 0; i < n; i++) ref[G + da + i] = src[G + sa + i];
        void *r = memcpy(dst + G + da, src + G + sa, n);
        if (r != dst + G + da || memcmp(dst, ref, sizeof dst)) errs++;
        cases++;
    }
    printf("memcpy cases=%lu errors=%lu\n", cases, errs);
    errs = cases = 0;
    for (int sa = 0; sa < 8; sa++) for (int off = -40; off <= 40; off += 3) for (int n = 0; n <= 300; n += (n < 40 ? 1 : 7)) {
        unsigned char *s0 = dst + G + 100 + sa, *d0 = s0 + off;
        for (int i = 0; i < L + 2 * G; i++) dst[i] = ref[i] = (unsigned char)i;
        unsigned char tmp[400]; for (int i = 0; i < n; i++) tmp[i] = ref[(s0 - dst) + i];
        for (int i = 0; i < n; i++) ref[(d0 - dst) + i] = tmp[i];
        memmove(d0, s0, n); if (memcmp(dst, ref, sizeof dst)) errs++; cases++;
    }
    printf("memmove cases=%lu errors=%lu\n", cases, errs);
    errs = cases = 0;
    for (int da = 0; da < 16; da++) for (int n = 0; n <= 520; n++) {
        int c = (da * 31 + n) & 0xff;
        memset(dst, 0x5A, sizeof dst); memset(ref, 0x5A, sizeof ref);
        for (int i = 0; i < n; i++) ref[G + da + i] = (unsigned char)c;
        memset(dst + G + da, c, n); if (memcmp(dst, ref, sizeof dst)) errs++; cases++;
    }
    printf("memset cases=%lu errors=%lu\n", cases, errs);
    errs = cases = 0;
    for (int a1 = 0; a1 < 8; a1++) for (int n = 0; n < 200; n++) {
        memset(dst, 0, sizeof dst);
        for (int i = 0; i < n; i++) dst[G + a1 + i] = (unsigned char)(1 + (i * 7 + a1) % 250);
        size_t sl = strlen((char *)dst + G + a1); if (sl != (size_t)n) errs++;
        char *ch = strchr((char *)dst + G + a1, 0); if (ch != (char *)dst + G + a1 + n) errs++;
        if (n) { int want = dst[G + a1 + n / 2]; char *p = memchr(dst + G + a1, want, n); if (!p || *(unsigned char *)p != want) errs++;
                 char *q = memrchr(dst + G + a1, want, n); if (!q || q < p) errs++; }
        memcpy(ref, dst, sizeof dst); if (n) ref[G + a1 + n - 1]++;
        int c1 = memcmp(dst + G + a1, ref + G + a1, n), c2 = strcmp((char *)dst + G + a1, (char *)ref + G + a1);
        if (n && !(c1 < 0 && c2 < 0)) errs++;
        if (!n && (c1 || c2)) errs++;
        cases++;
    }
    printf("strlen/strchr/memchr/memcmp/strcmp cases=%lu errors=%lu\n", cases, errs);
    char buf[256]; strcpy(buf, "The quick brown fox"); strcat(buf, " jumps over"); strncat(buf, " the lazy dog!!!", 13);
    printf("str '%s' len=%zu strstr=%td strrchr=%td strspn=%zu strcspn=%zu strcasecmp=%d strncmp=%d\n", buf, strlen(buf),
           strstr(buf, "lazy") - buf, strrchr(buf, 'o') - buf, strspn(buf, "ehT"), strcspn(buf, "xyz"), strcasecmp("HeLLo", "hello"),
           strncmp("abcdef", "abcxyz", 3));
    char *save, *tok, toks[] = "a,b,,c;d"; printf("strtok_r");
    for (tok = strtok_r(toks, ",;", &save); tok; tok = strtok_r(0, ",;", &save)) printf(" [%s]", tok);
    printf("\n");
    printf("strerror %s | %s | %s\n", strerror(ENOENT), strerror(EINVAL), strerror(9999));
}

static void t_math(void) {
    static const double x[] = { 0.0, 0.5, 1.0, 2.0, 3.0, 10.0, 0.1, 1e-10, 1e10, 123.456, -7.25, 1e300, 5e-324, 0.7853981633974483 };
    h32 = 2166136261u;
    for (size_t i = 0; i < sizeof x / sizeof *x; i++) {
        double v = x[i];
        double r[] = { sqrt(fabs(v)), sin(v), cos(v), tan(v), exp(v / 100), log(fabs(v) + 1e-300), log10(fabs(v) + 1), pow(fabs(v), 0.3),
                       atan2(v, 3.0), cbrt(v), hypot(v, 4.0), fma(v, 1.0000001, -v), fmod(v, 0.7), floor(v), ceil(v), round(v),
                       trunc(v), rint(v * 2.5), expm1(v / 1000), log1p(fabs(v)), sinh(v / 1000), tanh(v), asin(v / 1e301), erf(v / 10),
                       tgamma(fabs(v) / 10 + 0.5), lgamma(fabs(v) + 1), j0(v) };
        printf("math %-22.17g", v);
        for (size_t j = 0; j < sizeof r / sizeof *r; j++) { printf(" %a", r[j]); hb(&r[j], 8); }
        printf(" | lrint=%ld llround=%lld ilogb=%d\n", lrint(v * 3.5), llround(v), v ? ilogb(v) : 0);
    }
    float fr[] = { sqrtf(2.0f), sinf(1.0f), expf(1.0f), logf(10.0f), powf(2.0f, 0.5f), fmaf(1.1f, 2.2f, 3.3f), atan2f(1.0f, 2.0f) };
    printf("mathf"); for (size_t j = 0; j < sizeof fr / sizeof *fr; j++) printf(" %a", fr[j]); printf("\n");
    /* fma's single rounding: x*y+z where the product is not representable */
    double a = 1.0 + 0x1p-30, b = 1.0 - 0x1p-30;
    printf("fma exact %a vs %a\n", fma(a, b, -1.0), a * b - 1.0);
    fesetround(FE_UPWARD); double up = 1.0 / 3.0 + 0 * rint(0.5); printf("round up rint(0.5)=%g rint(-1.5)=%g 1/3=%a\n", rint(0.5), rint(-1.5), up);
    fesetround(FE_TONEAREST);
    feclearexcept(FE_ALL_EXCEPT); volatile double z = 0.0; volatile double q = 1.0 / z; (void)q;
    printf("fenv divbyzero=%d inexact=%d\n", !!fetestexcept(FE_DIVBYZERO), !!fetestexcept(FE_INEXACT));
    printf("math hash=%08x\n", h32);
    /* integer division in libc paths and here */
    uint64_t s = 0; for (uint32_t i = 1; i < 200000; i++) { s += (0xFFFFFFFFu / i) + (uint64_t)(rnd() % (i * 7919u + 1)); s ^= (uint64_t)(-(int64_t)i * 1234567) / (i | 1); }
    ldiv_t ld = ldiv(-7777777L, 13); lldiv_t lld = lldiv(-77777777777LL, 1013);
    printf("div sum=%016" PRIx64 " ldiv=%ld,%ld lldiv=%lld,%lld\n", s, ld.quot, ld.rem, lld.quot, lld.rem);
}

static jmp_buf jb;
static void jumper(int n) { volatile double t = n * 1.5; (void)t; longjmp(jb, n + 1); }
static void t_setjmp(void) {
    volatile double keep1 = 3.25, keep2 = -1e-7; register double r8 = 2.0; int v;
    if ((v = setjmp(jb)) == 0) { r8 = 4.0; jumper(41); }
    printf("setjmp returned %d keep=%g,%g r8>=2:%d\n", v, keep1, keep2, r8 >= 2.0);
    sigjmp_buf sj; if (!sigsetjmp(sj, 1)) siglongjmp(sj, 7); else printf("siglongjmp ok\n");
}

static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER; static long counter; static volatile int atom;
static void *worker(void *p) {
    long id = (long)p;
    for (int i = 0; i < 20000; i++) { pthread_mutex_lock(&mu); counter += id; pthread_mutex_unlock(&mu); __sync_fetch_and_add(&atom, 1); }
    char *m = malloc(1000 + id); memset(m, (int)id, 1000 + id); long s = 0; for (int i = 0; i < 1000; i++) s += m[i]; free(m);
    return (void *)s;
}
static void t_threads(void) {
    pthread_t t[4]; long sum = 0;
    for (long i = 0; i < 4; i++) pthread_create(&t[i], 0, worker, (void *)(i + 1));
    for (int i = 0; i < 4; i++) { void *r; pthread_join(t[i], &r); sum += (long)r; }
    printf("threads counter=%ld atom=%d ret=%ld\n", counter, atom, sum);
}

static void t_malloc(void) {
    enum { S = 4096 }; static void *p[S]; static size_t sz[S]; uint32_t h = 0; size_t live = 0;
    for (int round = 0; round < 60000; round++) {
        int i = (int)(rnd() % S);
        if (p[i]) { unsigned char *c = p[i]; for (size_t k = 0; k < sz[i]; k++) if (c[k] != (unsigned char)(i + k)) h++; free(p[i]); p[i] = 0; live -= sz[i]; }
        else { sz[i] = (size_t)(rnd() % ((rnd() & 15) ? 200 : 70000)); p[i] = (round & 7) ? malloc(sz[i]) : calloc(1, sz[i]);
               if (!p[i]) { h += 1000; continue; } unsigned char *c = p[i]; for (size_t k = 0; k < sz[i]; k++) c[k] = (unsigned char)(i + k); live += sz[i];
               if ((round & 31) == 5) { size_t ns = sz[i] * 2 + 1; unsigned char *q = realloc(p[i], ns);
                   if (q) { for (size_t k = 0; k < sz[i]; k++) if (q[k] != (unsigned char)(i + k)) h++; for (size_t k = 0; k < ns; k++) q[k] = (unsigned char)(i + k); live += ns - sz[i]; p[i] = q; sz[i] = ns; } } }
    }
    for (int i = 0; i < S; i++) free(p[i]);
    void *al = 0; int pr = posix_memalign(&al, 4096, 12345); printf("malloc corrupt=%u live_end=%zu memalign=%d aligned=%d\n", h, live, pr, ((uintptr_t)al & 4095) == 0); free(al);
}

static void t_time_regex_wide(void) {
    char b[256]; time_t ts[] = { 0, 951782400, 1234567890, 2147483647, 4102444800LL, -86400 * 365 };
    setenv("TZ", "CST-8", 1); tzset();
    for (size_t i = 0; i < sizeof ts / sizeof *ts; i++) {
        struct tm g, l; gmtime_r(&ts[i], &g); localtime_r(&ts[i], &l);
        strftime(b, sizeof b, "%Y-%m-%d %H:%M:%S %a %b %j %U %W %V %G %z %Z", &l);
        time_t back = mktime(&l); printf("time %lld gm=%04d-%02d-%02d %02d:%02d wday=%d | local %s | mktime=%lld\n",
            (long long)ts[i], g.tm_year + 1900, g.tm_mon + 1, g.tm_mday, g.tm_hour, g.tm_min, g.tm_wday, b, (long long)back);
    }
    struct tm pt = {0}; char *e = strptime("2024-02-29 13:45:01", "%Y-%m-%d %H:%M:%S", &pt);
    printf("strptime %s %d-%d-%d %d:%d:%d\n", e ? "ok" : "fail", pt.tm_year + 1900, pt.tm_mon + 1, pt.tm_mday, pt.tm_hour, pt.tm_min, pt.tm_sec);
    regex_t re; regmatch_t m[4];
    static const char *pat[] = { "^([a-z]+)@([a-z]+)\\.(com|org)$", "(ab|a)(c|bcd)(d*)", "[[:digit:]]{3}-[[:digit:]]{4}" };
    static const char *str[] = { "user@example.org", "abcd", "call 555-1234 now" };
    for (int i = 0; i < 3; i++) {
        int rc = regcomp(&re, pat[i], REG_EXTENDED); int x = rc ? -1 : regexec(&re, str[i], 4, m, 0);
        printf("regex %d rc=%d exec=%d", i, rc, x); for (int k = 0; k < 4 && !x; k++) printf(" [%d,%d)", (int)m[k].rm_so, (int)m[k].rm_eo); printf("\n");
        if (!rc) regfree(&re);
    }
    setlocale(LC_ALL, "C.UTF-8");
    const char *u8 = "Walkman \xe2\x99\xab \xe6\xbc\xa2\xe5\xad\x97 \xf0\x9f\x8e\xa7 caf\xc3\xa9";
    wchar_t w[64]; size_t nw = mbstowcs(w, u8, 64); char back[128]; size_t nb = wcstombs(back, w, sizeof back);
    printf("wide n=%zu nb=%zu same=%d", nw, nb, !strcmp(back, u8)); for (size_t i = 0; i < nw; i++) printf(" %x", (unsigned)w[i]); printf("\n");
    swprintf(w, 64, L"%ls=%d", L"wide", 42); printf("swprintf %ls len=%zu wcwidth(漢)=%d\n", w, wcslen(w), wcwidth(0x6f22));
}

int main(void) {
    setvbuf(stdout, 0, _IOFBF, 1 << 16);
    t_printf(); t_strtod(); t_qsort(); t_mem(); t_math(); t_setjmp(); t_threads(); t_malloc(); t_time_regex_wide();
    printf("done\n");
    return 0;
}
