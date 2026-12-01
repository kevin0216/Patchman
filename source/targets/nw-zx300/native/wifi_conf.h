/* Patchman NW-ZX300: copied from Cinder (cinder-home/src/wifi_conf.h), Required Notice: Copyright (c) 2026
 * superwilso (https://github.com/superwilso/Cinder), PolyForm Noncommercial 1.0.0 (source/LICENSES).
 * Changes: WIFI_CA may be set by the includer. r42: a personal network is saved as WPA-PSK only
 * (no SAE, no ieee80211w: the ZX300's driver can do neither, see "Security" below), older blocks
 * lose their SAE (wifi_conf_nosae), and the security of a scanned network is read from
 * wpa_supplicant's scan flags (wifi_flags_mask, wifi_sec_class, wifi_sec_refusal). r43: which
 * access point of the same network to roam to (wifi_roam_choose; see "Roaming" at the end).
 *
 * wifi_conf.h — the saved-network list (wpa_supplicant's wpa.conf) as text: build one network,
 * drop one by name, and read /contents/cinder_wifi.txt (#55, plaquette: "import Wi-Fi passwords
 * from a file", "networks that need a username and password"). Pure string work, so
 * source/tests/zx300-wifid/test-wifi-conf.c checks the same code wifid runs.
 *
 * cinder_wifi.txt, one network a line ('#' starts a comment):
 *   Name | password                                  WPA2 personal, also a WPA2/WPA3 mixed-mode
 *                                                    network (no password: open)
 *   Name | username | password                       WPA2 enterprise (PEAP or TTLS, MSCHAPv2)
 *   Name | username | password | example.ac.uk       ...and the server's certificate is checked
 *                                                    against that domain
 * Without a domain the server is not checked, as a phone does when told "do not validate". */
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

/* One network block. user empty: personal (pass empty: open). Returns the length, or -1 when a
 * field is not usable (the reason in *why). */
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

/* conf without the network named ssid_hex, into out (cap bytes). Returns the length. A network
 * saved by hand or by an older Cinder names itself in quotes (ssid="Home"), so that form counts too. */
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

/* Split one line of cinder_wifi.txt in place. Returns 1 for a network, 0 for a blank or comment. */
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

/* ---- r42: security -------------------------------------------------------------------------------
 * What the ZX300 can join is set by its driver (MediaTek's CONSYS wlan_mt from Sony's NW-ZX300 GPL
 * tree, wifi-zx300/). It joins through cfg80211's connect call only: it has no auth op (so
 * wpa_supplicant cannot run SAE itself) and does not offer NL80211_FEATURE_SAE, and the kernel's
 * cfg80211 (backports 3.17) has no SAE offload. mtk_cfg80211_connect takes the 802.1X and PSK AKMs
 * only (-EINVAL for any other); its join state machine knows Open System and Shared Key
 * authentication only. It is built without 802.11w (CFG_SUPPORT_802_11W 0) and writes its own RSN
 * element with capabilities 0, so management frame protection is never negotiated, whatever
 * wpa_supplicant is told (ieee80211w=1 only made wpa_cli STATUS say pmf=1). So: open networks, WPA
 * and WPA2 personal (PSK), and a WPA2/WPA3 mixed-mode network over its WPA2 side. Not WPA3-only
 * (SAE), Enhanced Open (OWE), WPA2 with only PSK-SHA256 or FT, nor WEP (wpa_supplicant 2.12 is built
 * without it); enterprise (802.1X) needs a user name, which the Wi-Fi page does not ask for.
 *
 * wpa_supplicant 2.12 shows security in SCAN_RESULTS' flags, one [PROTO-AKM+AKM...-CIPHERS] per
 * element (PROTO WPA, WPA2, or RSN on a mesh), then [SAE-H2E], [OWE-TRANS-OPEN], [WEP], [ESS]...:
 *   [WPA2-PSK-CCMP][ESS]                WPA2          [WPA2-PSK+SAE-CCMP][SAE-H2E][ESS]  WPA2/WPA3
 *   [WPA2-SAE-CCMP][SAE-H2E][ESS]       WPA3 only     [WPA2-OWE-CCMP][ESS]               Enhanced Open
 *   [OWE-TRANS-OPEN][ESS]               open (the open side of an OWE transition network)
 * AKM names may contain '-' (PSK-SHA256, SAE-EXT-KEY), so each is matched whole: the longest known
 * name followed by '+', '-' (the ciphers) or ']'. */
