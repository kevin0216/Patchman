# Wi-Fi and Spotify on the NW-ZX300: findings

2026-11-28, one NW-ZX300 (serial 104537A5018758) on Walkman One for ZX300 01.10 with Patchman r12,
tested over ADB as root, everything in `/tmp`. Build and usage: [README.md](README.md).

## 1. Wi-Fi: works

**Feasibility.** The ZX300 is in the same position as the NW-A50 that Cinder solved: an MT8590 with
its Wi-Fi firmware on the system image, Sony's WMT driver loaded and running (`mtk_stp_wmt_soc`,
`mtk_wmt_detect`, `/dev/stpwmtA`, Bluetooth already powered through it), but `CONFIG_CFG80211` off
and no Wi-Fi driver. Sony's GPL release for the NW-ZX300 contains everything needed
(backports 3.17.1 with `cfg80211` and MediaTek's CONSYS Wi-Fi driver, and the WMT Wi-Fi glue), and
it carries the ZX300's own project config (`BBDMP3_linux_debug_defconfig`; the A50 series is
BBDMP5). The NW-A57 tree Cinder uses was not needed.

**Kernel source.** [Sony's ZX300 page](https://oss.sony.net/Products/Linux/Audio/NW-ZX300.html)
(which also covers the NW-A40 series) links `linux-kernel-3.10.26.tar.gz`, 159.5 MB, dated
2019-11-12; the player's kernel was built 2019-07-31. Configuring the tree from the player's
`/proc/config.gz` gives an exact match on every option the tree knows. The release lacks Kconfig
entries for 20 options the shipped kernel was built with (Sony drivers left out of the release, two
of them on: the NFC chip `NFC_CXD22XX` and its reset option), and Sony's own defconfig differs from
the shipped kernel in `CONFIG_MMC_FFU`. None of these touch networking, the wireless core or WMT.

**Before loading.** All 385 symbols the four modules import are exported by the player's kernel or
by a module loaded before them (`tools/check-symbols.sh` against the player's `__ksymtab_` list).
The disassembled modules pass the chip-type argument (`CHIP_TYPE_SOC`) to every WMT call, as the
"abstract" WMT API the ZX300 exports requires.

**On the player (2026-11-28, modules loaded one at a time, the kernel log read after each):**

| Step | Result |
|---|---|
| `insmod compat.ko`, `cfg80211.ko` | loaded; cfg80211 set the world regulatory domain |
| `insmod mtk_wmt_wifi_soc.ko` | `/dev/wmtWifi` (major 153) |
| `insmod wlan_mt.ko mac=02:8c:5e:7d:65:57` | loaded, registered with WMT (`mtk_wcn_wmt_wlan_reg`) |
| `echo 1 > /dev/wmtWifi` | "WMT turn on WIFI success", `wlan0` at once, with the fixed address |
| scan (`wifiscan`) | 22 networks: 18 on 2.4 GHz, 4 on 5 GHz; strongest −32 dBm. No `NVRAM WARNING` pseudo-network (the A50 lists one) |
| join (`wpa_supplicant` 2.12, nl80211) | WPA2-PSK, CCMP, joined in 3 s; 2427 MHz, −29 dBm, 65 Mbit/s link |
| DHCP (busybox `udhcpc` + `dhcp.sh`) | lease at once; default route; `/tmp/resolv.conf` written (Sony's `/etc/resolv.conf` already points there) |
| reach | router 12 ms, 1.1.1.1 19 ms, DNS resolves, an HTTP page loads |
| throughput, Mac to player over the LAN | 30,000,000 bytes received intact in 10 s: at least 24 Mbit/s |
| Patchman's player during all this | kept running (uid 100) |

Patchman's player process runs as uid 100 with supplementary group 3003 (`inet`), so under the
kernel's paranoid networking it may open sockets itself: a Patchman feature can use the network
without root, as cinder-home does on the A50.

**The scripted path**, after a restart into Patchman r13 (nothing loaded): `wifi-up.sh` went from
no modules to joined and leased in **5 s** (same address, same fixed MAC, power save on, internet
reachable); `wifi-down.sh` stopped `wpa_supplicant` and DHCP and powered the radio off ("WMT turn
off WIFI OK!"). The player did not restart at any point.

**Driver quirks found while building r14's daemon (`wifid`):**

- **Turning the radio off and on again does not need a driver reload** (corrected 2026-11-28
  evening). r14 reloaded `wlan_mt` on every cycle, believing a power cycle left the driver unable
  to pass data. Logged on the player, the real fault was the DHCP client: wifid stopped only the
  `udhcpc` its pid file named, older clients stayed bound to the destroyed `wlan0` (the driver
  re-creates it with a new ifindex on every power-on) and kept a new client from starting, and
  busybox `udhcpc` clears the address (`deconfig`) whenever another one starts. With the stray
  clients killed, a driver powered off and on without a reload got a lease in 3 s and answered
  pings; r15's wifid keeps exactly one client and the driver loaded, and joined with an address
  in 4 s on each of five cycles.
- **Open: one access point gives the player no traffic.** Seven BSSes from five devices share the
  owner's network name. Joined to the one on 2.4 GHz channel 1 (the strongest where the player
  sat), the handshake completes and group-addressed frames arrive, but nothing else: no DHCP offer
  (even asking for broadcast replies), no ARP reply from the router; the same after a fresh
  power-on. Joined to the channel-4 AP, everything works. The driver picks the BSS itself by RSSI
  (`mtk_cfg80211_connect: no bssid`). Pinning `bssid=` in wpa_supplicant does steer it, but the
  join came a minute or more later; and pinned to the channel-1 AP once more, the driver
  associated there and the handshake never finished. Steering away from such an AP (mark it, pin
  the strongest other one, ARP-probe the router after every access point change) is written
  (scratchpad `wifid-avoid-ap.c`) but not shipped: the pin delay makes it unreliable. Earlier I
  took this for a reassociation fault; it was the AP.
- **`wpa_cli SIGNAL_POLL` reports RSSI −9999.** The driver does not fill it in; `iw dev wlan0 link`
  gives the real signal, so `wifid` uses that.

**WPA3 (2026-12-01): not possible with this driver.** wpa_supplicant is built with `CONFIG_SAE` and
`CONFIG_OWE`, but on the player `wpa_cli get_capability key_mgmt` lists `NONE IEEE8021X WPA-EAP WPA-PSK
OWE WPA-PSK-SHA256`, no SAE. wpa_supplicant runs SAE itself only on a driver that takes
NL80211_CMD_AUTHENTICATE and sets NL80211_FEATURE_SAE (or offloads SAE, which backports 3.17's
cfg80211 has no interface for). MediaTek's `wlan_mt` has neither: its cfg80211 ops have `connect` (and an
`assoc` that only sets a BSSID) but no `auth`; `mtk_cfg80211_connect` takes the 802.1X and PSK AKMs only
and returns -EINVAL for any other (SAE, OWE, PSK-SHA256); its own join state machine
(`mgmt/saa_fsm.c`, `auth.c`) sends Open System and Shared Key authentication only; its supported-AKM
table (`privacy.c`) is NONE, 802.1X and PSK. It is also built without 802.11w (`CFG_SUPPORT_802_11W 0`)
and writes its own RSN element (`rsnGenerateRSNIE`) with capabilities 0, so management frame protection,
which SAE requires, is never negotiated: the `pmf=1` that `wpa_cli status` showed came from
wpa_supplicant's own `ieee80211w=1` and the access point's MFPC, not from the link. (The OWE it lists is
wpa_supplicant's default for nl80211 drivers that do not list their AKMs; the driver refuses it.) Adding
SAE would mean writing an SME path into the driver (auth frames with SAE bodies, association after
them, PMF with BIP) on firmware nobody has tried that with, and moving every join to it. So WPA3-only
networks stay unsupported; a WPA2/WPA3 mixed-mode network joins over WPA2-PSK, as it already did.
r42's wifid saves personal networks as `key_mgmt=WPA-PSK` without `ieee80211w`, removes the SAE from
networks saved before (with SAE listed, wpa_supplicant picks a WPA3-only access point of that name and
stops at "Failed to select authenticated key management type"), and refuses WPA3-only and Enhanced
Open networks at once with the reason.

**Roaming (2026-12-01): nothing roamed; 802.11r, k and v are not possible with this driver; wifid
roams now (r43).** Read from the driver's source (the tree `container/modules.sh` builds) and the
shipped `wlan_mt.ko`, wpa_supplicant 2.12's source and backports 3.17's cfg80211; the player was not
connected, so nothing was read on it this time.

- *Nobody roamed.* The driver registers `WIPHY_FLAG_SUPPORTS_FW_ROAM` (`os/linux/gl_init.c`, with
  `HAS_REMAIN_ON_CHANNEL` its only wiphy flags; no `NL80211_FEATURE_*`, no extended features), so
  nl80211 reports `NL80211_ATTR_ROAM_SUPPORT` and wpa_supplicant takes "driver-based roaming"
  (`WPA_DRIVER_FLAGS_BSS_SELECTION`): it connects by name only (no BSSID or frequency unless
  `bssid=` is set), never starts a bgscan module (`wpa_supplicant_start_bgscan` returns at
  `wpas_driver_bss_selection`) and never decides to roam (`wpa_supplicant_need_to_roam` returns 0).
  That is why a per-network `freq_list` did not steer the player and a `bssid` pin did (r40). But
  the driver's own roaming, MediaTek's RSSI-only roaming FSM (`mgmt/roaming_fsm.c`, "not support
  11r, only use strength of signal"; `CFG_SUPPORT_ROAMING 1`), is never started: in
  `aisFsmRunEventJoinComplete` (`mgmt/ais_fsm.c`) `roamingFsmRunEventStart()` is commented out,
  "Remove roaming function due to customer request". In the shipped `wlan_mt.ko` that function has
  no caller (`roamingFsmRunEventDiscovery`, for comparison, has one). Without its start command
  (`CMD_ID_ROAMING_TRANSIT`) the firmware never reports a weak signal, the driver never reassociates
  by itself, and its `cfg80211_roamed_bss` call is unreachable. So the player kept its access point
  until the link was lost (beacon loss, then a new join by signal).
- *802.11r (FT): no.* `mtk_cfg80211_connect` takes only the 802.1X and PSK AKMs (-EINVAL for FT-PSK,
  as for SAE); there is no `update_ft_ies` op (nor `auth`), so wpa_supplicant has no way to hand over
  FT elements; the driver writes its own authentication frames (`mgmt/auth.c`: only a Challenge Text
  element) and association requests (`mgmt/assoc.c` `txAssocReqIETable`: no Mobility Domain or FT
  element) and its own RSN element (AKM table NONE/802.1X/PSK). A network offering PSK and FT-PSK
  joins over PSK; an FT-only one cannot be joined (wifid labels it "other").
- *802.11k: no.* `CFG_SUPPORT_RRM 0`; the driver's association request has no RM Enabled
  Capabilities element, and it does not copy wpa_supplicant's elements into it (`mtk_cfg80211_connect`
  takes only WAPI, WPS and Hotspot 2.0 elements from them). wpa_supplicant uses RRM on a connect-API
  driver only when the association request the driver reports carries that element (`events.c`), so
  it refuses neighbour report requests. Radio Measurement action frames (category 5) never reach it
  either: `nicRxProcessActionFrame` (`nic/nic_rx.c`) passes only Public Action frames (category 4) of
  the station interface to cfg80211 (`aisFuncValidateRxActionFrame`) and drops the rest.
- *802.11v (BSS Transition Management): no.* `CFG_SUPPORT_802_11V 0`; the driver's Extended
  Capabilities element is one octet (`ELEM_MAX_LEN_EXT_CAP` without Hotspot 2.0, which this build
  leaves off: no `CONFIG_MTK_PASSPOINT_R1_SUPPORT`), so the BSS Transition bit (19) is never
  offered and access points do not send BTM requests; WNM action frames (category 10) are dropped
  on receive (and with 802.11v on, `wnmWNMAction` handles only timing measurement). Even if they
  arrived, wpa_supplicant would act on one with a connect from the live link, which with this driver
  and cfg80211 loses the link (r40: the driver's late `cfg80211_disconnected` clears the network being
  joined; WARNING at backports `net/wireless/sme.c:655`).
- *So wpa_supplicant is built as before.* `CONFIG_IEEE80211R`, `CONFIG_WNM` and
  `CONFIG_BGSCAN_SIMPLE`/`LEARN` would change nothing that works (the driver refuses FT, drops the
  frames and elements 802.11v/k need, and bgscan never starts under driver-based roaming); the RRM
  code in 2.12 is built in regardless and stays unused.
- *What it would take:* driver patches to pass category 5 and 10 action frames of the station
  interface to cfg80211, to put an RM Enabled Capabilities element and the BSS Transition bit in its
  association request (and in the request elements it reports), and a change-over that does not
  lose the link (a driver-internal reassociation to a given BSSID reported with `cfg80211_roamed`,
  or wpa_supplicant leaving, waiting and rejoining as wifid does); for 802.11r an SME in the driver
  (FT authentication and reassociation elements from `NL80211_CMD_UPDATE_FT_IES`, FT AKMs in its RSN
  element, keys installed without a 4-way handshake). Untestable without the player and access
  points that use these; not attempted. Re-enabling MediaTek's RSSI roaming (calling
  `roamingFsmRunEventStart` again) is a smaller experiment, but its thresholds are in the firmware,
  the reason it was removed is unknown, and a re-initialisation of the driver without its registry
  (`nicInitMGMT(prAdapter, NULL)`, `nic_pwr_mgt.c`, `nic_cmd_event.c`) clears `fgIsEnableRoaming`
  again; not attempted either.
- *What r43 does.* wifid roams like a phone's background scan, through the change-over the 5 GHz
  switch already uses (`DISCONNECT`, `DISCONNECTED`, `RECONNECT` with the access point pinned; about
  a second without traffic, the address kept): while the link is at −70 dBm or weaker it scans (30 s
  apart, doubling to 5 minutes while nothing better is heard), takes only access points that scan
  heard (wpa_supplicant's `SCAN_RESULTS` also lists entries up to two scans old), of the same name,
  joinable with the link's key management, 10 dB stronger (8 under −75 dBm, 5 under −81 dBm), and
  removes the pin once joined. One not joined in 20 s, or over which udhcpc cannot renew the address
  in 30 s (back to the one before), is not tried again for 30 minutes. With Bluetooth as the output
  on a 5 GHz link only 5 GHz access points are taken. Details: `native/wifid.c` and `wifi_conf.h`,
  "Roaming". Tests: `tests/zx300-wifid/run-tests.sh` (the choice) and `run-roam-sim.sh` (wifid
  against a simulated wpa_supplicant: move, no traffic and back, not joined, strong link, backoff,
  Bluetooth on 5 GHz). To see it on the player: `iw phy` says "Device supports roaming."; with
  `Nextman-debug`, wifid.log gets `roam:` lines (dBm and MHz only).

**Not yet checked:** the battery cost; suspend and resume with Wi-Fi on;
Wi-Fi beside Bluetooth playback (the radio is shared through WMT).

## 2. Spotify lossless: not possible with any open client

Spotify Lossless (since September 2025, Premium, FLAC up to 24-bit/44.1 kHz) is played only by
Spotify's own apps and by certified Spotify Connect devices from partners built on Spotify's
embedded SDK. No open client can play it:

- **librespot** (Rust; also what spotifyd and raspotify use): the maintainers pinned
  [*Spotify lossless will not be supported*](https://github.com/librespot-org/librespot/issues/1583)
  in November 2025, and closed the feature request
  ([#1580](https://github.com/librespot-org/librespot/issues/1580)) as not planned. A maintainer
  wrote that lossless "works differently from the existing streaming and has additional DRM
  protections" ([#1578](https://github.com/librespot-org/librespot/discussions/1578)), and that
  the project received communication from Spotify that it "cannot pursue development that
  circumvents their technical protections". Restated in January 2026:
  "No support for lossless" ([#1685](https://github.com/librespot-org/librespot/discussions/1685)).
- **go-librespot** has a FLAC option, but per a third-party report against v0.9.0 the FLAC file key
  needs Spotify's "PlayPlay" key derivation, the public implementation is a stub, and the legacy
  key service refuses FLAC keys, so the stream fails
  ([cliamp #411](https://github.com/bjarneo/cliamp/issues/411), closed as won't fix 2026-11-27).
- Making it work would mean implementing Spotify's DRM, which is circumvention. This port will not
  do that.

**A genuine Premium login does not change this.** librespot already logs in with a real account;
Premium is what lets it fetch keys for the normal Ogg Vorbis files at all. Premium decides what an
account may play. It does not provide the means to decrypt the lossless files: their keys come
through Spotify's "PlayPlay" scheme, in which the server's answer is useful only to the obfuscated
key-derivation code inside Spotify's own apps and its partners' certified devices, and the key
service open clients use refuses FLAC files (go-librespot's report above). So an open client logged
in with a paid Premium account asks for a FLAC key and is refused. (The PlayPlay details come from
community reports, not from Spotify.) Getting past that means reimplementing or extracting
Spotify's protection, which is what anti-circumvention law (DMCA §1201 in the US, Article 6 of the
EU copyright directive, Japan's equivalent) and Spotify's terms forbid, whatever the subscription;
it is also what Spotify told librespot's maintainers not to do.

Even librespot's normal quality (Ogg Vorbis 320 kbit/s) is unreliable now: an open issue
([#1649](https://github.com/librespot-org/librespot/issues/1649), "audio key error") shows Spotify
refusing file keys to some accounts. A maintainer calls it "account specific restrictions recently
enforced by Spotify" that affect every librespot-based client, and a pinned comment
(2026-11-19) relays a Spotify reply that such devices are "being phased out for security reasons".
So a librespot receiver on the ZX300 might work at 320 kbit/s on one account and not on another,
and could stop working.

**What does give Spotify Lossless on the ZX300's output:** the official Spotify app on a computer
or phone, with the ZX300 as its **USB DAC** (a function Sony's ZX300 firmware has; Patchman has not
tested it). That keeps Spotify's own decoding of the FLAC stream; whether the samples arrive
unchanged depends on the source device (a Mac set to 44.1 kHz in Audio MIDI Setup does; many
Android phones resample USB audio unless they support bit-perfect USB output). Bluetooth from the
phone (Sony's Bluetooth receiver mode, which Patchman's r4/r5 panel already shows) works but is
lossy: Spotify itself does not send Lossless over Bluetooth.

## 3. If a librespot receiver is wanted anyway (320 kbit/s, not lossless)

Technically feasible: librespot builds static for ARMv7 musl with the same toolchain as
`wpa_supplicant`, runs as a Spotify Connect receiver discovered over mDNS, and needs only ~0.3 Mbit/s
of the ≥24 Mbit/s measured. Two ways for its audio to reach the Walkman's output alongside Sony's
player, both with precedent in Cinder:

1. **Its own ALSA output while Sony's player is idle.** Cinder's internet radio, DLNA and AirPlay
   open the jack's PCM directly (`hw:0,4`, Sony's low-power path through the CM4 coprocessor, then
   `hw:0,0`), resampling what the device will not take (`cinder-home/src/radio_out.h`). librespot's
   `alsa` backend (or `pipe` into a small writer) does the same. The catch: Sony's
   `SoundServiceFw` owns that device while Sony's player plays, so the two must take turns (pause
   Sony's player first, release the device before Sony's player resumes), and Sony's player does
   not know anything is playing (no Now Playing, its volume UI still works because volume is in
   the codec).
2. **Through Sony's own output path.** Patchman already ships Cinder's `libcinder_mono.so`, which
   runs inside `SoundServiceFw` (LD_PRELOAD next to Wampy's library) and adds a generated signal
   (soundscapes) to every buffer Sony writes to the jack or the Bluetooth transmitter, after Sony's
   effects and before its volume. librespot's PCM (via `--backend pipe` into a FIFO or a small
   shared ring) could ride the same hook. It then gets Sony's output selection (3.5 mm, 4.4 mm
   balanced, Bluetooth transmit) and Patchman's PEQ for free, but only while Sony's output is
   running, at whatever rate Sony opened it (a 96 kHz track means resampling), so in practice it
   needs Sony's player to play a silent 44.1 kHz track while Spotify plays.

Option 1 is simpler and bit-exact at 44.1 kHz; option 2 integrates with Sony's outputs. Given
section 2, neither would be lossless.

**Tried on the player (2026-11-28): Spotify refused every audio key.** librespot 0.8.0 (rustls,
libmdns, `subprocess` backend; `spotify-zx300/build-librespot.sh`) ran as a Connect receiver with
option 1's output. The phone found it and it logged in with the user's Premium account, but
Spotify answered every audio-key request with an error: **15 of 15 refused**, the same whether the
account was handed over by Spotify Connect or signed in directly through Spotify's own OAuth page.
This is the account-level refusal of
[#1649](https://github.com/librespot-org/librespot/issues/1649); nothing on the player can fix it
without circumventing Spotify's protection, which this port will not do. Spotify was therefore
taken out of r14 before it shipped (the build script stays as research).

Two things learned on the way, for any future audio client: Sony's `/bin/aplay` writing to
`hw:0,4` keeps real time and waits correctly while the device is busy, whereas a static
tinyalsa built with musl did not (musl's 64-bit `time_t` against the 3.10 kernel's ALSA ioctls),
so a pipe into `aplay` is the simple output; and processes started over `adb shell` must be
detached (`busybox nohup busybox setsid … &`) or they die with the shell.

## 4. Integration into Patchman

**Done in r14 (installed 2026-11-28):** steps 1 to 3 below, without Spotify and without the
`CFW/wifi.txt` route. The helper is `wifid` (`source/targets/nw-zx300/native/wifid.c`), a
setuid-root daemon started by the launcher that the player drives through command files in
`/tmp/patchman-wifi/ui/` and reads back from `wifi.json`; it was checked on the player as uid 100.
The Settings page, the top-bar icon (Sony's own `stat_sys_wifi_active_signal_level_1..4.png`) and
FULL inside the battery icon pass the host QML tests; at the time of writing they have not yet been
seen on the player's screen. The original proposal follows.

1. **Ship the files.** `wifi-zx300/out` (four modules, `wpa_supplicant`, `wpa_cli`, `iw`) plus
   `device/*.sh` into `/system/vendor/patchman/wifi/` as an optional component, off by default, with
   the GPL-2.0 licence and NOTICE beside them and `source/tools/build-zx300.py` checking their
   SHA-256 as it checks the other payloads. About 8 MB of the system partition.
2. **A root helper, the only caller.** Like Cinder's `cinder-wifi`: a small setuid-root helper
   (`patchman-wifi on|off|status|scan|join|forget`) that runs `wifi-up.sh`/`wifi-down.sh`, takes the
   network name and password on stdin (never argv), and keeps the saved network in
   `/data/patchman/wifi/wpa.conf` (mode 600). Nothing loads at boot; the first `on` loads the
   modules. Everything else that only needs the network runs as the player itself (group `inet`).
3. **A Wi-Fi settings screen in Sony's style.** A Settings ▸ Wi-Fi list row (on/off, the network,
   signal), a network list from `scan` drawn with Sony's list rows, the password typed on Sony's own
   keyboard (as Patchman's search bar already does), and Forget. A `CFW/wifi.txt` (`Name | password`
   per line, deleted after reading) as a no-keyboard way in, as Cinder does.
4. **Then what uses it.** Clock sync, lyrics or artwork lookups, a phone remote, or a librespot
   receiver if you want 320 kbit/s Spotify Connect knowing the limits in sections 2 and 3.

The order matters for safety: step 1 changes nothing at boot; step 2 only acts when asked; a crash
in the driver only reboots the player, and a reboot unloads everything.
