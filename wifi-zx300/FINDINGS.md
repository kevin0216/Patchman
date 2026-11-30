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
