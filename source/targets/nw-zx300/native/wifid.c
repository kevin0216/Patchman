/* wifid: Wi-Fi daemon for the NW-ZX300 (setuid root, one per boot)
 *
 * Derived from Cinder's cinder-home/src/cinder-wifi.c. Required Notice: Copyright (c) 2026 superwilso
 * (https://github.com/superwilso/Cinder), PolyForm Noncommercial 1.0.0 (source/LICENSES).
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/klog.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <netdb.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>

#ifndef DIR_
#define DIR_ "/system/vendor/patchman/wifi"   // test build over ADB: /tmp/wifi
#endif
#ifndef DATA
#define DATA "/data/sony-peq/wifi"
#endif
#define WIFI_CA DIR_ "/cacert.pem"
#include "wifi_conf.h"
static int (*const unused_import_)(char*, char**, char**, char**, char**) __attribute__((unused)) = wifi_import_line;

#define TOP "/tmp/patchman-wifi"
#define UI TOP "/ui"
#define RUN TOP "/run"
#define CTRL RUN "/ctrl"
#define CONF DATA "/wpa.conf"
#define ENABLED DATA "/enabled"
#define STATE UI "/wifi.json"
#define BB "/xbin/busybox"
// One string per path (so argv lists don't look like a missing comma)
#define IW DIR_ "/iw"
#define WPA_SUPPLICANT DIR_ "/wpa_supplicant"
#define DHCP_SH DIR_ "/dhcp.sh"
#define UDHCPC_PID RUN "/udhcpc.pid"
#define WPA_PID RUN "/wpa_supplicant.pid"
#define ENV_RUN "WIFI_RUN=" RUN
#define PLAYER_UID 100   // "system", the player's user
#define PLAYER_GID 100
#ifndef CONTENTS
#define CONTENTS "/contents"   // music partition (debug switch files)
#endif

static char* const ENV[] = { "PATH=/sbin:/bin:/xbin:/system/bin:/system/xbin", "HOME=/", ENV_RUN, NULL };

#define LOG_MAX 262144
static void logf_(const char* fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    time_t t = time(NULL);
    fprintf(stderr, "[wifid %ld] ", (long)t);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
    // Log is in RAM, so start it over when long
    static int lines;
    struct stat sb;
    if (++lines % 64 == 0 && fstat(2, &sb) == 0 && S_ISREG(sb.st_mode) && sb.st_size > LOG_MAX) (void)!ftruncate(2, 0);
}

// Debug mode: /contents/Patchman-debug or Nextman-debug at start
static int g_debug;
#define dlogf_(...) do { if (g_debug) logf_(__VA_ARGS__); } while (0)

static double now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

// =============================================================================================== //
//   Processes

// Child's exit code; if it takes longer than `limit` s, then kill it (reap() collects it later)
static int child_end(pid_t p, const char* what, double limit)
{
    double until = now() + limit;
    int st;
    for (int nap = 1000;; nap = nap < 20000 ? nap * 2 : 20000) {
        pid_t r = waitpid(p, &st, WNOHANG);
        if (r == p) return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
        if (r < 0 && errno != EINTR) return -1;
        if (now() >= until) break;
        usleep(nap);
    }
    logf_("%s: no end after %.0f s; stopped", what, limit);
    kill(p, SIGKILL);
    return -1;
}

static int run(char* const argv[])
{
    pid_t p = fork();
    if (p < 0) return -1;
    if (p == 0) {
        int nul = open("/dev/null", O_RDWR);
        if (nul >= 0) { dup2(nul, 0); dup2(nul, 1); }
        execve(argv[0], argv, ENV);
        _exit(127);
    }
    return child_end(p, argv[0], 20);
}

// Start without waiting (udhcpc may take ~30 s), reaped in tick()
static void spawn(char* const argv[])
{
    pid_t p = fork();
    if (p == 0) {
        int nul = open("/dev/null", O_RDWR);
        if (nul >= 0) { dup2(nul, 0); dup2(nul, 1); }
        execve(argv[0], argv, ENV);
        _exit(127);
    }
}

static int capture(char* const argv[], char* buf, size_t cap)
{
    int fd[2];
    if (pipe(fd) < 0) return -1;
    pid_t p = fork();
    if (p < 0) { close(fd[0]); close(fd[1]); return -1; }
    if (p == 0) {
        dup2(fd[1], 1);
        close(fd[0]);
        close(fd[1]);
        execve(argv[0], argv, ENV);
        _exit(127);
    }
    close(fd[1]);
    size_t n = 0;
    ssize_t r = 1;
    double until = now() + 5;
    while (n + 1 < cap && r > 0) {
        struct pollfd pf = { fd[0], POLLIN, 0 };
        int left = (int)((until - now()) * 1000);
        if (left <= 0 || poll(&pf, 1, left) <= 0) break;
        if ((r = read(fd[0], buf + n, cap - 1 - n)) > 0) n += (size_t)r;
    }
    buf[n] = 0;
    close(fd[0]);
    return child_end(p, argv[0], until - now() > 1 ? until - now() : 1);
}

// =============================================================================================== //
//   Text Helpers

static int field(const char* s, const char* key, char* out, size_t cap)
{
    size_t k = strlen(key);
    for (const char* l = s; l && *l; l = strchr(l, '\n') ? strchr(l, '\n') + 1 : NULL) {
        if (strncmp(l, key, k) == 0 && l[k] == '=') {
            const char* v = l + k + 1;
            size_t n = strcspn(v, "\n");
            if (n >= cap) n = cap - 1;
            memcpy(out, v, n);
            out[n] = 0;
            return 1;
        }
    }
    out[0] = 0;
    return 0;
}

static void hex(const unsigned char* b, size_t n, char* out)
{
    static const char d[] = "0123456789abcdef";
    for (size_t i = 0; i < n; i++) { out[2 * i] = d[b[i] >> 4]; out[2 * i + 1] = d[b[i] & 15]; }
    out[2 * n] = 0;
}

// hex to bytes, -1 unless 1..32 bytes of hex
static int unhex(const char* h, unsigned char* out)
{
    size_t n = strlen(h);
    if (n < 2 || n > 64 || n % 2) return -1;
    for (size_t i = 0; i < n; i += 2) {
        if (!isxdigit((unsigned char)h[i]) || !isxdigit((unsigned char)h[i + 1])) return -1;
        char b[3] = { h[i], h[i + 1], 0 };
        out[i / 2] = (unsigned char)strtoul(b, NULL, 16);
    }
    return (int)(n / 2);
}

static void lower(char* s) { for (; *s; s++) *s = (char)tolower((unsigned char)*s); }

// Undo wpa_supplicant's \xNN SSID escapes
static size_t unescape(const char* s, unsigned char* out, size_t cap)
{
    size_t n = 0;
    while (*s && n < cap) {
        if (s[0] == '\\' && s[1] == 'x' && isxdigit((unsigned char)s[2]) && isxdigit((unsigned char)s[3])) {
            char h[3] = { s[2], s[3], 0 };
            out[n++] = (unsigned char)strtoul(h, NULL, 16);
            s += 4;
        } else if (s[0] == '\\' && (s[1] == '\\' || s[1] == '"')) {
            out[n++] = (unsigned char)s[1];
            s += 2;
        } else {
            out[n++] = (unsigned char)*s++;
        }
    }
    return n;
}

// JSON string from bytes (bad UTF-8 becomes U+FFFD)
static size_t json_str(char* out, size_t cap, const unsigned char* s, size_t n)
{
    size_t o = 0;
#define PUT(c) do { if (o + 1 < cap) out[o++] = (char)(c); } while (0)
    PUT('"');
    for (size_t i = 0; i < n && o + 8 <= cap;) {     // room for the longest character and the end
        unsigned char c = s[i];
        size_t len = c < 0x80 ? 1 : (c & 0xe0) == 0xc0 ? 2 : (c & 0xf0) == 0xe0 ? 3 : (c & 0xf8) == 0xf0 ? 4 : 0;
        int ok = len > 0 && i + len <= n;
        for (size_t k = 1; ok && k < len; k++) ok = (s[i + k] & 0xc0) == 0x80;
        if (ok && len == 2 && c < 0xc2) ok = 0;
        if (!ok) { PUT(0xef); PUT(0xbf); PUT(0xbd); i++; continue; }
        if (len == 1) {
            if (c == '"' || c == '\\') { PUT('\\'); PUT(c); }
            else if (c < 0x20) { char e[8]; snprintf(e, sizeof e, "\\u%04x", c); for (char* p = e; *p; p++) PUT(*p); }
            else PUT(c);
        } else {
            for (size_t k = 0; k < len; k++) PUT(s[i + k]);
        }
        i += len;
    }
    PUT('"');
#undef PUT
    out[o] = 0;
    return o;
}

static int is_saved_any(void);
// Sony's 4 icon levels (stat_sys_wifi_active_signal_level_1..4.png)
static int level_of(int dbm) { return dbm >= -55 ? 4 : dbm >= -66 ? 3 : dbm >= -77 ? 2 : 1; }

// =============================================================================================== //
//   wpa_supplicant Control Socket

static int ctrl(const char* cmd, char* reply, size_t cap)
{
    int s = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (s < 0) return -1;
    struct sockaddr_un me = { .sun_family = AF_UNIX }, to = { .sun_family = AF_UNIX };
    // New path each time, so a late answer isn't taken for the next one's
    static unsigned asked;
    snprintf(me.sun_path, sizeof me.sun_path, RUN "/wifid-%d-%u", (int)getpid(), asked++ % 10000);
    snprintf(to.sun_path, sizeof to.sun_path, CTRL "/wlan0");
    unlink(me.sun_path);
    int rc = -1;
    if (bind(s, (struct sockaddr*)&me, sizeof me) == 0 && connect(s, (struct sockaddr*)&to, sizeof to) == 0
        && send(s, cmd, strlen(cmd), 0) >= 0) {
        struct pollfd p = { s, POLLIN, 0 };
        for (int tries = 0; tries < 8; tries++) {
            if (poll(&p, 1, 4000) <= 0) break;
            ssize_t n = recv(s, reply, cap - 1, 0);
            if (n < 0) break;
            reply[n] = 0;
            if (reply[0] == '<') continue;   // unasked event
            rc = 0;
            break;
        }
    }
    close(s);
    unlink(me.sun_path);
    if (rc) reply[0] = 0;
    return rc;
}

static int supplicant_running(void)
{
    char r[64];
    return ctrl("PING", r, sizeof r) == 0 && strncmp(r, "PONG", 4) == 0;
}

// =============================================================================================== //
//   Debug Mode Events
// Second ATTACHed socket, association events only (never SSID/BSSID)
#define MON RUN "/wifid-mon"
static int g_mon = -1;
static double g_mon_tried;

static void mon_close(void)
{
    if (g_mon < 0) return;
    (void)!send(g_mon, "DETACH", 6, MSG_DONTWAIT);
    close(g_mon);
    g_mon = -1;
    unlink(MON);
}

static void mon_open(void)
{
    if (!g_debug || g_mon >= 0 || now() - g_mon_tried < 10) return;
    g_mon_tried = now();
    int s = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (s < 0) return;
    struct sockaddr_un me = { .sun_family = AF_UNIX }, to = { .sun_family = AF_UNIX };
    snprintf(me.sun_path, sizeof me.sun_path, MON);
    snprintf(to.sun_path, sizeof to.sun_path, CTRL "/wlan0");
    unlink(me.sun_path);
    int ok = 0;
    if (bind(s, (struct sockaddr*)&me, sizeof me) == 0 && connect(s, (struct sockaddr*)&to, sizeof to) == 0
        && send(s, "ATTACH", 6, 0) == 6) {
        struct pollfd p = { s, POLLIN, 0 };
        char r[64];
        for (int tries = 0; tries < 4 && !ok && poll(&p, 1, 1000) > 0; tries++) {
            ssize_t n = recv(s, r, sizeof r - 1, 0);
            if (n < 0) break;
            r[n] = 0;
            ok = strncmp(r, "OK", 2) == 0;
        }
    }
    static int said;
    if (!ok) {
        close(s);
        unlink(MON);
        if (!said) logf_("debug: wpa_supplicant's events are not available");
        said = 1;
        return;
    }
    said = 0;
    g_mon = s;
}

// Log one event if wifi_event_line keeps it
static void mon_event(const char* m)
{
    char line[256];
    if (wifi_event_line(m, line, sizeof line)) logf_("%s", line);
}

static void mon_read(void)
{
    static char m[2048];
    ssize_t n = 0;
    while (g_mon >= 0 && (n = recv(g_mon, m, sizeof m - 1, 0)) > 0) {
        m[n] = 0;
        mon_event(m);
    }
    if (g_mon >= 0 && n < 0 && errno != EAGAIN && errno != EWOULDBLOCK) mon_close();
}

// =============================================================================================== //
//   Radio

static int module_loaded(const char* name)
{
    char line[256];
    size_t k = strlen(name);
    FILE* f = fopen("/proc/modules", "r");
    if (!f) return 0;
    int found = 0;
    while (!found && fgets(line, sizeof line, f)) found = strncmp(line, name, k) == 0 && line[k] == ' ';
    fclose(f);
    return found;
}

static int load_module(const char* name, const char* params)
{
    if (module_loaded(name)) return 0;
    char path[128];
    snprintf(path, sizeof path, DIR_ "/%s.ko", name);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    long r = syscall(SYS_finit_module, fd, params, 0);
    int e = errno;
    close(fd);
    if (r != 0 && e != EEXIST) { logf_("load %s: %s", name, strerror(e)); return -1; }
    return 0;
}

// Only the last-resort repair unloads (retried for 5 s)
static int unload_module(const char* name)
{
    int said = 0;
    for (int i = 0; i < 50 && module_loaded(name); i++) {
        if (syscall(SYS_delete_module, name, O_NONBLOCK) == 0) break;
        int e = errno;
        if (e != EAGAIN && e != EWOULDBLOCK && e != EBUSY) { logf_("unload %s: %s", name, strerror(e)); return -1; }
        if (!said) { logf_("unload %s: %s, retrying", name, strerror(e)); said = 1; }
        usleep(100000);
    }
    if (module_loaded(name)) { logf_("unload %s: still loaded after 5 s", name); return -1; }
    if (said) logf_("unload %s: done", name);
    return 0;
}

// Dump the kernel's last Wi-Fi lines to wifid.log (no lines naming a network)
static void log_kernel(const char* why)
{
    static char kb[65536];
    int n = klogctl(3 /* SYSLOG_ACTION_READ_ALL */, kb, sizeof kb - 1);
    if (n <= 0) return;
    kb[n] = 0;
    const char* keep[12];
    int k = 0;
    for (char* l = kb; l && *l; ) {
        char* nl = strchr(l, '\n');
        if (nl) *nl = 0;
        if ((strstr(l, "wlan") || strstr(l, "WLAN") || strstr(l, "WMT") || strstr(l, "WIFI") || strstr(l, "HifAhb"))
            && !strcasestr(l, "ssid")) {
            if (k == 12) { memmove(keep, keep + 1, sizeof keep[0] * 11); k = 11; }
            keep[k++] = l;
        }
        l = nl ? nl + 1 : NULL;
    }
    logf_("kernel, %s:", why);
    for (int i = 0; i < k; i++) logf_("  %.200s", keep[i]);
}

