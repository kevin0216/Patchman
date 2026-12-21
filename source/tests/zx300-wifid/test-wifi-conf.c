// wifid text handling host test (native/wifi_conf.h)
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WIFI_CA "/test/cacert.pem"
#include "wifi_conf.h"

// ================================================================================================= //
//   Check Helpers

static int fails, checks;

static void same(const char* what, const char* got, const char* want)
{
    checks++;
    if (strcmp(got ? got : "(null)", want ? want : "(null)") != 0) {
        fails++;
        printf("not ok - %s\n  got:  %s\n  want: %s\n", what, got ? got : "(null)", want ? want : "(null)");
    }
}

static void yes(const char* what, int ok)
{
    checks++;
    if (!ok) { fails++; printf("not ok - %s\n", what); }
}

// ================================================================================================= //
//   Security Class and Refusals

// Class of one AP's flags, or of several APs of one name (masks or'ed)
static const char* cls(const char* flags) { return wifi_sec_class(wifi_flags_mask(flags)); }
static const char* cls2(const char* a, const char* b) { return wifi_sec_class(wifi_flags_mask(a) | wifi_flags_mask(b)); }

static void flags(void)
{
    static const char* const t[][2] = {
        // WPA2 personal and WPA2/WPA3 mixed (joined over WPA2-PSK)
        { "[WPA2-PSK-CCMP][ESS]", "wpa2" },
        { "[WPA2-PSK-CCMP][WPS][ESS]", "wpa2" },
        { "[WPA2-PSK-CCMP-preauth][ESS]", "wpa2" },
        { "[WPA2-PSK+PSK-SHA256-CCMP][ESS]", "wpa2" },
        { "[WPA-PSK-CCMP+TKIP][WPA2-PSK-CCMP+TKIP][ESS]", "wpa2" },
        { "[WPA2-PSK+SAE-CCMP][ESS]", "wpa2wpa3" },
        { "[WPA2-PSK+SAE-CCMP][SAE-H2E][ESS]", "wpa2wpa3" },
        { "[WPA2-PSK+PSK-SHA256+SAE-CCMP][SAE-H2E][ESS]", "wpa2wpa3" },
        { "[WPA2-PSK+FT/PSK+SAE+FT/SAE-CCMP][ESS]", "wpa2wpa3" },
        { "[WPA2-SAE+PSK-CCMP][ESS]", "wpa2wpa3" },                // order doesn't matter
        // WPA (version 1) only
        { "[WPA-PSK-TKIP][ESS]", "wpa" },
        // WPA3 only (SAE without plain PSK)
        { "[WPA2-SAE-CCMP][ESS]", "wpa3" },
        { "[WPA2-SAE-CCMP][SAE-H2E][ESS]", "wpa3" },
        { "[WPA2-SAE-CCMP][SAE-H2E][SAE-PK][ESS]", "wpa3" },
        { "[WPA2-SAE+SAE-EXT-KEY-CCMP+GCMP-256][SAE-H2E][ESS]", "wpa3" },
        { "[WPA2-SAE-EXT-KEY-GCMP-256][SAE-H2E][ESS]", "wpa3" },
        { "[WPA2-FT/SAE+SAE-CCMP][ESS]", "wpa3" },
        { "[WPA2-PSK-SHA256+SAE-CCMP][ESS]", "wpa3" },             // no plain PSK, driver can't
        { "[RSN-SAE-CCMP][MESH]", "wpa3" },
        // Enhanced Open
        { "[WPA2-OWE-CCMP][ESS]", "owe" },
        { "[WPA2-OWE-CCMP][OWE-TRANS][ESS]", "owe" },
        { "[OWE-TRANS-OPEN][ESS]", "open" },                       // its open side
        // Enterprise
        { "[WPA2-EAP-CCMP][ESS]", "eap" },
        { "[WPA2-EAP+EAP-SHA256-CCMP][ESS]", "eap" },
        { "[WPA2-EAP-SUITE-B-192-GCMP-256][ESS]", "eap" },
        { "[WPA2-FT/EAP+EAP-CCMP][ESS]", "eap" },
        // WPA2 forms the driver or wpa_supplicant can't take
        { "[WPA2-PSK-SHA256-CCMP][ESS]", "other" },
        { "[WPA2-FT/PSK-CCMP][ESS]", "other" },
        { "[WPA2-DPP-CCMP][ESS]", "other" },
        { "[WPA2-FILS-SHA256-CCMP][ESS]", "other" },
        { "[WPA2-?][ESS]", "other" },
        // Open and WEP
        { "[WEP][ESS]", "wep" },
        { "[ESS]", "open" },
        { "[ESS][P2P]", "open" },
        { "", "open" },
    };
    for (size_t i = 0; i < sizeof t / sizeof t[0]; i++) {
        char what[160];
        snprintf(what, sizeof what, "class of %s", t[i][0]);
        same(what, cls(t[i][0]), t[i][1]);
    }
    // PSK-SHA256 alone isn't PSK
    yes("PSK-SHA256 is not PSK", !(wifi_flags_mask("[WPA2-PSK-SHA256-CCMP][ESS]") & WIFI_AKM_PSK));
    yes("SAE-EXT-KEY is SAE", wifi_flags_mask("[WPA2-SAE-EXT-KEY-GCMP-256][ESS]") & WIFI_AKM_SAE);
    // Several APs of one name, joinable if one is
    same("WPA3-only + mixed AP", cls2("[WPA2-SAE-CCMP][SAE-H2E][ESS]", "[WPA2-PSK+SAE-CCMP][ESS]"), "wpa2wpa3");
    same("WPA3-only + WPA2 AP", cls2("[WPA2-SAE-CCMP][ESS]", "[WPA2-PSK-CCMP][ESS]"), "wpa2wpa3");
    same("OWE + its open side, one name", cls2("[WPA2-OWE-CCMP][OWE-TRANS][ESS]", "[OWE-TRANS-OPEN][ESS]"), "open");
    same("open + WPA2 AP", cls2("[ESS]", "[WPA2-PSK-CCMP][ESS]"), "wpa2");
    same("two WPA3-only APs", cls2("[WPA2-SAE-CCMP][ESS]", "[WPA2-SAE-CCMP][SAE-H2E][ESS]"), "wpa3");
}

