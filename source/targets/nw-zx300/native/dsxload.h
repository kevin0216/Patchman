// Loads Sony's ZX500 audio HAL (Android 9, bionic, ARM softfp) into a glibc
// hard-float process far enough to call its DSEE engine (Effect*DPFDSX).
// Used by native/dsee.cpp (libpm_dsee.so). The engine's code only reaches libm,
// memcpy/memset and the stack guard; everything else is left unresolved, and
// the library's constructors are not run. See docs/ZX300-PORT.md (DSEE Ultimate).
#pragma once

typedef unsigned int u32;
typedef int s32;
typedef unsigned short u16;
typedef unsigned char u8;
typedef unsigned int size_t;

extern "C" {
int open(const char *, int, ...);
int close(int);
int read(int, void *, size_t);
int write(int, const void *, size_t);
void *mmap(void *, size_t, int, int, int, long);
void *malloc(size_t);
void *calloc(size_t, size_t);
void free(void *);
void *memcpy(void *, const void *, size_t);
void *memmove(void *, const void *, size_t);
void *memset(void *, int, size_t);
int strcmp(const char *, const char *);
int dprintf(int, const char *, ...);
void abort(void);
long syscall(long, ...);
float powf(float, float);
double floor(double);
float floorf(float);
double cos(double);
double sin(double);
float log10f(float);
double log10(double);
float sqrtf(float);
float expf(float);
}

