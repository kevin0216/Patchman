/* Patchman NW-ZX300: copied from Cinder (cinder-home/src/wifi_conf.h), Required Notice: Copyright (c) 2026
 * superwilso (https://github.com/superwilso/Cinder), PolyForm Noncommercial 1.0.0 (source/LICENSES).
 * Changes: WIFI_CA may be set by the includer; personal networks saved as WPA-PSK only, SAE
 * removed from older blocks (wifi_conf_nosae); scan security (wifi_flags_mask, wifi_sec_class,
 * wifi_sec_refusal); roaming choice (wifi_roam_choose).
 */
// Saved-network list (wpa.conf) and cinder_wifi.txt as text
#ifndef CINDER_WIFI_CONF_H
#define CINDER_WIFI_CONF_H
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#ifndef WIFI_CA
#define WIFI_CA "/system/vendor/patchman/wifi/cacert.pem"
#endif

static int wifi_printable(const char* s)
{
    for (; *s; s++)
        if ((unsigned char)*s < 32 || (unsigned char)*s > 126) return 0;
    return 1;
}

// Build one network block (-1 with *why when a field is unusable)
static int wifi_block(char* out, size_t cap, const char* ssid_hex, const char* user, const char* pass,
                      const char* domain, const char** why)
{
    size_t pn = strlen(pass);
    *why = "";
    if (!wifi_printable(user) || !wifi_printable(pass) || !wifi_printable(domain)) {
        *why = "a character WPA does not allow";
        return -1;
    }
    int n;
    if (*user) {
        if (!pn) { *why = "an enterprise network needs a password"; return -1; }
        n = snprintf(out, cap,
                     "network={\n ssid=%s\n key_mgmt=WPA-EAP\n eap=PEAP TTLS\n identity=\"%s\"\n"
                     " password=\"%s\"\n phase2=\"auth=MSCHAPV2\"\n",
                     ssid_hex, user, pass);
        if (n > 0 && *domain && (size_t)n < cap)
            n += snprintf(out + n, cap - (size_t)n, " ca_cert=\"" WIFI_CA "\"\n domain_suffix_match=\"%s\"\n",
                          domain);
    } else if (pn) {
        if (pn < 8 || pn > 63) { *why = "a WPA password is 8 to 63 characters"; return -1; }
        n = snprintf(out, cap, "network={\n ssid=%s\n key_mgmt=WPA-PSK\n psk=\"%s\"\n", ssid_hex, pass);
    } else {
        n = snprintf(out, cap, "network={\n ssid=%s\n key_mgmt=NONE\n", ssid_hex);
    }
    if (n < 0 || (size_t)n + 3 > cap) { *why = "too long"; return -1; }
    return n + snprintf(out + n, cap - (size_t)n, "}\n");
}

// conf without the network named ssid_hex, into out
static size_t wifi_conf_drop(const char* conf, const char* ssid_hex, char* out, size_t cap)
{
    char want[80], quoted[48];
    size_t q = 0;
    snprintf(want, sizeof want, " ssid=%s\n", ssid_hex);
    q += (size_t)snprintf(quoted, sizeof quoted, " ssid=\"");
    for (const char* h = ssid_hex; h[0] && h[1] && q + 4 < sizeof quoted; h += 2) {
        unsigned v;
        if (sscanf(h, "%2x", &v) != 1) break;
        quoted[q++] = (char)v;
    }
    snprintf(quoted + q, sizeof quoted - q, "\"\n");
    size_t n = 0;
    while (*conf) {
        const char* end;
        if (strncmp(conf, "network={", 9) == 0) {
            const char* close = strstr(conf, "\n}");
            end = close ? close + 2 : conf + strlen(conf);
            if (*end == '\n') end++;
            const char* hit = strstr(conf, want);
            const char* hit2 = strstr(conf, quoted);
            if ((hit && hit < end) || (hit2 && hit2 < end)) { conf = end; continue; }
        } else {
            end = strchr(conf, '\n');
            end = end ? end + 1 : conf + strlen(conf);
        }
        size_t k = (size_t)(end - conf);
        if (n + k >= cap) break;
        memcpy(out + n, conf, k);
        n += k;
        conf = end;
    }
    out[n] = 0;
    return n;
}

