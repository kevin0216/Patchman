/* wifid — Patchman's Wi-Fi daemon for the NW-ZX300.
 *
 * Derived from Cinder's cinder-home/src/cinder-wifi.c. Required Notice: Copyright (c) 2026 superwilso
 * (https://github.com/superwilso/Cinder), PolyForm Noncommercial 1.0.0 (source/LICENSES).
 *
 * WHY IT EXISTS. Wi-Fi needs four kernel modules, a WMT power write, wpa_supplicant and udhcpc, all
 * as root (wifi-zx300/README.md). Patchman's player runs as uid 100 and its QML cannot start
 * programs. This daemon is the one narrow door: installed setuid root, started by the player
 * launcher, one per boot. It takes a verb from a file the QML writes and nothing else, and writes
 * the Wi-Fi state as JSON for Settings ▸ Wi-Fi and the top bar.
 *
 *   /tmp/patchman-wifi/ui    owner system, 0775   cmd.0 .. cmd.7   from the player; read, then deleted
 *                                                 wifi.json        the state, written atomically, 0644
 *   /tmp/patchman-wifi/run   root, 0700           wpa_supplicant's control socket, udhcpc's pid, DNS
 *   /data/sony-peq/wifi      root, 0700           wpa.conf (saved networks), enabled (on at start)
 *
 * The state lives in /tmp, not on the eMMC: the signal is refreshed every few seconds.
 *
 * Commands, one per file, first line the verb, SSIDs in hex (an SSID is up to 32 arbitrary bytes):
 *   on                          load the modules (once per boot), power the radio, start wpa_supplicant
 *   off                         leave the network, power the radio off (the modules stay loaded)
 *   scan                        ask for a scan; the results appear in wifi.json a few seconds later
 *   join\n<hex>\n<password>     save the network (an empty password: open) and connect to it
 *   connect\n<hex>              connect to a saved network
 *   forget\n<hex>               delete a saved network
 *   bluetooth\n1|0              (r40, from NetHome, file cmd.9) Bluetooth is / is no longer Sony's
 *                               audio output: see "5 GHz while Bluetooth plays" below
 *
 * r42, WPA3: the driver cannot do SAE or management frame protection (wifi_conf.h, "Security"). A
 * personal network is saved as WPA-PSK only, so a WPA2/WPA3 mixed-mode network is joined over WPA2;
 * networks saved by r14 to r41 ("WPA-PSK SAE", ieee80211w=1) lose the SAE at start; each network's
 * security ("wpa2", "wpa2wpa3", "wpa3"...) is read from the scan flags of all its access points; and
 * join or connect for one the driver cannot join (WPA3 only, Enhanced Open...) fails at once with
 * the reason, instead of saving it and waiting 25 s. With /contents/Nextman-debug or Patchman-debug
 * at start (debug mode, as netplayd), wifid.log also gets what the security work needs: the
 * driver's key management, the flags of the network joined, the key management and ciphers in use,
 * and wpa_supplicant's association failures with their status and reason codes (a second,
 * attached control socket). Never a network name, an access point address or a key.
 *
 * r43, roaming: nothing roamed before (the driver claims to roam by itself, so wpa_supplicant does
 * not, but its roaming is switched off in its source; wifi_conf.h, "Roaming"). While the link is at
 * -70 dBm or weaker wifid scans now and then and moves to a clearly stronger access point of the
 * same network as the 5 GHz switch does (rejoin(): about a second without traffic); one that is
 * not joined, or over which DHCP cannot renew the address, is left and not tried again for 30
 * minutes. See "Roaming" below. 802.11r, k and v are not possible with this driver
 * (wifi-zx300/FINDINGS.md, "Roaming").
 *
 * r45, a join wpa_supplicant gave up on: after one kind of failed join wpa_supplicant stays
 * DISCONNECTED and never tries again (seen at start: Wi-Fi stayed off until the page's connect).
 * When it has been DISCONNECTED for 15 s with networks saved and nothing of wifid's own under
 * way, wifid asks it to join again, then after 30, 60... s, at most every 5 minutes, until a link
 * is up. See "A join wpa_supplicant gave up on" below.
 *
 * r48, fewer scans away from the saved networks: wpa_supplicant looked for them every 7 s for as long
 * as Wi-Fi was on; wifid now slows that search down, and pauses it while the screen is off and
 * nothing needs the network. See "Searching" below.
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
#include <time.h>
#include <unistd.h>

#ifndef DIR_
#define DIR_ "/system/vendor/patchman/wifi"   /* a test build over ADB says /tmp/wifi */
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
/* r42: the programs and files the argv lists below name, each one string (a path macro joined to a
 * literal inside an argv list looked like a missing comma) */
#define IW DIR_ "/iw"
#define WPA_SUPPLICANT DIR_ "/wpa_supplicant"
#define DHCP_SH DIR_ "/dhcp.sh"
#define UDHCPC_PID RUN "/udhcpc.pid"
#define WPA_PID RUN "/wpa_supplicant.pid"
#define ENV_RUN "WIFI_RUN=" RUN
#define PLAYER_UID 100   /* "system", the user the player runs as */
#define PLAYER_GID 100
#ifndef CONTENTS
#define CONTENTS "/contents"   /* the music partition, where the debug switch files live */
#endif

static char* const ENV[] = { "PATH=/sbin:/bin:/xbin:/system/bin:/system/xbin", "HOME=/", ENV_RUN, NULL };

