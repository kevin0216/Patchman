// Patchman NW-ZX300 port r40: llusbdac — loads the low-latency USB DAC module once per boot, so
// Sony's USB DAC mode (the USB DAC tile and screen, unchanged) uses llusbdac's path. No interface.
//
//   llusbdac          (no arguments; started by the launcher, setuid root, group system only)
//
// The module (llusbdac-zx300/, GPL-2.0: /system/vendor/patchman/llusbdac.ko) swaps Sony's USB
// Audio Class 2 gadget function "audio_func" for its own; it refuses to load while Sony's is in
// use (USB DAC mode already on), so this helper only loads it at start-up. What it checks first:
//   - already loaded (/proc/modules): nothing to do (a restarted player).
//   - /data/sony-peq/runtime/llusbdac-off exists: not loaded; Sony's own USB DAC stays.
//   - /data/sony-peq/llusbdac.failed exists: an earlier load never finished (the kernel stopped
//     during init_module). Not loaded again; reinstalling Patchman removes the mark.
//   - /data/sony-peq/llusbdac.loading exists: this boot follows such a stop; it becomes .failed.
// If USB DAC mode is on at start-up (Sony brings it back after a restart in it), the module
// refuses (EBUSY): this helper then waits, checking every 5 s, and loads it when the mode ends.
// The .loading mark is written and synced before init_module and removed after it returns, so a
// module that crashes the kernel while loading costs one boot, not a boot loop. Sony's player at
// a HOLD start-up does not run the launcher's helpers: Sony's own USB DAC.
//
// The route (the Direct switch on Sony's USB DAC screen, Patchman's UsbDacPage.qml): "sony" in
// /data/sony-peq/runtime/usb-dac.txt loads the module with route=1 (USB DAC mode through Sony's own
// function and sound processing), anything else with the default, llusbdac's direct path. The
// module's route parameter is then given to the player's group (gid 100, mode 664), so the switch
// changes it at once; the switch also writes the file, for the next start.
//
// Messages go to stdout (the launcher sends them to /data/sony-peq/runtime/llusbdac.log). Root
// writes only in /data/sony-peq (root's, mode 755), never through a link, and changes the owner of
// that one sysfs file.
#include "pstapp.h"

extern "C" {
long syscall(long, ...);
int fsync(int);
int access(const char *, int);
int setgid(unsigned);
int setuid(unsigned);
int chown(const char *, unsigned, unsigned);
int chmod(const char *, unsigned);
int geteuid();
int *__errno_location();
unsigned sleep(unsigned);
char *strerror(int);
char *strstr(const char *, const char *);
}

PM_APP_GLOBALS("llusbdac")
PM_APP_START

using namespace pm;

namespace {

const char *const kModule = "/system/vendor/patchman/llusbdac.ko";
const char *const kOff = "/data/sony-peq/runtime/llusbdac-off";
const char *const kLoading = "/data/sony-peq/llusbdac.loading";
const char *const kFailed = "/data/sony-peq/llusbdac.failed";
const char *const kState = "/data/sony-peq";
const char *const kRouteFile = "/data/sony-peq/runtime/usb-dac.txt";
const char *const kRouteParam = "/sys/module/llusbdac/parameters/route";
const unsigned kPlayerGid = 100;    // the player's user and group ("system")
const int O_EXCL = 0200, O_NOFOLLOW = 0400000, O_DIRECTORY = 040000;
const int F_OK = 0;
const long NR_init_module = 128;    // ARM EABI
const int EEXIST = 17, EBUSY = 16;
const char *const kFunctions = "/sys/class/android_usb/android0/functions";
const int kMaxModule = 512 * 1024;

void say(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vlog(1, fmt, ap);
    va_end(ap);
}

// Reads a small file into buf (NUL-terminated). Returns its length, or -1.
int readFile(const char *path, char *buf, int cap) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    int n = 0;
    while (n < cap - 1) {
        int r = read(fd, buf + n, cap - 1 - n);
        if (r <= 0) break;
        n += r;
    }
    close(fd);
    buf[n] = 0;
    return n;
}