static char* wifi_trim(char* s)
{
    while (*s == ' ' || *s == '\t') s++;
    char* e = s + strlen(s);
    while (e > s && (e[-1] == ' ' || e[-1] == '\t' || e[-1] == '\r')) *--e = 0;
    return s;
}

// Split a cinder_wifi.txt line (1 network, 0 blank or comment)
static int wifi_import_line(char* line, char** ssid, char** user, char** pass, char** domain)
{
    static char empty[1] = "";
    char* f[4] = { empty, empty, empty, empty };
    line = wifi_trim(line);
    if (!*line || *line == '#') return 0;
    int k = 0;
    f[k++] = line;
    for (char* p = line; *p && k < 4; p++)
        if (*p == '|') { *p = 0; f[k++] = p + 1; }
    for (int i = 0; i < 4; i++) f[i] = wifi_trim(f[i]);
    *ssid = f[0];
    if (k <= 2) { *user = empty; *pass = f[1]; *domain = empty; }
    else { *user = f[1]; *pass = f[2]; *domain = f[3]; }
    return **ssid != 0;
}

//////////////
// Security //
//////////////
// Scan flags to security masks (driver joins PSK and 802.1X only)
#define WIFI_AKM_PSK     0x001u   // plain PSK (only personal AKM the driver joins)
#define WIFI_AKM_SAE     0x002u   // any SAE (WPA3-Personal)
#define WIFI_AKM_PSK_ALT 0x004u   // PSK-SHA256, FT/PSK (driver refuses)
#define WIFI_AKM_EAP     0x008u   // any 802.1X
#define WIFI_AKM_OWE     0x010u   // Enhanced Open
#define WIFI_AKM_OTHER   0x020u   // FILS, DPP, None or unparsed ("?")
#define WIFI_SEC_RSN_PSK 0x040u   // plain PSK in an RSN (WPA2) element
#define WIFI_SEC_WPA     0x080u   // any WPA or RSN element
#define WIFI_SEC_WEP     0x100u
#define WIFI_SEC_OPEN    0x200u   // neither (open, or OWE transition's open side)

static unsigned wifi_flags_mask(const char* flags)
{
    static const struct { const char* name; unsigned bit; } akm[] = {
        { "PSK", WIFI_AKM_PSK }, { "PSK-SHA256", WIFI_AKM_PSK_ALT }, { "FT/PSK", WIFI_AKM_PSK_ALT },
        { "SAE", WIFI_AKM_SAE }, { "SAE-EXT-KEY", WIFI_AKM_SAE }, { "FT/SAE", WIFI_AKM_SAE },
        { "FT/SAE-EXT-KEY", WIFI_AKM_SAE }, { "EAP", WIFI_AKM_EAP }, { "EAP-SHA256", WIFI_AKM_EAP },
        { "EAP-SHA384", WIFI_AKM_EAP }, { "FT/EAP", WIFI_AKM_EAP }, { "EAP-SUITE-B", WIFI_AKM_EAP },
        { "EAP-SUITE-B-192", WIFI_AKM_EAP }, { "OWE", WIFI_AKM_OWE }, { "FILS-SHA256", WIFI_AKM_OTHER },
        { "FILS-SHA384", WIFI_AKM_OTHER }, { "FT-FILS-SHA256", WIFI_AKM_OTHER },
        { "FT-FILS-SHA384", WIFI_AKM_OTHER }, { "DPP", WIFI_AKM_OTHER }, { "None", WIFI_AKM_OTHER },
    };
    unsigned m = 0;
    // Walk each [..] element
    for (const char* g = strchr(flags, '['); g; g = strchr(g + 1, '[')) {
        const char* p;
        int rsn = 1;
        if (!strncmp(g, "[WPA2-", 6)) p = g + 6;
        else if (!strncmp(g, "[RSN-", 5)) p = g + 5;
        else if (!strncmp(g, "[WPA-", 5)) { p = g + 5; rsn = 0; }
        else { if (!strncmp(g, "[WEP]", 5)) m |= WIFI_SEC_WEP; continue; }
        m |= WIFI_SEC_WPA;
        // Match AKMs one by one (longest name wins)
        for (;;) {
            size_t best = 0;
            unsigned bit = WIFI_AKM_OTHER;     // "?" or a newer AKM
            for (size_t i = 0; i < sizeof akm / sizeof akm[0]; i++) {
                size_t k = strlen(akm[i].name);
                if (k > best && !strncmp(p, akm[i].name, k) && (p[k] == '+' || p[k] == '-' || p[k] == ']')) {
                    best = k;
                    bit = akm[i].bit;
                }
            }
            m |= bit;
            if (!best) break;
            if (bit == WIFI_AKM_PSK && rsn) m |= WIFI_SEC_RSN_PSK;
            p += best;
            if (*p != '+') break;
            p++;
        }
    }
    if (!(m & (WIFI_SEC_WPA | WIFI_SEC_WEP))) m |= WIFI_SEC_OPEN;
    return m;
}