static void refusals(void)
{
    const char* wpa3 = "WPA3-only networks are not supported by this Walkman's Wi-Fi; set the router to WPA2/WPA3 mixed mode.";
    same("refuse wpa3", wifi_sec_refusal("wpa3", 0), wpa3);
    same("refuse wpa3, saved", wifi_sec_refusal("wpa3", 1), wpa3);
    same("refuse owe", wifi_sec_refusal("owe", 0), "Enhanced Open (OWE) networks are not supported by this Walkman's Wi-Fi.");
    same("refuse wep", wifi_sec_refusal("wep", 0), "WEP networks are not supported.");
    same("refuse other", wifi_sec_refusal("other", 1), "This network's security is not supported by this Walkman's Wi-Fi.");
    same("refuse eap", wifi_sec_refusal("eap", 0), "Enterprise (802.1X) networks, which need a user name, are not supported.");
    same("eap saved by hand: connect", wifi_sec_refusal("eap", 1), NULL);
    static const char* const ok[] = { "open", "wpa", "wpa2", "wpa2wpa3" };
    for (size_t i = 0; i < 4; i++) { same(ok[i], wifi_sec_refusal(ok[i], 0), NULL); same(ok[i], wifi_sec_refusal(ok[i], 1), NULL); }
}

// ================================================================================================= //
//   Saved Networks

// New network blocks
static void blocks(void)
{
    char b[512];
    const char* why = "";
    int n = wifi_block(b, sizeof b, "4d794e6574", "", "correct horse battery", "", &why);
    same("personal block: WPA-PSK only, no SAE, no ieee80211w", n > 0 ? b : why,
         "network={\n ssid=4d794e6574\n key_mgmt=WPA-PSK\n psk=\"correct horse battery\"\n}\n");
    yes("personal block length", n == (int)strlen(b));
    n = wifi_block(b, sizeof b, "4d794e6574", "", "", "", &why);
    same("open block", n > 0 ? b : why, "network={\n ssid=4d794e6574\n key_mgmt=NONE\n}\n");
    n = wifi_block(b, sizeof b, "4d794e6574", "", "short", "", &why);
    yes("short password refused", n < 0 && !strcmp(why, "a WPA password is 8 to 63 characters"));
}