// MAC: 02: + 5 bytes of MD5(eMMC CID) (as wifi-up.sh)
static void player_mac(char* out, size_t cap)
{
    char buf[256];
    char* const a[] = { BB, "md5sum", "/sys/block/mmcblk0/device/cid", NULL };
    out[0] = 0;
    if (capture(a, buf, sizeof buf) != 0 || strlen(buf) < 10) return;
    for (int i = 0; i < 10; i++) if (!isxdigit((unsigned char)buf[i])) return;
    snprintf(out, cap, "mac=02:%.2s:%.2s:%.2s:%.2s:%.2s", buf, buf + 2, buf + 4, buf + 6, buf + 8);
}

static int write_file(const char* path, const char* s)
{
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    ssize_t n = write(fd, s, strlen(s));
    close(fd);
    return n == (ssize_t)strlen(s) ? 0 : -1;
}

static int iface_set(int up)
{
    int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (s < 0) return -1;
    struct ifreq ifr;
    memset(&ifr, 0, sizeof ifr);
    strcpy(ifr.ifr_name, "wlan0");
    int rc = ioctl(s, SIOCGIFFLAGS, &ifr);
    if (rc == 0) {
        if (up) ifr.ifr_flags |= IFF_UP; else ifr.ifr_flags &= ~IFF_UP;
        rc = ioctl(s, SIOCSIFFLAGS, &ifr);
    }
    close(s);
    return rc;
}

static int wlan0_exists(void) { return access("/sys/class/net/wlan0", F_OK) == 0; }

static int ensure_conf(void)
{
    if (access(CONF, R_OK) == 0) return 0;
    int fd = open(CONF, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd < 0) return -1;
    static const char empty[] = "ctrl_interface=" CTRL "\nupdate_config=0\n";
    ssize_t w = write(fd, empty, sizeof empty - 1);
    close(fd);
    if (w != (ssize_t)(sizeof empty - 1)) { unlink(CONF); return -1; }
    return 0;
}

// DHCP: exactly one client on wlan0, found by cmdline
static double g_dhcp_at;        // client start time
static int g_dhcp_ifindex;      // its wlan0 ifindex (0: none started)

static int wlan0_ifindex(void)
{
    char b[16] = "";
    int fd = open("/sys/class/net/wlan0/ifindex", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, b, sizeof b - 1);
    close(fd);
    return n > 0 ? atoi(b) : 0;
}

// If this process is udhcpc on wlan0
static int is_dhcp(const char* pid)
{
    static const char want[] = BB "\0udhcpc\0-i\0wlan0";   // argv[0..3], NUL-ended
    char path[32], buf[sizeof want];
    snprintf(path, sizeof path, "/proc/%.10s/cmdline", pid);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t r = read(fd, buf, sizeof buf);
    close(fd);
    return r == (ssize_t)sizeof buf && memcmp(buf, want, sizeof buf) == 0;
}

static int dhcp_pids(pid_t* out, int max)
{
    DIR* d = opendir("/proc");
    if (!d) return 0;
    int n = 0;
    struct dirent* e;
    while ((e = readdir(d)) != NULL && n < max) {
        if (!isdigit((unsigned char)e->d_name[0]) || strlen(e->d_name) > 10) continue;
        if (is_dhcp(e->d_name)) out[n++] = (pid_t)atoi(e->d_name);
    }
    closedir(d);
    return n;
}

static void udhcpc_signal(int sig)
{
    pid_t p[8];
    int n = dhcp_pids(p, 8);
    for (int i = 0; i < n; i++) kill(p[i], sig);
}

static void udhcpc_start(void)
{
    static char seen[16];      // client found last time, so /proc isn't searched each tick
    pid_t p[8];
    if (now() - g_dhcp_at < 3) return;       // one starting
    if (seen[0] && is_dhcp(seen)) return;
    seen[0] = 0;
    if (dhcp_pids(p, 8) > 0) { snprintf(seen, sizeof seen, "%d", (int)p[0]); return; }
    char* const a[] = { BB, "udhcpc", "-i", "wlan0", "-b", "-p", UDHCPC_PID, "-t", "8", "-s", DHCP_SH, NULL };  /* NOLINT(bugprone-suspicious-missing-comma): path macros */
    spawn(a);
    g_dhcp_at = now();
    g_dhcp_ifindex = wlan0_ifindex();
}

// Finished children (the time check reports how it went)
static void time_done(int status);
static pid_t g_time_pid;
static void reap(void)
{
    pid_t p;
    int st;
    while ((p = waitpid(-1, &st, WNOHANG)) > 0) if (p == g_time_pid) time_done(st);
}

// Stop every client on wlan0 (SIGKILL after 1 s)
static void udhcpc_stop(void)
{
    pid_t p[8];
    int n = dhcp_pids(p, 8);
    if (n > 1) logf_("dhcp: %d clients were running", n);
    for (int i = 0; i < n; i++) kill(p[i], SIGTERM);
    for (int t = 0; t < 10 && n > 0; t++) {
        usleep(100000);
        reap();
        n = dhcp_pids(p, 8);
    }
    for (int i = 0; i < n; i++) kill(p[i], SIGKILL);
    if (n) logf_("dhcp: %d client(s) needed SIGKILL", n);
    unlink(UDHCPC_PID);
    g_dhcp_at = 0;
    g_dhcp_ifindex = 0;
}

static const char* radio_on(void)
{
    char mac[48];
    if (load_module("compat", "") || load_module("cfg80211", "") || load_module("mtk_wmt_wifi_soc", ""))
        return "Wi-Fi could not start (driver).";
    player_mac(mac, sizeof mac);
    if (load_module("wlan_mt", mac)) return "Wi-Fi could not start (driver).";
    if (write_file("/dev/wmtWifi", "1")) return "Wi-Fi could not start (radio power).";
    for (int i = 0; i < 100 && !wlan0_exists(); i++) usleep(100000);
    if (!wlan0_exists()) { log_kernel("no wlan0 after power on"); return "Wi-Fi could not start (no interface)."; }
    if (iface_set(1)) return "Wi-Fi could not start (interface).";
    if (ensure_conf()) return "Wi-Fi could not start (saved networks).";
    if (!supplicant_running()) {
        unlink(CTRL "/wlan0");
        char* const a[] = { WPA_SUPPLICANT, "-B", "-D", "nl80211", "-i", "wlan0", "-c", CONF, "-P", WPA_PID, NULL };
        if (run(a) != 0) return "Wi-Fi could not start (wpa_supplicant).";
        for (int i = 0; i < 30 && !supplicant_running(); i++) usleep(100000);
    }
    return supplicant_running() ? NULL : "Wi-Fi could not start (wpa_supplicant).";
}