#define WIFI_AKM_PSK     0x001u   /* plain PSK: the only personal AKM the driver joins with */
#define WIFI_AKM_SAE     0x002u   /* SAE in any form: WPA3-Personal */
#define WIFI_AKM_PSK_ALT 0x004u   /* PSK-SHA256, FT/PSK: WPA2 forms the driver does not take */
#define WIFI_AKM_EAP     0x008u   /* 802.1X in any form */
#define WIFI_AKM_OWE     0x010u   /* Enhanced Open */
#define WIFI_AKM_OTHER   0x020u   /* FILS, DPP, None, or an element wpa_supplicant could not parse ("?") */
#define WIFI_SEC_RSN_PSK 0x040u   /* the plain PSK is offered in an RSN (WPA2) element */
#define WIFI_SEC_WPA     0x080u   /* a WPA or RSN element at all */
#define WIFI_SEC_WEP     0x100u
#define WIFI_SEC_OPEN    0x200u   /* an access point with neither (open, or OWE transition's open side) */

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
    for (const char* g = strchr(flags, '['); g; g = strchr(g + 1, '[')) {
        const char* p;
        int rsn = 1;
        if (!strncmp(g, "[WPA2-", 6)) p = g + 6;
        else if (!strncmp(g, "[RSN-", 5)) p = g + 5;
        else if (!strncmp(g, "[WPA-", 5)) { p = g + 5; rsn = 0; }
        else { if (!strncmp(g, "[WEP]", 5)) m |= WIFI_SEC_WEP; continue; }
        m |= WIFI_SEC_WPA;
        for (;;) {
            size_t best = 0;
            unsigned bit = WIFI_AKM_OTHER;     /* (no known name here: "?" or a newer AKM) */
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

/* The class wifid shows (wifi.json "security") for the flags of every access point of one name,
 * their masks or'ed: joinable "open", "wpa" (WPA1 only), "wpa2", "wpa2wpa3" (mixed mode, joined
 * over WPA2-PSK); not joinable "wpa3", "owe", "eap" (unless saved by hand), "wep", "other". */
static const char* wifi_sec_class(unsigned m)
{
    if (m & WIFI_AKM_PSK) return !(m & WIFI_SEC_RSN_PSK) ? "wpa" : (m & WIFI_AKM_SAE) ? "wpa2wpa3" : "wpa2";
    if (m & WIFI_SEC_OPEN) return "open";     /* (beside an OWE or WPA3 access point of the same name) */
    if (m & WIFI_AKM_SAE) return "wpa3";
    if (m & WIFI_AKM_OWE) return "owe";
    if (m & WIFI_AKM_EAP) return "eap";
    if (m & WIFI_SEC_WPA) return "other";
    if (m & WIFI_SEC_WEP) return "wep";
    return "open";
}

/* Why a network of class cls cannot be joined (saved: it is in wpa.conf already), or NULL. The same
 * English text is a key of ui/wifi/WifiText.js, which translates it. */
static const char* wifi_sec_refusal(const char* cls, int saved)
{
    static const char* const why[][2] = {
        { "wpa3", "WPA3-only networks are not supported by this Walkman's Wi-Fi; set the router to WPA2/WPA3 mixed mode." },
        { "owe", "Enhanced Open (OWE) networks are not supported by this Walkman's Wi-Fi." },
        { "eap", "Enterprise (802.1X) networks, which need a user name, are not supported." },
        { "wep", "WEP networks are not supported." },
        { "other", "This network's security is not supported by this Walkman's Wi-Fi." },
    };
    if (saved && !strcmp(cls, "eap")) return NULL;    /* (a network saved by hand may have the user name) */
    for (size_t i = 0; i < sizeof why / sizeof why[0]; i++)
        if (!strcmp(cls, why[i][0])) return why[i][1];
    return NULL;
}

/* Debug mode (wifid): one event from wpa_supplicant's control socket as a line for wifid.log, into
 * out (cap bytes); 0 if it is not one that tells how an association went. Each kept event becomes a
 * fixed phrase plus the fields listed for it; a field is taken from its last occurrence (the SSID, in
 * the events that carry one, comes before the fields: "id=0 ssid=\"...\" auth_failures=1 duration=10
 * reason=WRONG_KEY") and only if its value is 1 to 24 letters, digits, '_' or '-'. A few fixed
 * messages keep their end (a cipher or key management word, a hex bitmap). Never an SSID or BSSID. */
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
    char m[2048], f[48];           /* (wifid reads events into 2048 bytes) */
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

/* One line [l, e) of a network block: if it is key_mgmt=... naming SAE in some form beside something
 * else, that value without the SAE into v (cap bytes) and 1; else 0. */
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

/* conf with SAE taken out of every network's key_mgmt that names something else too, and those
 * networks' ieee80211w=1 with it, into out (cap bytes, more than strlen(conf)). r14 to r41 saved a
 * personal network as "key_mgmt=WPA-PSK SAE" with "ieee80211w=1": nothing the driver can use, and
 * with SAE listed wpa_supplicant 2.12 picks a WPA3-only access point of that name and then stops at
 * "WPA: Failed to select authenticated key management type" without trying another. Blocks with
 * only SAE stay as they are (taking it out would leave none). Returns how many networks changed,
 * or -1 if out is too small. */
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

/* ---- r43: Roaming between the access points of one network ---------------------------------------
 * Nothing roamed before r43 (wifi-zx300/FINDINGS.md, "Roaming"). The driver tells cfg80211 that it
 * roams by itself (gl_init.c: WIPHY_FLAG_SUPPORTS_FW_ROAM, so nl80211 reports
 * NL80211_ATTR_ROAM_SUPPORT), and wpa_supplicant 2.12 then leaves the choice of access point to it
 * ("Using driver-based roaming"): it connects by name only, never starts a bgscan module and never
 * decides to roam (wpas_driver_bss_selection). But the driver's roaming is switched off in its source:
 * ais_fsm.c, on joining, "Remove roaming function due to customer request", roamingFsmRunEventStart()
 * commented out, so the firmware is never asked to watch the signal. The link stayed on its access
 * point until it was lost. 802.11r (FT), 802.11k and 802.11v cannot work with this driver
 * (FINDINGS.md). So wifid roams, the way its 5 GHz switch already changes access point (wifid.c,
 * rejoin()): while the link is at WIFI_ROAM_WEAK or weaker it scans now and then, and moves to another
 * access point of the same network that is clearly stronger in that scan. The choice is made here
 * (pure, tested by tests/zx300-wifid); the moving is in wifid.c. */
#define WIFI_ROAM_WEAK (-70)       /* dBm: at this or weaker, look for a better access point */

/* How much stronger (dB) another access point must be heard than the current one, at the current
 * one's cur dBm. A move costs about a second without traffic (and a new key handshake), and one
 * scan's readings vary by a few dB: more while the link still works, less when it is failing. */
static int wifi_roam_margin(int cur)
{
    return cur <= -82 ? 5 : cur <= -76 ? 8 : 10;
}

/* Whether an access point whose scan flags give mask m (wifi_flags_mask) can be joined with the key
 * management of the current link, as wpa_supplicant's STATUS names it ("WPA2-PSK", "WPA-PSK", "NONE",
 * "WPA2/IEEE 802.1X/EAP"). Anything else: no (the link stays). */
static int wifi_roam_compatible(unsigned m, const char* key_mgmt)
{
    if (!strcmp(key_mgmt, "NONE")) return (m & WIFI_SEC_OPEN) != 0;
    if (!strcmp(key_mgmt, "WPA2-PSK") || !strcmp(key_mgmt, "WPA-PSK")) return (m & WIFI_AKM_PSK) != 0;
    if (strstr(key_mgmt, "802.1X")) return (m & WIFI_AKM_EAP) != 0;
    return 0;
}

struct wifi_roam_pick {
    char bssid[24];     /* the access point to move to */
    int signal, freq;   /* as heard in the scan */
    int cur;            /* the current access point: as heard in the same scan, else the link's signal */
    int others;         /* other access points of the network heard that the link could use */
};

/* From wpa_supplicant's SCAN_RESULTS text r (cut up in place): the access point of the network named
 * ssid (as wpa_supplicant prints names: the same in STATUS and SCAN_RESULTS) to move to from cur_bssid,
 * whose link has link_dbm: the strongest other one at min_freq MHz or above that key_mgmt can join
 * and that is not one of the nskip in skip, if it is at least wifi_roam_margin() stronger than the
 * current one. Returns 1 with *p filled; 0 when there is none (p->cur and p->others still say what
 * was heard). */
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
        if (k < 4 || !f[4] || !strchr(f[0], ':') || strcmp(f[4], ssid) != 0) continue;   /* (the header; other names) */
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
#endif
