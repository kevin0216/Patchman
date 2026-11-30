# netplayd — the NW-ZX300 network player (Patchman r16; sign-in r19–r20)

One static ARMv7 binary, started with Patchman's player as the player's own user (no root), that
gives the Walkman two network sources, each with a tile on Home:

- **YouTube Music, signed out.** The page layout comes from music.youtube.com's own web client
  (`WEB_REMIX`: home, search, albums, playlists, artists, "up next") and is shown by
  Patchman's QML as Sony's lists. Audio comes from YouTube's visionOS client, which answers
  signed-out requests with plain stream URLs: AAC-LC 44.1 kHz, about 128 kbit/s (itag 140).
  No account, no cookies, no JavaScript, no PO tokens. Optionally **signed in** (r19, below).
- **A DLNA/UPnP MediaRenderer** on the Wi-Fi address, shown as "Walkman NW-ZX300": SSDP
  discovery, AVTransport (set URI, set next URI for gapless, play, pause, stop, seek, next,
  previous, position and media queries), RenderingControl (volume and mute in software, 100 =
  untouched), ConnectionManager, and GENA events. Written from the UPnP AV specifications.

Both play through one engine (`src/player.rs`): a ranged HTTP(S) source with a background
fetcher about 4 MB ahead (`http.rs`), Symphonia's decoders (FLAC, ALAC, WAV, MP3, AAC,
Ogg Vorbis; `decode.rs`), a polyphase windowed-sinc resampler for rates the jack does not take
(above 48 kHz to 44.1 or 48 kHz, TPDF dither, 16-bit 44.1/48 kHz untouched; `resample.rs`), and
Sony's own `/bin/aplay` on `hw:0,4` (`output.rs`). Pause and Stop let the output go at once;
consecutive tracks at the same rate keep it open (no gap).

## The player's QML

`/tmp/patchman-net/` (`src/serve.rs`): the QML writes one command per file (`cmd.0`…`cmd.7`):
`page ID home|search Q|browse ID`, `play PAGE SECTION ITEM`, `playq N`, `queue`, `pause`,
`resume`, `toggle`, `next`, `prev`, `seek SECONDS`, `stop`, `yield`, `dlna on|off`, `signin`,
`signin-stop`, `signout`, `netchange` (r43, below). netplayd
writes `state.json` (what plays, position, format in Sony's style, hi-res, the DLNA receiver) and
`page-ID.json` (a YouTube Music page, its artwork already in `art/`: Sony's Qt cannot fetch
HTTPS images). The QML is `source/targets/nw-zx300/ui/net/`.

Sharing the jack with Sony's player: before netplayd opens the output it raises `want`; the
Home screen's NetHome.qml then presses Sony's play button (a pause) if Sony's player is playing.
When Sony's player starts while netplayd plays, NetHome sends `yield` and netplayd lets go.

## YouTube's bot check

YouTube can answer "Sign in to confirm you're not a bot". netplayd then stops (it does not skip
on through the queue), says so on the page, and makes no stream requests for 15 minutes; a 403 on
a stream is treated the same way. It does not try to get around the check (no PO tokens, no
BotGuard, no changing identity, no retry loops). Measured 2026-11-28: the first requests from the
player played; after a burst of requests (an earlier engine skipped on after each refusal), the
visionOS client was refused from that address. The page layout (browsing) kept working.

## Signing in (r19)

The owner can sign netplayd in with their own YouTube cookies, from a phone or computer:

1. `signin` (the Walkman's sign-in screen) starts a web server on the Wi-Fi address, port 49500
   (`src/pair.rs`, page `src/pair.html`), with a random 6-digit code shown on the Walkman. Every
   request that changes something carries the code; 5 wrong codes, 15 minutes or `signin-stop`
   (leaving the screen) close it.
2. **Cookies** (`POST /pair`): a Netscape cookies.txt (youtube.com and google.com lines only) or a
   Cookie header (`src/auth.rs`). netplayd asks YouTube Music's account menu with them (Cookie,
   `SAPISIDHASH`/`SAPISID1PHASH`/`SAPISID3PHASH` Authorization, `X-Origin`, `X-Goog-AuthUser`)
   and keeps them only if YouTube names an account: `/data/sony-peq/runtime/youtube-session`,
   mode 0600. Cookie values are never logged. `signout` and the remover delete the file.
3. **Preparing the player** (`GET /player.js`, `GET /worker.js`, `POST /prepared`): the signed-in
   TV client's stream addresses carry `n` (and sometimes `sig`) values that YouTube's player code
   transforms; yt-dlp's solver scripts ([yt-dlp/ejs](https://github.com/yt-dlp/ejs) 0.8.0, run as
   yt-dlp joins them) do that from the player code. Preprocessing the TV player (2.5 MB) takes
   about 220 MB and 4.5 s in node, more than the Walkman has free, so the owner's browser does it
   in a Web Worker on the pairing page; netplayd fetches the player for it (so the browser gets
   exactly the version netplayd will use, and needs no cross-origin access to youtube.com), and checks the returned
   preprocessed player (3.6 MB) by solving the same test value itself before keeping it in
   `/data/sony-peq/runtime/yt-player/<version>.js` (older versions removed).