// wpa_supplicant that no longer answers
static void kill_supplicant(void)
{
    char b[32] = "", path[40], cmd[sizeof WPA_SUPPLICANT];
    int fd = open(WPA_PID, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return;
    ssize_t n = read(fd, b, sizeof b - 1);
    close(fd);
    int pid = n > 0 ? atoi(b) : 0;
    if (pid <= 1) return;
    snprintf(path, sizeof path, "/proc/%d/cmdline", pid);
    for (int i = 0; i < 20; i++) {
        if ((fd = open(path, O_RDONLY | O_CLOEXEC)) < 0) return;
        n = read(fd, cmd, sizeof cmd);
        close(fd);
        if (n != (ssize_t)sizeof cmd || memcmp(cmd, WPA_SUPPLICANT, sizeof cmd)) return;    // ended, or another program
        if (i == 0) logf_("wpa_supplicant does not answer; stopped");
        kill(pid, i < 10 ? SIGTERM : SIGKILL);
        usleep(100000);
    }
}

static void radio_off(void)
{
    char r[64];
    mon_close();
    ctrl("TERMINATE", r, sizeof r);
    udhcpc_stop();
    if (wlan0_exists()) iface_set(0);
    if (write_file("/dev/wmtWifi", "0")) logf_("off: radio power-off refused");
    for (int i = 0; i < 100 && wlan0_exists(); i++) usleep(100000);
    if (wlan0_exists()) log_kernel("wlan0 still there 10 s after power off");
    unlink(RUN "/dns");
}

// =============================================================================================== //
//   Saved Networks

static char g_conf[16384], g_kept[16384];

static size_t read_conf(void)
{
    size_t n = 0;
    FILE* f = fopen(CONF, "r");
    if (f) { n = fread(g_conf, 1, sizeof g_conf - 1, f); fclose(f); }
    g_conf[n] = 0;
    return n;
}

static int write_conf(const char* text, size_t n)
{
    const char* tmp = CONF ".tmp";
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return -1;
    int ok = write(fd, text, n) == (ssize_t)n && fsync(fd) == 0;
    close(fd);
    if (!ok || rename(tmp, CONF) != 0) { unlink(tmp); return -1; }
    return 0;
}

// Saved SSIDs (hex) in order, read again only when the file changed
static struct { char hex[32][65]; int n; struct stat sb; } G;

static int saved_count(void)
{
    struct stat sb;
    if (stat(CONF, &sb) != 0) memset(&sb, 0, sizeof sb);
    if (sb.st_ino == G.sb.st_ino && sb.st_size == G.sb.st_size && sb.st_mtim.tv_sec == G.sb.st_mtim.tv_sec
        && sb.st_mtim.tv_nsec == G.sb.st_mtim.tv_nsec)
        return G.n;
    G.sb = sb;
    G.n = 0;
    read_conf();
    for (const char* p = g_conf; G.n < 32 && (p = strstr(p, "\n ssid=")) != NULL; p += 7) {
        const char* v = p + 7;
        char* out = G.hex[G.n];
        if (*v == '"') {
            const char* e = strchr(v + 1, '"');
            if (!e || e - v - 1 > 32 || e - v - 1 < 1) continue;
            hex((const unsigned char*)v + 1, (size_t)(e - v - 1), out);
        } else {
            size_t n = strcspn(v, "\n");
            if (n < 2 || n > 64) continue;
            memcpy(out, v, n);
            out[n] = 0;
            lower(out);
        }
        G.n++;
    }
    memset(g_conf, 0, sizeof g_conf);      // has the passwords
    return G.n;
}

static int is_saved_any(void) { return saved_count() > 0; }

static int is_saved(const char* h)
{
    int n = saved_count();
    for (int i = 0; i < n; i++) if (strcmp(G.hex[i], h) == 0) return 1;
    return 0;
}

// wpa_supplicant network id for SSID bytes, or -1
static int network_id(const unsigned char* ssid, size_t sn)
{
    static char r[8192];
    if (ctrl("LIST_NETWORKS", r, sizeof r)) return -1;
    char* save = NULL;
    for (char* l = strtok_r(r, "\n", &save); l; l = strtok_r(NULL, "\n", &save)) {
        char* tab = strchr(l, '\t');
        if (!tab || !isdigit((unsigned char)l[0])) continue;
        char* name = tab + 1;
        char* end = strchr(name, '\t');
        if (end) *end = 0;
        unsigned char raw[32];
        size_t n = unescape(name, raw, sizeof raw);
        if (n == sn && memcmp(raw, ssid, sn) == 0) return atoi(l);
    }
    return -1;
}

// =============================================================================================== //
//   State

#define MAXNET 30
// sec: class of all APs' mask, flags: strongest AP's (debug log)
struct net { char hex[65]; unsigned char ssid[32]; size_t sn; int signal; char sec[12]; unsigned mask; char flags[96]; };

static struct {
    int enabled;
    char busy[16];          // "on", "off", "scan", "join" (what the player waits for)
    char message[160];
    struct net nets[MAXNET];
    int nnet;
    double scan_at;         // scan asked at, results not read yet
    char join_hex[65];      // join under way
    double join_at;
    int join_handshake;
    int enable_all;         // re-enable other saved networks once the chosen one is up
    char last_bssid[24];
    char lease_net[65];     // network (hex) of udhcpc's lease, "" for none
    int power_saved;        // power save set for this association
    double assoc_at;        // joined at, still no address (0: not waiting)
    int healed;             // "joined, no address" repairs: 1 DHCP, 2 driver
    int restart;            // tick() asks main loop for a driver restart
    int misses;             // PINGs without an answer in a row
    char last_json[16384];
    // During rejoin(), show the last link with "switching"
    double sw_until, sw_started;
    struct { unsigned char ssid[32]; size_t sn; int signal, freq; char ip[40]; } link;
    int link_ok;
    // DISCONNECTED since idle_at (0: not), re-join after kick_wait s (kick_tick)
    double idle_at;
    int kick_wait, kicks;
} S;

// Resting state (see Resting)
static struct {
    double since;              // rest conditions held since (0: not)
    int resting;               // wpa_supplicant told DISCONNECT by wifid
    time_t rest_at;            // rest start, wall clock (monotonic clock stops while asleep)
    double wake_at;            // screen came on, RECONNECT at this time (0: not yet)
    double looked_at;          // last full look while resting
    int renew;                 // back from a rest, renew the address once joined
} W;

static int g_held;             // Bluetooth receiver on, Wi-Fi off meanwhile (see Bluetooth Receiver)

#define MSG_NO_ADDRESS "Connected, but the network gave no address."

static void set_message(const char* m) { snprintf(S.message, sizeof S.message, "%s", m ? m : ""); }

static void save_enabled(int on)
{
    S.enabled = on;
    if (on) {
        int fd = open(ENABLED, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
        if (fd >= 0) { (void)!write(fd, "1\n", 2); close(fd); }
    } else {
        unlink(ENABLED);
    }
}

static void write_state(const char* st, const char* wpa_state, const unsigned char* ssid, size_t sn,
                        int signal, int freq, const char* ip, int switching)
{
    static char j[16384], s1[200], s2[200];
    char cur[65] = "";
    if (sn) hex(ssid, sn, cur);
    size_t o = 0;
#define J(...) do { int w_ = snprintf(j + o, sizeof j - o, __VA_ARGS__); if (w_ > 0) o = o + (size_t)w_ < sizeof j ? o + (size_t)w_ : sizeof j - 1; } while (0)
    json_str(s1, sizeof s1, ssid, sn);
    json_str(s2, sizeof s2, (const unsigned char*)S.message, strlen(S.message));
    J("{\"installed\":true,\"enabled\":%s,\"state\":\"%s\",\"wpa\":\"%s\",\"busy\":\"%s\",\"message\":%s,"
      "\"ssid\":%s,\"hex\":\"%s\",\"signal\":%d,\"level\":%d,\"freq\":%d,\"switching\":%s,\"ip\":\"%s\",\"scanning\":%s,\"resting\":%s,\"receiver\":%s,\"networks\":[",
      S.enabled ? "true" : "false", st, wpa_state, S.busy, s2, s1, cur, signal, sn ? level_of(signal) : 0, sn ? freq : 0, switching ? "true" : "false", ip,
      S.scan_at > 0 ? "true" : "false", W.resting ? "true" : "false", g_held ? "true" : "false");
    // Scanned networks
    for (int i = 0; i < S.nnet; i++) {
        json_str(s1, sizeof s1, S.nets[i].ssid, S.nets[i].sn);
        J("%s{\"ssid\":%s,\"hex\":\"%s\",\"signal\":%d,\"level\":%d,\"security\":\"%s\",\"saved\":%s,\"current\":%s}",
          i ? "," : "", s1, S.nets[i].hex, S.nets[i].signal, level_of(S.nets[i].signal), S.nets[i].sec,
          is_saved(S.nets[i].hex) ? "true" : "false", strcmp(S.nets[i].hex, cur) == 0 && !strcmp(st, "connected") ? "true" : "false");
    }
    // Saved networks
    J("],\"saved\":[");
    int n = saved_count();
    for (int i = 0; i < n; i++) {
        unsigned char raw[32];
        int rn = unhex(G.hex[i], raw);
        json_str(s1, sizeof s1, raw, rn > 0 ? (size_t)rn : 0);
        J("%s{\"ssid\":%s,\"hex\":\"%s\"}", i ? "," : "", s1, G.hex[i]);
    }
    J("]}\n");
#undef J
    // Atomic write, only when changed
    if (strcmp(j, S.last_json) == 0) return;
    const char* tmp = UI "/.wifi.json.tmp";
    unlink(tmp);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (fd < 0) return;
    int ok = write(fd, j, o) == (ssize_t)o;
    fchmod(fd, 0644);
    close(fd);
    if (ok && rename(tmp, STATE) == 0) memcpy(S.last_json, j, o + 1);
    else unlink(tmp);
}

static void read_scan(void)
{
    static char r[16384];
    if (ctrl("SCAN_RESULTS", r, sizeof r)) return;
    S.nnet = 0;
    char* save = NULL;
    for (char* l = strtok_r(r, "\n", &save); l; l = strtok_r(NULL, "\n", &save)) {
        char* f[5] = { 0 };
        int k = 0;
        for (char* p = l; k < 5; k++) {
            f[k] = p;
            char* t = k < 4 ? strchr(p, '\t') : NULL;
            if (!t) break;
            *t = 0;
            p = t + 1;
        }
        if (k < 4 || !f[4] || !strchr(f[0], ':')) continue;   // header line
        struct net n;
        memset(&n, 0, sizeof n);
        n.sn = unescape(f[4], n.ssid, sizeof n.ssid);
        if (n.sn == 0 || n.ssid[0] == 0) continue;                    // hidden network
        if (n.sn >= 13 && memcmp(n.ssid, "NVRAM WARNING", 13) == 0) continue;
        hex(n.ssid, n.sn, n.hex);
        n.signal = atoi(f[2]);
        n.mask = wifi_flags_mask(f[3]);
        snprintf(n.flags, sizeof n.flags, "%s", f[3]);
        int dup = -1;
        for (int i = 0; i < S.nnet; i++) if (strcmp(S.nets[i].hex, n.hex) == 0) dup = i;
        if (dup >= 0) {
            struct net* d = &S.nets[dup];
            d->mask |= n.mask;                // joinable if any AP is
            if (n.signal > d->signal) { d->signal = n.signal; memcpy(d->flags, n.flags, sizeof d->flags); }
            continue;
        }
        if (S.nnet < MAXNET) S.nets[S.nnet++] = n;
    }
    for (int i = 0; i < S.nnet; i++) snprintf(S.nets[i].sec, sizeof S.nets[i].sec, "%s", wifi_sec_class(S.nets[i].mask));
    for (int i = 1; i < S.nnet; i++)          // strongest first
        for (int k = i; k > 0 && S.nets[k].signal > S.nets[k - 1].signal; k--) {
            struct net t = S.nets[k]; S.nets[k] = S.nets[k - 1]; S.nets[k - 1] = t;
        }
}

// Network h (lower-case hex) in the last scan, or NULL
static const struct net* scanned(const char* h)
{
    for (int i = 0; i < S.nnet; i++) if (strcmp(S.nets[i].hex, h) == 0) return &S.nets[i];
    return NULL;
}

// Refusal for network h from the last scan, or NULL (fine or not in it)
static const char* refusal(const char* h, int saved, const char* what)
{
    const struct net* n = scanned(h);
    const char* why = n ? wifi_sec_refusal(n->sec, saved) : NULL;
    if (n) dlogf_("%s: the network offers %s (%s)%s", what, n->flags, n->sec, why ? ": refused, the driver cannot join it" : "");
    else dlogf_("%s: the network is not in the last scan", what);
    return why;
}

// =============================================================================================== //
//   5 GHz While Bluetooth Plays
// Pin the strongest 5 GHz AP while Bluetooth plays (memory only)
static struct {
    int on;                 // Bluetooth is the audio output (NetHome)
    char pin[24];           // pinned 5 GHz AP (empty: none)
    int id;                 // network it was pinned for
    double scan_at, tried_at, lost_at, hold_until, pinned_at, noip_at;
    int weak;
    int joined;             // pinned AP joined (first join may take 30 s)
    int fails;              // failed pins since Bluetooth came (2: stop)
    char failed[4][24];     // their APs, not pinned again
} B;

// Never REASSOCIATE from a live link: disconnect, then reconnect
static void rejoin(const char* fresh, int hide_s)
{
    char r[64], st[512], w[40], c[48];
    if (fresh && fresh[0] && ctrl("SCAN", r, sizeof r) == 0) {
        snprintf(c, sizeof c, "BSS %s", fresh);
        for (int i = 0; i < 30; i++) {
            usleep(200000);
            if (ctrl(c, st, sizeof st) == 0 && field(st, "age", w, sizeof w) && atoi(w) <= 1 && i >= 2) break;
        }
    }
    S.sw_until = now() + hide_s;       // 35 s to 5 GHz (first join may take 30), 15 s back
    S.sw_started = now();
    ctrl("DISCONNECT", r, sizeof r);
    for (int i = 0; i < 25; i++) {
        usleep(100000);
        if (ctrl("STATUS", st, sizeof st) == 0 && field(st, "wpa_state", w, sizeof w) && !strcmp(w, "DISCONNECTED")) break;
    }
    usleep(100000);                    // let the driver's disconnect report go first
    ctrl("RECONNECT", r, sizeof r);
}

static void bt_unpin(const char* why, int rejoin_now)
{
    char c[64], r[32];
    if (!B.pin[0]) return;
    snprintf(c, sizeof c, "SET_NETWORK %d bssid any", B.id);
    ctrl(c, r, sizeof r);
    // A failed join leaves it temporarily disabled, so enable it again
    snprintf(c, sizeof c, "ENABLE_NETWORK %d", B.id);
    ctrl(c, r, sizeof r);
    // If Bluetooth goes with a working 5 GHz link, then it stays
    if (rejoin_now) rejoin(B.pin, 15);
    B.pin[0] = 0;
    logf_("bluetooth: 5 GHz pin off (%s)", why);
}

static void bt_give_up(const char* why)
{
    if (B.pin[0] && B.fails < 4) snprintf(B.failed[B.fails], sizeof B.failed[0], "%s", B.pin);
    B.fails++;
    bt_unpin(why, 1);
    B.hold_until = now() + 300;
    if (B.fails == 2) logf_("bluetooth: 5 GHz failed twice; not tried again until Bluetooth connects again");
}
static int bt_failed(const char* bssid)
{
    for (int i = 0; i < B.fails && i < 4; i++) if (!strcasecmp(B.failed[i], bssid)) return 1;
    return 0;
}

static int roam_busy(void);            // roaming scan, move or check under way

static void bt_tick(const char* st, int completed, int signal, int has_ip)
{
    char v[200];
    int freq = field(st, "freq", v, sizeof v) ? atoi(v) : 0;
    int id = field(st, "id", v, sizeof v) ? atoi(v) : -1;
    if (!B.on) { bt_unpin("Bluetooth off", !completed); B.scan_at = 0; return; }
    // Watch the pinned link
    if (B.pin[0]) {
        if (completed) {
            B.lost_at = 0;
            char bssid[24];
            field(st, "bssid", bssid, sizeof bssid);
            if (strcasecmp(bssid, B.pin) != 0) {
                if (now() - B.pinned_at > 30) bt_give_up("did not take");
                return;
            }
            B.joined = 1;
            if (!has_ip) { if (B.noip_at == 0) B.noip_at = now(); else if (now() - B.noip_at > 20) { bt_give_up("no address"); return; } }
            else B.noip_at = 0;
            if (signal <= -88) { if (++B.weak >= 3) bt_give_up("too weak"); }
            else B.weak = 0;
        } else if (B.lost_at == 0) B.lost_at = now();
        // First join gets 30 s with Bluetooth streaming
        else if (now() - B.lost_at > (B.joined ? 15 : 30)) bt_give_up("lost");
        return;
    }
    if (!completed || id < 0 || freq >= 4900 || now() < B.hold_until || B.fails >= 2 || roam_busy()) return;
    // On 2.4 GHz, scan first (5 GHz APs often missing), then pick the best
    if (B.scan_at == 0) {
        char r[32];
        if (now() - B.tried_at < 60) return;
        B.tried_at = now();
        if (ctrl("SCAN", r, sizeof r) == 0) B.scan_at = now();
        return;
    }
    if (now() - B.scan_at < 4) return;
    B.scan_at = 0;
    char ssid[200];
    if (!field(st, "ssid", ssid, sizeof ssid)) return;
    static char r[16384];
    if (ctrl("SCAN_RESULTS", r, sizeof r)) return;
    char best[24] = "";
    int best_sig = -1000, best_freq = 0;
    char* save = NULL;
    for (char* l = strtok_r(r, "\n", &save); l; l = strtok_r(NULL, "\n", &save)) {
        char* f[5] = { 0 };
        int k = 0;
        for (char* q = l; k < 5; k++) {
            f[k] = q;
            char* t = k < 4 ? strchr(q, '\t') : NULL;
            if (!t) break;
            *t = 0;
            q = t + 1;
        }
        if (k < 4 || !f[4] || !strchr(f[0], ':')) continue;
        int fr = atoi(f[1]), sg = atoi(f[2]);
        if (fr < 4900 || strcmp(f[4], ssid) != 0 || sg <= best_sig || bt_failed(f[0])) continue;
        snprintf(best, sizeof best, "%s", f[0]);
        best_sig = sg;
        best_freq = fr;
    }
    if (!best[0] || best_sig < -82) {
        logf_("bluetooth: no usable 5 GHz access point of this network (best %d dBm)", best[0] ? best_sig : 0);
        return;
    }
    char c[64], rr[32];
    snprintf(c, sizeof c, "SET_NETWORK %d bssid %s", id, best);
    if (ctrl(c, rr, sizeof rr) || strncmp(rr, "OK", 2)) return;
    rejoin(best, 35);
    snprintf(B.pin, sizeof B.pin, "%s", best);
    B.joined = 0;
    B.id = id;
    B.lost_at = 0;
    B.noip_at = 0;
    B.weak = 0;
    B.pinned_at = now();
    logf_("bluetooth: to 5 GHz (%d MHz, %d dBm)", best_freq, best_sig);
}

// =============================================================================================== //
//   Roaming
// At WIFI_ROAM_WEAK or weaker, scan and move to a stronger AP
#define ROAM_JOIN_S 20
#define ROAM_RENEW_S 30
#define ROAM_SKIP_S 1800
static struct {
    double scan_at;          // roaming scan asked at (0: none)
    double next_scan;        // next scan not before
    double last_scan;        // last scan asked at
    int interval;            // s between scans while weak (0: not weak)
    int scanned_sig;         // link signal at the last scan
    char target[24];         // moving to this AP (empty: not moving)
    int id, back;            // pinned network, move back to the AP left
    double moved_at;
    char from[24];           // AP left
    char check[24];          // joined, waiting for udhcpc's renewal over it
    double check_at;
    struct timespec dns0;    // RUN/dns mtime before the move (dhcp.sh rewrites it per lease)
    char skip[4][24];        // APs not tried until skip_until
    double skip_until[4];
} R;

static int roam_busy(void) { return R.scan_at > 0 || R.target[0] || R.check[0]; }

static void dns_time(struct timespec* t)
{
    struct stat sb;
    if (stat(RUN "/dns", &sb) == 0) *t = sb.st_mtim;
    else t->tv_sec = t->tv_nsec = 0;
}

static void roam_skip(const char* bssid)
{
    int k = 0;
    for (int i = 1; i < 4; i++) if (R.skip_until[i] < R.skip_until[k]) k = i;   // free slot or the oldest
    snprintf(R.skip[k], sizeof R.skip[k], "%s", bssid);
    R.skip_until[k] = now() + ROAM_SKIP_S;
}

// Pin `to` for network id and move there (from: AP to go back to)
static void roam_move(int id, const char* to, const char* from, int back)
{
    char c[64], r[32];
    snprintf(c, sizeof c, "SET_NETWORK %d bssid %s", id, to);
    if (ctrl(c, r, sizeof r) || strncmp(r, "OK", 2)) return;
    snprintf(R.target, sizeof R.target, "%s", to);
    snprintf(R.from, sizeof R.from, "%s", back ? "" : from);
    R.id = id;
    R.back = back;
    dns_time(&R.dns0);
    rejoin(to, 15);
    R.moved_at = now();
}

// Drop the pin (memory only, the link stays)
static void roam_unpin(void)
{
    char c[64], r[32];
    snprintf(c, sizeof c, "SET_NETWORK %d bssid any", R.id);
    ctrl(c, r, sizeof r);
    snprintf(c, sizeof c, "ENABLE_NETWORK %d", R.id);   // failed join leaves it temporarily disabled
    ctrl(c, r, sizeof r);
}

// Drop ssid's APs this scan missed (BSS age > 10 s)
static void roam_fresh(const char* r, const char* ssid, const char* cur, char* out, size_t cap)
{
    size_t o = 0;
    out[0] = 0;
    for (const char* l = r; *l; ) {
        const char* e = strchr(l, '\n');
        size_t n = e ? (size_t)(e - l) + 1 : strlen(l);
        const char* t1 = memchr(l, '\t', n);
        const char* name = l;
        for (int k = 0; k < 4 && name; k++) { name = memchr(name, '\t', n - (size_t)(name - l)); if (name) name++; }
        int keep = 1;
        if (t1 && name && (size_t)(t1 - l) < 24 && n - (size_t)(name - l) == strlen(ssid) + (e != NULL)
            && !strncmp(name, ssid, strlen(ssid)) && (strlen(cur) != (size_t)(t1 - l) || strncasecmp(l, cur, (size_t)(t1 - l)))) {
            char c[48], b[1024], age[16];
            snprintf(c, sizeof c, "BSS %.*s", (int)(t1 - l), l);
            keep = ctrl(c, b, sizeof b) == 0 && field(b, "age", age, sizeof age) && atoi(age) <= 10;
        }
        if (keep && o + n < cap) { memcpy(out + o, l, n); o += n; out[o] = 0; }
        l += n;
    }
}

// Stop roaming work (page command or wpa_supplicant gone)
static void roam_cancel(void)
{
    if (R.target[0] && supplicant_running()) roam_unpin();
    R.target[0] = R.check[0] = R.from[0] = 0;
    R.scan_at = 0;
}

static void roam_tick(const char* st, int completed, int signal, int has_ip)
{
    char v[200], bssid[24] = "", r[32];
    int id = field(st, "id", v, sizeof v) ? atoi(v) : -1;
    int freq = field(st, "freq", v, sizeof v) ? atoi(v) : 0;
    field(st, "bssid", bssid, sizeof bssid);
    if (R.target[0]) {                                   // moving
        if (completed && !strcasecmp(bssid, R.target)) {
            roam_unpin();
            logf_("roam: %s joined (%d MHz, %.1f s)", R.back ? "the access point left before" : "the stronger access point",
                  freq, now() - R.moved_at);
            if (!R.back) { snprintf(R.check, sizeof R.check, "%s", R.target); R.check_at = now(); }
            R.target[0] = 0;
            R.next_scan = now() + 60;
        } else if (now() - R.moved_at > ROAM_JOIN_S) {
            if (!R.back) roam_skip(R.target);
            roam_unpin();
            R.target[0] = 0;
            R.next_scan = now() + 60;
            logf_("roam: not joined in %d s; the driver chooses again", ROAM_JOIN_S);
            if (!completed) rejoin(NULL, 15);
        }
        return;
    }
    if (R.check[0]) {                                    // joined, check traffic
        struct timespec t;
        dns_time(&t);
        if (!completed || strcasecmp(bssid, R.check)) R.check[0] = 0;              // link changed meanwhile
        else if (t.tv_sec > R.dns0.tv_sec || (t.tv_sec == R.dns0.tv_sec && t.tv_nsec > R.dns0.tv_nsec)) {
            R.check[0] = 0;
            dlogf_("roam: the address was renewed over the new access point");
        } else if (now() - R.check_at > ROAM_RENEW_S) {
            roam_skip(R.check);
            R.check[0] = 0;
            logf_("roam: the address was not renewed over the new access point in %d s; %s", ROAM_RENEW_S,
                  R.from[0] ? "back to the one before" : "it is kept");
            if (R.from[0] && id >= 0) roam_move(id, R.from, NULL, 1);
        }
        return;
    }
    if (!completed || !has_ip || id < 0 || S.join_hex[0] || S.busy[0] || S.scan_at > 0 || S.sw_until > 0
        || B.pin[0] || B.scan_at > 0) {
        R.scan_at = 0;
        return;
    }
    if (signal > WIFI_ROAM_WEAK) {                       // good enough, no scans
        R.scan_at = 0;
        if (signal > WIFI_ROAM_WEAK + 5) R.interval = 0; // clearly good, next weak spell starts afresh
        return;
    }
    // If a new weak spell or 6 dB weaker than last scan, then scan soon
    if (!R.interval || (signal <= R.scanned_sig - 6 && R.next_scan > R.last_scan + 30)) {
        R.interval = 30;
        R.next_scan = R.last_scan + 30;
    }
    // Ask for a scan
    if (R.scan_at == 0) {
        if (now() < R.next_scan) return;
        R.scanned_sig = signal;
        R.last_scan = now();
        if (ctrl("SCAN", r, sizeof r) == 0 && !strncmp(r, "OK", 2)) R.scan_at = now();
        else R.next_scan = now() + 10;
        return;
    }
    // Read the results and pick
    if (now() - R.scan_at < 4) return;
    R.scan_at = 0;
    char ssid[200], km[48], skip[4][24];
    int ns = 0;
    if (!field(st, "ssid", ssid, sizeof ssid) || !field(st, "key_mgmt", km, sizeof km)) return;
    for (int i = 0; i < 4; i++) if (R.skip_until[i] > now()) memcpy(skip[ns++], R.skip[i], sizeof skip[0]);
    static char sr[16384], fr[16384];
    if (ctrl("SCAN_RESULTS", sr, sizeof sr)) return;
    roam_fresh(sr, ssid, bssid, fr, sizeof fr);
    struct wifi_roam_pick p;
    if (!wifi_roam_choose(fr, ssid, bssid, km, signal, B.on && freq >= 4900 ? 4900 : 0, (const char (*)[24])skip, ns, &p)) {
        R.next_scan = R.last_scan + R.interval;
        dlogf_("roam: nothing %d dB stronger than here (%d dBm; %d other access point(s) of the network heard); next look in %d s",
               wifi_roam_margin(p.cur), p.cur, p.others, R.interval);
        R.interval = R.interval < 150 ? R.interval * 2 : 300;
        return;
    }
    logf_("roam: to a stronger access point of the network (%d MHz, %d dBm; here %d dBm)", p.freq, p.signal, p.cur);
    R.interval = 30;
    roam_move(id, p.bssid, bssid, 0);
}

// =============================================================================================== //
//   Join Again
// If DISCONNECTED for KICK_FIRST_S with saved networks, then REASSOCIATE
#define KICK_FIRST_S 15
#define KICK_MAX_S 300

static void kick_reset(void)
{
    S.idle_at = 0;
    S.kick_wait = KICK_FIRST_S;
    S.kicks = 0;
}

static int seek_paused(void);          // (Searching, below)

static void kick_tick(const char* wpa)
{
    char st[512], w[40], r[32];
    if (!strcmp(wpa, "COMPLETED")) { kick_reset(); return; }
    if (strcmp(wpa, "DISCONNECTED") || !S.enabled || S.join_hex[0] || S.busy[0] || S.scan_at > 0 || S.sw_until > 0
        || roam_busy() || B.pin[0] || B.scan_at > 0 || !is_saved_any() || seek_paused()) {     // paused
        S.idle_at = 0;
        return;
    }
    if (!S.kick_wait) S.kick_wait = KICK_FIRST_S;
    if (S.idle_at == 0) { S.idle_at = now(); return; }
    if (now() - S.idle_at < S.kick_wait) return;
    if (ctrl("STATUS", st, sizeof st) || !field(st, "wpa_state", w, sizeof w) || strcmp(w, "DISCONNECTED")) {
        S.idle_at = 0;
        return;
    }
    S.kicks++;
    logf_("join again: wpa_supplicant stopped trying (DISCONNECTED for %.0f s); REASSOCIATE (%d)", now() - S.idle_at,
          S.kicks);
    ctrl("REASSOCIATE", r, sizeof r);
    S.idle_at = now();
    S.kick_wait = S.kick_wait * 2 < KICK_MAX_S ? S.kick_wait * 2 : KICK_MAX_S;
}

// =============================================================================================== //
//   Searching
// Never scan every ~7 s away from saved networks (hangs the Walkman)
#ifndef BACKLIGHT
#define BACKLIGHT "/sys/class/leds/lcd-backlight/brightness"
#endif
#ifndef NETSTATE
#define NETSTATE "/tmp/patchman-net/state.json"
#endif
#ifndef SEEK_FAST_S
#define SEEK_FAST_S 40
#endif
#ifndef SEEK_GROW
#define SEEK_GROW 4
#endif
#define SEEK_BASE_S 5          // wpa_supplicant's own
#define SEEK_SLOW_S 10
#define SEEK_SCREEN_S 30
#define SEEK_NEEDED_S 300
#define SEEK_PAUSE_S 3600
#define SEEK_WAKE_S 3

static struct {
    double since;              // searching since (0: not)
    int sent;                  // interval wpa_supplicant has
    int screen, needed;        // at the last search tick
    double rescan_at;          // scan due at (0: none)
} Q = { 0, SEEK_BASE_S, 1, 0, 0 };

static void seek_reset(void)   // new wpa_supplicant, own interval
{
    Q.since = 0;
    Q.sent = SEEK_BASE_S;
    Q.rescan_at = 0;
}

// backlight > 0 (unreadable counts as on)
static int screen_on(void)
{
    char b[16];
    int fd = open(BACKLIGHT, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 1;
    ssize_t n = read(fd, b, sizeof b - 1);
    close(fd);
    if (n <= 0) return 1;
    b[n] = 0;
    return atoi(b) > 0;
}

// netplayd needs the network (owns output and plays, or downloads wait)
static int net_needed(void)
{
    static char j[16384];
    int fd = open(NETSTATE, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, j, sizeof j - 1);
    close(fd);
    if (n <= 0) return 0;
    j[n] = 0;
    if (strstr(j, "\"owner\":\"net\"") && (strstr(j, "\"st\":\"playing\"") || strstr(j, "\"st\":\"loading\""))) return 1;
    const char* d = strstr(j, "\"dl\":{");
    const char* e = d ? strchr(d, '}') : NULL;
    const char* k = d ? strstr(d, "\"n\":") : NULL;
    return k && e && k < e && atoi(k + 4) > 0;
}

static void seek_set(int s)
{
    char cmd[32], r[32];
    if (s == Q.sent) return;
    snprintf(cmd, sizeof cmd, "SCAN_INTERVAL %d", s);
    if (ctrl(cmd, r, sizeof r) || strncmp(r, "OK", 2)) return;
    if (s == SEEK_PAUSE_S) logf_("search: no saved network in range; scans paused while the screen is off and nothing needs the network");
    else if (Q.sent == SEEK_PAUSE_S) logf_("search: scans again (%s)", Q.screen ? "the screen is on" : "the network player needs the network");
    else dlogf_("search: a scan every %d s", s);
    Q.sent = s;
}

static int seek_paused(void) { return Q.since > 0 && Q.sent == SEEK_PAUSE_S; }

// Once a tick while wpa_supplicant runs, returns ms to its own scan (0: none)
static int seek_tick(const char* wpa)
{
    double t = now();
    if (!strcmp(wpa, "COMPLETED") || !S.enabled || !is_saved_any() || S.join_hex[0] || S.busy[0] || S.scan_at > 0) {
        Q.since = 0;
        Q.rescan_at = 0;
        seek_set(SEEK_BASE_S);
        return 0;
    }
    int scr = screen_on(), need = net_needed();
    if (Q.since == 0) {
        Q.since = t;
    } else if (((scr && !Q.screen) || (need && !Q.needed)) && Q.sent > SEEK_SLOW_S) {
        Q.since = t - SEEK_FAST_S;     // 10 s, growing again
        Q.rescan_at = t + (scr && !Q.screen ? SEEK_WAKE_S : 0);
    }
    Q.screen = scr;
    Q.needed = need;
    double searched = t - Q.since;
    int want = SEEK_BASE_S;
    if (searched >= SEEK_FAST_S) {
        int cap = scr ? SEEK_SCREEN_S : need ? SEEK_NEEDED_S : SEEK_PAUSE_S;
        want = SEEK_SLOW_S;
        while (want * 2 <= searched / SEEK_GROW && want < cap) want *= 2;
        if (want > cap || cap == SEEK_PAUSE_S) want = cap;
    }
    seek_set(want);
    if (Q.rescan_at > 0 && t >= Q.rescan_at) {
        char r[32];
        Q.rescan_at = 0;
        ctrl("SCAN", r, sizeof r);
        dlogf_("search: a scan now (%s)", scr ? "the screen came on" : "the network player needs the network");
    }
    return Q.rescan_at > 0 ? (int)((Q.rescan_at - t) * 1000) + 50 : 0;
}

// =============================================================================================== //
//   Resting
#ifndef REST_AFTER_S
#define REST_AFTER_S 30
#endif
#define REST_TICK_MS 2000
#ifndef POWER_USB
#define POWER_USB "/sys/class/power_supply/usb/online"
#endif
#ifndef POWER_DC                       // Walkman's supplies: battery, dc, usb
#define POWER_DC "/sys/class/power_supply/dc/online"
#endif

// If a supply's online file reads 1, then it's connected
static int online(const char* path)
{
    char b[8];
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, b, sizeof b - 1);
    close(fd);
    return n > 0 && b[0] == '1';
}

static void rest_end(const char* why, int reconnect)
{
    char r[32];
    if (!W.resting) return;
    W.resting = 0;
    W.wake_at = 0;
    W.since = 0;
    W.renew = 1;
    if (reconnect) ctrl("RECONNECT", r, sizeof r);
    logf_("rest: back (%s) after %ld min", why, (long)((time(NULL) - W.rest_at + 30) / 60));
}

// Resting and nothing asks for the network: wpa_supplicant is looked at only now and then
#ifndef REST_LOOK_S
#define REST_LOOK_S 30
#endif
static int rest_quiet(void)
{
    if (!W.resting || !S.enabled || S.busy[0] || W.wake_at > 0 || now() - W.looked_at >= REST_LOOK_S) return 0;
    return !screen_on() && !net_needed() && !online(POWER_USB) && !online(POWER_DC);
}

// Rest check per tick, 1 while resting
static int rest_tick(const char* wpa)
{
    double t = now();
    int scr = screen_on(), need = net_needed(), power = online(POWER_USB) || online(POWER_DC);
    char r[32];
    if (W.resting) {
        W.looked_at = t;
        if (need) { rest_end("the network player needs the network", 1); return 0; }
        if (power) { rest_end("USB or a charger connected", 1); return 0; }
        if (scr) {
            if (W.wake_at == 0) W.wake_at = t + SEEK_WAKE_S;
            if (t >= W.wake_at) { rest_end("the screen is on", 1); return 0; }
            return 1;
        }
        W.wake_at = 0;                 // off again before the join was due
        if (strcmp(wpa, "DISCONNECTED") && strcmp(wpa, "INACTIVE")) {
            ctrl("DISCONNECT", r, sizeof r);
            dlogf_("rest: wpa_supplicant was joining again (%s); DISCONNECT", wpa);
        }
        return 1;
    }
    int busy = S.join_hex[0] || S.busy[0] || S.scan_at > 0 || S.sw_until > 0 || roam_busy() || B.scan_at > 0;
    if (scr || need || power || busy || !S.enabled || !is_saved_any() || (Q.since > 0 && t - Q.since >= SEEK_FAST_S)) {
        W.since = 0;
        return 0;
    }
    if (W.since == 0) { W.since = t; return 0; }
    if (t - W.since < REST_AFTER_S) return 0;
    if (ctrl("DISCONNECT", r, sizeof r) || strncmp(r, "OK", 2)) { W.since = t; return 0; }
    roam_cancel();
    kick_reset();
    Q.since = 0;                       // search after the rest starts afresh
    Q.rescan_at = 0;
    W.resting = 1;
    W.rest_at = time(NULL);
    W.wake_at = 0;
    logf_("rest: %d s with the screen off and nothing needing the network; Wi-Fi leaves the network so the Walkman can sleep",
          REST_AFTER_S);
    return 1;
}

static int g_on;                       // wpa_supplicant ran at the last tick (debug events)
static int g_started;                  // past the start
static struct { int tries; double at, up_at; } V;       // revive(): starts tried, next one, last good one

// Link's signal in dBm, read again when due (each reading starts a program)
#define SIGNAL_LIT_S 5
#define SIGNAL_DARK_S 15
static int link_signal(const char* bssid)
{
    static struct { char bssid[24]; int dbm; double at; } last;
    int moving = B.pin[0] || roam_busy() || strcmp(bssid, last.bssid) != 0;
    if (!moving && last.at > 0 && now() - last.at < (screen_on() ? SIGNAL_LIT_S : SIGNAL_DARK_S)) return last.dbm;
    char sp[512], v[40];
    int dbm = 0;
    if (ctrl("SIGNAL_POLL", sp, sizeof sp) == 0 && field(sp, "RSSI", v, sizeof v)) dbm = atoi(v);
    if (dbm <= -1000 || dbm >= 0) {
        // MediaTek driver gives -9999 to SIGNAL_POLL, so ask iw
        char* const a[] = { IW, "dev", "wlan0", "link", NULL };  /* NOLINT(bugprone-suspicious-missing-comma): IW is one path */
        const char* sg;
        dbm = 0;
        if (capture(a, sp, sizeof sp) == 0 && (sg = strstr(sp, "signal: ")) != NULL) dbm = atoi(sg + 8);
        if (dbm >= 0) dbm = -90;
    }
    snprintf(last.bssid, sizeof last.bssid, "%s", bssid);
    last.dbm = dbm;
    last.at = now();
    return dbm;
}

// ================================================================================================= //
//   Network Time

// Android's alarm device sets the clock and the RTC together (32-bit timespec on this kernel)
struct alarm_ts { int32_t tv_sec, tv_nsec; };
#define ANDROID_ALARM_SET_RTC _IOW('a', 5, struct alarm_ts)
#define TIME_EVERY_S (12 * 3600)
static double g_time_ok_at, g_time_next;
static int g_lock = -1;                // one per boot
static int g_time_fails;

// One server: 0 and its time, or -1
static int sntp_ask(const char* host, double* t)
{
    struct addrinfo hints = { .ai_family = AF_INET, .ai_socktype = SOCK_DGRAM }, *ai = NULL;
    if (getaddrinfo(host, "123", &hints, &ai) != 0 || !ai) return -1;
    int rc = -1;
    int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (s >= 0 && connect(s, ai->ai_addr, ai->ai_addrlen) == 0) {
        unsigned char nonce[8], req[48], ans[68];
        int r = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
        if (r < 0 || read(r, nonce, sizeof nonce) != (ssize_t)sizeof nonce) {
            for (int i = 0; i < 8; i++) nonce[i] = (unsigned char)(getpid() * 31 + i * 17 + (int)(now() * 1000));
        }
        if (r >= 0) close(r);
        wifi_ntp_request(req, nonce);
        double t0 = now();
        if (send(s, req, sizeof req, 0) == (ssize_t)sizeof req) {
            // Answers to other requests are skipped until 3 s are up
            for (;;) {
                int left = 3000 - (int)((now() - t0) * 1000);
                struct pollfd pf = { .fd = s, .events = POLLIN };
                if (left <= 0 || poll(&pf, 1, left) <= 0) break;
                ssize_t n = recv(s, ans, sizeof ans, 0);
                double at;
                if (n > 0 && wifi_ntp_answer(ans, (size_t)n, nonce, &at) == 0) {
                    *t = at + (now() - t0) / 2;     // half the round trip
                    rc = 0;
                    break;
                }
            }
        }
    }
    if (s >= 0) close(s);
    freeaddrinfo(ai);
    return rc;
}

// Child: set the clock from the first server that answers; exit 0 when the clock is right
static int sntp_set(void)
{
    static const char* const servers[] = { "time.google.com", "time.cloudflare.com", "pool.ntp.org" };
    for (size_t i = 0; i < sizeof servers / sizeof servers[0]; i++) {
        double t;
        if (sntp_ask(servers[i], &t) != 0) continue;
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        double off = t - (ts.tv_sec + ts.tv_nsec / 1e9);
        if (off > -2 && off < 2) { dlogf_("time: the clock is right (%.1f s off)", off); return 0; }
        struct alarm_ts a = { (int32_t)t, (int32_t)((t - (int32_t)t) * 1e9) };
        int fd = open("/dev/alarm", O_RDWR | O_CLOEXEC);
        int ok = fd >= 0 && ioctl(fd, ANDROID_ALARM_SET_RTC, &a) == 0;
        if (fd >= 0) close(fd);
        if (!ok) {
            // No alarm device: the clock only (the RTC keeps its time)
            struct timespec n = { (time_t)a.tv_sec, a.tv_nsec };
            ok = clock_settime(CLOCK_REALTIME, &n) == 0;
        }
        if (!ok) { logf_("time: could not set the clock (%s)", strerror(errno)); return 1; }
        logf_("time: the clock was set from the network (%.0f s off)", off);
        return 0;
    }
    dlogf_("time: no time server answered");
    return 1;
}

// Joined with an address: ask now, then every 12 h (after a failure 1, 2, 4… up to 30 min)
static void time_tick(int has_ip)
{
    if (!has_ip || g_time_pid > 0 || now() < g_time_next) return;
    if (g_time_ok_at > 0 && now() - g_time_ok_at < TIME_EVERY_S) return;
    pid_t p = fork();
    if (p == 0) {
        close(g_lock);                 // a new wifid needn't wait for it
        _exit(sntp_set());
    }
    if (p > 0) g_time_pid = p;
    g_time_next = now() + 60;
}

static void time_done(int status)
{
    g_time_pid = 0;
    if (WIFEXITED(status) && WEXITSTATUS(status) == 0) { g_time_ok_at = now(); g_time_fails = 0; return; }
    int wait_s = 60 << (g_time_fails < 5 ? g_time_fails : 5);
    g_time_next = now() + (wait_s > 1800 ? 1800 : wait_s);
    g_time_fails++;
}

// =============================================================================================== //
//   Tick
// Check the radio, act on changes, write the state; returns ms to wait
static int tick(void)
{
    static char st[4096];
    char wpa[40] = "", v[160] = "", ip[40] = "", bssid[24] = "";
    unsigned char ssid[32];
    size_t sn = 0;
    int signal = 0, freq = 0;          // freq in MHz (UI's 5 GHz mark)
    double began = now();              // band change in this tick has older STATUS
    int seek_due = 0;                  // ms to the search's own scan
    int resting = 0;
    reap();
    if (rest_quiet()) return REST_TICK_MS;
    int there = wlan0_exists();
    int on = there && supplicant_running();
    // If only one answer is missing, then keep the last state and ask again
    if (on) S.misses = 0;
    else if (there && g_on && S.enabled && strcmp(S.busy, "on") && ++S.misses < 3) return 1000;
    g_on = on;
    const char* state = "off";
    if (on) {
        ctrl("STATUS", st, sizeof st);
        field(st, "wpa_state", wpa, sizeof wpa);
        field(st, "ip_address", ip, sizeof ip);
        field(st, "bssid", bssid, sizeof bssid);
        if (field(st, "ssid", v, sizeof v)) sn = unescape(v, ssid, sizeof ssid);
        resting = rest_tick(wpa);
        if (resting) { snprintf(wpa, sizeof wpa, "DISCONNECTED"); ip[0] = bssid[0] = 0; sn = 0; }
        int completed = strcmp(wpa, "COMPLETED") == 0;
        if (strstr(wpa, "HANDSHAKE")) S.join_handshake = 1;
        if (completed) {
            if (field(st, "freq", v, sizeof v)) freq = atoi(v);
            signal = link_signal(bssid);
            if (g_dhcp_ifindex && g_dhcp_ifindex != wlan0_ifindex()) {
                logf_("dhcp: wlan0 was recreated under its client; starting a new one");
                udhcpc_stop();
            }
            char net[65];
            hex(ssid, sn, net);
            int step = wifi_dhcp_step(S.lease_net, net, S.last_bssid, bssid, S.sw_until > 0 || W.renew);
            if (step == WIFI_DHCP_RESTART) {
                // Another network: drop the old address, ask for a new lease
                logf_("dhcp: another network; asking for a new address");
                udhcpc_stop();
                char* const a[] = { BB, "ifconfig", "wlan0", "0.0.0.0", NULL };  /* NOLINT(bugprone-suspicious-missing-comma): BB is one path */
                run(a);
                ip[0] = 0;
            }
            snprintf(S.lease_net, sizeof S.lease_net, "%s", net);
            udhcpc_start();
            if (strcmp(bssid, S.last_bssid) != 0) {
                // New AP (roam or band change): renew the address
                if (step == WIFI_DHCP_RENEW) udhcpc_signal(SIGUSR1);
                W.renew = 0;
                if (g_debug) {    // link's security (no names)
                    char km[40], pc[24], gc[24], pmf[8], cur[65];
                    field(st, "key_mgmt", km, sizeof km);
                    field(st, "pairwise_cipher", pc, sizeof pc);
                    field(st, "group_cipher", gc, sizeof gc);
                    field(st, "pmf", pmf, sizeof pmf);
                    hex(ssid, sn, cur);
                    const struct net* n = scanned(cur);
                    logf_("connected: key_mgmt=%s pairwise=%s group=%s pmf=%s freq=%d; the network offers %s (%s)",
                          km, pc, gc, pmf[0] ? pmf : "0", freq, n ? n->flags : "(not in the last scan)", n ? n->sec : "-");
                }
                snprintf(S.last_bssid, sizeof S.last_bssid, "%s", bssid);
                S.power_saved = 0;
            }
            if (!S.power_saved) {
                // 802.11 power save like phones (driver starts with it off)
                char* const a[] = { IW, "dev", "wlan0", "set", "power_save", "on", NULL };  /* NOLINT(bugprone-suspicious-missing-comma): IW is one path */
                run(a);
                S.power_saved = 1;
            }
            char cur[65];
            hex(ssid, sn, cur);
            if (S.join_hex[0] && strcmp(cur, S.join_hex) == 0) { S.join_hex[0] = 0; set_message(""); }
            if (S.enable_all && !S.join_hex[0]) { char r[32]; ctrl("ENABLE_NETWORK all", r, sizeof r); S.enable_all = 0; }
            state = ip[0] ? "connected" : "connecting";
            // No address for 20 s: restart DHCP, then reload the driver
            if (ip[0]) {
                S.assoc_at = 0;
                S.healed = 0;
                if (!strcmp(S.message, MSG_NO_ADDRESS)) set_message("");
            }
            else if (S.assoc_at == 0) S.assoc_at = now();
            else if (now() - S.assoc_at > 20) {
                S.assoc_at = 0;
                if (S.healed == 0) {
                    S.healed = 1;
                    logf_("joined 20 s ago, no address: restarting DHCP");
                    udhcpc_stop();
                    udhcpc_start();
                } else if (S.healed == 1) {
                    S.healed = 2;
                    S.restart = 1;
                    logf_("still no address: restarting the radio with a fresh driver");
                    log_kernel("joined, no address");
                } else {
                    set_message(MSG_NO_ADDRESS);
                }
            }
        } else {
            S.last_bssid[0] = 0;
            S.assoc_at = 0;
            sn = 0;
            state = (S.join_hex[0] || (strcmp(wpa, "INACTIVE") && strcmp(wpa, "DISCONNECTED") && wpa[0])) && is_saved_any() ? "connecting" : "on";
        }
        // Join timeout
    if (S.join_hex[0] && now() - S.join_at > 25) {
            dlogf_("join: not connected after 25 s (wpa_state %s, handshake %s)", wpa, S.join_handshake ? "began" : "never began");
            set_message(S.join_handshake ? "Could not connect. Check the password." : "Could not connect to the network.");
            S.join_hex[0] = 0;
            if (S.enable_all) { char r[32]; ctrl("ENABLE_NETWORK all", r, sizeof r); S.enable_all = 0; }
        }
        if (S.scan_at > 0 && now() - S.scan_at >= 3.5) { read_scan(); S.scan_at = 0; if (!strcmp(S.busy, "scan")) S.busy[0] = 0; }
        if (!resting) {                // none while resting
            bt_tick(st, strcmp(wpa, "COMPLETED") == 0, signal, ip[0] != 0);
            roam_tick(st, strcmp(wpa, "COMPLETED") == 0, signal, ip[0] != 0);
            time_tick(strcmp(wpa, "COMPLETED") == 0 && ip[0] != 0);
            seek_due = seek_tick(wpa);
            kick_tick(wpa);
        }
    } else {
        S.scan_at = 0;
        if (!strcmp(S.busy, "scan")) S.busy[0] = 0;      // no results will come
        S.join_hex[0] = 0;
        S.last_bssid[0] = 0;
        S.lease_net[0] = 0;
        S.assoc_at = 0;
        S.idle_at = 0;
        roam_cancel();
        seek_reset();
        W.resting = W.renew = 0;
        W.since = W.wake_at = 0;
    }
    // Remember the last link
    if (strcmp(state, "connected")) ip[0] = 0;
    else {
        memcpy(S.link.ssid, ssid, sn);
        S.link.sn = sn;
        S.link.signal = signal;
        S.link.freq = freq;
        snprintf(S.link.ip, sizeof S.link.ip, "%s", ip);
        S.link_ok = 1;
        if (began > S.sw_started) S.sw_until = 0;   // new link is up
    }
    if (on && strcmp(state, "connected") && S.link_ok && S.sw_until > 0 && now() < S.sw_until && !S.busy[0] && !S.join_hex[0]) {
        write_state("connected", wpa, S.link.ssid, S.link.sn, S.link.signal, S.link.freq, S.link.ip, 1);
        return 1000;
    }
    if (S.sw_until > 0 && now() >= S.sw_until) S.sw_until = 0;
    write_state(S.busy[0] && !strcmp(S.busy, "on") ? "starting" : state, wpa, ssid, sn, signal, freq, ip, 0);
    // Next poll interval
    if (seek_due > 0 && seek_due < 1000) return seek_due;
    if (S.busy[0] || S.scan_at > 0 || S.join_hex[0] || !strcmp(state, "connecting") || R.scan_at > 0 || R.target[0]) return 1000;
    int ms = !strcmp(state, "connected") ? 3000 : on ? 10000 : 60000;
    // After a change, look again soon (a join goes through several states)
    static char seen[64];
    char key[64];
    snprintf(key, sizeof key, "%s %s %d %d", state, wpa, resting, ip[0] != 0);
    if (strcmp(key, seen)) { memcpy(seen, key, sizeof seen); ms = 1000; }
    if (seek_due > 0 && seek_due < ms) ms = seek_due;
    if (on && S.idle_at > 0) {         // wake when the re-join is due
        int due = (int)((S.idle_at + S.kick_wait - now()) * 1000) + 100;
        if (due < ms) ms = due < 1000 ? 1000 : due;
    }
    if (on && (W.resting || W.since > 0)) {   // resting, or counting down to it
        int cap = W.resting ? REST_TICK_MS : 3000;
        if (W.wake_at > 0) {
            int due = (int)((W.wake_at - now()) * 1000) + 50;
            if (due < cap) cap = due < 200 ? 200 : due;
        }
        if (ms > cap) ms = cap;
    }
    return ms;
}

// =============================================================================================== //
//   SAE Cleanup and Driver Capability

// Strip SAE and ieee80211w=1 from old blocks once at start (wifi_conf_nosae)
static void conf_nosae(void)
{
    size_t len = read_conf();
    if (len == 0 || len >= sizeof g_conf - 1) return;     // none, or maybe not read whole
    int n = wifi_conf_nosae(g_conf, g_kept, sizeof g_kept);
    if (n > 0) {
        char r[32];
        if (write_conf(g_kept, strlen(g_kept)) == 0) {
            logf_("saved networks: SAE taken out of %d network(s) (the driver cannot do SAE; joined over WPA2-PSK)", n);
            if (supplicant_running()) ctrl("RECONFIGURE", r, sizeof r);
        } else {
            logf_("saved networks: could not rewrite them without SAE");
        }
    }
    memset(g_conf, 0, sizeof g_conf);
    memset(g_kept, 0, sizeof g_kept);
}

// Debug mode: log key_mgmt capability per wpa_supplicant start
static void debug_capability(void)
{
    char r[256];
    if (!g_debug || ctrl("GET_CAPABILITY key_mgmt", r, sizeof r)) return;
    r[strcspn(r, "\n")] = 0;
    logf_("wpa_supplicant key management with this driver: %s", r);
}

// =============================================================================================== //
//   Commands

// Radio and wpa_supplicant up, 0 once they run
static int turn_on(void)
{
    roam_cancel();                             // also the watchdog's driver restart
    kick_reset();
    seek_reset();                              // new wpa_supplicant scans every 5 s
    S.healed = 0;
    snprintf(S.busy, sizeof S.busy, "on");
    tick();                                    // show "starting" while modules load
    const char* why = radio_on();
    S.busy[0] = 0;
    if (why) { logf_("on: %s", why); set_message(why); radio_off(); return -1; }
    set_message("");
    debug_capability();
    char r[32];
    if (ctrl("SCAN", r, sizeof r) == 0) S.scan_at = now();
    return 0;
}

static void cmd_on(void)
{
    V.tries = 0;
    V.at = 0;
    if (g_held) save_enabled(1);               // on once the receiver ends
    else save_enabled(turn_on() == 0);
}

// Wi-Fi is on but not running (failed at start, or wpa_supplicant ended): start it again
#define REVIVE_TRIES 5
static void revive(void)
{
    static const int wait_s[] = { 30, 120, 600, 600 };
    V.at = 0;
    V.tries++;
    if (V.tries > 1 || g_started) logf_("Wi-Fi is on but not running; starting it again (%d)", V.tries);
    kill_supplicant();
    udhcpc_stop();                 // maybe another network next, with another address
    if (turn_on() == 0) { V.up_at = now(); return; }
    if (V.tries < REVIVE_TRIES) V.at = now() + wait_s[V.tries - 1];
    else logf_("Wi-Fi did not start %d times; left off until it is switched on or the next start", V.tries);
}

// ms until revive() is due, or -1
static int revive_due(void)
{
    if (!S.enabled || g_held || S.busy[0] || S.restart) return -1;
    if (g_on) {
        if (V.tries && now() - V.up_at > 600) V.tries = 0;      // runs well again
        return -1;
    }
    if (V.tries >= REVIVE_TRIES) return -1;
    if (V.at == 0) V.at = now() + 2;
    double left = V.at - now();
    return left > 0 ? (int)(left * 1000) + 1 : 0;
}

// Radio down, the user's switch stays
static void turn_off(void)
{
    seek_reset();
    radio_off();
    S.nnet = 0;
    S.scan_at = 0;
    S.join_hex[0] = 0;
    set_message("");
}

static void cmd_off(void)
{
    save_enabled(0);
    if (!g_held) turn_off();
}

// =============================================================================================== //
//   Bluetooth Receiver
// Wi-Fi shares its radio with Bluetooth, so it is off while the Walkman receives
#ifndef APPSTATE
#define APPSTATE "/tmp/patchman-app/state"     // written by the app hook
#endif
#define FUNC_RECEIVER 7

static int receiver_on(void)
{
    char b[160];
    int fd = open(APPSTATE, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, b, sizeof b - 1);
    close(fd);
    if (n <= 0) return 0;
    b[n] = 0;
    const char* f = strstr(b, " func ");
    return f && atoi(f + 6) == FUNC_RECEIVER;
}

static void receiver_tick(void)
{
    int on = receiver_on();
    if (on == g_held) return;
    g_held = on;
    logf_("receiver: %s%s", on ? "on" : "off", !S.enabled ? "" : on ? "; Wi-Fi goes off meanwhile" : "; Wi-Fi comes back");
    if (!S.enabled) return;
    if (on) {
        W.resting = W.renew = 0;
        W.since = W.wake_at = 0;
        S.busy[0] = 0;
        S.sw_until = 0;
        S.restart = 0;
        g_on = 0;
        turn_off();
    } else {
        V.tries = 0;
        V.at = 0;
        turn_on();                             // if it fails, revive() tries again
    }
}

static void select_network(const char* h, int from_join)
{
    unsigned char raw[32];
    int n = unhex(h, raw);
    char cmd[48], r[64], lh[65];
    snprintf(lh, sizeof lh, "%s", h);
    lower(lh);
    // If a saved network is now WPA3-only, then say so at once
    const char* why = from_join ? NULL : refusal(lh, 1, "connect");
    if (why) { set_message(why); return; }
    ctrl("RECONFIGURE", r, sizeof r);
    int id = n > 0 ? network_id(raw, (size_t)n) : -1;
    if (id < 0) { set_message("That network is not saved."); return; }
    snprintf(cmd, sizeof cmd, "SELECT_NETWORK %d", id);
    ctrl(cmd, r, sizeof r);
    snprintf(S.join_hex, sizeof S.join_hex, "%s", h);
    lower(S.join_hex);
    S.join_at = now();
    S.join_handshake = 0;
    S.enable_all = 1;
    S.healed = 0;
    kick_reset();                      // page's choice, re-join from 15 s if it fails
    set_message("");
}

// Last repair from tick(): off, unload driver, on
static void restart_driver(void)
{
    S.restart = 0;
    radio_off();
    if (unload_module("wlan_mt")) log_kernel("driver would not unload");
    if (turn_on() == 0) S.healed = 2;     // turn_on cleared it, this was the last repair
}

static void cmd_join(const char* h, const char* pass)
{
    static char block[1024];
    char lh[65];
    unsigned char raw[32];
    if (unhex(h, raw) < 0) { set_message("That network name cannot be used."); return; }
    snprintf(lh, sizeof lh, "%s", h);
    lower(lh);
    // If the driver cannot join it, then don't save it and say why
    const char* why = refusal(lh, 0, "join");
    if (why) { set_message(why); return; }
    int bn = wifi_block(block, sizeof block, lh, "", pass, "", &why);
    if (bn < 0) { set_message(why); return; }
    dlogf_("join: saved with key_mgmt=%s", pass[0] ? "WPA-PSK" : "NONE");
    size_t cn = read_conf();
    if (!strstr(g_conf, "ctrl_interface=")) cn = (size_t)snprintf(g_conf, sizeof g_conf, "ctrl_interface=" CTRL "\nupdate_config=0\n");
    (void)cn;
    size_t kn = wifi_conf_drop(g_conf, lh, g_kept, sizeof g_kept);
    if (kn + (size_t)bn >= sizeof g_kept) { set_message("Too many saved networks."); return; }
    memcpy(g_kept + kn, block, (size_t)bn + 1);
    int rc = write_conf(g_kept, kn + (size_t)bn);
    memset(block, 0, sizeof block);
    memset(g_conf, 0, sizeof g_conf);
    memset(g_kept, 0, sizeof g_kept);
    if (rc) { set_message("Could not save the network."); return; }
    if (!wlan0_exists() || !supplicant_running()) cmd_on();
    if (supplicant_running()) select_network(lh, 1);
}

static void cmd_forget(const char* h)
{
    char lh[65], r[32];
    unsigned char raw[32];
    if (unhex(h, raw) < 0) return;
    snprintf(lh, sizeof lh, "%s", h);
    lower(lh);
    read_conf();
    size_t kn = wifi_conf_drop(g_conf, lh, g_kept, sizeof g_kept);
    write_conf(g_kept, kn);
    memset(g_conf, 0, sizeof g_conf);
    memset(g_kept, 0, sizeof g_kept);
    if (supplicant_running()) ctrl("RECONFIGURE", r, sizeof r);
    if (!strcmp(S.join_hex, lh)) S.join_hex[0] = 0;
    set_message("");
}

// One command file: read, delete, act
static void handle(const char* name)
{
    if (strncmp(name, "cmd.", 4) || !isdigit((unsigned char)name[4]) || name[5]) return;
    char path[] = UI "/cmd.0";
    static char buf[1024];
    path[sizeof path - 2] = name[4];
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return;
    struct stat sb;
    ssize_t n = -1;
    if (fstat(fd, &sb) == 0 && S_ISREG(sb.st_mode) && (sb.st_uid == PLAYER_UID || sb.st_uid == 0) && sb.st_size < (off_t)sizeof buf)
        n = read(fd, buf, sizeof buf - 1);
    close(fd);
    unlink(path);
    if (n <= 0) return;
    buf[n] = 0;
    static char none[3][1];    // writable, lines cut in place
    char* line[3] = { buf, none[1], none[2] };
    for (int k = 1; k < 3; k++) {
        char* nl = strchr(line[k - 1], '\n');
        if (!nl) break;
        *nl = 0;
        line[k] = nl + 1;
    }
    for (int k = 0; k < 3; k++) line[k][strcspn(line[k], "\r\n")] = 0;
    const char* v = line[0];
    if (strcmp(v, "bluetooth") || (line[1][0] == '1') != B.on) logf_("command %s", v);     // that one is repeated
    // If a page command comes while resting, then end the rest
    if (!strcmp(v, "receiver")) return;        // only wakes receiver_tick()
    if (W.resting && strcmp(v, "bluetooth")) rest_end("a command", strcmp(v, "off") != 0);
    // Page's choice comes first (join/connect re-read networks, dropping a pin)
    if (!strcmp(v, "on") || !strcmp(v, "off") || !strcmp(v, "join") || !strcmp(v, "connect") || !strcmp(v, "forget"))
        roam_cancel();
    if (!strcmp(v, "on")) cmd_on();
    else if (!strcmp(v, "off")) cmd_off();
    else if (!strcmp(v, "scan")) {
        char r[32];
        if (supplicant_running() && ctrl("SCAN", r, sizeof r) == 0) { S.scan_at = now(); snprintf(S.busy, sizeof S.busy, "scan"); }
    }
    else if (!strcmp(v, "join")) cmd_join(line[1], line[2]);
    else if (!strcmp(v, "connect")) { if (supplicant_running()) select_network(line[1], 0); }
    else if (!strcmp(v, "forget")) cmd_forget(line[1]);
    else if (!strcmp(v, "bluetooth")) {
        int was = B.on;
        B.on = line[1][0] == '1';
        if (B.on && !was) B.tried_at = B.fails = 0;     // Bluetooth again, 5 GHz may be tried again
    }
    memset(buf, 0, sizeof buf);   // may hold a password
}

static int is_command(const char* name) { return !strncmp(name, "cmd.", 4) && isdigit((unsigned char)name[4]) && !name[5]; }

// Commands waiting, oldest first
static void handle_all(void)
{
    DIR* d = opendir(UI);
    if (!d) return;
    struct dirent* e;
    struct { char name[8]; struct timespec at; } c[10];
    int k = 0;
    while ((e = readdir(d)) && k < 10) {
        struct stat sb;
        if (!is_command(e->d_name) || fstatat(dirfd(d), e->d_name, &sb, AT_SYMLINK_NOFOLLOW) != 0) continue;
        int i = k++;
        for (; i > 0 && (c[i - 1].at.tv_sec > sb.st_mtim.tv_sec
                         || (c[i - 1].at.tv_sec == sb.st_mtim.tv_sec && c[i - 1].at.tv_nsec > sb.st_mtim.tv_nsec)); i--) c[i] = c[i - 1];
        snprintf(c[i].name, sizeof c[i].name, "%.6s", e->d_name);
        c[i].at = sb.st_mtim;
    }
    closedir(d);
    for (int i = 0; i < k; i++) handle(c[i].name);
}

// If inotify's events name a command (wifi.json is written there too)
static int names_command(const char* ev, ssize_t n)
{
    for (ssize_t at = 0; at + (ssize_t)sizeof(struct inotify_event) <= n;) {
        const struct inotify_event* e = (const struct inotify_event*)(ev + at);
        if ((e->mask & IN_Q_OVERFLOW) || (e->len && is_command(e->name))) return 1;
        at += (ssize_t)sizeof *e + e->len;
    }
    return 0;
}

// =============================================================================================== //
//   Main

static int mkdir_owned(const char* path, mode_t mode, uid_t uid, gid_t gid)
{
    struct stat sb;
    if (mkdir(path, mode) != 0 && errno != EEXIST) return -1;
    if (lstat(path, &sb) != 0 || !S_ISDIR(sb.st_mode)) return -1;   // never a symlink
    if (chown(path, uid, gid) != 0 || chmod(path, mode) != 0) return -1;
    return 0;
}

int main(int argc, char** argv)
{
    if (setgid(0) != 0 || setuid(0) != 0) { fputs("wifid: not root (the setuid bit is missing)\n", stderr); return 3; }
    umask(022);
    signal(SIGPIPE, SIG_IGN);
    if (access(DIR_ "/wlan_mt.ko", R_OK) != 0) { fputs("wifid: Wi-Fi is not installed\n", stderr); return 4; }
    if (mkdir_owned(TOP, 0711, 0, 0) || mkdir_owned(RUN, 0700, 0, 0) || mkdir_owned(UI, 0775, PLAYER_UID, PLAYER_GID)) {
        fputs("wifid: cannot prepare " TOP "\n", stderr);
        return 1;
    }
    mkdir(DATA, 0700);
    g_lock = open(RUN "/wifid.lock", O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (g_lock < 0 || flock(g_lock, LOCK_EX | LOCK_NB) != 0) return 0;
    if (argc == 2 && !strcmp(argv[1], "--once")) { tick(); return 0; }

    S.enabled = access(ENABLED, F_OK) == 0;
    g_debug = access(CONTENTS "/Patchman-debug", F_OK) == 0 || access(CONTENTS "/Nextman-debug", F_OK) == 0;
    logf_("start, enabled=%d%s", S.enabled, g_debug ? ", debug mode" : "");
    if (!wlan0_exists()) udhcpc_stop();        // clients left by an earlier wifid
    conf_nosae();                              // before wpa_supplicant reads networks
    receiver_tick();
    if (S.enabled && !g_held && !(wlan0_exists() && supplicant_running())) revive();
    else if (wlan0_exists() && supplicant_running()) {
        char r[32];
        debug_capability();
        if (ctrl("SCAN", r, sizeof r) == 0) S.scan_at = now();
    }

    int in = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
    if (in < 0 || inotify_add_watch(in, UI, IN_CLOSE_WRITE | IN_MOVED_TO) < 0) { fputs("wifid: inotify failed\n", stderr); return 1; }
    handle_all();
    int wait_ms = tick(), again = revive_due();
    if (again >= 0 && again < wait_ms) wait_ms = again;
    g_started = 1;
    static char ev[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
    for (;;) {
        // Debug mode: read wpa_supplicant events while waiting
        if (g_debug) { if (g_on) mon_open(); else mon_close(); }
        double due = now() + wait_ms / 1000.0;
        int cmd = 0;
        for (;;) {
            int left = (int)((due - now()) * 1000);
            struct pollfd p[2] = { { in, POLLIN, 0 }, { g_mon, POLLIN, 0 } };
            if (poll(p, g_mon >= 0 ? 2 : 1, left > 0 ? left : 0) <= 0) break;
            if (g_mon >= 0 && (p[1].revents & POLLIN)) mon_read();
            else if (g_mon >= 0 && p[1].revents) mon_close();
            ssize_t n;
            while (p[0].revents && (n = read(in, ev, sizeof ev)) > 0) cmd |= names_command(ev, n);
            if (cmd) break;
        }
        if (cmd) handle_all();
        receiver_tick();
        wait_ms = tick();
        if (S.restart && S.enabled) { restart_driver(); wait_ms = tick(); }
        S.restart = 0;
        int back = revive_due();
        if (back == 0) { revive(); wait_ms = tick(); back = revive_due(); }
        if (back >= 0 && back < wait_ms) wait_ms = back;
    }
}