// wifi.json "security" class from one name's or'ed masks
static const char* wifi_sec_class(unsigned m)
{
    if (m & WIFI_AKM_PSK) return !(m & WIFI_SEC_RSN_PSK) ? "wpa" : (m & WIFI_AKM_SAE) ? "wpa2wpa3" : "wpa2";
    if (m & WIFI_SEC_OPEN) return "open";     // (beside an OWE or WPA3 AP of the same name)
    if (m & WIFI_AKM_SAE) return "wpa3";
    if (m & WIFI_AKM_OWE) return "owe";
    if (m & WIFI_AKM_EAP) return "eap";
    if (m & WIFI_SEC_WPA) return "other";
    if (m & WIFI_SEC_WEP) return "wep";
    return "open";
}

// Refusal text for a class, or NULL (also a WifiText.js key)
static const char* wifi_sec_refusal(const char* cls, int saved)
{
    static const char* const why[][2] = {
        { "wpa3", "WPA3-only networks are not supported by this Walkman's Wi-Fi; set the router to WPA2/WPA3 mixed mode." },
        { "owe", "Enhanced Open (OWE) networks are not supported by this Walkman's Wi-Fi." },
        { "eap", "Enterprise (802.1X) networks, which need a user name, are not supported." },
        { "wep", "WEP networks are not supported." },
        { "other", "This network's security is not supported by this Walkman's Wi-Fi." },
    };
    if (saved && !strcmp(cls, "eap")) return NULL;    // (saved by hand, may have the user name)
    for (size_t i = 0; i < sizeof why / sizeof why[0]; i++)
        if (!strcmp(cls, why[i][0])) return why[i][1];
    return NULL;
}

// Debug: association event as a log line (never SSID or BSSID)
static void wifi_event_field(const char* m, const char* key, char* out, size_t cap)
{
    size_t k = strlen(key);
    const char* hit = NULL;
    out[0] = 0;
    for (const char* p = strchr(m, ' '); p; p = strchr(p + 1, ' '))
        if (!strncmp(p + 1, key, k) && (p[1 + k] == '=' || p[1 + k] == ' ' || !p[1 + k])) hit = p + 1;
    if (!hit) return;
    if (hit[k] != '=') { snprintf(out, cap, " %s", key); return; }
    const char* v = hit + k + 1;
    size_t n = 0;
    while (v[n] && (isalnum((unsigned char)v[n]) || v[n] == '_' || v[n] == '-')) n++;
    if (n == 0 || n > 24 || (v[n] && v[n] != ' ')) return;
    snprintf(out, cap, " %s=%.*s", key, (int)n, v);
}

