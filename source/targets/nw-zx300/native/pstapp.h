// Patchman NW-ZX300 port: shared base of the SDK-free helpers (btrx, listsearch).
//
// Each helper is a small client of Sony's services, built without any SDK:
// glibc, libc++ and Sony functions are declared here and resolved against the
// device's own libraries (see build.sh). ABI facts are from those libraries;
// see docs/ZX300-PORT.md.
#pragma once

#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>

extern "C" {
// glibc 2.23, ARM EABI hard-float.
int open(const char *, int, ...);
int read(int, void *, unsigned);
int write(int, const void *, unsigned);
int close(int);
int rename(const char *, const char *);
int unlink(const char *);
int pipe2(int *, int);
int poll(void *, unsigned long, int);
int inotify_init1(int);
int inotify_add_watch(int, const char *, uint32_t);
int clock_gettime(int, void *);
int snprintf(char *, size_t, const char *, ...);
int vsnprintf(char *, size_t, const char *, va_list);
int dprintf(int, const char *, ...);
size_t strlen(const char *);
int strcmp(const char *, const char *);
int strncmp(const char *, const char *, size_t);
void *memcpy(void *, const void *, size_t);
int memcmp(const void *, const void *, size_t);
void *memset(void *, int, size_t);
void *malloc(size_t);
void *realloc(void *, size_t);
void free(void *);
int atoi(const char *);
int flock(int, int);
int pthread_mutex_lock(void *);
int pthread_mutex_unlock(void *);
void exit(int);
void _exit(int);
int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(), void (*)(), void (*)(), void *);

// libc++ (the device's libc++.so.1): heap for std::string bodies.
void *_Znwj(unsigned);
void _ZdlPv(void *);

// libpstcore.so: Sony's process framework. An application starts it once
// (StartForApplication: opens the IPC driver, runs its receive thread) with a
// "jobs waiting" callback, and runs the jobs on its main thread with Pump().
// Service replies and listener callbacks are such jobs. Sony's Qt player does
// the same through libeaselcore/libeaselqt (a posted QEvent calls Pump(true)).
void *_ZN3pst4core9Framework12GetReferenceEv();
int _ZN3pst4core9Framework19StartForApplicationENSt3__18functionIFvvEEEb(void *framework, void *function, bool application);
void _ZN3pst4core9Framework4PumpEb(void *framework, bool all);
void *_ZN3pst8services6binder12BinderDriver12GetReferenceEv();
int _ZN3pst8services6binder12BinderDriver12GetLastErrorEv(void *driver);
}