// SAE clean-up of wpa.conf
static void nosae(void)
{
    // Old wifid file: one "WPA-PSK SAE" network (wifid's), three WPA-PSK
    const char* r41 =
        "ctrl_interface=/tmp/patchman-wifi/run/ctrl\nupdate_config=0\n"
        "network={\n ssid=4e6574410a\n key_mgmt=WPA-PSK\n psk=\"aaaaaaaaaa\"\n}\n"
        "network={\n ssid=4e65744201\n key_mgmt=WPA-PSK SAE\n ieee80211w=1\n psk=\"bbbbbbbbbb\"\n}\n"
        "network={\n ssid=4e65744302\n key_mgmt=WPA-PSK\n psk=\"cccccccccc\"\n}\n"
        "network={\n\tssid=\"Made up\"\n\tkey_mgmt=WPA-PSK\n\tpsk=\"dddddddddd\"\n}\n";
    const char* want =
        "ctrl_interface=/tmp/patchman-wifi/run/ctrl\nupdate_config=0\n"
        "network={\n ssid=4e6574410a\n key_mgmt=WPA-PSK\n psk=\"aaaaaaaaaa\"\n}\n"
        "network={\n ssid=4e65744201\n key_mgmt=WPA-PSK\n psk=\"bbbbbbbbbb\"\n}\n"
        "network={\n ssid=4e65744302\n key_mgmt=WPA-PSK\n psk=\"cccccccccc\"\n}\n"
        "network={\n\tssid=\"Made up\"\n\tkey_mgmt=WPA-PSK\n\tpsk=\"dddddddddd\"\n}\n";
    char out[2048], again[2048];
    int n = wifi_conf_nosae(r41, out, sizeof out);
    yes("r41 file: one network changed", n == 1);
    same("r41 file without SAE", out, want);
    n = wifi_conf_nosae(out, again, sizeof again);
    yes("a second pass changes nothing", n == 0 && !strcmp(again, out));

    // Hand-made: tabs, SAE first, other SAE forms, ieee80211w kept
    const char* hand =
        "network={\n\tssid=\"Made up\"\n\tieee80211w=1\n\tkey_mgmt=SAE WPA-PSK FT-SAE SAE-EXT-KEY\n\tpsk=\"x2345678\"\n}\n"
        "network={\n ssid=41\n key_mgmt=SAE\n ieee80211w=2\n sae_password=\"x2345678\"\n}\n"
        "network={\n ssid=42\n key_mgmt=WPA-PSK FT-SAE-EXT-KEY\n ieee80211w=2\n psk=\"x2345678\"\n}\n"
        "network={\n ssid=43\n key_mgmt=WPA-PSK\n ieee80211w=1\n psk=\"x2345678\"\n}\n";
    const char* hand_want =
        "network={\n\tssid=\"Made up\"\n\tkey_mgmt=WPA-PSK\n\tpsk=\"x2345678\"\n}\n"
        "network={\n ssid=41\n key_mgmt=SAE\n ieee80211w=2\n sae_password=\"x2345678\"\n}\n"
        "network={\n ssid=42\n key_mgmt=WPA-PSK\n ieee80211w=2\n psk=\"x2345678\"\n}\n"
        "network={\n ssid=43\n key_mgmt=WPA-PSK\n ieee80211w=1\n psk=\"x2345678\"\n}\n";
    n = wifi_conf_nosae(hand, out, sizeof out);
    yes("by hand: two networks changed (SAE alone stays)", n == 2);
    same("by hand without SAE", out, hand_want);

    yes("nothing to change", wifi_conf_nosae("ctrl_interface=x\n", out, sizeof out) == 0 && !strcmp(out, "ctrl_interface=x\n"));
    yes("empty file", wifi_conf_nosae("", out, sizeof out) == 0 && !strcmp(out, ""));
    yes("output too small", wifi_conf_nosae(r41, out, 10) == -1);
    // Block without its closing line (cut file)
    n = wifi_conf_nosae("network={\n ssid=41\n key_mgmt=WPA-PSK SAE\n ieee80211w=1\n psk=\"x2345678\"\n", out, strlen(r41) + 1);
    yes("unclosed block", n == 1 && !strcmp(out, "network={\n ssid=41\n key_mgmt=WPA-PSK\n psk=\"x2345678\"\n"));
}