static int wifi_event_line(const char* event, char* out, size_t cap)
{
    static const struct { const char* prefix; const char* says; const char* keys[3]; int tail; } ev[] = {
        { "CTRL-EVENT-ASSOC-REJECT", "association rejected", { "status_code", "timeout" }, 0 },
        { "CTRL-EVENT-AUTH-REJECT", "authentication rejected", { "auth_type", "status_code" }, 0 },
        { "CTRL-EVENT-DISCONNECTED", "disconnected", { "reason", "locally_generated" }, 0 },
        { "CTRL-EVENT-SSID-TEMP-DISABLED", "network disabled for a while", { "reason", "auth_failures", "duration" }, 0 },
        { "CTRL-EVENT-SSID-REENABLED", "network enabled again", { 0 }, 0 },
        { "CTRL-EVENT-NETWORK-NOT-FOUND", "no access point of the network in the scan", { 0 }, 0 },
        { "CTRL-EVENT-CONNECTED", "connected", { 0 }, 0 },
        { "CTRL-EVENT-SCAN-FAILED", "scan failed", { "ret" }, 0 },
        { "CTRL-EVENT-TRANSITION-DISABLE", "the access point turns off transition mode, bitmap", { 0 }, 1 },
        { "Trying to associate with", "trying to associate", { "freq" }, 0 },
        { "Associated with", "associated", { 0 }, 0 },
        { "WPA: Key negotiation completed", "key negotiation completed", { 0 }, 2 },
        { "WPA: 4-Way Handshake failed", "4-way handshake failed (the password may be wrong)", { 0 }, 0 },
        { "WPA: Failed to select", "wpa_supplicant failed to select", { 0 }, 1 },
        { "WPA: Failed to set WPA key management", "wpa_supplicant failed to set key management and ciphers", { 0 }, 0 },
        { "Association request to the driver failed", "the driver refused the association request", { 0 }, 0 },
    };
    char m[2048], f[48];           // wifid reads events into 2048 bytes
    // Drop the <level> prefix
    if (event[0] == '<') { const char* e = strchr(event, '>'); if (!e) return 0; event = e + 1; }
    snprintf(m, sizeof m, "%s", event);
    m[strcspn(m, "\r\n")] = 0;
    for (size_t i = 0; i < sizeof ev / sizeof ev[0]; i++) {
        size_t k = strlen(ev[i].prefix), o;
        if (strncmp(m, ev[i].prefix, k)) continue;
        o = (size_t)snprintf(out, cap, "event: %s", ev[i].says);
        for (int j = 0; j < 3 && ev[i].keys[j] && o < cap; j++) {
            wifi_event_field(m, ev[i].keys[j], f, sizeof f);
            o += (size_t)snprintf(out + o, cap - o, "%s", f);
        }
        const char* t = ev[i].tail == 1 ? m + k : ev[i].tail == 2 ? strrchr(m, '[') : NULL;
        int fine = t && *t && strlen(t) < 64;
        for (const char* c = t; fine && *c; c++) fine = *c >= 32 && *c < 127 && *c != '\'' && *c != '"';
        if (fine && o < cap) snprintf(out + o, cap - o, " %s", t + (*t == ' '));
        return 1;
    }
    return 0;
}

// If a key_mgmt= line mixes SAE, then copy it without SAE into v
static int wifi_nosae_line(const char* l, const char* e, char* v, size_t cap)
{
    static const char* const sae[] = { "SAE", "FT-SAE", "SAE-EXT-KEY", "FT-SAE-EXT-KEY" };
    const char* p = l;
    while (p < e && (*p == ' ' || *p == '\t')) p++;
    if (e - p < 9 || strncmp(p, "key_mgmt=", 9)) return 0;
    p += 9;
    size_t o = 0;
    int dropped = 0, kept = 0;
    while (p < e) {
        while (p < e && (*p == ' ' || *p == '\t')) p++;
        const char* t = p;
        while (p < e && *p != ' ' && *p != '\t') p++;
        size_t k = (size_t)(p - t);
        if (!k) break;
        int is_sae = 0;
        for (size_t i = 0; i < sizeof sae / sizeof sae[0]; i++) is_sae |= strlen(sae[i]) == k && !strncmp(t, sae[i], k);
        if (is_sae) { dropped = 1; continue; }
        if (o + k + 2 > cap) return 0;
        if (kept++) v[o++] = ' ';
        memcpy(v + o, t, k);
        o += k;
    }
    v[o] = 0;
    return dropped && kept;
}