namespace pm {

const int O_RDONLY = 0, O_WRONLY = 01, O_CREAT = 0100, O_TRUNC = 01000, O_NONBLOCK = 04000, O_CLOEXEC = 02000000;
const uint32_t IN_CLOSE_WRITE = 0x8, IN_MOVED_TO = 0x80;
const short POLLIN = 1;
const int CLOCK_MONOTONIC = 1;
const int LOCK_EX = 2, LOCK_NB = 4;

struct pollfd_t { int fd; short events; short revents; };
struct timespec_t { long sec; long nsec; };
struct inotify_event_t { int wd; uint32_t mask; uint32_t cookie; uint32_t len; char name[]; };

inline int64_t nowMs() {
    timespec_t t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.sec * 1000 + t.nsec / 1000000;
}

// ---- log ---------------------------------------------------------------------

extern const char *const kName;     // set by each program: log prefix
inline void vlog(int fd, const char *fmt, va_list ap) {
    char buf[512];
    vsnprintf(buf, sizeof buf, fmt, ap);
    dprintf(fd, "%s: %s\n", kName, buf);
}

// ---- wake pipe: callbacks and framework jobs wake the main loop -----------------

extern int g_wake[2];
inline void wake() {
    char c = 1;
    if (g_wake[1] >= 0) write(g_wake[1], &c, 1);
}
inline void drainWake() {
    char drain[64];
    while (g_wake[0] >= 0 && read(g_wake[0], drain, sizeof drain) > 0) {}
}

// ---- Sony's framework --------------------------------------------------------

// The "jobs waiting" callback as a libc++ std::function<void()> (as libpstcore
// uses it: 16-byte buffer, then the __base pointer). Its target is one static
// object outside the buffer, so copies share it and destroying one frees nothing.
struct FnBase { void *const *vtable; };
inline FnBase *fnSelf(FnBase *self) { return self; }
inline FnBase *fnClone(const FnBase *self) { return const_cast<FnBase *>(self); }
inline void fnCloneInto(const FnBase *self, FnBase *to) { to->vtable = self->vtable; }
inline void fnNothing(FnBase *) {}
inline void fnCall(FnBase *) { wake(); }
inline const void *fnTarget(const FnBase *, const void *) { return nullptr; }
extern const char g_noType[8];
inline const void *fnTargetType(const FnBase *) { return g_noType; }
// __base<void()> virtual functions: ~__base, deleting ~__base, __clone(),
// __clone(__base*), destroy(), destroy_deallocate(), operator()(), target(),
// target_type().
extern void *const g_fnVtable[9];
extern FnBase g_fnTarget;
struct StdFunction { alignas(8) uint8_t buf[16]; FnBase *f; };
static_assert(offsetof(StdFunction, f) == 16, "libc++ std::function layout");

extern void *g_framework;
// Starts Sony's framework as an application, like the player does. Needs the
// wake pipe first. Returns 0 on success.
inline int startFramework() {
    if (g_wake[0] < 0 && pipe2(g_wake, O_NONBLOCK | O_CLOEXEC) < 0) g_wake[0] = g_wake[1] = -1;
    g_framework = _ZN3pst4core9Framework12GetReferenceEv();
    StdFunction onJobs;
    memset(&onJobs, 0, sizeof onJobs);
    onJobs.f = &g_fnTarget;
    return _ZN3pst4core9Framework19StartForApplicationENSt3__18functionIFvvEEEb(g_framework, &onJobs, true);
}
// Runs the framework's waiting jobs: replies, then listener callbacks.
inline void pump() { if (g_framework) _ZN3pst4core9Framework4PumpEb(g_framework, true); }
inline int lastError() {
    return _ZN3pst8services6binder12BinderDriver12GetLastErrorEv(_ZN3pst8services6binder12BinderDriver12GetReferenceEv());
}

// ---- libc++ std::string --------------------------------------------------------
//
// libc++ (std::__1) basic_string<char>, 32-bit little-endian standard layout:
// short: byte 0 = size << 1, up to 10 chars from byte 1; long: {cap | 1, size,
// data}. A long body comes from the device's operator new, so libc++ code can
// free or reallocate it.
struct String { uint32_t word[3]; };

inline const char *stringData(const String *s, uint32_t *size) {
    const uint8_t *b = (const uint8_t *)s;
    if (!(b[0] & 1)) { *size = b[0] >> 1; return (const char *)b + 1; }
    const char *data;
    *size = s->word[1];
    memcpy(&data, &s->word[2], sizeof data); // 32-bit data pointer
    return data;
}
inline void makeString(String *s, const char *text, uint32_t size) {
    memset(s, 0, sizeof *s);
    if (size <= 10) {
        ((uint8_t *)s)[0] = (uint8_t)(size << 1);
        memcpy((uint8_t *)s + 1, text, size);
        return;
    }
    uint32_t cap = (size + 16) & ~15u;   // libc++ keeps capacities even; bit 0 marks "long"
    char *body = (char *)_Znwj(cap);
    memcpy(body, text, size);
    body[size] = 0;
    s->word[0] = cap | 1;
    s->word[1] = size;
    memcpy(&s->word[2], &body, sizeof body);
}
inline void freeString(String *s) {
    if (((uint8_t *)s)[0] & 1) {
        char *body;
        memcpy(&body, &s->word[2], sizeof body);
        _ZdlPv(body);
    }
    memset(s, 0, sizeof *s);
}
// Copies to a C string of at most cap - 1 bytes, keeping UTF-8 characters whole.
inline void copyString(const void *s, char *out, unsigned cap) {
    uint32_t size;
    const char *data = stringData((const String *)s, &size);
    if (size >= cap) {
        size = cap - 1;
        while (size && ((uint8_t)data[size] & 0xc0) == 0x80) size--;
    }
    memcpy(out, data, size);
    out[size] = 0;
}

// ---- JSON --------------------------------------------------------------------

inline int jsonString(char *out, int cap, const char *s, int len = -1) {
    int n = 0;
    if (n < cap) out[n++] = '"';
    for (int i = 0; (len < 0 ? s[i] != 0 : i < len) && n < cap - 8; i++) {
        uint8_t c = (uint8_t)s[i];
        if (c == '"' || c == '\\') { out[n++] = '\\'; out[n++] = (char)c; }
        else if (c < 0x20) n += snprintf(out + n, cap - n, "\\u%04x", c);
        else out[n++] = (char)c;
    }
    if (n < cap) out[n++] = '"';
    return n;
}

// Replaces path with data through path.tmp, so readers never see half a file.
inline bool writeAtomic(const char *path, const char *data, int size) {
    char tmp[256];
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0666);
    if (fd < 0) return false;
    int at = 0;
    while (at < size) {
        int n = write(fd, data + at, size - at);
        if (n <= 0) break;
        at += n;
    }
    close(fd);
    if (at != size) { unlink(tmp); return false; }
    return rename(tmp, path) == 0;
}

} // namespace pm

// One definition of the shared globals per program.
#define PM_APP_GLOBALS(name)                                                                      \
    namespace pm {                                                                                \
    const char *const kName = name;                                                               \
    int g_wake[2] = {-1, -1};                                                                     \
    const char g_noType[8] = {0};                                                                 \
    void *const g_fnVtable[9] = {(void *)fnSelf, (void *)fnNothing, (void *)fnClone,              \
                                 (void *)fnCloneInto, (void *)fnNothing, (void *)fnNothing,       \
                                 (void *)fnCall, (void *)fnTarget, (void *)fnTargetType};         \
    FnBase g_fnTarget = {g_fnVtable};                                                             \
    void *g_framework = nullptr;                                                                  \
    }

// Process entry without crt1.o: the same steps as glibc's ARM start.S. init
// and fini may be NULL in glibc 2.23; these programs have no static constructors.
#define PM_APP_START                                                                              \
    extern "C" __attribute__((naked, noreturn)) void _start() {                                   \
        __asm__ volatile("mov fp, #0\n"                                                           \
                         "mov lr, #0\n"                                                           \
                         "pop {r1}\n"                                                             \
                         "mov r2, sp\n"                                                           \
                         "push {r2}\n"                                                            \
                         "push {r0}\n"                                                            \
                         "mov r3, #0\n"                                                           \
                         "mov ip, #0\n"                                                           \
                         "push {ip}\n"                                                            \
                         "ldr r0, =main\n"                                                        \
                         "bl __libc_start_main\n"                                                 \
                         "bl abort\n");                                                           \
    }