// Forget drops the block (wifid's hex form and a hand-made quoted one)
static void drop(void)
{
    const char* c = "ctrl_interface=x\nnetwork={\n ssid=41\n key_mgmt=NONE\n}\n"
                    "network={\n ssid=4e6574\n key_mgmt=WPA-PSK\n psk=\"x2345678\"\n}\n"
                    "network={\n ssid=\"Net\"\n key_mgmt=NONE\n}\n";
    char out[512];
    wifi_conf_drop(c, "4e6574", out, sizeof out);
    same("forget", out, "ctrl_interface=x\nnetwork={\n ssid=41\n key_mgmt=NONE\n}\n");
}

// ================================================================================================= //
//   Log Filter

// Debug log event filter (name and address never come through)
static void events(void)
{
    static const char* const t[][2] = {
        { "<3>CTRL-EVENT-ASSOC-REJECT bssid=02:11:22:33:44:55 status_code=1", "event: association rejected status_code=1" },
        { "<3>CTRL-EVENT-ASSOC-REJECT bssid=02:11:22:33:44:55 status_code=1 timeout", "event: association rejected status_code=1 timeout" },
        { "<3>CTRL-EVENT-ASSOC-REJECT status_code=31", "event: association rejected status_code=31" },
        { "<3>CTRL-EVENT-DISCONNECTED bssid=02:11:22:33:44:55 reason=2", "event: disconnected reason=2" },
        { "<3>CTRL-EVENT-DISCONNECTED bssid=02:11:22:33:44:55 reason=3 locally_generated=1", "event: disconnected reason=3 locally_generated=1" },
        { "<3>CTRL-EVENT-SSID-TEMP-DISABLED id=0 ssid=\"Secret Home\" auth_failures=1 duration=10 reason=WRONG_KEY",
          "event: network disabled for a while reason=WRONG_KEY auth_failures=1 duration=10" },
        // Name that looks like fields, the real fields after it win
        { "<3>CTRL-EVENT-SSID-TEMP-DISABLED id=1 ssid=\"x reason=Secret duration=Home\" auth_failures=2 duration=20 reason=CONN_FAILED",
          "event: network disabled for a while reason=CONN_FAILED auth_failures=2 duration=20" },
        { "<3>CTRL-EVENT-SSID-REENABLED id=0 ssid=\"Secret Home\"", "event: network enabled again" },
        { "<3>CTRL-EVENT-NETWORK-NOT-FOUND ", "event: no access point of the network in the scan" },
        { "<3>CTRL-EVENT-CONNECTED - Connection to 02:11:22:33:44:55 completed [id=0 id_str=]", "event: connected" },
        { "<3>CTRL-EVENT-SCAN-FAILED ret=-16 retry=1", "event: scan failed ret=-16" },
        { "<3>CTRL-EVENT-TRANSITION-DISABLE 01", "event: the access point turns off transition mode, bitmap 01" },
        { "<3>Trying to associate with 02:11:22:33:44:55 (SSID='Secret Home' freq=2462 MHz)", "event: trying to associate freq=2462" },
        { "<3>Trying to associate with 02:11:22:33:44:55 (SSID='freq=1234 x' freq=2412 MHz)", "event: trying to associate freq=2412" },
        { "<3>Associated with 02:11:22:33:44:55", "event: associated" },
        { "<3>WPA: Key negotiation completed with 02:11:22:33:44:55 [PTK=CCMP GTK=CCMP]", "event: key negotiation completed [PTK=CCMP GTK=CCMP]" },
        { "<3>WPA: 4-Way Handshake failed - pre-shared key may be incorrect", "event: 4-way handshake failed (the password may be wrong)" },
        { "<4>WPA: Failed to select authenticated key management type", "event: wpa_supplicant failed to select authenticated key management type" },
        { "<4>WPA: Failed to set WPA key management and encryption suites", "event: wpa_supplicant failed to set key management and ciphers" },
        { "<3>Association request to the driver failed", "event: the driver refused the association request" },
    };
    char out[256];
    for (size_t i = 0; i < sizeof t / sizeof t[0]; i++) {
        int kept = wifi_event_line(t[i][0], out, sizeof out);
        same(t[i][0], kept ? out : "(not logged)", t[i][1]);
        yes("no name or address in the line", !strstr(out, "Secret") && !strstr(out, "Home") && !strstr(out, "02:11"));
    }
    static const char* const dropped[] = {
        "<3>CTRL-EVENT-SCAN-STARTED ", "<3>CTRL-EVENT-SCAN-RESULTS ", "<3>CTRL-EVENT-BSS-ADDED 3 02:11:22:33:44:55",
        "<3>CTRL-EVENT-REGDOM-CHANGE init=CORE type=WORLD", "<2>SME: Trying to authenticate with 02:11:22:33:44:55 (SSID='Secret')",
        "<3>WPS-AP-AVAILABLE ", "something else",
    };
    for (size_t i = 0; i < sizeof dropped / sizeof dropped[0]; i++) yes(dropped[i], !wifi_event_line(dropped[i], out, sizeof out));
}