// Strip SAE from mixed key_mgmt blocks (-1 when out is too small)
static int wifi_conf_nosae(const char* conf, char* out, size_t cap)
{
    size_t n = 0, len = strlen(conf);
    int changed = 0;
    if (cap <= len) return -1;
    while (*conf) {
        const char* end;
        if (strncmp(conf, "network={", 9) == 0) {
            const char* close = strstr(conf, "\n}");
            end = close ? close + 2 : conf + strlen(conf);
            if (*end == '\n') end++;
            char v[128];
            const char* km = NULL;
            for (const char* l = conf; l < end && !km; ) {
                const char* e = (const char*)memchr(l, '\n', (size_t)(end - l));
                if (!e) e = end;
                if (wifi_nosae_line(l, e, v, sizeof v)) km = l;
                l = e + 1;
            }
            // Rewrite this block without SAE
            if (km) {
                changed++;
                for (const char* l = conf; l < end; ) {
                    const char* e = (const char*)memchr(l, '\n', (size_t)(end - l));
                    const char* next = e ? e + 1 : end;
                    if (!e) e = end;
                    const char* t = l;
                    while (t < e && (*t == ' ' || *t == '\t')) t++;
                    if (l == km) {
                        n += (size_t)snprintf(out + n, cap - n, "%.*skey_mgmt=%s\n", (int)(t - l), l, v);
                    } else if (!((size_t)(e - t) == 12 && !strncmp(t, "ieee80211w=1", 12))) {
                        memcpy(out + n, l, (size_t)(next - l));
                        n += (size_t)(next - l);
                    }
                    l = next;
                }
                conf = end;
                continue;
            }
        } else {
            end = strchr(conf, '\n');
            end = end ? end + 1 : conf + strlen(conf);
        }
        memcpy(out + n, conf, (size_t)(end - conf));
        n += (size_t)(end - conf);
        conf = end;
    }
    out[n] = 0;
    return changed;
}

/////////////
// Roaming //
/////////////
// wifid roams itself: the choice here, the move in wifid.c
#define WIFI_ROAM_WEAK (-70)       // dBm, at this or weaker look for a better AP

// Needed gain in dB at cur dBm (less when the link is failing)
static int wifi_roam_margin(int cur)
{
    return cur <= -82 ? 5 : cur <= -76 ? 8 : 10;
}

// If AP mask m fits the link's key_mgmt, then roaming there is allowed
static int wifi_roam_compatible(unsigned m, const char* key_mgmt)
{
    if (!strcmp(key_mgmt, "NONE")) return (m & WIFI_SEC_OPEN) != 0;
    if (!strcmp(key_mgmt, "WPA2-PSK") || !strcmp(key_mgmt, "WPA-PSK")) return (m & WIFI_AKM_PSK) != 0;
    if (strstr(key_mgmt, "802.1X")) return (m & WIFI_AKM_EAP) != 0;
    return 0;
}

struct wifi_roam_pick {
    char bssid[24];     // AP to move to
    int signal, freq;   // as heard in the scan
    int cur;            // current AP in the same scan, else the link's signal
    int others;         // other usable APs of the network heard
};

