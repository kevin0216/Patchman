// Keep the Walkman awake while a computer is connected

// Never allocate, use stdio or shared locks (its death restarts the Walkman)

#include <stddef.h>

extern "C" {
int open(const char *, int, ...);
int read(int, void *, unsigned);
int write(int, const void *, unsigned);
int close(int);
int access(const char *, int);
int socket(int, int, int);
int bind(int, const void *, unsigned);
long recv(int, void *, size_t, int);
int poll(void *, unsigned long, int);
int strncmp(const char *, const char *, size_t);
int pthread_create(unsigned long *, const void *, void *(*)(void *), void *);
int pthread_detach(unsigned long);
}

namespace {

const char kService[] = "UsbMgrServiceFw";
const char kState[] = "/sys/class/android_usb/android0/state";
const char kOff[] = "/data/sony-peq/runtime/usb-awake-off";
const char kLock[] = "patchman-usb";
const int kO_RDONLY = 0, kO_WRONLY = 1, kO_CLOEXEC = 02000000;

bool contains(const char *s, int n, const char *word) {
    int w = 0;
    while (word[w]) w++;
    for (int i = 0; i + w <= n; i++)
        if (strncmp(s + i, word, w) == 0) return true;
    return false;
}

// /proc/self/cmdline: "…/hagodaemon\0<Service>\0…" for a Sony service
bool inService() {
    char b[256];
    int fd = open("/proc/self/cmdline", kO_RDONLY | kO_CLOEXEC);
    if (fd < 0) return false;
    int n = read(fd, b, sizeof b - 1);
    close(fd);
    if (n <= 0) return false;
    b[n] = 0;
    int i = 0;
    while (i < n && b[i]) i++;          // past argv[0]
    i++;
    return i + (int)sizeof kService <= n + 1 && strncmp(b + i, kService, sizeof kService) == 0;
}

bool configured() {
    char b[32];
    int fd = open(kState, kO_RDONLY | kO_CLOEXEC);
    if (fd < 0) return false;
    int n = read(fd, b, sizeof b - 1);
    close(fd);
    return n >= 10 && strncmp(b, "CONFIGURED", 10) == 0;
}

void put(const char *path) {
    int fd = open(path, kO_WRONLY | kO_CLOEXEC);
    if (fd < 0) return;
    (void)!write(fd, kLock, sizeof kLock - 1);
    close(fd);
}

void *watch(void *) {
    // Netlink kernel uevents
    int nl = socket(16, 2 | kO_CLOEXEC, 15);
    struct { unsigned short family, pad; unsigned pid, groups; } sa = {16, 0, 0, 1};
    if (nl >= 0 && bind(nl, &sa, sizeof sa) != 0) {
        close(nl);
        nl = -1;
    }
    bool held = false;
    for (;;) {
        bool want = configured() && access(kOff, 0) != 0;
        if (want != held) {
            put(want ? "/sys/power/wake_lock" : "/sys/power/wake_unlock");
            held = want;
        }
        // Wait for an android_usb uevent or 30 s
        for (;;) {
            struct { int fd; short events, revents; } p = {nl, 1 /* POLLIN */, 0};
            if (poll(&p, nl >= 0 ? 1 : 0, 30000) <= 0) break;     // timeout or EINTR, check again
            char b[2048];
            long n = recv(nl, b, sizeof b, 0);
            if (n <= 0 || contains(b, (int)n, "android_usb")) break;   // errors (ENOBUFS too), check again
        }
    }
    return nullptr;
}

__attribute__((constructor)) void init() {
    if (!inService()) return;
    unsigned long t;
    if (pthread_create(&t, nullptr, watch, nullptr) == 0) pthread_detach(t);
}

}  // namespace