// ================================================================================================= //
//   Roaming Choice

// wifi_roam_choose over wpa_supplicant 2.12 SCAN_RESULTS
static int choose(const char* scan, const char* ssid, const char* cur, const char* km, int link, int min_freq,
                  const char (*skip)[24], int nskip, struct wifi_roam_pick* p)
{
    static char buf[4096];
    snprintf(buf, sizeof buf, "%s", scan);
    return wifi_roam_choose(buf, ssid, cur, km, link, min_freq, skip, nskip, p);
}

static void roam(void)
{
    // Margin by signal
    yes("margin at -60", wifi_roam_margin(-60) == 10);
    yes("margin at -70", wifi_roam_margin(-70) == 10);
    yes("margin at -75", wifi_roam_margin(-75) == 10);
    yes("margin at -76", wifi_roam_margin(-76) == 8);
    yes("margin at -81", wifi_roam_margin(-81) == 8);
    yes("margin at -82", wifi_roam_margin(-82) == 5);
    yes("margin at -95", wifi_roam_margin(-95) == 5);

    // Compatible with the link's key management
    unsigned psk = wifi_flags_mask("[WPA2-PSK-CCMP][ESS]"), mixed = wifi_flags_mask("[WPA2-PSK+SAE-CCMP][SAE-H2E][ESS]");
    unsigned sae = wifi_flags_mask("[WPA2-SAE-CCMP][SAE-H2E][ESS]"), open = wifi_flags_mask("[ESS]");
    unsigned eap = wifi_flags_mask("[WPA2-EAP-CCMP][ESS]"), wpa1 = wifi_flags_mask("[WPA-PSK-TKIP][ESS]");
    unsigned ftonly = wifi_flags_mask("[WPA2-FT/PSK-CCMP][ESS]"), owe_open = wifi_flags_mask("[OWE-TRANS-OPEN][ESS]");
    yes("WPA2-PSK link to a WPA2 AP", wifi_roam_compatible(psk, "WPA2-PSK"));
    yes("WPA2-PSK link to a WPA2/WPA3 AP", wifi_roam_compatible(mixed, "WPA2-PSK"));
    yes("WPA2-PSK link to a WPA1 AP", wifi_roam_compatible(wpa1, "WPA2-PSK"));
    yes("WPA-PSK link to a WPA2 AP", wifi_roam_compatible(psk, "WPA-PSK"));
    yes("not to a WPA3-only AP", !wifi_roam_compatible(sae, "WPA2-PSK"));
    yes("not to an FT-only AP", !wifi_roam_compatible(ftonly, "WPA2-PSK"));
    yes("not to an open AP from WPA2", !wifi_roam_compatible(open, "WPA2-PSK"));
    yes("open link to an open AP", wifi_roam_compatible(open, "NONE"));
    yes("open link to OWE transition's open side", wifi_roam_compatible(owe_open, "NONE"));
    yes("not to a WPA2 AP from an open link", !wifi_roam_compatible(psk, "NONE"));
    yes("802.1X link to an EAP AP", wifi_roam_compatible(eap, "WPA2/IEEE 802.1X/EAP"));
    yes("not to a PSK AP from 802.1X", !wifi_roam_compatible(psk, "WPA2/IEEE 802.1X/EAP"));
    yes("unknown key management: stay", !wifi_roam_compatible(psk, "FT-PSK") && !wifi_roam_compatible(psk, "SAE")
        && !wifi_roam_compatible(psk, ""));

    const char* scan =
        "bssid / frequency / signal level / flags / ssid\n"
        "02:00:00:00:00:01\t2412\t-78\t[WPA2-PSK+SAE-CCMP][ESS]\tHome Net\n"      // current one
        "02:00:00:00:00:02\t2437\t-69\t[WPA2-PSK+SAE-CCMP][ESS]\tHome Net\n"
        "02:00:00:00:00:03\t2462\t-71\t[WPA2-PSK-CCMP][WPS][ESS]\tHome Net\n"
        "02:00:00:00:00:04\t5180\t-50\t[WPA2-SAE-CCMP][SAE-H2E][ESS]\tHome Net\n"  // WPA3 only, not joinable
        "02:00:00:00:00:05\t2422\t-40\t[WPA2-PSK-CCMP][ESS]\tHome Net 5G\n"         // another name
        "02:00:00:00:00:06\t2442\t-45\t[WPA2-PSK-CCMP][ESS]\tHome Ne\n"
        "02:00:00:00:00:07\t5745\t-74\t[WPA2-PSK-CCMP][ESS]\tHome Net\n"
        "02:00:00:00:00:08\t2412\t-30\t[ESS]\t\n";                                   // hidden
    struct wifi_roam_pick p;
    int got = choose(scan, "Home Net", "02:00:00:00:00:01", "WPA2-PSK", -80, 0, NULL, 0, &p);
    yes("the strongest joinable AP of the name, 9 dB stronger at -78", got && !strcmp(p.bssid, "02:00:00:00:00:02")
        && p.signal == -69 && p.freq == 2437 && p.cur == -78 && p.others == 3);
    // Current AP's reading from the same scan counts, not the link's own
    got = choose(scan, "Home Net", "02:00:00:00:00:01", "WPA2-PSK", -90, 0, NULL, 0, &p);
    yes("the scan's reading of the current AP", got && p.cur == -78);
    got = choose(scan, "Home Net", "02:00:00:00:00:0A", "WPA2-PSK", -78, 0, NULL, 0, &p);
    yes("current AP not in the scan: the link's signal", got && p.cur == -78 && p.others == 4);
    got = choose("02:aa:bb:00:00:01\t2412\t-80\t[WPA2-PSK-CCMP][ESS]\tN\n02:aa:bb:00:00:02\t2437\t-60\t[WPA2-PSK-CCMP][ESS]\tN\n",
                 "N", "02:AA:BB:00:00:01", "WPA2-PSK", -50, 0, NULL, 0, &p);
    yes("the current BSSID matched whatever its case", got && p.cur == -80 && p.others == 1 && !strcmp(p.bssid, "02:aa:bb:00:00:02"));
    // Not enough (at -72 another needs -62)
    got = choose(scan, "Home Net", "02:00:00:00:00:0a", "WPA2-PSK", -72, 0, NULL, 0, &p);
    yes("9 dB at -72 is not enough", !got && p.bssid[0] == 0 && p.cur == -72);
    got = choose(scan, "Home Net", "02:00:00:00:00:0a", "WPA2-PSK", -79, 0, NULL, 0, &p);
    yes("10 dB at -79 is enough", got && !strcmp(p.bssid, "02:00:00:00:00:02"));
    // Failed AP skipped (case-insensitive), next best only if strong enough
    static const char skip[2][24] = { "02:00:00:00:00:02", "02:00:00:00:00:FF" };
    got = choose(scan, "Home Net", "02:00:00:00:00:01", "WPA2-PSK", -80, 0, skip, 2, &p);
    yes("skip: the next one, 7 dB, is not enough at -78", !got && p.others == 2);
    got = choose(scan, "Home Net", "02:00:00:00:00:0a", "WPA2-PSK", -85, 0, skip, 2, &p);
    yes("skip: the next one at -85", got && !strcmp(p.bssid, "02:00:00:00:00:03"));
    static const char skip_uc[1][24] = { "02:00:00:00:00:0A" };
    got = choose("x\n02:00:00:00:00:0a\t2437\t-40\t[WPA2-PSK-CCMP][ESS]\tHome Net\n", "Home Net", "02:00:00:00:00:01",
                 "WPA2-PSK", -80, 0, skip_uc, 1, &p);
    yes("skip, the only one (upper case)", !got && p.others == 0);
    // If Bluetooth is on a 5 GHz link, then only 5 GHz
    got = choose(scan, "Home Net", "02:00:00:00:00:0a", "WPA2-PSK", -86, 4900, NULL, 0, &p);
    yes("5 GHz only", got && !strcmp(p.bssid, "02:00:00:00:00:07") && p.freq == 5745);
    got = choose(scan, "Home Net", "02:00:00:00:00:0a", "WPA2-PSK", -80, 4900, NULL, 0, &p);
    yes("5 GHz only, not enough", !got);
    // Current link's key management decides
    got = choose(scan, "Home Net", "02:00:00:00:00:0a", "NONE", -90, 0, NULL, 0, &p);
    yes("open link: none of these", !got && p.others == 0);
    got = choose(scan, "Home Net", "02:00:00:00:00:0a", "SAE", -90, 0, NULL, 0, &p);
    yes("unknown key management: none", !got);
    // Names escaped as wpa_supplicant does, compared whole
    got = choose("02:00:00:00:00:02\t2437\t-50\t[ESS]\tCaf\\xc3\\xa9\\t1\n02:00:00:00:00:03\t2437\t-40\t[ESS]\tCaf\\xc3\\xa9\n",
                 "Caf\\xc3\\xa9\\t1", "02:00:00:00:00:01", "NONE", -80, 0, NULL, 0, &p);
    yes("escaped name", got && !strcmp(p.bssid, "02:00:00:00:00:02"));
    // Nothing, or nothing usable
    yes("empty results", !choose("", "Home Net", "02:00:00:00:00:01", "WPA2-PSK", -80, 0, NULL, 0, &p) && p.others == 0 && p.cur == -80);
    yes("header only", !choose("bssid / frequency / signal level / flags / ssid\n", "Home Net", "x", "WPA2-PSK", -80, 0, NULL, 0, &p));
    yes("cut line", !choose("02:00:00:00:00:02\t2437\t-40\n", "Home Net", "x", "WPA2-PSK", -80, 0, NULL, 0, &p));
    yes("no final newline", choose("02:00:00:00:00:02\t2437\t-40\t[WPA2-PSK-CCMP][ESS]\tHome Net", "Home Net", "x",
                                   "WPA2-PSK", -80, 0, NULL, 0, &p) && p.signal == -40);
    yes("too long a BSSID is not taken", !choose("02:00:00:00:00:02:00:00:00:00:00:00\t2437\t-40\t[ESS]\tN\n", "N", "x",
                                                 "NONE", -80, 0, NULL, 0, &p));
}