bool loaded() {
    static char mods[16384];
    if (readFile("/proc/modules", mods, sizeof mods) < 0) return false;
    if (strncmp(mods, "llusbdac ", 9) == 0) return true;
    return strstr(mods, "\nllusbdac ") != nullptr;
}

// The Direct switch writes the route parameter as the player's group.
void shareRoute() {
    if (chown(kRouteParam, 0, kPlayerGid) != 0 || chmod(kRouteParam, 0664) != 0)
        say("%s: %s (the Direct switch cannot change the route)", kRouteParam, strerror(*__errno_location()));
}

void syncDir(const char *dir) {
    int fd = open(dir, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd >= 0) {
        fsync(fd);
        close(fd);
    }
}

} // namespace

extern "C" int main(int, char **, char **) {
    if (geteuid() != 0) {
        say("not root (install it setuid root); Sony's USB DAC stays");
        return 1;
    }
    setgid(0);
    setuid(0);
    if (loaded()) {
        shareRoute();
        say("already loaded");
        return 0;
    }
    if (access(kOff, F_OK) == 0) {
        say("%s exists: not loaded, Sony's USB DAC stays", kOff);
        return 0;
    }
    if (access(kFailed, F_OK) == 0) {
        say("an earlier load did not finish (%s): not loaded, Sony's USB DAC stays", kFailed);
        return 0;
    }
    if (access(kLoading, F_OK) == 0) {
        rename(kLoading, kFailed);
        syncDir(kState);
        say("the last load did not finish (the player stopped while loading): not loaded again;"
            " reinstall Patchman to try again");
        return 1;
    }

    // The module, read whole (it is about 30 KB).
    int fd = open(kModule, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        say("%s: %s", kModule, strerror(*__errno_location()));
        return 1;
    }
    static char image[kMaxModule];   // static: no allocator (malloc would bind to libpstcore.so)
    int size = 0;
    while (size < kMaxModule) {
        int r = read(fd, image + size, kMaxModule - size);
        if (r <= 0) break;
        size += r;
    }
    close(fd);
    if (size <= 0 || size >= kMaxModule) {
        say("%s: could not read it", kModule);
        return 1;
    }

    // The saved route (a small regular file in a world-writable folder: no link, no FIFO).
    char saved[16] = {0};
    int rf = open(kRouteFile, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (rf >= 0) {
        read(rf, saved, sizeof saved - 1);
        close(rf);
    }
    const char *params = strncmp(saved, "sony", 4) == 0 ? "route=1" : "";

    for (bool waited = false;; waited = true) {
        // The mark, on the disk before the module runs.
        int mark = open(kLoading, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (mark < 0) {
            say("%s: %s", kLoading, strerror(*__errno_location()));
            return 1;
        }
        write(mark, "loading\n", 8);
        fsync(mark);
        close(mark);
        syncDir(kState);

        long r = syscall(NR_init_module, image, (unsigned long)size, params);
        int err = r ? *__errno_location() : 0;
        unlink(kLoading);
        syncDir(kState);

        if (r == 0) {
            shareRoute();
            say("loaded%s: Sony's USB DAC mode uses %s", waited ? " (USB DAC mode had been on at start-up)" : "",
                params[0] ? "Sony's sound processing (Direct off)" : "llusbdac (Direct on)");
            return 0;
        }
        if (err == EEXIST) {
            shareRoute();
            say("already loaded");
            return 0;
        }
        // EBUSY: USB DAC mode is on (Sony brings it back after a restart in it; the module never
        // takes a function in use). Wait for it to end, then load: Sony's own USB DAC meanwhile.
        if (err != EBUSY) {
            // ENODEV/ENOENT: not the kernel it was built for. Sony's own USB DAC works.
            say("init_module: %s; Sony's USB DAC stays (dmesg has the module's reason)", strerror(err));
            return 1;
        }
        if (!waited)
            say("USB DAC mode is on: Sony's own until it ends, then llusbdac");
        char fn[128];
        do {
            sleep(5);
        } while (readFile(kFunctions, fn, sizeof fn) > 0 && strstr(fn, "audio_func"));
        if (loaded()) {
            shareRoute();
            say("already loaded");
            return 0;
        }
    }
}