// Pick the strongest usable AP of ssid from SCAN_RESULTS r
static int wifi_roam_choose(char* r, const char* ssid, const char* cur_bssid, const char* key_mgmt, int link_dbm,
                            int min_freq, const char (*skip)[24], int nskip, struct wifi_roam_pick* p)
{
    int heard = 0;
    memset(p, 0, sizeof *p);
    p->cur = link_dbm;
    p->signal = -1000;
    for (char* l = r; l && *l; ) {
        char* nl = strchr(l, '\n');
        if (nl) *nl = 0;
        char* f[5] = { 0 };
        int k = 0;
        for (char* q = l; k < 5; k++) {
            f[k] = q;
            char* t = k < 4 ? strchr(q, '\t') : NULL;
            if (!t) break;
            *t = 0;
            q = t + 1;
        }
        l = nl ? nl + 1 : NULL;
        if (k < 4 || !f[4] || !strchr(f[0], ':') || strcmp(f[4], ssid) != 0) continue;   // header or other names
        int fr = atoi(f[1]), sg = atoi(f[2]);
        if (!strcasecmp(f[0], cur_bssid)) { if (!heard || sg > p->cur) p->cur = sg; heard = 1; continue; }
        if (!wifi_roam_compatible(wifi_flags_mask(f[3]), key_mgmt)) continue;
        int skipped = 0;
        for (int i = 0; i < nskip; i++) skipped |= !strcasecmp(f[0], skip[i]);
        if (skipped) continue;
        p->others++;
        if (fr < min_freq || sg <= p->signal || strlen(f[0]) >= sizeof p->bssid) continue;
        snprintf(p->bssid, sizeof p->bssid, "%s", f[0]);
        p->signal = sg;
        p->freq = fr;
    }
    if (p->bssid[0] && p->signal >= p->cur + wifi_roam_margin(p->cur)) return 1;
    p->bssid[0] = 0;
    return 0;
}
// ================================================================================================= //
//   DHCP on a New Link

enum { WIFI_DHCP_KEEP, WIFI_DHCP_RENEW, WIFI_DHCP_RESTART };
// lease_net: network (hex) the lease came from, "" for none; net and bssid: the link now
// If it is another network, then a new lease (its router may not answer for the old address)
// Otherwise, renew on a new access point after one before, a band switch or a rest (forced)
static int wifi_dhcp_step(const char* lease_net, const char* net, const char* last_bssid, const char* bssid, int forced)
{
    if (lease_net[0] && strcmp(lease_net, net) != 0) return WIFI_DHCP_RESTART;
    if (strcmp(bssid, last_bssid) == 0) return WIFI_DHCP_KEEP;
    return last_bssid[0] || forced ? WIFI_DHCP_RENEW : WIFI_DHCP_KEEP;
}

// ================================================================================================= //
//   Network Time (SNTP)

#define WIFI_NTP_TO_UNIX 2208988800u     // 1900 to 1970 in seconds
#define WIFI_TIME_FLOOR 1767225600.0     // 2026-01-01: no answer is older than this build
#define WIFI_TIME_CEIL 2145916800.0      // 2038-01-01: the kernel's seconds end that month

// Client request; the nonce goes in the transmit time (the clock may be years off)
static void wifi_ntp_request(unsigned char pkt[48], const unsigned char nonce[8])
{
    memset(pkt, 0, 48);
    pkt[0] = 0x23;                       // no warning, version 4, client
    memcpy(pkt + 40, nonce, 8);
}

// Server's time from its answer, 0 if it is the answer to this request
static int wifi_ntp_answer(const unsigned char* p, size_t n, const unsigned char nonce[8], double* unix_time)
{
    if (n < 48) return -1;
    if ((p[0] & 7) != 4 || (p[0] >> 6) == 3) return -1;      // not a server, or its clock is not set
    if (p[1] == 0 || p[1] > 15) return -1;                    // kiss-of-death or unsynchronised
    if (memcmp(p + 24, nonce, 8) != 0) return -1;             // not our request
    unsigned long s = (unsigned long)p[40] << 24 | (unsigned long)p[41] << 16 | (unsigned long)p[42] << 8 | p[43];
    unsigned long f = (unsigned long)p[44] << 24 | (unsigned long)p[45] << 16 | (unsigned long)p[46] << 8 | p[47];
    if (s == 0 && f == 0) return -1;
    // Era 1 (from 2036) wraps the seconds
    double t = (double)s - WIFI_NTP_TO_UNIX + f / 4294967296.0;
    if (t < WIFI_TIME_FLOOR - 4294967296.0 * 0.5) t += 4294967296.0;
    if (t < WIFI_TIME_FLOOR || t > WIFI_TIME_CEIL) return -1;
    *unix_time = t;
    return 0;
}

#endif