// ================================================================================================= //
//   Translations

// Every wifid reason is a key in the Wi-Fi page's text table
static void translated(const char* js_path)
{
    FILE* f = fopen(js_path, "r");
    static char js[65536];
    size_t n = f ? fread(js, 1, sizeof js - 1, f) : 0;
    if (f) fclose(f);
    js[n] = 0;
    yes("WifiText.js read", n > 0);
    static const char* const cl[] = { "wpa3", "owe", "eap", "wep", "other" };
    for (size_t i = 0; i < sizeof cl / sizeof cl[0]; i++) {
        char key[256];
        snprintf(key, sizeof key, "\"%s\":", wifi_sec_refusal(cl[i], 0));
        char what[300];
        snprintf(what, sizeof what, "WifiText.js translates %s", key);
        yes(what, strstr(js, key) != NULL);
    }
}

// ================================================================================================= //
//   DHCP on a New Link

static void dhcp(void)
{
    const char* A = "02:00:00:00:00:01", *B = "02:00:00:00:00:02";
    yes("first join: the client's own lease", wifi_dhcp_step("", "686f6d65", "", A, 0) == WIFI_DHCP_KEEP);
    yes("same access point", wifi_dhcp_step("686f6d65", "686f6d65", A, A, 0) == WIFI_DHCP_KEEP);
    yes("roam in the network: renew", wifi_dhcp_step("686f6d65", "686f6d65", A, B, 0) == WIFI_DHCP_RENEW);
    yes("back in the network after a drop: keep", wifi_dhcp_step("686f6d65", "686f6d65", "", B, 0) == WIFI_DHCP_KEEP);
    yes("after a rest or band switch: renew", wifi_dhcp_step("686f6d65", "686f6d65", "", A, 1) == WIFI_DHCP_RENEW);
    yes("another network: new lease", wifi_dhcp_step("686f6d65", "776f726b", A, B, 0) == WIFI_DHCP_RESTART);
    yes("another network after a drop: new lease", wifi_dhcp_step("686f6d65", "776f726b", "", B, 0) == WIFI_DHCP_RESTART);
}