static void logf_(const char* fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    time_t t = time(NULL);
    fprintf(stderr, "[wifid %ld] ", (long)t);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

/* r42: debug mode, decided at start: /contents/Patchman-debug or /contents/Nextman-debug exists. */
static int g_debug;
#define dlogf_(...) do { if (g_debug) logf_(__VA_ARGS__); } while (0)

static double now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

/* ---- processes ------------------------------------------------------------------------------ */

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
    int st;
    while (waitpid(p, &st, 0) < 0)
        if (errno != EINTR) return -1;
    return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

/* Start argv and do not wait (udhcpc's first attempts take up to half a minute); children are
 * reaped in tick(). */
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
    ssize_t r;
    while (n + 1 < cap && (r = read(fd[0], buf + n, cap - 1 - n)) > 0) n += (size_t)r;
    buf[n] = 0;
    close(fd[0]);
    int st;
    while (waitpid(p, &st, 0) < 0)
        if (errno != EINTR) return -1;
    return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

/* ---- small text helpers --------------------------------------------------------------------- */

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

/* hex -> bytes; -1 unless it is 1..32 bytes of lower- or upper-case hex. */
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

/* wpa_supplicant prints SSIDs with \xNN escapes for anything unprintable; undo that into bytes. */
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

/* A JSON string from arbitrary bytes: valid UTF-8 passes, anything else becomes U+FFFD. */
static size_t json_str(char* out, size_t cap, const unsigned char* s, size_t n)
{
    size_t o = 0;
#define PUT(c) do { if (o + 1 < cap) out[o++] = (char)(c); } while (0)
    PUT('"');
    for (size_t i = 0; i < n;) {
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
/* Sony's status icons have four levels (stat_sys_wifi_active_signal_level_1..4.png). */
static int level_of(int dbm) { return dbm >= -55 ? 4 : dbm >= -66 ? 3 : dbm >= -77 ? 2 : 1; }

/* ---- wpa_supplicant's control socket ---------------------------------------------------------- */

static int ctrl(const char* cmd, char* reply, size_t cap)
{
    int s = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (s < 0) return -1;
    struct sockaddr_un me = { .sun_family = AF_UNIX }, to = { .sun_family = AF_UNIX };
    snprintf(me.sun_path, sizeof me.sun_path, RUN "/wifid-%d", (int)getpid());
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
            if (reply[0] == '<') continue;   /* an event, never asked for */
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

/* ---- r42, debug mode: wpa_supplicant's events -------------------------------------------------
 * A second control socket, ATTACHed while wpa_supplicant runs and read while the main loop waits
 * (its ticks keep their pace). Only events that tell how an association went are logged, as
 * wifi_event_line (wifi_conf.h) rewrites them: never an SSID or a BSSID. */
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

/* One event from wpa_supplicant: logged if wifi_event_line (wifi_conf.h) keeps it. */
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

/* ---- the radio -------------------------------------------------------------------------------- */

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

/* Only the last-resort repair unloads the driver (the radio itself is powered off and on through
 * /dev/wmtWifi with wlan_mt kept loaded, as Cinder does; measured on the ZX300 2026-11-28, the
 * driver joins and passes data after any number of power cycles). An unload can be refused for a
 * moment while the driver finishes tearing down, so it is retried for 5 s, and the caller learns
 * whether the module is really gone. */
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

/* The kernel's last Wi-Fi lines, into wifid.log, when something went wrong. Lines that could name a
 * network are left out. */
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

/* 02: plus five bytes of the MD5 of the eMMC's CID: one locally administered address per player,
 * the same on every boot (wifi-up.sh computes the same one). */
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

/* DHCP. There must be exactly one client, on the wlan0 that exists now. Found by command line, not
 * by udhcpc's pid file: measured on the ZX300 (2026-11-28), clients outlived "off" (the pid file
 * named only the newest), stayed bound to the destroyed wlan0, and kept the next "on" from starting
 * a client of its own; and every extra client wipes the address when it starts (busybox udhcpc
 * runs "deconfig" first). That, not the driver, was why Wi-Fi had no address after off and on. */
static double g_dhcp_at;        /* a client was started at this time */
static int g_dhcp_ifindex;      /* on the wlan0 with this index; 0 = none started */

static int wlan0_ifindex(void)
{
    char b[16] = "";
    int fd = open("/sys/class/net/wlan0/ifindex", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, b, sizeof b - 1);
    close(fd);
    return n > 0 ? atoi(b) : 0;
}

static int dhcp_pids(pid_t* out, int max)
{
    static const char want[] = BB "\0udhcpc\0-i\0wlan0";   /* argv[0..3], each ending in NUL */
    DIR* d = opendir("/proc");
    if (!d) return 0;
    int n = 0;
    struct dirent* e;
    while ((e = readdir(d)) != NULL && n < max) {
        if (!isdigit((unsigned char)e->d_name[0]) || strlen(e->d_name) > 10) continue;
        char path[32], buf[sizeof want];
        snprintf(path, sizeof path, "/proc/%.10s/cmdline", e->d_name);
        int fd = open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) continue;
        ssize_t r = read(fd, buf, sizeof buf);
        close(fd);
        if (r == (ssize_t)sizeof buf && memcmp(buf, want, sizeof buf) == 0) out[n++] = (pid_t)atoi(e->d_name);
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
    pid_t p[8];
    if (now() - g_dhcp_at < 3 || dhcp_pids(p, 8) > 0) return;   /* one starting, or one running */
    char* const a[] = { BB, "udhcpc", "-i", "wlan0", "-b", "-p", UDHCPC_PID, "-t", "8", "-s", DHCP_SH, NULL };  /* NOLINT(bugprone-suspicious-missing-comma): path macros */
    spawn(a);
    g_dhcp_at = now();
    g_dhcp_ifindex = wlan0_ifindex();
}

/* Every client on wlan0 goes, the pid file's or not; SIGKILL for any still there after 1 s. */
static void udhcpc_stop(void)
{
    pid_t p[8];
    int n = dhcp_pids(p, 8);
    if (n > 1) logf_("dhcp: %d clients were running", n);
    for (int i = 0; i < n; i++) kill(p[i], SIGTERM);
    for (int t = 0; t < 10 && n > 0; t++) {
        usleep(100000);
        while (waitpid(-1, NULL, WNOHANG) > 0) { }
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

/* ---- saved networks ------------------------------------------------------------------------- */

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

/* Saved SSIDs (hex) in order; returns the count. Networks this daemon saves say ssid=<hex>; one
 * saved by hand may say ssid="Name". */
static int saved_list(char out[][65], int max)
{
    read_conf();
    int k = 0;
    for (const char* p = g_conf; k < max && (p = strstr(p, "\n ssid=")) != NULL; p += 7) {
        const char* v = p + 7;
        if (*v == '"') {
            const char* e = strchr(v + 1, '"');
            if (!e || e - v - 1 > 32 || e - v - 1 < 1) continue;
            hex((const unsigned char*)v + 1, (size_t)(e - v - 1), out[k]);
        } else {
            size_t n = strcspn(v, "\n");
            if (n < 2 || n > 64) continue;
            memcpy(out[k], v, n);
            out[k][n] = 0;
            lower(out[k]);
        }
        k++;
    }
    return k;
}

static int is_saved_any(void)
{
    static char list[32][65];
    return saved_list(list, 32) > 0;
}

static int is_saved(const char* h)
{
    static char list[32][65];
    int n = saved_list(list, 32);
    for (int i = 0; i < n; i++) if (strcmp(list[i], h) == 0) return 1;
    return 0;
}

/* The wpa_supplicant network id for SSID bytes, or -1. */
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

/* ---- state ---------------------------------------------------------------------------------- */

#define MAXNET 30
/* r42: sec is wifi_sec_class() of mask, the scan flags of all the network's access points or'ed;
 * flags are the strongest one's, for the debug log (they never hold a name) */
struct net { char hex[65]; unsigned char ssid[32]; size_t sn; int signal; char sec[12]; unsigned mask; char flags[96]; };

static struct {
    int enabled;
    char busy[16];          /* "on", "off", "scan", "join": what the player is waiting for */
    char message[160];
    struct net nets[MAXNET];
    int nnet;
    double scan_at;         /* a scan was asked for at this time, results not yet read */
    char join_hex[65];      /* a join under way */
    double join_at;
    int join_handshake;
    int enable_all;         /* re-enable the other saved networks once the chosen one is up */
    char last_bssid[24];
    int power_saved;        /* power save set for this association */
    double assoc_at;        /* joined at this time and still without an address; 0 = not waiting */
    int healed;             /* repairs done for "joined, no address": 1 DHCP, 2 driver */
    int restart;            /* tick() asks the main loop to restart the driver */
    char last_json[16384];
    /* r40: a band change of wifid's own (rejoin()) is not shown: until this time, while the new
     * link comes up, the last connected one is written (with "switching") */
    double sw_until, sw_started;
    struct { unsigned char ssid[32]; size_t sn; int signal, freq; char ip[40]; } link;
    int link_ok;
    /* r45: wpa_supplicant DISCONNECTED since idle_at (0: not); asked to join again after kick_wait
     * s of it (0: KICK_FIRST_S), kicks times since the last link (kick_tick) */
    double idle_at;
    int kick_wait, kicks;
} S;

#define NO_ADDRESS "Connected, but the network gave no address."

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
    static char j[16384], s1[160], s2[160];
    char cur[65] = "";
    if (sn) hex(ssid, sn, cur);
    size_t o = 0;
#define J(...) do { int w_ = snprintf(j + o, sizeof j - o, __VA_ARGS__); if (w_ > 0) o = o + (size_t)w_ < sizeof j ? o + (size_t)w_ : sizeof j - 1; } while (0)
    json_str(s1, sizeof s1, ssid, sn);
    json_str(s2, sizeof s2, (const unsigned char*)S.message, strlen(S.message));
    J("{\"installed\":true,\"enabled\":%s,\"state\":\"%s\",\"wpa\":\"%s\",\"busy\":\"%s\",\"message\":%s,"
      "\"ssid\":%s,\"hex\":\"%s\",\"signal\":%d,\"level\":%d,\"freq\":%d,\"switching\":%s,\"ip\":\"%s\",\"scanning\":%s,\"networks\":[",
      S.enabled ? "true" : "false", st, wpa_state, S.busy, s2, s1, cur, signal, sn ? level_of(signal) : 0, sn ? freq : 0, switching ? "true" : "false", ip,
      S.scan_at > 0 ? "true" : "false");
    for (int i = 0; i < S.nnet; i++) {
        json_str(s1, sizeof s1, S.nets[i].ssid, S.nets[i].sn);
        J("%s{\"ssid\":%s,\"hex\":\"%s\",\"signal\":%d,\"level\":%d,\"security\":\"%s\",\"saved\":%s,\"current\":%s}",
          i ? "," : "", s1, S.nets[i].hex, S.nets[i].signal, level_of(S.nets[i].signal), S.nets[i].sec,
          is_saved(S.nets[i].hex) ? "true" : "false", strcmp(S.nets[i].hex, cur) == 0 && !strcmp(st, "connected") ? "true" : "false");
    }
    J("],\"saved\":[");
    static char list[32][65];
    int n = saved_list(list, 32);
    for (int i = 0; i < n; i++) {
        unsigned char raw[32];
        int rn = unhex(list[i], raw);
        json_str(s1, sizeof s1, raw, rn > 0 ? (size_t)rn : 0);
        J("%s{\"ssid\":%s,\"hex\":\"%s\"}", i ? "," : "", s1, list[i]);
    }
    J("]}\n");
#undef J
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
        if (k < 4 || !f[4] || !strchr(f[0], ':')) continue;   /* the header line */
        struct net n;
        memset(&n, 0, sizeof n);
        n.sn = unescape(f[4], n.ssid, sizeof n.ssid);
        if (n.sn == 0 || n.ssid[0] == 0) continue;                    /* hidden network */
        if (n.sn >= 13 && memcmp(n.ssid, "NVRAM WARNING", 13) == 0) continue;
        hex(n.ssid, n.sn, n.hex);
        n.signal = atoi(f[2]);
        n.mask = wifi_flags_mask(f[3]);
        snprintf(n.flags, sizeof n.flags, "%s", f[3]);
        int dup = -1;
        for (int i = 0; i < S.nnet; i++) if (strcmp(S.nets[i].hex, n.hex) == 0) dup = i;
        if (dup >= 0) {
            struct net* d = &S.nets[dup];
            d->mask |= n.mask;                /* (joinable if any of its access points is) */
            if (n.signal > d->signal) { d->signal = n.signal; memcpy(d->flags, n.flags, sizeof d->flags); }
            continue;
        }
        if (S.nnet < MAXNET) S.nets[S.nnet++] = n;
    }
    for (int i = 0; i < S.nnet; i++) snprintf(S.nets[i].sec, sizeof S.nets[i].sec, "%s", wifi_sec_class(S.nets[i].mask));
    for (int i = 1; i < S.nnet; i++)          /* strongest first */
        for (int k = i; k > 0 && S.nets[k].signal > S.nets[k - 1].signal; k--) {
            struct net t = S.nets[k]; S.nets[k] = S.nets[k - 1]; S.nets[k - 1] = t;
        }
}

/* r42: the network named h (lower-case hex) in the last scan, or NULL. */
static const struct net* scanned(const char* h)
{
    for (int i = 0; i < S.nnet; i++) if (strcmp(S.nets[i].hex, h) == 0) return &S.nets[i];
    return NULL;
}

/* r42: why the network named h cannot be joined (from the last scan), or NULL; logged in debug mode.
 * Not in the scan: NULL, wpa_supplicant will look for it as before. */
static const char* refusal(const char* h, int saved, const char* what)
{
    const struct net* n = scanned(h);
    const char* why = n ? wifi_sec_refusal(n->sec, saved) : NULL;
    if (n) dlogf_("%s: the network offers %s (%s)%s", what, n->flags, n->sec, why ? ": refused, the driver cannot join it" : "");
    else dlogf_("%s: the network is not in the last scan", what);
    return why;
}

/* ---- r40: 5 GHz while Bluetooth plays ---------------------------------------------------------
 * The ZX300's Wi-Fi and Bluetooth share one 2.4 GHz radio and antenna (Sony's WMT_SOC.cfg:
 * coex_wmt_ant_mode=1, the only coexistence setting the MT8590 driver sends). With Bluetooth
 * connected, Wi-Fi on 2.4 GHz gets almost no airtime: measured on the player (2026-11-30) 2.5 to
 * 4.5 s round trips to the router with 20% lost (15 to 35 ms without Bluetooth), so the network
 * player crawled. On the same network's 5 GHz access point (at -78 to -84 dBm there) the internet
 * answered in 12 to 312 ms with none lost. So while Bluetooth is the audio output the connection
 * is pinned (in wpa_supplicant's memory only) to the strongest 5 GHz access point of the network
 * it is on, when one is heard at -82 dBm or better. The pin goes, and 5 GHz is not tried again for
 * 5 minutes, if that link is lost for 15 s, stays under -88 dBm, joins but gets no address for
 * 20 s (one access point of the owner's network once passed no traffic, wifi-zx300/FINDINGS.md),
 * or has not taken 30 s after it was set (the driver chooses by signal itself and has joined a
 * pinned BSS only a minute later); when Bluetooth goes, the pin goes too and wpa_supplicant
 * chooses as before. The log names no network and no access point. */
static struct {
    int on;                 /* Bluetooth is the audio output (NetHome) */
    char pin[24];           /* the 5 GHz access point pinned; empty: none */
    int id;                 /* the network it was pinned for */
    double scan_at, tried_at, lost_at, hold_until, pinned_at, noip_at;
    int weak;
    int joined;             /* the pinned access point was joined (the first join may take 30 s) */
    int fails;              /* pins that failed since Bluetooth came (r40: 2 and no more tries) */
    char failed[4][24];     /* their access points: not pinned again meanwhile */
} B;

/* A new join from a live link: off first, then on. REASSOCIATE from a connected link made the
 * MT8590 driver report the old link's end after the new connect had begun; cfg80211 then forgot
 * the network being joined (wdev->ssid_len 0), did not find the access point at the connect
 * result (WARNING net/wireless/sme.c:655, __cfg80211_connect_result), kept no current_bss, and
 * the keys could not be set: the AP's first key message went unanswered and it disassociated us
 * (reason 2). Every 5 GHz pin failed so (2026-11-30); a join from DISCONNECTED does not. */
/* r40: as seamless as one radio allows. A scan first, until `fresh` (an access point that will be
 * in it: the one to join, or the one left) was just seen; then off and on at once, so
 * wpa_supplicant joins from those results (it does when they are under 5 s old) instead of
 * scanning again, which took 6 to 12 s. The address stays on wlan0 meanwhile (same network), so
 * streams go on after the gap; the UI is shown the last link until the new one is up (S.sw_until). */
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
    S.sw_until = now() + hide_s;       /* (35 s to 5 GHz, whose first join may take 30; 15 s back) */
    S.sw_started = now();
    ctrl("DISCONNECT", r, sizeof r);
    for (int i = 0; i < 25; i++) {
        usleep(100000);
        if (ctrl("STATUS", st, sizeof st) == 0 && field(st, "wpa_state", w, sizeof w) && !strcmp(w, "DISCONNECTED")) break;
    }
    usleep(100000);                    /* (the driver's own disconnect report handled first) */
    ctrl("RECONNECT", r, sizeof r);
}

static void bt_unpin(const char* why, int rejoin_now)
{
    char c[64], r[32];
    if (!B.pin[0]) return;
    snprintf(c, sizeof c, "SET_NETWORK %d bssid any", B.id);
    ctrl(c, r, sizeof r);
    /* r40: a failed join leaves the network temporarily disabled by wpa_supplicant (each failure
     * longer): Wi-Fi then stayed off for minutes. Enabling it clears that. */
    snprintf(c, sizeof c, "ENABLE_NETWORK %d", B.id);
    ctrl(c, r, sizeof r);
    /* (Bluetooth gone with a working 5 GHz link: it stays; r43's roaming moves it if it is weak) */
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

static int roam_busy(void);            /* r43: a roaming scan, move or check is under way (below) */

static void bt_tick(const char* st, int completed, int signal, int has_ip)
{
    char v[200];
    int freq = field(st, "freq", v, sizeof v) ? atoi(v) : 0;
    int id = field(st, "id", v, sizeof v) ? atoi(v) : -1;
    if (!B.on) { bt_unpin("Bluetooth off", !completed); B.scan_at = 0; return; }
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
        /* (with Bluetooth streaming the access point's answers are often lost: the first join
         * gets 30 s, as wpa_supplicant tries again) */
        else if (now() - B.lost_at > (B.joined ? 15 : 30)) bt_give_up("lost");
        return;
    }
    if (!completed || id < 0 || freq >= 4900 || now() < B.hold_until || B.fails >= 2 || roam_busy()) return;
    /* on 2.4 GHz: a scan (5 GHz access points are often missing from the last one), then the best */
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

/* ---- r43: Roaming -------------------------------------------------------------------------------
 * Nobody roamed: wpa_supplicant leaves it to the driver (which says it roams), and the driver's
 * roaming is switched off (wifi_conf.h, "Roaming"). wpa_supplicant's own roaming cannot be used
 * either: from a live link it joins the next access point without leaving the first, and with this
 * driver that loses the link (cfg80211 forgets the network being joined, see rejoin()). So wifid
 * roams, like a phone's background scan: while the link is at WIFI_ROAM_WEAK (-70 dBm) or weaker it
 * scans (every 30 s, doubling to 5 minutes while nothing better is heard; again at 30 s when the
 * signal falls 6 dB more), and when another access point of the same network, joinable with the
 * link's key management, is heard in that scan (roam_fresh) wifi_roam_margin() stronger (10 dB, 8
 * under -75, 5 under -81), it pins that one (SET_NETWORK bssid, memory only) and changes over with
 * rejoin(), which keeps the address and the UI's last link during the second or so without
 * traffic. Once it is joined the pin goes (bssid any; this link stays, a later loss rejoins by
 * signal as before). An access point that is not joined in 20 s, or over which udhcpc's renewal
 * (asked at every change of access point) does not come in 30 s (an access point of the owner's
 * network once passed no traffic, FINDINGS.md), is left (back to the one before, if it passed none)
 * and not tried again for 30 minutes. While Bluetooth is the output and the link is on 5 GHz, only
 * 5 GHz access points are taken (the 5 GHz switch above owns a pinned link). Not while a join, a
 * scan for the page, or a band change runs. The log names no network and no access point. */
#define ROAM_JOIN_S 20
#define ROAM_RENEW_S 30
#define ROAM_SKIP_S 1800
static struct {
    double scan_at;          /* a roaming scan was asked for then; 0: none */
    double next_scan;        /* the next scan not before */
    double last_scan;        /* the last one was asked for then */
    int interval;            /* s between scans while weak; 0: not weak */
    int scanned_sig;         /* the link's signal at the last scan */
    char target[24];         /* moving to this access point; empty: not moving */
    int id, back;            /* the network pinned; the move goes back to the access point left */
    double moved_at;
    char from[24];           /* the access point left */
    char check[24];          /* joined this one: waiting for udhcpc's renewal over it */
    double check_at;
    struct timespec dns0;    /* RUN/dns before the move (dhcp.sh rewrites it at every lease or renewal) */
    char skip[4][24];        /* access points not tried until skip_until */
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
    for (int i = 1; i < 4; i++) if (R.skip_until[i] < R.skip_until[k]) k = i;   /* (a free slot, or the oldest) */
    snprintf(R.skip[k], sizeof R.skip[k], "%s", bssid);
    R.skip_until[k] = now() + ROAM_SKIP_S;
}

/* Pin `to` for network id and change over to it; from: the access point left (to go back to). */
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

/* The pin goes (memory only: the current link stays as it is). */
static void roam_unpin(void)
{
    char c[64], r[32];
    snprintf(c, sizeof c, "SET_NETWORK %d bssid any", R.id);
    ctrl(c, r, sizeof r);
    snprintf(c, sizeof c, "ENABLE_NETWORK %d", R.id);   /* (a failed join leaves it temporarily disabled) */
    ctrl(c, r, sizeof r);
}

/* SCAN_RESULTS lists wpa_supplicant's whole BSS table, which keeps an access point until it has been
 * missing from two scans, with the signal it had then: into out (cap bytes), r without the lines of
 * the network named ssid, other than cur's, that this scan did not hear (BSS age over 10 s; the scan
 * finished 4 s or less ago). */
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

/* A command from the page (on, off, join, connect, forget) or wpa_supplicant gone: no roaming work left. */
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
    if (R.target[0]) {                                   /* changing over */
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
    if (R.check[0]) {                                    /* joined: does it pass traffic? */
        struct timespec t;
        dns_time(&t);
        if (!completed || strcasecmp(bssid, R.check)) R.check[0] = 0;              /* (the link changed meanwhile) */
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
    if (signal > WIFI_ROAM_WEAK) {                       /* good enough: no scans */
        R.scan_at = 0;
        if (signal > WIFI_ROAM_WEAK + 5) R.interval = 0; /* (clearly: the next weak spell starts afresh) */
        return;
    }
    /* scans 30 s apart at the most; a new weak spell, or 6 dB weaker than at the last scan: soon */
    if (!R.interval || (signal <= R.scanned_sig - 6 && R.next_scan > R.last_scan + 30)) {
        R.interval = 30;
        R.next_scan = R.last_scan + 30;
    }
    if (R.scan_at == 0) {
        if (now() < R.next_scan) return;
        R.scanned_sig = signal;
        R.last_scan = now();
        if (ctrl("SCAN", r, sizeof r) == 0 && !strncmp(r, "OK", 2)) R.scan_at = now();
        else R.next_scan = now() + 10;
        return;
    }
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

/* ---- r45: A join wpa_supplicant gave up on -----------------------------------------------------
 * The driver chooses the access point itself, by signal from its own scan (mtk_cfg80211_connect
 * gets no BSSID), and may take another one than wpa_supplicant chose. When that join fails, the
 * driver reports status 1 with its own access point (gl_kal.c: every failed join is reported so),
 * and if the scan is under 5 s old wpa_supplicant 2.12 puts that access point on its ignore list,
 * picks its own choice again from the same scan, finds itself "already trying to connect" to it
 * (wpa_supplicant_connect: still ASSOCIATING, the same pending BSSID) and returns without asking
 * for a scan (wpas_connection_failed, after wpa_supplicant_fast_associate): DISCONNECTED, no
 * event, no scan, for good. Seen at two starts (2026-12-03): the first scan after power-on heard
 * 12 BSSes and not the network's strong 2.4 GHz access point; the driver took a 5 GHz one at
 * -65 dBm that acknowledged none of six authentication frames. Wi-Fi came only with the page's
 * connect. While wpa_supplicant is trying, it is SCANNING between scans and DISCONNECTED for at
 * most 10 s after a failure (its own back-off), so DISCONNECTED for KICK_FIRST_S, with networks
 * saved and no join, scan, band change, roaming or 5 GHz pin of wifid's own under way, means it
 * stopped. Then REASSOCIATE: what SELECT_NETWORK (the page's connect) does inside, for every
 * saved network: it clears "disconnected", forces the join, and scans first, the results being
 * over 5 s old. It is sent only from DISCONNECTED (read again just before), where there is no link
 * to leave, so r40's fault (REASSOCIATE from a live link: its end reported after the new connect
 * had begun, see rejoin()) cannot occur; RECONNECT would do nothing (wpa_supplicant takes it only
 * after DISCONNECT), nor would ENABLE_NETWORK (only for a network that is disabled). Again after
 * 30, 60... s, at most every 5 minutes, until a link is up. The log names no network. */
#define KICK_FIRST_S 15
#define KICK_MAX_S 300

static void kick_reset(void)
{
    S.idle_at = 0;
    S.kick_wait = KICK_FIRST_S;
    S.kicks = 0;
}

static int seek_paused(void);          /* r48 (Searching, below) */

static void kick_tick(const char* wpa)
{
    char st[512], w[40], r[32];
    if (!strcmp(wpa, "COMPLETED")) { kick_reset(); return; }
    if (strcmp(wpa, "DISCONNECTED") || !S.enabled || S.join_hex[0] || S.busy[0] || S.scan_at > 0 || S.sw_until > 0
        || roam_busy() || B.pin[0] || B.scan_at > 0 || !is_saved_any() || seek_paused()) {     /* r48: paused */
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

/* ---- r48, searching -----------------------------------------------------------------------------
 * (owner, 2026-12-05, after the Walkman lagged, hung and restarted: Wi-Fi had looked for the saved
 * network every 7 s for over an hour away from it, on the chip Bluetooth shares, which then failed
 * to switch Bluetooth off; "go ahead".) With no saved network in range wpa_supplicant scans every
 * 5 s (its scan_interval) plus the scan's 2 s, as long as Wi-Fi is on. wifid sets that interval
 * (SCAN_INTERVAL, which wpa_supplicant takes for its next wait; on the Walkman, 30 turned the 7 s
 * into 32 s) from how long the search has gone on and what the Walkman is doing:
 *   - the first SEEK_FAST_S (40 s) of a search, 5 s as before: Wi-Fi just turned on, the link lost;
 *   - then doubling from 10 s with the time searched (the largest of 10, 20, 40... s not over a
 *     quarter of it, SEEK_GROW): 20 s from 80 s, 40 s from 160 s...;
 *   - at most 30 s while the screen is on (the backlight above 0), at most 5 minutes while it is off
 *     and the network player needs the network (netplayd's state.json: it has the output and plays
 *     or loads, or downloads wait); with the screen off and nothing needing it, an hour: paused.
 * When the screen comes on, or the network player comes to need the network, during a slowed
 * search: 10 s again, growing as before, and a scan at once (3 s after the screen came on: not in
 * the moment Sony powers Bluetooth up). A link, the page's join or scan, or Wi-Fi off and on ends
 * the search: 5 s again for the next one. While paused, the r45 join-again (which scans) waits too.
 * The log says when the search pauses and when it resumes, naming nothing. */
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
#define SEEK_BASE_S 5          /* wpa_supplicant's own */
#define SEEK_SLOW_S 10
#define SEEK_SCREEN_S 30
#define SEEK_NEEDED_S 300
#define SEEK_PAUSE_S 3600
#define SEEK_WAKE_S 3

static struct {
    double since;              /* searching since (0: not searching) */
    int sent;                  /* the interval wpa_supplicant has */
    int screen, needed;        /* at the last tick of the search */
    double rescan_at;          /* a scan to ask for at this time (0: none) */
} Q = { 0, SEEK_BASE_S, 1, 0, 0 };

static void seek_reset(void)   /* (wpa_supplicant started again: its own interval) */
{
    Q.since = 0;
    Q.sent = SEEK_BASE_S;
    Q.rescan_at = 0;
}

/* the backlight above 0; a backlight that cannot be read counts as on */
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

/* netplayd needs the network: it has the output and plays or loads, or downloads wait ("dl"'s n) */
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

/* Once a tick while wpa_supplicant runs. Returns the ms to the scan it is to ask for (0: none). */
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
        Q.since = t - SEEK_FAST_S;     /* (10 s, growing again) */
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

static int g_on;                       /* r42: wpa_supplicant ran at the last tick (debug mode's events) */

/* Look at the radio, act on what changed (DHCP, roaming, a join that succeeded or failed), and
 * write the state. Returns the poll interval to use next, in ms. */
static int tick(void)
{
    static char st[4096], sp[512];
    char wpa[40] = "", v[160] = "", ip[40] = "", bssid[24] = "";
    unsigned char ssid[32];
    size_t sn = 0;
    int signal = 0, freq = 0;          /* r40: freq (MHz) of the link, for the UI's 5 GHz mark */
    double began = now();              /* (a band change started in this tick: its STATUS is older) */
    int seek_due = 0;                  /* r48: ms to a scan of the search's own */
    while (waitpid(-1, NULL, WNOHANG) > 0) { }
    int on = wlan0_exists() && supplicant_running();
    g_on = on;
    const char* state = "off";
    if (on) {
        ctrl("STATUS", st, sizeof st);
        field(st, "wpa_state", wpa, sizeof wpa);
        field(st, "ip_address", ip, sizeof ip);
        field(st, "bssid", bssid, sizeof bssid);
        if (field(st, "ssid", v, sizeof v)) sn = unescape(v, ssid, sizeof ssid);
        int completed = strcmp(wpa, "COMPLETED") == 0;
        if (strstr(wpa, "HANDSHAKE")) S.join_handshake = 1;
        if (completed) {
            if (field(st, "freq", v, sizeof v)) freq = atoi(v);
            if (ctrl("SIGNAL_POLL", sp, sizeof sp) == 0 && field(sp, "RSSI", v, sizeof v)) signal = atoi(v);
            if (signal <= -1000 || signal >= 0) {
                /* MediaTek's driver answers SIGNAL_POLL with -9999; iw's station query has it */
                char* const a[] = { IW, "dev", "wlan0", "link", NULL };  /* NOLINT(bugprone-suspicious-missing-comma): IW is one path */
                const char* sg;
                signal = 0;
                if (capture(a, sp, sizeof sp) == 0 && (sg = strstr(sp, "signal: ")) != NULL) signal = atoi(sg + 8);
                if (signal >= 0) signal = -90;
            }
            if (g_dhcp_ifindex && g_dhcp_ifindex != wlan0_ifindex()) {
                logf_("dhcp: wlan0 was recreated under its client; starting a new one");
                udhcpc_stop();
            }
            udhcpc_start();
            if (strcmp(bssid, S.last_bssid) != 0) {
                /* a new access point (another network, roaming, or a band change): ask for the
                 * address again (a renewal: the address stays meanwhile) */
                if (S.last_bssid[0] || S.sw_until > 0) udhcpc_signal(SIGUSR1);
                if (g_debug) {    /* r42: what the link uses (wpa_supplicant's words; no names) */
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
                /* 802.11 power save, as phones do; the driver starts with it off */
                char* const a[] = { IW, "dev", "wlan0", "set", "power_save", "on", NULL };  /* NOLINT(bugprone-suspicious-missing-comma): IW is one path */
                run(a);
                S.power_saved = 1;
            }
            char cur[65];
            hex(ssid, sn, cur);
            if (S.join_hex[0] && strcmp(cur, S.join_hex) == 0) { S.join_hex[0] = 0; set_message(""); }
            if (S.enable_all && !S.join_hex[0]) { char r[32]; ctrl("ENABLE_NETWORK all", r, sizeof r); S.enable_all = 0; }
            state = ip[0] ? "connected" : "connecting";
            /* Joined but no address for 20 s: start DHCP afresh; 20 s later, restart the radio
             * with the driver reloaded; after that, say so and leave it. */
            if (ip[0]) {
                S.assoc_at = 0;
                S.healed = 0;
                if (!strcmp(S.message, NO_ADDRESS)) set_message("");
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
                    set_message(NO_ADDRESS);
                }
            }
        } else {
            S.last_bssid[0] = 0;
            S.assoc_at = 0;
            sn = 0;
            state = (S.join_hex[0] || (strcmp(wpa, "INACTIVE") && strcmp(wpa, "DISCONNECTED") && wpa[0])) && is_saved_any() ? "connecting" : "on";
        }
        if (S.join_hex[0] && now() - S.join_at > 25) {
            dlogf_("join: not connected after 25 s (wpa_state %s, handshake %s)", wpa, S.join_handshake ? "began" : "never began");
            set_message(S.join_handshake ? "Could not connect. Check the password." : "Could not connect to the network.");
            S.join_hex[0] = 0;
            if (S.enable_all) { char r[32]; ctrl("ENABLE_NETWORK all", r, sizeof r); S.enable_all = 0; }
        }
        if (S.scan_at > 0 && now() - S.scan_at >= 3.5) { read_scan(); S.scan_at = 0; if (!strcmp(S.busy, "scan")) S.busy[0] = 0; }
        bt_tick(st, strcmp(wpa, "COMPLETED") == 0, signal, ip[0] != 0);
        roam_tick(st, strcmp(wpa, "COMPLETED") == 0, signal, ip[0] != 0);    /* r43 */
        seek_due = seek_tick(wpa);                                            /* r48 */
        kick_tick(wpa);                                                       /* r45 */
    } else {
        S.scan_at = 0;
        S.join_hex[0] = 0;
        S.last_bssid[0] = 0;
        S.assoc_at = 0;
        S.idle_at = 0;
        roam_cancel();
        seek_reset();                                                         /* r48 */
    }
    if (strcmp(state, "connected")) ip[0] = 0;
    else {
        memcpy(S.link.ssid, ssid, sn);
        S.link.sn = sn;
        S.link.signal = signal;
        S.link.freq = freq;
        snprintf(S.link.ip, sizeof S.link.ip, "%s", ip);
        S.link_ok = 1;
        if (began > S.sw_started) S.sw_until = 0;   /* (the new link is up) */
    }
    if (on && strcmp(state, "connected") && S.link_ok && S.sw_until > 0 && now() < S.sw_until && !S.busy[0] && !S.join_hex[0]) {
        write_state("connected", wpa, S.link.ssid, S.link.sn, S.link.signal, S.link.freq, S.link.ip, 1);
        return 1000;
    }
    if (S.sw_until > 0 && now() >= S.sw_until) S.sw_until = 0;
    write_state(S.busy[0] && !strcmp(S.busy, "on") ? "starting" : state, wpa, ssid, sn, signal, freq, ip, 0);
    if (seek_due > 0 && seek_due < 1000) return seek_due;
    if (S.busy[0] || S.scan_at > 0 || S.join_hex[0] || !strcmp(state, "connecting") || R.scan_at > 0 || R.target[0]) return 1000;
    int ms = !strcmp(state, "connected") ? 3000 : on ? 10000 : 60000;
    if (seek_due > 0 && seek_due < ms) ms = seek_due;
    if (on && S.idle_at > 0) {         /* r45: the tick when the join is due to be asked for again */
        int due = (int)((S.idle_at + S.kick_wait - now()) * 1000) + 100;
        if (due < ms) ms = due < 1000 ? 1000 : due;
    }
    return ms;
}

/* ---- r42: saved networks without SAE; what the driver offers -------------------------------- */

/* Networks saved by r14 to r41 say "key_mgmt=WPA-PSK SAE" and "ieee80211w=1": SAE goes, and the
 * ieee80211w line with it (wifi_conf.h, wifi_conf_nosae). Once, at start; wpa_supplicant, if it is
 * already running, reads the file again. */
static void conf_nosae(void)
{
    size_t len = read_conf();
    if (len == 0 || len >= sizeof g_conf - 1) return;     /* (none, or maybe not read whole: left alone) */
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

/* Debug mode: the key management wpa_supplicant can use with this driver (no SAE: it has no auth op
 * and no NL80211_FEATURE_SAE), each time wpa_supplicant starts. */
static void debug_capability(void)
{
    char r[256];
    if (!g_debug || ctrl("GET_CAPABILITY key_mgmt", r, sizeof r)) return;
    r[strcspn(r, "\n")] = 0;
    logf_("wpa_supplicant key management with this driver: %s", r);
}

/* ---- commands ------------------------------------------------------------------------------- */

static void cmd_on(void)
{
    roam_cancel();                             /* r43 (also the watchdog's driver restart) */
    kick_reset();                              /* r45 */
    seek_reset();                              /* r48: a new wpa_supplicant scans every 5 s */
    S.healed = 0;
    snprintf(S.busy, sizeof S.busy, "on");
    tick();                                    /* show "starting" while the modules load */
    const char* why = radio_on();
    S.busy[0] = 0;
    if (why) { logf_("on: %s", why); set_message(why); radio_off(); save_enabled(0); return; }
    save_enabled(1);
    set_message("");
    debug_capability();
    char r[32];
    if (ctrl("SCAN", r, sizeof r) == 0) S.scan_at = now();
}

static void cmd_off(void)
{
    seek_reset();                              /* r48 */
    save_enabled(0);
    radio_off();
    S.nnet = 0;
    S.scan_at = 0;
    S.join_hex[0] = 0;
    set_message("");
}

static void select_network(const char* h, int from_join)
{
    unsigned char raw[32];
    int n = unhex(h, raw);
    char cmd[48], r[64], lh[65];
    snprintf(lh, sizeof lh, "%s", h);
    lower(lh);
    /* r42: a saved network that is now WPA3-only (the router changed): say so at once */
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
    kick_reset();                      /* r45: the page's choice; asked again from 15 s if it fails */
    set_message("");
}

/* The last repair from tick(): off, the driver unloaded, and on again. */
static void restart_driver(void)
{
    S.restart = 0;
    radio_off();
    if (unload_module("wlan_mt")) log_kernel("driver would not unload");
    cmd_on();
    if (S.enabled) S.healed = 2;     /* cmd_on cleared it; this was the last repair */
}

static void cmd_join(const char* h, const char* pass)
{
    static char block[1024];
    char lh[65];
    unsigned char raw[32];
    if (unhex(h, raw) < 0) { set_message("That network name cannot be used."); return; }
    snprintf(lh, sizeof lh, "%s", h);
    lower(lh);
    /* r42: one the driver cannot join (WPA3 only, Enhanced Open...) is not saved: the reason at once */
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

/* One command file: read it, delete it, act. Only a regular file of the player's or root's. */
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
    static char none[3][1];    /* writable: the lines are cut in place below */
    char* line[3] = { buf, none[1], none[2] };
    for (int k = 1; k < 3; k++) {
        char* nl = strchr(line[k - 1], '\n');
        if (!nl) break;
        *nl = 0;
        line[k] = nl + 1;
    }
    for (int k = 0; k < 3; k++) line[k][strcspn(line[k], "\r\n")] = 0;
    const char* v = line[0];
    logf_("command %s", v);
    /* r43: the page's choice comes first (join and connect re-read the networks, which drops a pin) */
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
        if (B.on) B.tried_at = 0;
        if (B.on && !was) B.fails = 0;     /* (Bluetooth again: 5 GHz may be tried again) */
    }
    memset(buf, 0, sizeof buf);   /* a password may have been in it */
}

static void handle_all(void)
{
    DIR* d = opendir(UI);
    if (!d) return;
    struct dirent* e;
    char names[16][16];
    int k = 0;
    while ((e = readdir(d)) && k < 16)
        if (!strncmp(e->d_name, "cmd.", 4) && strlen(e->d_name) < sizeof names[0]) { memcpy(names[k], e->d_name, strlen(e->d_name) + 1); k++; }
    closedir(d);
    for (int i = 0; i < k; i++) handle(names[i]);
}

/* ---- main ----------------------------------------------------------------------------------- */

static int mkdir_owned(const char* path, mode_t mode, uid_t uid, gid_t gid)
{
    struct stat sb;
    if (mkdir(path, mode) != 0 && errno != EEXIST) return -1;
    if (lstat(path, &sb) != 0 || !S_ISDIR(sb.st_mode)) return -1;   /* never a symlink */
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
    int lock = open(RUN "/wifid.lock", O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0) return 0;   /* one per boot */
    if (argc == 2 && !strcmp(argv[1], "--once")) { tick(); return 0; }

    S.enabled = access(ENABLED, F_OK) == 0;
    g_debug = access(CONTENTS "/Patchman-debug", F_OK) == 0 || access(CONTENTS "/Nextman-debug", F_OK) == 0;
    logf_("start, enabled=%d%s", S.enabled, g_debug ? ", debug mode" : "");
    if (!wlan0_exists()) udhcpc_stop();        /* clients left by an earlier wifid have no interface */
    conf_nosae();                              /* r42, before wpa_supplicant reads the networks */
    if (S.enabled && !(wlan0_exists() && supplicant_running())) cmd_on();
    else if (wlan0_exists() && supplicant_running()) {
        char r[32];
        debug_capability();
        if (ctrl("SCAN", r, sizeof r) == 0) S.scan_at = now();
    }

    int in = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
    if (in < 0 || inotify_add_watch(in, UI, IN_CLOSE_WRITE | IN_MOVED_TO) < 0) { fputs("wifid: inotify failed\n", stderr); return 1; }
    handle_all();
    int wait_ms = tick();
    for (;;) {
        /* r42, debug mode: wpa_supplicant's events are read while waiting (the ticks keep their pace) */
        if (g_debug) { if (g_on) mon_open(); else mon_close(); }
        double due = now() + wait_ms / 1000.0;
        int cmd = 0;
        for (;;) {
            int left = (int)((due - now()) * 1000);
            struct pollfd p[2] = { { in, POLLIN, 0 }, { g_mon, POLLIN, 0 } };
            if (poll(p, g_mon >= 0 ? 2 : 1, left > 0 ? left : 0) <= 0) break;
            if (g_mon >= 0 && (p[1].revents & POLLIN)) mon_read();
            else if (g_mon >= 0 && p[1].revents) mon_close();
            if (p[0].revents) { cmd = 1; break; }
        }
        if (cmd) {
            static char ev[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
            while (read(in, ev, sizeof ev) > 0) { }
            handle_all();
        }
        wait_ms = tick();
        if (S.restart && S.enabled) { restart_driver(); wait_ms = tick(); }
        S.restart = 0;
    }
}