namespace dsx {

struct Ehdr { u8 ident[16]; u16 type, machine; u32 version, entry, phoff, shoff, flags; u16 ehsize, phentsize, phnum, shentsize, shnum, shstrndx; };
struct Phdr { u32 type, offset, vaddr, paddr, filesz, memsz, flags, align; };
struct Sym { u32 name, value, size; u8 info, other; u16 shndx; };
struct Dyn { s32 tag; u32 val; };

// ---- softfp bridges: the HAL passes floats in core registers ----------------
#define SOFTFP __attribute__((pcs("aapcs")))
SOFTFP static inline float sf_powf(float a, float b) { return powf(a, b); }
SOFTFP static inline double sf_floor(double a) { return floor(a); }
SOFTFP static inline float sf_floorf(float a) { return floorf(a); }
SOFTFP static inline double sf_cos(double a) { return cos(a); }
SOFTFP static inline double sf_sin(double a) { return sin(a); }
SOFTFP static inline float sf_log10f(float a) { return log10f(a); }
SOFTFP static inline double sf_log10(double a) { return log10(a); }
SOFTFP static inline float sf_sqrtf(float a) { return sqrtf(a); }
SOFTFP static inline float sf_expf(float a) { return expf(a); }
// __aeabi_mem*: integer arguments only, so no bridge is needed.
static inline void ae_memclr(void *d, size_t n) { memset(d, 0, n); }
static inline void ae_memcpy(void *d, const void *s, size_t n) { memcpy(d, s, n); }
static inline void ae_memmove(void *d, const void *s, size_t n) { memmove(d, s, n); }
static inline void ae_memset(void *d, size_t n, int c) { memset(d, c, n); }
static inline void stack_fail() { dprintf(2, "dsx: stack guard failed in the HAL\n"); abort(); }
static inline int no_raise(int sig) { dprintf(2, "dsx: HAL raised signal %d (division by zero)\n", sig); return 0; }
static inline void unresolved() { dprintf(2, "dsx: the HAL called an unresolved import\n"); abort(); }
static u32 g_guard = 0x5a17c0deu;
static u32 g_dummy[1024];

struct Import { const char *name; void *addr; };
static const Import kImports[] = {
    {"powf", (void *)sf_powf}, {"floor", (void *)sf_floor}, {"floorf", (void *)sf_floorf},
    {"cos", (void *)sf_cos}, {"sin", (void *)sf_sin}, {"log10f", (void *)sf_log10f},
    {"log10", (void *)sf_log10}, {"sqrtf", (void *)sf_sqrtf}, {"expf", (void *)sf_expf},
    {"__aeabi_memclr", (void *)ae_memclr}, {"__aeabi_memclr4", (void *)ae_memclr}, {"__aeabi_memclr8", (void *)ae_memclr},
    {"__aeabi_memcpy", (void *)ae_memcpy}, {"__aeabi_memcpy4", (void *)ae_memcpy}, {"__aeabi_memcpy8", (void *)ae_memcpy},
    {"__aeabi_memmove", (void *)ae_memmove}, {"__aeabi_memmove4", (void *)ae_memmove}, {"__aeabi_memmove8", (void *)ae_memmove},
    {"__aeabi_memset", (void *)ae_memset}, {"__aeabi_memset4", (void *)ae_memset}, {"__aeabi_memset8", (void *)ae_memset},
    {"memcpy", (void *)memcpy}, {"memmove", (void *)memmove}, {"memset", (void *)memset},
    {"__stack_chk_fail", (void *)stack_fail}, {"__stack_chk_guard", (void *)&g_guard}, {"raise", (void *)no_raise},
    {"abort", (void *)abort},
};

struct Image {
    u8 *base;
    const Sym *syms;
    u32 nsyms;
    const char *strs;
    int unresolved;
    const u32 *jmprel;
    u32 njmp;
};

static inline u32 resolve(Image &im, u32 index) {
    const Sym &s = im.syms[index];
    if (s.shndx != 0) return (u32)(im.base + s.value);
    const char *name = im.strs + s.name;
    for (unsigned i = 0; i < sizeof kImports / sizeof kImports[0]; i++)
        if (strcmp(kImports[i].name, name) == 0) return (u32)kImports[i].addr;
    im.unresolved++;
    if ((s.info & 0xf) == 1) return (u32)g_dummy;     // STT_OBJECT
    return (u32)unresolved;
}

static inline bool relocate(Image &im, u32 offset, u32 info) {
    u32 *p = (u32 *)(im.base + offset);
    switch (info & 0xff) {
    case 0: return true;                                     // R_ARM_NONE
    case 23: *p += (u32)im.base; return true;               // R_ARM_RELATIVE
    case 2: *p += resolve(im, info >> 8); return true;      // R_ARM_ABS32
    case 21: case 22: *p = resolve(im, info >> 8); return true; // GLOB_DAT, JUMP_SLOT
    default: dprintf(2, "dsx: relocation type %u at 0x%x not supported\n", info & 0xff, offset); return false;
    }
}

static inline s32 sleb(const u8 *&p) {
    s32 r = 0; int shift = 0; u8 b;
    do { b = *p++; r |= (s32)(b & 0x7f) << shift; shift += 7; } while (b & 0x80);
    if (shift < 32 && (b & 0x40)) r |= -(1 << shift);
    return r;
}

// Android's packed relocations (DT_ANDROID_REL, "APS2"), REL flavour.
static inline bool relocatePacked(Image &im, const u8 *p) {
    if (p[0] != 'A' || p[1] != 'P' || p[2] != 'S' || p[3] != '2') return false;
    p += 4;
    u32 count = sleb(p), offset = sleb(p), info = 0, done = 0;
    while (done < count) {
        u32 size = sleb(p), flags = sleb(p), delta = 0;
        if (flags & 8) { dprintf(2, "dsx: packed RELA addends not supported\n"); return false; }
        if (flags & 2) delta = sleb(p);
        if (flags & 1) info = sleb(p);
        for (u32 i = 0; i < size; i++) {
            offset += (flags & 2) ? delta : (u32)sleb(p);
            if (!(flags & 1)) info = sleb(p);
            if (!relocate(im, offset, info)) return false;
        }
        done += size;
    }
    return true;
}

// Loads the library at path. Constructors are not run: the engine needs none.
static inline bool load(Image &im, const char *path) {
    memset(&im, 0, sizeof im);
    int fd = open(path, 0);
    if (fd < 0) { dprintf(2, "dsx: cannot open %s\n", path); return false; }
    u32 cap = 4 << 20, size = 0;
    u8 *file = (u8 *)malloc(cap);
    for (;;) {
        if (size == cap) { dprintf(2, "dsx: %s is too big\n", path); close(fd); return false; }
        int n = read(fd, file + size, cap - size);
        if (n <= 0) break;
        size += n;
    }
    close(fd);
    const Ehdr *eh = (const Ehdr *)file;
    if (size < sizeof(Ehdr) || eh->ident[0] != 0x7f || eh->ident[4] != 1 || eh->machine != 40) {
        dprintf(2, "dsx: %s is not a 32-bit ARM ELF\n", path); return false;
    }
    const Phdr *ph = (const Phdr *)(file + eh->phoff);
    u32 span = 0, dynamic = 0;
    for (int i = 0; i < eh->phnum; i++) {
        if (ph[i].type == 1 && ph[i].vaddr + ph[i].memsz > span) span = ph[i].vaddr + ph[i].memsz;
        if (ph[i].type == 2) dynamic = ph[i].vaddr;
    }
    span = (span + 0xfff) & ~0xfffu;
    // PROT_READ|WRITE|EXEC, MAP_PRIVATE|MAP_ANONYMOUS
    im.base = (u8 *)mmap(0, span, 7, 0x22, -1, 0);
    if (im.base == (u8 *)-1) { dprintf(2, "dsx: mmap failed\n"); return false; }
    for (int i = 0; i < eh->phnum; i++)
        if (ph[i].type == 1) memcpy(im.base + ph[i].vaddr, file + ph[i].offset, ph[i].filesz);
    free(file);
    u32 symtab = 0, strtab = 0, rel = 0, relsz = 0, jmprel = 0, pltrelsz = 0, packed = 0;
    for (const Dyn *d = (const Dyn *)(im.base + dynamic); d->tag; d++) {
        switch (d->tag) {
        case 6: symtab = d->val; break;
        case 5: strtab = d->val; break;
        case 17: rel = d->val; break;
        case 18: relsz = d->val; break;
        case 23: jmprel = d->val; break;
        case 2: pltrelsz = d->val; break;
        case 0x6000000f: packed = d->val; break;
        }
    }
    im.syms = (const Sym *)(im.base + symtab);
    im.strs = (const char *)(im.base + strtab);
    im.nsyms = strtab > symtab ? (strtab - symtab) / sizeof(Sym) : 0;
    const u32 *r = (const u32 *)(im.base + rel);
    for (u32 i = 0; i < relsz / 8; i++) if (!relocate(im, r[2 * i], r[2 * i + 1])) return false;
    if (packed && !relocatePacked(im, im.base + packed)) return false;
    r = (const u32 *)(im.base + jmprel);
    for (u32 i = 0; i < pltrelsz / 8; i++) if (!relocate(im, r[2 * i], r[2 * i + 1])) return false;
    im.jmprel = r;
    im.njmp = pltrelsz / 8;
    syscall(0xf0002, im.base, im.base + span, 0);        // ARM cacheflush
    return true;
}

// Points the library's PLT slots for name at fn; returns the previous target.
static inline u32 hook(Image &im, const char *name, void *fn) {
    u32 orig = 0;
    for (u32 i = 0; i < im.njmp; i++) {
        const Sym &s = im.syms[im.jmprel[2 * i + 1] >> 8];
        if (strcmp(im.strs + s.name, name) != 0) continue;
        u32 *p = (u32 *)(im.base + im.jmprel[2 * i]);
        orig = *p;
        *p = (u32)fn;
    }
    return orig;
}

static inline void *find(const Image &im, const char *name) {
    for (u32 i = 1; i < im.nsyms; i++)
        if (im.syms[i].shndx != 0 && strcmp(im.strs + im.syms[i].name, name) == 0) return im.base + im.syms[i].value;
    return 0;
}

} // namespace dsx