// ================================================================================================= //
//   Network Time

// Server answer: version 4, server, stratum 2, our nonce, transmit time NTP seconds s
static void ntp_answer(unsigned char p[48], const unsigned char nonce[8], unsigned long s)
{
    memset(p, 0, 48);
    p[0] = 0x24;
    p[1] = 2;
    memcpy(p + 24, nonce, 8);
    p[40] = (unsigned char)(s >> 24); p[41] = (unsigned char)(s >> 16); p[42] = (unsigned char)(s >> 8); p[43] = (unsigned char)s;
    p[44] = 0x80;                         // half a second
}

static void ntp(void)
{
    const unsigned char nonce[8] = { 1, 2, 3, 4, 5, 6, 7, 8 }, other[8] = { 9, 9, 9, 9, 9, 9, 9, 9 };
    unsigned char req[48], p[48];
    double t = 0;
    wifi_ntp_request(req, nonce);
    yes("request: version 4, client", req[0] == 0x23);
    yes("request: the nonce as transmit time", memcmp(req + 40, nonce, 8) == 0);
    const unsigned long dec2026 = 1797724800ul + WIFI_NTP_TO_UNIX;   // 2026-12-21
    ntp_answer(p, nonce, dec2026);
    yes("answer: its time", wifi_ntp_answer(p, 48, nonce, &t) == 0 && t == 1797724800.5);
    yes("answer: too short", wifi_ntp_answer(p, 47, nonce, &t) != 0);
    yes("answer: to another request", wifi_ntp_answer(p, 48, other, &t) != 0);
    p[1] = 0;
    yes("answer: kiss-of-death", wifi_ntp_answer(p, 48, nonce, &t) != 0);
    ntp_answer(p, nonce, dec2026);
    p[0] = 0xE4;
    yes("answer: server not synchronised", wifi_ntp_answer(p, 48, nonce, &t) != 0);
    ntp_answer(p, nonce, dec2026);
    p[0] = 0x23;
    yes("answer: not from a server", wifi_ntp_answer(p, 48, nonce, &t) != 0);
    ntp_answer(p, nonce, 1485095231ul + WIFI_NTP_TO_UNIX);
    yes("answer: older than this build", wifi_ntp_answer(p, 48, nonce, &t) != 0);
    ntp_answer(p, nonce, 1000);           // era 1: 2036-02-07 plus 1000 s
    yes("answer: after 2036", wifi_ntp_answer(p, 48, nonce, &t) == 0 && t == 2085978496.0 + 1000.5);
}

int main(int argc, char** argv)
{
    flags();
    refusals();
    blocks();
    nosae();
    drop();
    events();
    roam();
    dhcp();
    ntp();
    (void)wifi_import_line;     // cinder_wifi.txt, not used by wifid
    if (argc > 1) translated(argv[1]);
    printf("%s - wifi_conf.h: %d checks, %d failed\n", fails ? "not ok" : "ok", checks, fails);
    return fails != 0;
}