4. **Playing signed in** (`yt.rs` `stream_tv`): the player version from
   `www.youtube.com/iframe_api` (cached 20 min), its `signatureTimestamp` from the prepared
   player, a `/youtubei/v1/player` request as `TVHTML5` 5.20260707 with yt-dlp's `tv_samsung`
   device fields (`deviceMake` Samsung, `deviceModel` UKS9800, `osName` Tizen, `osVersion` 2.4.0,
   its Tizen User-Agent; yt-dlp PR 17723, 2026-10), then plain `TVHTML5` 7.20260707.07.00. Without
   the device fields YouTube answers "The page needs to be reloaded." (r19). Signed-in headers as
   yt-dlp's: Cookie, `X-Goog-AuthUser`, the SAPISIDHASH Authorization with the account's user
   session id (`…_u`, from `DATASYNC_ID` on `www.youtube.com/tv`, read once per sign-in),
   `X-Origin`, `X-Goog-Visitor-Id` (from YouTube Music's `responseContext`). Then an AAC format
   without DRM (itag 141, else 140); its `n` and `sig` solved by QuickJS-ng (`src/jsc.rs`). If that fails for another reason than an out-of-date player, the signed-out visionOS
   client is tried. Signed in, the `WEB_REMIX` page requests carry the session too (the owner's
   Home); if YouTube answers 401/403 they are repeated signed out.
5. When YouTube's player version has no prepared file, playback stops with "YouTube updated its
   player…" and `state.json`'s `needPrepare` turns the Sign in row red; the owner opens the page
   again (cookies can stay empty).

**Memory (r20).** `qjs --std --memory-limit 64000`: the script QuickJS runs loads the solver
scripts and the prepared player itself (`std.loadScript`, `std.loadFile`), so netplayd holds no
copy and `/tmp` (RAM) gets a few hundred bytes; `RLIMIT_AS` 192 MB, `oom_score_adj` 1000 (the
low-memory killer's first choice; its threshold for that class is 48 MB), 30 s timeout. netplayd
sets its own `oom_score_adj` to 300; Sony's player stays at 0 (killed only below 4 MB, and the
Walkman then restarts). A solve starts only with MemFree + Cached + Buffers − Shmem ≥ 96 MB.
Measured on the player: 4.2 s, QuickJS 51 MB peak, free + cached never below 61 MB. In r19 a test
process held three copies of the 3.6 MB prepared player beside a 56 MB solve, everything at
priority 0, and the Walkman restarted once.

**Sony's sound processing (r26).** `output.rs` first starts `/system/vendor/patchman/sstrack
RATE 16 2` (source/targets/nw-zx300/native/sstrack.cpp), which plays the PCM as a music track of
Sony's sound service (DSEE HX, EQs, effects, Patchman's PEQ, the service's routing); it answers
`ready` on stdout, or exits 2 when the service refuses (Sony's player holds the one music track
while paused once it has played). Then aplay as before. sstrack is stopped by closing its input and
SIGTERM, SIGKILL only after 3 s: a killed sstrack would leave its track allocated until a restart.
The state's `out` is "sony" while it applies. `sound_service=off` (netplay.conf) turns it off.

**Side buttons (r28, r30).** The serve loop tells Patchman's hook in Sony's app (source/targets/
nw-zx300/native/apphook.cpp, `/tmp/patchman-app/cmd`) `keys net` while the state is playing,
paused or loading and `keys sony` otherwise; the hook then sends the side buttons as `app-N`
command files (`toggle`, `next`, `prev`, `seekby ±5`, read like the QML's `cmd.N`), and `yield`
when a song is picked in Sony's player while sstrack holds the track. `seekby` adds up from the
last target while a button is held. (r28–r29 also asked the hook to switch Sony's app to "no
function" to free the track; that made Sony update its database on every switch and is gone.)

**Sony's player steps aside (r31).** When sstrack is refused (Sony's player holds the track),
`spawn_sony` asks the hook for `release` (it pauses and suspends Sony's player the way the app does
during its database update; `suspended 1` in its `state` file) and tries sstrack again; 1.5 s after
the last sony output that played closed, unless another opened meanwhile, it asks for `restore`
(Sony's player reopens paused where it was).

**Skips, shuffle, repeat (r33).** `Output::flush` (next, previous, a jump, a seek; not a natural
end): SIGUSR1 to sstrack, which reads its pipe away and drops its track's queue and answers
`flushed`; aplay is restarted. Commands `shuffle on|off` (the songs after the current one, the order
before kept to put back) and `repeat off|one|all`; state fields `shuffle`, `repeat`; both in
netplay.conf. The serve loop wakes every 0.2 s while playing, paused or loading.

**Languages (r36).** The QML shows its own text in Sony's language (English, Traditional Chinese,
Japanese: source/targets/nw-zx300/ui/net/NetText.js on ui/i18n/Tr.js) and translates netplayd's
English text it knows (page titles, its library's section names, playback errors, the sign-in
progress). YouTube's own text comes in that language from YouTube: the QML sends `lang en|ja|zh-TW`
when it differs from the state's `lang`, netplayd uses it as InnerTube's `hl` and keeps it in
netplay.conf (`lang=`). The pairing page (pair.html, in the phone's or computer's browser) is
English.

**USB awake (r27; moved out 2026-12-01).** With the screen off the Walkman's autosleep suspended even
with a computer connected, and suspending turned the USB PHY off (adb and mass storage dropped).
The serve loop held the wake lock `patchman-usb` while `/sys/class/android_usb/android0/state` was
`CONFIGURED`; it is now held from inside Sony's USB daemon instead (UsbMgrServiceFw, through
the hagodaemon wrapper's preload: `source/targets/nw-zx300/native/usbawake.cpp`), as a system
function, whether netplayd runs or not. netplay.conf's `usb_awake` is no longer read.

**Network changes (r43).** The owner: "if the network changes while [the page is] in the
background … it might go into deadlock". The cause was ureq's connection pool: ureq 2.12 keeps a
finished request's connection for the next request to the same host and takes the socket's read
and write time-outs off while it waits there (`Stream::reset`); the next request sent on it read
the answer's status line and headers with no time-out at all (a new connection gets its time-outs
at connect; the body gets `timeout_read` again). Every range of a song after its first, and every
YouTube Music request after the first to its host, went out on such a connection. After Wi-Fi
dropped, joined another network or got another address, those connections were dead without
either end saying so: a request the server had acknowledged waited for good (nothing to
retransmit, no keep-alive), one it had not for the kernel's retransmissions (about 15 minutes).
The player thread waited in such a request (a song's address) or on the fetcher waiting in one (a
range) and took no command meanwhile: pause, next, stop and `yield` (Sony's player taking the
output back) all waited. Reproduced on a computer: `http::network_tests::a_kept_connection_had_no_time_out`.
Now (`src/net.rs`):
- every request is bounded: YouTube (Music) requests 45 s (`yt::API_DEADLINE`; the TV player
  download 180 s, the TV page 90 s), each range of a song 30 s (`http::RANGE_DEADLINE`, a range
  cut short goes on from where it broke), a song's first request on a new agent's new connection
  with 20 s read and write time-outs (`http::stream_agent`, as its answer may be the whole song from
  a server without Range), artwork 10 s; DNS is musl's (5 s);
- netplayd watches the network once a second: the address the kernel would send from (a UDP
  "connect", nothing sent), `/proc/net/route`'s default gateway and wifid's `wifi.json` (connected
  or not, and the network's SSID); a reading counts once read the same twice. Another network,
  address or gateway, or the network back after 20 s or more away, is a change: `netEpoch` in
  `state.json` goes up and every TCP connection netplayd holds to another host is shut down
  (`net::sweep`: `shutdown()` on the descriptors in `/proc/self/fd`, never `close()`), so whatever
  waits on the old network gets an error at once and is asked again on the new one (a page, the
  radio, the songs of a row: `net::retry`; ureq drops a shut-down connection from its pool). Roaming
  between access points of one network (the BSSID changes, the address and gateway stay, wifi.json
  stays "connected") is not a change; nor is a shorter drop on the same network. Nothing logged
  names a network or an address;
- `netchange` (the QML, when wifi.json shows Wi-Fi connected again or another network or address)
  does the same unless netplayd handled a change in the last 10 s or the network is down;
- a song whose stream fails after a change asks for the same address once more on a new
  connection, then (or at once on 403/404/410) the song is asked for anew and opened again where it
  was, the output kept (`Flow::Reopen`: YouTube's stream addresses carry the address that asked
  for them, and a 403 then is not YouTube's bot check); while the network is gone a stream waits for
  it (60 s), and a song that cannot be asked for waits up to 45 s (three times), then stops with
  "The network connection was lost. Playback stopped.";
- the player takes commands while it waits: a stalled read of a seekable stream gives way to an
  urgent command (pause, toggle, next, previous, stop, yield, away, play, seek: counted by a
  forwarding thread in front of the engine's queue; afterwards the song is read on from where it
  was by a seek), and a song's address is asked for on a thread of its own (one at a time: an
  abandoned solve finishes first), so a command ends the wait;
- the DLNA renderer starts anew on a change (the multicast group joined again, announced again),
  and the sign-in page's address on the Walkman's screen follows the new address;
- `state.json`'s `run` names this run of netplayd: the page reads itself again when it changes (its
  rows named pages netplayd no longer had).
The QML (`ui/net/NetHome.qml`) watches wifi.json and `netEpoch`/`run` once a page has been made,
sends `netchange` and reads the page again (at once if it is shown, else when it is next shown).
Tests: `net::tests` (what counts as a change, the readings, `retry`), `http::network_tests` (the
pool without time-outs, a range on the old network asked again at once, the fetcher's choices),
`player::stream_tests` (a change reopens the song where it was, the whole song once; commands
through a stall; stop while a song opens).

**ZRAM: not used.** The kernel has ZRAM built in (`zram0`, LZO, unused by Sony). Switched on by
hand for a test (128 MB, 2026-11-29), it barely helped (the low-memory killer acts on free and
cached memory before the kernel swaps) and it crashed the kernel: when `wpa_supplicant` faulted
a swapped page back in, `zram_slot_free_notify` took a sleeping lock in atomic context ("BUG:
scheduling while atomic", a known bug of the 3.10-era driver); the Walkman restarted a few
seconds later. Do not switch it on with this kernel.

**Bytecode (r21).** Most of a solve's memory went into compiling the 3.6 MB prepared player.
`jsc::compile` now does that once per player version (`std.evalScript(..., {compile_only:
true})`, `bjson.write` with source and debug information stripped: 2.5 MB `<version>.qbc` beside
the prepared player; /data is noexec, so this is data that `qjs` loads, not a program). Each
solve loads the bytecode (`bjson.read`, `std.evalScript(fn, {eval_function: true})`) and calls
`_result.n` / `_result.sig` directly; yt-dlp's solver library is no longer run on the Walkman.
On the Walkman: compile peak 42 MB once (4.1 s); solve ~8 MB (0.45 s). On a computer: 0.24 s
and 0.03 s. Checks: 56 MB spare for a compile, 24 MB for a solve. r22: netplayd stays at the player's
oom_score_adj (0): this kernel's first low-memory level (free and cached under 48 MB) kills every
process at 15 or more, and took netplayd (r20 set it to 300) together with its compile.
`netplayd serve` now runs the daemon in a child and restarts it if it is killed; a prepared player
not yet compiled is compiled in the background two minutes after start when 64 MB are spare. During YouTube's rollouts the
iframe API can name a player version that is not yet prepared; the newest prepared version is
used meanwhile (YouTube accepts an older signature timestamp) and `needPrepare` is set.

Not done: PO tokens or BotGuard (not generated), changing clients or identity to get past a
refusal, solving the full player on the Walkman. Some accounts get only DRM formats on the TV
client; netplayd then says no AAC stream is offered.

Test commands on a computer: `NETPLAY_QJS` (a host qjs), `NETPLAY_SOLVER` (the two solver
scripts), `NETPLAY_PREPARED`, `NETPLAY_SESSION`, `NETPLAY_UI` and `NETPLAY_CONF` move every path;
`netplayd yt-player`, `jsc-store PLAYER FILE`, `jsc-solve PLAYER N [SIG]`, `yt-more ID ARG` (an
artist shelf's Show all list); `cargo test` runs the cookie and SHA-1 tests, the output fallback
tests and (r41) parser tests on saved signed-out YouTube Music answers in `testdata/`: artist
shelves and their Show all pages with continuations, Up next de-duplication of songs and music
videos, and like counts in English, Chinese and Japanese bylines.

## Build

```bash
./build.sh
```

```bash
./build-qjs.sh
```

`build-qjs.sh` builds QuickJS-ng 0.18.0 (tarball hash-checked) static against musl in the
`wifi-zx300` Docker image, for the ZX300's Cortex-A7 (r41: through
`source/targets/nw-zx300/native/build-musl-tools.sh qjs`, which links the Cortex-A7 musl of
`wifi-zx300/build-musl-a7.sh`; `qjs`, 0.8 MB; `./build-qjs.sh verify` first reproduces the earlier
ARMv5TE build). The solver scripts are yt-dlp/ejs 0.8.0's
`yt.solver.lib.min.js` and `yt.solver.core.min.js`, checked against the SHA3-512 hashes yt-dlp
pins for them.

macOS (Apple silicon), rustup's `armv7-unknown-linux-musleabihf`, Homebrew LLVM, and the musl
sysroot tarball of `wifi-zx300/build.sh` (hash-checked). By default (`A7_LIBC=1`) `build.sh` also
links netplayd against a Cortex-A7 build of the musl that its rustc ships, made by
`source/targets/nw-zx300/native/build-musl-a7-rust.sh`. That step also needs Docker with the image
`patchman-zx300-wifi-build:1` (made by `wifi-zx300/build.sh`), `gpg` and `gpgv`, and musl's signed
release tarball, downloaded once from musl.libc.org into
`/Volumes/Data/patchman-zx300-work/dl/musl-releases/` (`MUSL_RELEASES_DL`); the result is cached in
`/Volumes/Data/patchman-zx300-work/musl-a7-rust/`. The script has recipes only for rustc 1.92.0
(the compiler of the shipped netplayd) and 1.95.0, and `build.sh` uses the default (stable) rustc,
so with any other stable release the build stops with "no recipe for Rust X" until one is added
there. `A7_LIBC=0` links rustup's own generic C runtime instead and needs none of this. Output and
cargo cache in `/Volumes/Data/patchman-zx300-work/ytmusic/` (`ZX300_NETPLAY_WORK`). Reproducible:
two builds of the same source give the same binary (`SOURCE_DATE_EPOCH`, path remapping, `--locked`).

`netplayd yt-home`, `yt-search Q`, `yt-browse ID`, `yt-next VIDEO`, `yt-decode VIDEO OUT.wav
[SECONDS]` and `url-decode URL OUT.wav [SECONDS]` are test commands that run on a computer too.

## Measured on the player (2026-11-28, run from /tmp)

| Test | Result |
| --- | --- |
| YouTube Music home over the Walkman's Wi-Fi | 2 sections, 15 rows, all artwork fetched (160 KB) |
| AAC decode and seek on the Cortex-A7 | open 1.8 s, seek 10.0 s → 9.98 s |
| DLNA from a computer: SSDP, description, 3 services, SUBSCRIBE, SetAVTransportURI, Play, Pause, Play, Seek, Stop | all answered; events TRANSITIONING → PLAYING → PAUSED_PLAYBACK → PLAYING → STOPPED |
| FLAC 24-bit 96 kHz over DLNA | plays at real-time pace, resampled to 48 kHz; 14% of one core |
| YouTube stream after a burst of requests | refused by YouTube's bot check (see above) |
| Solving n and sig from a prepared player (QuickJS-ng, capped) | about 5 s, 56 MB peak; right answers |
| Signed-in song, Samsung TV client (r20) | 256 kbit/s AAC; solved in 4.2 s, QuickJS 51 MB, free + cached ≥ 61 MB; 3 s decoded |
| Preparing the full player on the Walkman (QuickJS-ng, uncapped) | ran the Walkman out of memory; it restarted. Not done on the Walkman since |

Not yet tested: a phone controller (BubbleUPnP), gapless next track from a controller,
Bluetooth output, long playback on battery.

## Licences

netplayd: GPL-2.0-or-later. Built from crates.io: symphonia (MPL-2.0), ureq, rustls, ring,
webpki-roots, serde, serde_json, tiny_http, socket2, libc (MIT/Apache-2.0/ISC/BSD-style; see
`Cargo.lock` for the exact versions). Shipped beside it (r19): QuickJS-ng (MIT) and yt-dlp/ejs's
solver scripts (Unlicense, bundling meriyah, ISC, and astring, MIT; their notices are in the
files). Nothing from Cinder's network code (PolyForm Noncommercial)
is used; Cinder's notes were read for device facts only.
