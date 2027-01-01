# Nextman for NW-ZX300

**Nextman for the Sony NW-ZX300 / NW-ZX300A with Walkman One for ZX300**, based on Patchman v1.5.1.
Its version is the build's date and time (YYYY.MM.DD.HHMM), shown by the installer and in
Settings ▸ Device information. The rNN numbers below are the port's internal revisions (this
package is r41).

This is a port of [Patchman v1.5.1-stable](https://github.com/farukuruc/Patchman/releases/tag/v1.5.1)
from the NW-A55. You get the same features: album total time and Play button,
Parametric EQ, Sorting Options and album years, artist photos, Queue Remaining,
Audio Path, Go to Album / Album Artist, the shared top bar with battery
percentage, and the optional cassette screen. The original Patchman [README](README-Patchman.md)
describes each feature. This page covers only what is different on the ZX300.

**Nextman Lite** is a separate, lighter package for the same players (`NextmanLite_NW-ZX300.zip`): no
Wi-Fi, network player, DSEE, Bluetooth or NFC, for performance and battery. It only takes changes to
the base system from Nextman. See
[its manual](https://github.com/kevin0216/Patchman/blob/nextman-lite/README-ZX300.md). If Nextman Lite is
installed, remove it before installing Nextman.

> **Status:** r12 is installed and running on an NW-ZX300 with Walkman One for
> ZX300 and Wampy, including the Zhuyin keyboard for search, Sony's high-gain
> volume mark and the BALANCED layout. r13 makes the Zhuyin keyboard's
> candidates follow the tone you type. r14 adds [Wi-Fi](#wi-fi-r14) in Settings,
> Sony's Wi-Fi icon in the top bar, and FULL inside the battery icon; it is
> installed on the player but not yet seen on screen. r15 makes
> [turning Wi-Fi off and on again](#wi-fi-r14) more robust. r16 adds the
> [network player](#network-player-r16) on Home (YouTube Music and a DLNA
> receiver) and [top-bar refinements](#top-bar-and-battery-r16); r16 is installed
> (the top bar and Home tiles seen on the player, DLNA played; the YouTube Music
> and DLNA pages did not open). r17 opens them over the whole window, as the
> keyboards are (installed: the YouTube Music page and Now Playing seen on the
> player), and writes the format as Sony's status bar does. r18 finds Sony's
> player window when it is needed (r16/r17 kept Sony's hidden start-up window, so
> pausing Sony's player for the network player could not work), closes the page
> when Sony leaves Home (in r17 it stayed over Now Playing and everything else)
> and takes Sony's Back button for the page while it is open, drops the duration
> YouTube's search rows end with from the album line, and wraps YouTube's refusal
> message (installed: Back and leaving Home checked on the player). r19 adds
> [signing in to YouTube](#signing-in-to-youtube-r19) from a phone or computer
> (installed: signing in worked; songs were refused with "The page needs to be
> reloaded"). r20 makes signed-in songs play and keeps the solver from crowding
> out Sony's player (installed: its memory check refused every song). r21 runs the
> solver from precompiled bytecode (about 8 MB and half a second a song instead
> of 51 MB and five seconds; installed: the first song stayed on Loading, because
> the memory killer also stopped the network player). r22 keeps the network player
> out of the killer's way, restarts it if it is ever stopped, and compiles in the
> background after start-up. r23 starts Sony's own player when the
> [HOLD switch](#starting-sonys-own-player-r23) is on at start-up, instead of when
> USB is connected (installed: Patchman starts with USB connected and HOLD off). r24
> adds [Recently played, Favorites, search history, Up next](#your-lists-and-the-queue-r24)
> and fixes Back, Options and sleep on the YouTube Music page (installed: playback still stalled
> with the screen off, and Options hid the page). r25 plays through the codec's normal output
> path, opens Sony's dialogs over the page, makes go-to-player work on every screen, and adds
> drag-down to close Now Playing (installed: screen-off playback checked on the player). r26
> plays through Sony's own sound processing (DSEE HX, EQ, effects) when Sony's player is not
> holding it (installed: Sony's app opens its player paused at start-up and keeps the music
> track, so this rarely applies yet). r27 keeps the Walkman awake while a computer is connected,
> so USB (adb, mass storage) no longer drops when the screen goes off (installed: checked with
> the screen off). r28 and r29 made Sony's player step aside while the network player played
> and gave it the side buttons (installed: the side buttons worked, but stepping aside made
> Sony's app update its database on every switch, which looped). r30 kept the side buttons and
> dropped the stepping aside (installed). r31 makes Sony's player step aside the way Sony's app
> does during its own database update, so Sony's sound processing applies to YouTube Music and
> DLNA again, without database updates (installed: a resume after a pause sometimes fell back
> to the headphone output). r32 suspends Sony's player before every start (installed: DSEE HX
> confirmed by ear). r33 cuts the last song off cleanly on a skip or seek, makes Now Playing answer
> a tap at once, adds shuffle and repeat, and lays out Up next as Sony's playing list (installed:
> checked on the player; the shuffle and repeat images were another of Sony's sets and the list's
> title showed a string number). r34 titled the list "Up next" (installed; its shuffle and repeat
> images were still Sony's older set). r35 draws them as Patchman draws them on Sony's player
> screen. r36 adds [DSEE Ultimate](#dsee-ultimate-r36), the NW-ZX500's AI upscaling, with its
> switch in Settings, and shows Patchman in [English, Traditional Chinese and Japanese](#languages-r36)
> (installed: the DSEE Ultimate row and screens, the sound and the Traditional Chinese text checked
> on the player; turning it off did not bring Sony's DSEE HX page back, v1.5.1's Settings rows stayed
> in English, and the row's description ran off the screen). r37 fixes those three (installed: all
> three checked on the player). r38 fixes the screen that stayed black after going off while the
> [network player](#network-player-r16) played (the fixed hook tested on the player; r38 installed).
> r39 makes the network player's [Now Playing work like Sony's player screen](#now-playing-like-sonys-player-r39):
> swipes for Up next and Favorites, Up next reordered by drag and drop, a digital level meter after
> Sony's sound processing, three-dot options on each row, Sony's option menu, and Sony's sound
> settings and mini player with Sony's own slides, and Sony's navigation bar at its own 72 px again
> (each change installed and checked on the player).
> r40 puts the BLUETOOTH label above the format text, keeps DSEE Ultimate off hi-res tracks, and adds
> [Bluetooth sound effects](#bluetooth-sound-effects-r40), [5 GHz Wi-Fi beside Bluetooth](#wi-fi-beside-bluetooth-r40)
> and the [low-latency USB DAC](#usb-dac-low-latency-r40) (installed on the player file by file and checked there).
> r41 is the first package with r39's and r40's changes, which were installed on the player by hand
> (see [Package](#package-r41)); it builds every program Patchman compiles for the ZX300's own
> [Cortex-A7](#cortex-a7-builds-r41), and makes [lists and swipes smoother](#touch-and-scrolling-r41)
> (installed clean on the player and running; the rest is not yet checked there, see
> [What has and has not been checked](#what-has-and-has-not-been-checked)).
> r2 adds the
> [ZX300 top bar](#zx300-top-bar-r2) changes; r3 adds [search](#search-r3-r5) and a
> [steadier battery percentage](#battery-percentage-r3); r4 adds
> [Now Playing for the Bluetooth receiver](#bluetooth-receiver-r4-r5); r5 makes
> search use Sony's own library search and fixes the Bluetooth helper, which
> in r4 could not reach Sony's Bluetooth service; r6 draws search results with
> Sony's own list rows and gives the receiver panel Sony's Now Playing controls.
> Keep your music and `CFW` folder backed up, and read `Patchman-install.log`
> after installing.

## Why the A55 build works on a ZX300

Walkman One uses the same Sony player build on the A50 series and the ZX300.
Walkman One for ZX300 01.10 has these files, byte for byte identical to the
NW-A55 Walkman One 3.02 files that Patchman v1.5.1 was built against:

| File | SHA-256 |
| --- | --- |
| `/system/etc/.mod/HgrmMediaPlayerApp_n`, copied over the active player at every boot | `f515f75e…49124` |
| `/system/vendor/sony/bin/hagodaemon` | `fe4adf07…48a85` |
| `/system/bin/bootswitcher.sh` | `7675f7d2…ac358` |
| `/system/vendor/sony/lib/libMediaStoreServiceClient.so` | `d68beee3…bbaf` |

Applying Patchman's source patches to the ZX300's own player gives exactly the
released v1.5.1 player (`2678b8a5…62ea`). That is why 37 of the 43 Patchman
components were reused **unchanged** in the first port build, and the screens look the same as on the
A55 apart from the changes listed here. (In r41, 22 are unchanged: the others carry the ZX300 edits
or are [Cortex-A7 builds](#cortex-a7-builds-r41) of the same sources.)

The ZX300 port changes only:

- **The on-device installer and remover.** They refuse to install unless the
  Walkman One for ZX300 system is present, and they accept a player that Wampy
  has patched (see below). They also name the NPAudio mode when that is the
  cause of a refusal.
- **The top bar** (r2): the player and two top-bar files get small layout
  edits for the ZX300. See [ZX300 top bar](#zx300-top-bar-r2).
- **Search** (r3, r5): a search bar on four library lists. See [Search](#search-r3-r5).
- **Battery percentage** (r3): filtered instead of shown raw. See
  [Battery percentage](#battery-percentage-r3).
- **Bluetooth receiver** (r4, r5): the phone's track, playback controls and volume
  on Sony's receiver screen. See [Bluetooth receiver](#bluetooth-receiver-r4-r5).
- **v1.5.1's own programs** (r41): the PEQ backend and the album-year helpers, from the same
  sources, compiled for the ZX300's Cortex-A7. See [Cortex-A7 builds](#cortex-a7-builds-r41).
- **The package names** shown by Sony's update tool.
- **This README.**

## ZX300 top bar (r2)

| Change | Why |
| --- | --- |
| Sony's **volume bar** is back along the top edge | Patchman v1.5.1 hides it. It shows when Volume Display is set to the numeric style, as in Sony's firmware. |
| With the **4.4 mm balanced** jack, the **BALANCED** badge sits on the first row and the audio format text on the second | The A55 has no balanced jack, so v1.5.1 placed the format text where Sony draws the badge, and the two overlapped. The badge is shown at 75% so both rows fit under the volume bar. With the 3.5 mm jack the format text stays on one row. Without format text (nothing playing), the badge keeps Sony's own position and size (r11). |
| Over **Bluetooth** (or USB audio), Sony's **BLUETOOTH** (**USB AUDIO**) label sits on the first row and the format text on the second, as the BALANCED badge does (r40) | Sony draws the label in the badge's place, so it took the left of the row beside the format text. Without format text, the label keeps Sony's own position and size. |
| The volume shows Sony's own volume mark, and at **high gain** (4.4 mm balanced) Sony's high-gain mark, instead of the speaker | As Sony's own status bar does; v1.5.1's top bar always drew a speaker of its own. |
| The **play/pause** status icon is drawn at Sony's own size | It was enlarged to 22 px. It is 18 px now, close to the height of the volume digits. |
| The **battery** is Patchman v1.5's battery icon again (r9): a battery outline with a white fill and the percentage inside; the charging mark and FULL sit beside it. Since r10 it is a little smaller in the top bar (24 px high, the percentage at 85% of the volume digits) | Preferred to v1.5.1's half-ring. Only this file differs between the two versions' top bars, so the rest of v1.5.1's top bar is unchanged. |

## Search (r3, r5)

The **Album**, **Artist**, **All Songs** and **Folders** lists have a search bar
at the right of the title.

1. Tap the bar. Sony's own keyboard opens: the same 12-key keyboard with
   kana-kanji conversion that the player uses elsewhere. Switch between kana,
   letters and numbers on the keyboard itself. For Chinese, tap **注音** (between
   Sony's OK row and the keys) for Patchman's **Zhuyin keyboard** (r11): type a
   syllable (ㄅㄆㄇ… with the tones ˊ ˇ ˋ ˙, or **一聲** for the first tone), then
   tap the character in the strip above the keys. The characters come from
   Sony's own Chinese input dictionary on the player, traditional ones first;
   once you type a tone, only characters read with that tone are listed (r13,
   from Unicode's Unihan readings; see [Unicode data](#unicode-data)).
   You can keep typing: ㄊㄧㄢㄑㄧ (tones optional) lists 天氣 first, up to six
   syllables at a time. The strip then shows phrases for everything typed (or the
   likeliest phrases in a row, such as 天氣很好), shorter phrases, then
   characters for the first syllable. A shorter choice leaves the rest typed.
   While the last syllable is just its first sound (ㄊㄧㄢㄑ), phrases starting
   with it are listed already. The phrases come from McBopomofo (see
   [McBopomofo data](#mcbopomofo-data)).
   **日本語** goes back to Sony's keyboard. The bar opens the keyboard you used
   last. The Zhuyin keyboard is part of the search bar only; it is not added to
   the player's system keyboards (Settings ▸ input).
2. Type, then tap **OK**. The list shows only the matching rows, drawn by
   Sony's own list (cover art, counts and the **…** menu, as in the full list).
   While a folder is still being searched, "Searching…" and a count appear at
   the bottom.
   Tapping the bar shows the search panel at once; the keyboard follows. The
   first time after the player starts, Sony's keyboard takes a moment to load.
3. Tap a result to open it, or hold it for Sony's usual menu, exactly as in the
   full list. Tap **×** in the bar to see the whole list again. Tap the bar to
   change the search; **Cancel** keeps the current one.

How it searches (r5):

- **Albums, Artists, All Songs** ask Sony's own library search, the one built
  into the Walkman's media database, through Patchman's small **listsearch**
  helper. Results appear in about a tenth of a second, however long the list.
  Before r5 the bar read the list row by row, which took seconds on a large
  library.
- **Folders** still read the folder's own rows (folders are not in that
  database), as in r3.

How matching works:

- A result must contain every word you type, each word anywhere in one of its
  fields:

  | List | Fields searched |
  | --- | --- |
  | Albums | album name, album artist, track artists |
  | Artists | artist name |
  | All Songs | title, artist, album |
  | Folders | name and the grey line under it |

- Upper/lower case, full-width/half-width characters and hiragana/katakana
  (half-width kana too) are ignored. Kanji must match as written. In Folders,
  common accents (é = e) are ignored as well.
- Folders: the search covers the folder you are in (its folders and files),
  not subfolders.
- Results are listed in the list's own order. Each result is checked against
  the row Sony shows; if anything does not match (or the helper does not
  answer), the bar quietly falls back to reading the list's rows.

Search does not change the library, the list order or the album track lists.

## Battery percentage (r3)

The number in the battery icon now means "charge left", and it moves the
way a charge level does. The A55 README says the percentage is the player's
reported value and that Patchman does not smooth it; on this port that is no
longer true.

The player's reported value (the kernel's battery capacity) follows the
battery **voltage**. Voltage rises as soon as a charger is connected and falls
back after unplugging, and it dips briefly under load. That is why the raw
value could show about 99 while charging and a much lower number right after
unplugging. The port now filters it:

| Situation | What you see |
| --- | --- |
| On battery | Never goes up. Goes down at most 1% per minute, so short dips under load are ignored. At 10% or less it follows the battery at once. |
| Charger connected | No jump. The number starts from the value before plugging in and rises to meet 100 as the battery fills, at most 1% per 30 seconds. It never goes down while charging. |
| Charging finished | Shows 100 only when the charger reports Full. |
| After unplugging | Stays, then steps down gradually if the battery reads lower. |
| Screen was off for a while | Catches up at once on the next reading. |
| Player restarted within 10 minutes | Continues from the last shown value. |

The raw value is still recorded: `sony_battery-diagnostic.json` on the internal
storage lists the raw and shown numbers, voltage and charger state.

## Bluetooth receiver (r4, r5)

Wi-Fi goes off while the receiver is on, because both share one radio and the link to
the phone dropped otherwise. It comes back when the receiver ends, if it was on before.

In Bluetooth receiver mode (Sony's **Bluetooth Receiver** function, with a phone
connected), the receiver screen now has two parts:

| Part | Shows |
| --- | --- |
| **Upper part** | Sony's own content: the title (without the space around it), the Walkman and wireless picture (cropped to what it draws, so the Walkman is almost full size), codec and the phone's name |
| **Lower part** | The phone's **track title**, **artist · album**, Sony's **seek bar** with elapsed and total time, **previous / play-pause / next**, and **Phone volume − / +** (with a level bar when the phone reports its level) |

**No seeking (r41).** The bar and times show the phone's position only. Bluetooth
remote control has no "go to position" command; r11 to r40 pressed the phone's
fast-forward or rewind until the position was reached, which most phone apps
ignore (the one tested on a Galaxy Z Fold7 did), so the bar no longer takes a drag.

The lower part looks like Sony's Now Playing: the playback buttons are the
player's own (the same images, so they follow a Walkman One theme), the seek
bar and fonts are Sony's, and − / + are the buttons of Sony's volume dialog
(the thin − and +, with "Phone volume" between them as Sony shows "VOLUME").

How it works: Sony's Bluetooth service already talks to the phone over AVRCP
(the Bluetooth remote-control profile), including track information, play
status, the playback buttons and absolute volume, but Sony's player never
showed it. Patchman's small **btrx** helper connects to that service, like
Sony's own components do, and passes the information to the screen.

- The lower part appears only while the phone's AVRCP link is up. Until then,
  and if btrx is not running, the screen looks exactly as before.
- **Phone volume** changes the phone's media volume: − / + send the phone's
  volume keys. If the phone also reports its volume level to the Walkman
  (absolute volume), a level bar shows it and − / + move it in steps. A Galaxy
  Z Fold7 did not report its level, so only − / + showed. The Walkman's own
  volume buttons still set the Walkman's output level.
- Elapsed time is asked from the phone once a second, only while this screen is
  shown and music is playing.
- Track information depends on the phone and the app: most music apps send
  title, artist and album; some send only a title or nothing ("No track
  information"). Playback buttons work with nearly every phone.

If the lower part never appears, put an empty file named `Nextman-debug` on the internal storage,
restart the player twice (cable or not) and send `sony_btrx.log` from the internal storage: it
lists the bridge's start-up and the first events it received.

**r4 users:** the r4 helper could not receive anything from Sony's Bluetooth
service (it did not start Sony's service framework), so the lower half never
appeared. r5 fixes this. Tested over ADB with a Galaxy Z Fold7 in receiver
mode: title, artist and album arrive, including on track changes; play, pause,
next and the volume keys work; disconnecting and reconnecting the phone is
followed.

## Wi-Fi (r14)

The ZX300 has a Wi-Fi radio (the MT8590's), but Sony's firmware never uses it.
r14 switches it on, built from Sony's own NW-ZX300 source code (see
[`wifi-zx300/`](wifi-zx300/README.md)).

**Settings ▸ Wi-Fi** (a new category after Bluetooth):

| Row | What it does |
| --- | --- |
| **Wi-Fi** | Opens the Wi-Fi page. Underneath: Off, the network you are on, or "Connecting to …". |

The Wi-Fi page is laid out like Sony's Bluetooth page and uses Sony's own parts:
the title bar, a Wi-Fi switch row, the network you are on and its address,
the **Search networks** button with Sony's searching animation, and the list of
networks with Sony's list rows and Sony's Wi-Fi signal icon. Opening the page searches for
networks right away (r45), showing the last search's list until the new one is in.

- **Join a network:** tap it. A secured network asks for its password on Sony's
  keyboard (English layout); an open one joins at once. Each network shows its
  security: Open, WPA2, or WPA2/WPA3. WPA2 personal networks work, and a WPA2/WPA3
  mixed-mode network joins over WPA2. The ZX300's Wi-Fi cannot do WPA3, so WPA3-only
  networks, Enhanced Open (OWE) and WEP show "(not supported)", and tapping one says
  why: set the router to WPA2/WPA3 mixed mode. Enterprise networks (user name and
  password) cannot be joined from this page. (r42)
- **Saved networks** say *Saved*; tap one to connect to it. The player also
  joins a saved network by itself when it is in range.
- **Moving between access points (r43):** when the signal gets weak, the Walkman
  looks for a clearly stronger access point of the same network and moves to it in
  about a second, keeping its address; if the new one passes no traffic it goes
  back. Fast roaming (802.11r/k/v) is not possible with the ZX300's Wi-Fi driver.
- **Forget a network:** tap the one you are on, or hold any saved one, then **Forget**.
- **Back** closes the keyboard or the Forget question first, then the page.
- Wi-Fi stays as you left it: if it was on, it comes back on after a restart.
- **While nothing needs it (r51)**, with the screen off, Wi-Fi leaves the network so the Walkman can
  sleep, and joins again when the screen comes on. See
  [Wi-Fi rests while the Walkman is idle](#wi-fi-rests-while-the-walkman-is-idle-r51).

While Wi-Fi is connected, the top bar shows **Sony's own Wi-Fi icon**
(four strengths), next to the Bluetooth icon. Sony's player carries these icons
but the ZX300 never showed them. On a 5 GHz connection the icon has a small **5**
at its lower right, in the top bar and on the connected network's row of
Settings ▸ Wi-Fi (r40).

How it works: Patchman's **wifid** (a small root helper, started with the
player) loads the Wi-Fi driver the first time Wi-Fi is turned on, powers the
radio on and off, runs `wpa_supplicant` and DHCP, and keeps the saved networks in
`/data/sony-peq/wifi` (readable by root only). With `Nextman-debug` on the internal storage its log
is exported as `sony_wifid.log`.

**r15: off and on again.** In r14, Wi-Fi could join but get no address after
being turned off and on. The cause was the DHCP client, not the driver: Off
stopped only the newest client, older ones lived on, bound to the interface that
no longer existed, and kept On from starting a fresh one (and any extra client
wipes the address when it starts). r15 stops every DHCP client at Off and never
runs two. The driver now stays loaded (r14 reloaded it each time, which hid the
fault only sometimes). If the player joins a network but gets no address within
20 seconds, wifid restarts DHCP, then once more the radio with a fresh driver;
if that does not help, the page says *Connected, but the network gave no
address.*

**Changing networks.** Moving to another saved network used to keep the old
network's address: the DHCP client only asked to renew it, and the new router
did not answer for it. Now the old address is dropped and the client asks the
new network for one (the page shows it within a few seconds). Roaming between
access points of one network still renews the same address.

**Network time.** If the Walkman's clock is wrong (it can fall back to
January 2017), every secure connection is refused, because the sites'
certificates look "not valid yet", and YouTube Music says it did not answer. Once
Wi-Fi has an address, wifid now asks a time server (time.google.com,
time.cloudflare.com or pool.ntp.org) for the time and sets the clock, and the
hardware clock with it, if it is more than 2 seconds off. It asks again every 12
hours. An answer must reply to its own request and give a date from 2026 to 2037
(the Walkman's clock ends in January 2038).

### No Spotify client

A Spotify Connect receiver (librespot 0.8.0, 320 kbit/s) was built and tested on
the player, and is not included: Spotify accepted the account (both through the
phone's Spotify app and through a full sign-in with 2FA) but refused the
decryption key for every track (15 of 15), the account restriction that affects
every librespot-based client (librespot issue #1649). Spotify's lossless streams
are out of reach for any open client. For Spotify on the ZX300, play from the
official app on a computer or phone with the ZX300 as its USB DAC (lossless), or
from a phone over Bluetooth in Sony's receiver mode.

## Battery FULL (r14)

When the charger reports Full, the battery icon says **FULL** inside instead of
100%. Before r14, FULL sat beside the icon.

## Network player (r16)

Home gets two more tiles after Sony's own, drawn like the theme's: **YouTube
Music** and **DLNA**. They need Wi-Fi. Patchman's **netplayd** (started with the
player, as the player's own user) does the work; its source and notes are in
[`netplay-zx300/`](netplay-zx300/README.md).

**YouTube Music** (signed out, or [signed in](#signing-in-to-youtube-r19) from
your phone or computer). The page shows YouTube Music's own
Home, Search, albums, playlists and artists as Sony's lists: a label per section
("Quick picks", "Albums", …) and rows with artwork, title and the line under it.

- Tap a **song** to play it. From an album or playlist the rest of it follows; from
  Home or Search, YouTube Music's radio of that song follows.
- Tap an **album, playlist or artist** to open it; **Search** opens Sony's keyboard,
  or the Zhuyin keyboard if you used it last in the list search.
- The strip at the bottom shows what plays; tap it for **Now Playing** (artwork,
  title, artist and album, seek bar, previous / play-pause / next; Sony's top bar shows
  the format).
- **Back** (Sony's button) closes Now Playing, then goes back a page, then closes
  YouTube Music. Sony's Library button closes it too (r39: drawn enabled on Home while the
  page is open, as on Sony's own screens).
- Sound: AAC, about 128 kbit/s, 44.1 kHz. Not lossless.
- YouTube may ask the player to prove it is not a bot ("Sign in to confirm you're
  not a bot"). Playback then stops and the page says so; netplayd leaves YouTube
  alone for 15 minutes and does not try to get around the check. Browsing keeps
  working. Signing in (below) is the way past it. Unofficial apps are against
  YouTube's terms of service; use it at your own risk.

### Your lists and the queue (r24)

- **Recently played** and **Favorites** are rows on YouTube Music's Home. They are kept on the
  Walkman only (`/data/sony-peq/runtime/ytm-library.json`); the remover deletes them.
- **Search** first shows your past searches (tap one to search again, hold one to remove it,
  or **Clear search history**); **New search** opens the keyboard.
- **Press and hold** a song, album or playlist for **Play next**, **Add to queue** and **Add to
  favorites** (or **Remove from favorites**); artists can be favourites too.
- **Shuffle and repeat (r33)** sit beside the transport buttons in Now Playing, drawn as on Sony's
  player screen: shuffle reorders the songs after the current one (Up next shows the new order; turning
  it off puts them back), repeat goes off → all → one song. Both are kept across restarts.
- **Up next (r33)** is laid out as Sony's own playing list (再生リスト): number, title and artist,
  format and length, Sony's marker on the current song; Autoplay is at its end (r39: pinned at its
  top).
- Skipping or seeking (r33) drops what the output still held of the last song, so it is not heard
  after the change; Now Playing's buttons change as soon as they are tapped.
- **Now Playing** has **Add to favorites** and **Up next**: the queue (tap a song to play it) and
  **Autoplay** (on by default): when the queue ends, YouTube Music's suggestions follow.
- Sony's **Back** button is drawn enabled while the page is open. Sony's **go-to-player** button
  opens the network player's Now Playing on any screen when the network player is what played
  last (r25); after Sony's player plays, the button is Sony's again. Sony's **Options** menu
  opens over the page, as over Sony's own screens (r25); over Now Playing, the player options (r39).
- Drag **Now Playing** down to close it; seeking stays where you let go (r25).
- Playback keeps going with the screen off: r24 holds a wake lock while it plays, and r25 plays
  through the codec's normal output (hw:0,0) instead of the low-power path (hw:0,4), whose
  coprocessor stopped answering with the screen off.
- **Sony's sound processing (r26, r31).** The network player's sound goes through Sony's own
  sound service, so DSEE HX, Sony's EQ and effects and Patchman's PEQ apply, Sony's level meter
  moves with it, and Now Playing added "Sony sound processing" after the format (until r38). Sony's sound
  service plays one music track at a time and Sony's player keeps it while paused; from r31
  Patchman's hook in Sony's app pauses and suspends Sony's player when the network player needs
  the track (as Sony's app does during its database update: the player closes and keeps its
  place) and resumes it, paused where it was, 1.5 s after the network player pauses or stops.
  Pressing play (or picking a song) in Sony's player while the network player plays stops the
  network player and plays Sony's. (r28–r29 switched Sony's app to "no function" instead, which
  Sony treats like USB mass storage — a database update on every switch — and looped; r30 dropped
  it.) `sound_service=off` in `/data/sony-peq/runtime/netplay.conf` turns it off.
- **Screen off while it plays (r38).** From r31 to r37, when the screen went off by itself while
  the network player played through Sony's sound processing, the screen sometimes could not be
  turned on again: the music went on, but neither the power button nor the side buttons did
  anything until the Walkman was restarted (plugging in USB turned the screen on). Sony's app saw
  its own player stopped, so 10 s after the screen went off it began going to sleep, and its sleep
  waits for Sony's player to close, which the hook had already done; the app waited forever. From
  r38 the hook tells Sony's app "music is playing" while the network player has the track, as
  Sony's own player does, so the Walkman stays awake while it plays and goes to sleep as usual
  after it stops.
  r45 closes the cases that remained (seen twice on 2026-12-03, after DLNA or YouTube stopped with
  the screen off): a sleep that had already begun, or Sony's player still reopening when it did.
  If one of Sony's audio sources doesn't answer the sleep (or the wake-up) within 3 seconds,
  Patchman answers for it, so the Walkman goes to sleep and the power button wakes it.
- **Side buttons (r28).** While something plays or is paused in the network player, the side
  buttons control it: play/pause, next, previous; hold next or previous to seek (5 s steps).
  Volume and HOLD stay Sony's. From r39 the volume keys also work with the screen off while the
  network player has the output (Sony's app let them through only for its own playing player). Once the network player stops, the buttons are Sony's again.
- **USB with the screen off (r27).** While a computer is connected, the Walkman stays awake, so
  adb and the storage stay connected when the screen goes off (before, the Walkman went to sleep
  and its USB went off with it). A charger alone does not keep it awake. Since 2026-12-01 this is
  done from inside Sony's own USB service (UsbMgrServiceFw) instead of the network player, as a
  system function; `/data/sony-peq/runtime/usb-awake-off` turns it off.

### Now Playing like Sony's player (r39)

- **Swipe** Now Playing to the right for **Up next** (it comes in from the left) and to the left
  for **Favorites** (from the right), as on Sony's player screen; swipe back or press Back to
  close them. The buttons under the transport still open them. YouTube Music only.
- **Up next** has **Autoplay** pinned at the top, under its title, and every song shows its
  length (netplayd fills in the lengths YouTube Music's radio leaves out). No scrollbar.
  - **Three dots** on each song: **Play next** and **Remove from Up next** (not for the song
    playing now), **Add to** / **Remove from favorites**.
  - **Hold a song** still for half a second to pick it up (it lifts, the others dim), drag it up or
    down (the list scrolls near its ends) and let go to put it there. A quick tap still plays it.
- **Favorites** beside Now Playing: tap a song to play it, an album or playlist to open it.
- **Lyrics** (r45), the button between **Add to favorites** and **Up next**, shows the song's
  lyrics as YouTube Music has them, with where they come from (such as Musixmatch). Now Playing
  turns into it: the artwork moves to the top left with the song's title and artist beside it and
  the play button at the right, and the lyrics fill the rest. Back, or a tap on the artwork or the
  title, turns it back. The level meter or spectrum analyzer steps aside while it moves.
  - **Timed lyrics**: when YouTube has the song's lines timed, the line being sung is bold, much
    larger (the size of the song's title) and white, in the middle; each next line grows into it as the words scroll with the song. Tap
    a line to play from it. Scroll the words yourself and they follow the song again about 4
    seconds after you stop.
  - **No lyrics**: Lyrics is greyed out for a song that has none (netplayd looks this up once as
    each song plays, signed out), and closes if the song playing turns out to have none.
  - The lyrics themselves are asked for only when Lyrics opens (the timed lyrics always signed
    out), and the last song's lyrics are kept, so opening them again asks nothing.
- **Three dots** at the right of each row (Sony's context button) in YouTube Music's lists and in
  Favorites open **Play next**, **Add to queue** and **Add to** / **Remove from favorites**;
  pressing and holding a row still works.
- Bigger artwork and title; the format line under the buttons is gone (a playback error still
  shows there). While a song loads, the play/pause button shows a spinner.
- **Drag Now Playing up** for Sony's **sound settings** (the sound effect last used; swipe sideways
  for the others), as on Sony's player screen: Now Playing moves up with the finger and the effect
  comes up under it, and Sony's own slide finishes it once let go past a quarter of the screen (or
  flicked); short of that it slides back. Drag the effect down (or press Back or Sony's go-to-player
  button) to slide back to Now Playing. To make this possible Sony waits on its player screen under
  Now Playing, not drawn, while Now Playing is in front, and goes back to Home underneath when it
  goes.
- **Sony's Options button** on Now Playing opens Sony's own option menu with **Sound settings**
  (the same slide), **Show** / **Hide level meter** and **Settings** (Sony's settings; Back from them
  comes back to Now Playing):
  - The **level meter**, like Sony's digital level meter (L and R, −∞ to 0 dB), sits at the top of
    Now Playing, the artwork smaller to make room; kept across restarts (`meter=` in
    `netplay.conf`). While the sound goes through Sony's sound service it shows what reaches the
    DAC, after DSEE HX, Sony's EQ and effects and Patchman's PEQ, as Sony's own meter does
    (Patchman's `pmlevel` listens to Sony's audio analyzer); otherwise the network player's own
    levels, before them.
- On Sony's sound settings pages **Sony's Options menu** has **Settings** added after Sony's own
  entries; from r40 also when they were opened from Sony's own player (Settings then slides back
  to Sony's player screen and opens Sony's settings from there).
- **Sony's mini player** (the bar on Home and under the sound settings pages) shows the network
  player's song while it has the output, and its buttons control the network player. On Home a
  **swipe up** (anywhere, or on the bar) or a tap on the bar's title brings Now Playing up in place
  of Sony's player screen, with Sony's slide.
- Sony's **go-to-player** button is greyed while Now Playing is in front; **Library** is enabled
  while the page is open on Home and closes it with Sony's own Library transition (the page fades
  to black, then Home appears at once, as from Sony's lists); from Now Playing, Now Playing slides
  down to Home as Sony's player screen does.
- Now Playing follows the finger smoothly when it is pulled down (it shook before), and the page
  never draws over Sony's navigation bar while Now Playing slides. Now Playing shows the song's
  album, never its view or play count (YouTube gives those in the device's language).
- Back from YouTube Music's first page, like Library, goes to Home with Sony's fade (r40). Also
  right after Now Playing or Sony's settings, while Sony's player is still on its way back to Home
  under the page: the screen stays black until Home is there (Back showed Sony's player screen
  before, and Library slid the page down).
- **Wi-Fi off or not connected** (r40): the YouTube Music and DLNA pages show a Wi-Fi mark and
  "This feature requires an Internet connection over Wi-Fi." under their title, with Wi-Fi's state and a **Wi-Fi
  settings** button that opens Patchman's Wi-Fi page over the page (Sony's Back closes it). A page
  that failed to load meanwhile loads again once Wi-Fi is back. In Chinese and Japanese too.
- **Try again** on a page that did not load asks for it again (r40; on YouTube Music's Home it did
  nothing).
- YouTube Music's page has no back arrow at its top left (Sony's Back button does that; DLNA's
  page keeps its arrow), and Sony's line above the navigation bar, as on Sony's own lists. The
  Recently played and Favorites icons on its Home are redrawn (a clock with a back arrow, a heart),
  and its Home tile shows YouTube Music's mark (white, as the theme's icons are).
- **Sony's settings lists** (Settings, Device Settings, Unit Information and four more) end at the
  navigation bar (r40): their last row was cut off under the 72 px bar. Language Settings' Cancel
  and OK sit above the bar too.
- **Sony's navigation bar** at the bottom is Sony's own 72 px tall again, on every screen (Patchman
  v1.5.1 made it 40 px); Sony's screens fit themselves above it. Two of Sony's screens laid out for
  40 px are fitted: on the sound settings pages Sony's mini player shows only its buttons, and the
  USB DAC screen's hidden AVLS row takes no room.
- **Power menu.** Holding the power button shows **Restart** and **Power off** (in place of Sony's
  "Power off? OK / Cancel"); each does it at once. Power off is Sony's own; Restart is Sony's power
  manager's restart. Back closes the menu. (r42: on every screen and in every mode, USB DAC and the
  Bluetooth receiver included.)
- While the network player has the output, Sony's own meter screens (the digital and analog level
  meters, the spectrum) do not start Sony's analyzer: they cannot be seen then, and they cost the
  sound service and the app (Patchman's hook in Sony's app holds their calls back).

### Downloads for offline listening (r46)

- **Download** a song, or an album or playlist whole: hold its row (or tap its three dots) and
  choose **Download**. An album's or playlist's page has a **Download album** / **Download
  playlist** row under its header. On Now Playing, **Options** has **Download** for the song
  playing.
- **Downloads** on YouTube Music's Home lists them: at the top what is downloading (the song and how
  far) or why it waits; then the songs waiting, the **Albums** (an album or playlist downloaded
  whole opens its own page, as an album's: its artwork, title and artist over its songs, with how
  many are here) and the **Songs** downloaded on their own. A small download mark under a song's
  title anywhere in YouTube Music shows it is downloaded (dimmed while it waits).
- Downloaded songs play from the Walkman's storage: no network and nothing asked of YouTube, with
  their artwork and (r47) their lyrics, timed when YouTube has them so: each download keeps the
  song's lyrics, and Lyrics opens from them without the Internet. Without the Internet, Lyrics is
  greyed out for a song whose lyrics are not kept. **Without the Internet**, **Downloads** is at the top of the "Wi-Fi" notice and of
  a page that did not come, so they can still be reached and played.
- **Remove download** (or **Cancel download** while one waits) in the same options takes it away;
  removing an album takes its songs that were not also downloaded on their own or in another album.
- One song downloads at a time, about 1 MB/s, and only while nothing else needs the network: not
  while a song loads or is being fetched for playback, not while YouTube refuses the sign-in or asks
  to wait (15 minutes after its bot check), and never filling the storage (512 MB stay free). A
  download interrupted goes on from where it stopped. A song already fetched for playback is copied,
  not downloaded again.
- They are kept in `/contents/.nextman-offline` on the internal storage (a hidden folder Sony's
  library does not list), and stay until removed. While a computer has the storage (USB mass
  storage), they cannot be played or downloaded.

### Signing in to YouTube (r19)

YouTube Music's Home has a **Sign in** row under Search. It opens a screen with an
address (`http://<the Walkman's address>:49500/`) and a 6-digit code:

1. On a phone or computer on the **same Wi-Fi**, open the address.
2. Get your YouTube cookies: on a computer, open a private window, sign in at
   music.youtube.com, export the cookies for youtube.com as a *cookies.txt* with a
   browser extension (or copy the `Cookie` header from the developer tools), then
   close the private window.
3. Enter the code, paste the cookies and tap **Sign in and prepare**. The page
   checks the cookies with YouTube, then your browser prepares YouTube's player
   code (a few seconds) and the Walkman checks the result (about 10 seconds).
4. Keep the Walkman's screen open until the page says it is done.

Signed in, Home is your own, and songs are asked for with YouTube's TV client and
your session (r20: as a Samsung TV, which is what yt-dlp uses; YouTube refused
r19's TV client with "The page needs to be reloaded"). The TV client gives AAC
128 kbit/s, Premium or not; since r45 a Premium account's songs come from YouTube
Music's web client at 256 kbit/s (see "Stream quality" under r45). The Walkman runs part of YouTube's player code (QuickJS) to
complete each stream's address, as YouTube's own apps do. r21 compiles that code
once per YouTube player version (about 4 seconds, the first song after preparing)
and then needs about half a second and 8 MB a song. QuickJS is the first thing the
system stops if memory runs short, so Sony's player is not pushed out (the Walkman
restarts when its player is killed); if memory is short, the song says so: try it
again in a moment. While YouTube rolls out a new player version, songs keep using
the one you prepared and the Sign in row turns red until you refresh it. When YouTube changes its player (every week or
two), the Sign in row turns red ("YouTube updated its player"): open the page
again and tap the button with the cookies left empty.

- The page is plain HTTP on your Wi-Fi: use it only on your own network. It closes
  when you leave the screen, after 15 minutes, or after 5 wrong codes.
- The cookies are kept only on the Walkman (`/data/sony-peq/runtime/youtube-session`,
  readable by the player only) and never logged. **Sign out** on the same screen
  deletes them, and so does the remover.
- Your account's name is shown on the Walkman once YouTube confirms the sign-in.
- YouTube can still refuse the Walkman or flag the account; a second Google account
  is the safer choice. If YouTube refuses the sign-in later (expired cookies, or its
  "confirm you're not a bot" check), playback stops and says so: sign in again. Until
  you do, the Walkman asks YouTube for no more songs with that sign-in (no other
  client, no signed-out try), even after a restart.
- Why the browser: preparing YouTube's player takes about 220 MB, more than the
  Walkman has free (the first attempt on the player ran it out of memory and it
  restarted). With the prepared player, each song needs 56 MB for about 5 seconds.

**DLNA receiver.** While it is on (the switch on the DLNA page; on by default)
the Walkman shows up as **Walkman NW-ZX300** in DLNA/UPnP apps (BubbleUPnP,
Hi-Fi Cast, Windows "Cast to device", …). What they send plays here: FLAC, ALAC,
WAV, MP3, AAC and Ogg Vorbis, with seek, pause, next track (gapless when the app
sends the next one ahead) and the app's volume (in software; 100 leaves the audio
untouched). Above 48 kHz is converted to 44.1 or 48 kHz; 16-bit 44.1/48 kHz plays
bit for bit.

**Sharing the headphone output.** When the network player starts, Sony's player is
paused; when you start Sony's player, the network player stops. The volume keys
work for both. While the network player plays or is paused, the top bar shows its
play/pause state and its format, as Sony's status bar writes it ("FLAC 96 kHz /
24 bit" in yellow for hi-res, "AAC 128 kbps"; r17).

## Top bar and battery (r16)

- 6 px between the top bar's groups and between the wireless icons (8 before), and
  2 px either side of the volume (6 before). Sony's Wi-Fi image leaves 14 px empty
  on its left; the icon is now cropped to what it draws.
- Sony's volume and high-gain marks are 25% larger, cropped to what they draw.
- The battery is 22 px high (24 before), its text at 80% of the volume digits' size,
  and FULL or the percentage is centred on its letters, not its line.

## DSEE Ultimate (r36)

DSEE Ultimate™ is the NW-ZX500's DSEE: the same upscaling as DSEE HX, tuned while the music
plays by Sony's AI. Patchman runs the ZX500's own engine on the ZX300 in place of DSEE HX.

- **Switch:** Settings ▸ Sound ▸ **DSEE Ultimate**, a checkbox after Sound Settings ("Upgrades
  the model DSEE uses to DSEE Ultimate. It may use more battery power.", r40). It is on
  after installing. It changes the sound at once, also in the middle of a song, and Sony's DSEE
  screens follow it within a second (r37).
- **While it is on**, Sound Settings calls the DSEE HX row **DSEE Ultimate™** and shows only
  On or Off, and its page has the ZX500's description and no type selection: the AI chooses
  for itself. You still turn it on and off there, as you did DSEE HX. **While it is off**, both
  screens are Sony's DSEE HX as before, types included.
- **When it applies:** with DSEE HX turned on, as DSEE HX itself, for stereo music. 44.1 and
  48 kHz music is upscaled to 176.4 and 192 kHz, as DSEE HX does. Anything else, or any error,
  goes to Sony's DSEE HX instead, and the log (`/tmp/pm-dsee.log`) says why.
- **Not for hi-res tracks (r40):** a track Sony calls hi-res (the ones its status bar writes in
  gold: FLAC, WAV, ALAC and other lossless files above 48 kHz or 16 bit, and a computer's audio
  through Sony's USB DAC route at those rates) plays without DSEE while DSEE Ultimate is on. Decided per track as Sony's sound service sets it up, gapless next
  tracks too. With DSEE Ultimate off, Sony's DSEE HX treats hi-res tracks as Sony does.
- **Cost:** about 30% of one processor core while it plays, against 11.5% for DSEE HX (measured
  on a ZX300 at 1.04 GHz). Battery life with it on was not measured. The sound starts about
  36 ms after the music (DSEE HX: under 2 ms); Sony's player allows for that itself.
- **It is Sony's code from another model**, the ZX500's audio library, run on the ZX300 by
  Patchman's own loader. Sony does not support this. It is turned off with the rest of
  Patchman's sound processing (`/contents/peq_off`, see the main README).
- **Building it** needs your own NW-ZX500 firmware file and its key; see
  [Build the package yourself](#build-the-package-yourself). Sony's files are never kept in this
  repository.

## Wi-Fi beside Bluetooth (r40)

The ZX300's Wi-Fi and Bluetooth share one 2.4 GHz radio and antenna. With Bluetooth connected,
Wi-Fi on 2.4 GHz gets almost no airtime: measured on the player, round trips of 2.5–4.5 s with 20%
of packets lost (15–35 ms without Bluetooth), so the network player seemed to hang. On the same
network's 5 GHz access point the internet answered in about a tenth of a second with none lost.

So while Bluetooth is the audio output, Patchman's Wi-Fi daemon moves to your network's strongest
5 GHz access point, if the player hears one well enough (−82 dBm or better), and when Bluetooth goes it
lets Wi-Fi choose freely again. If the 5 GHz link drops, gets too weak or gives no address, it
goes back to 2.4 GHz and waits 5 minutes before trying again, with another 5 GHz access point if
there is one; after two failures it waits until Bluetooth connects again. Nothing about it is
saved; it needs a network with a 5 GHz access point under the same name. The change of band
is quick and not shown: the player keeps its address, the join takes about a second, and the
pages and the Wi-Fi icon go on showing the connection meanwhile.

The ZX300 hears 5 GHz much more weakly than 2.4 GHz: next to the router about −60 to −75 dBm
against −30 to −50 dBm. Sony built the player for Bluetooth only: its antenna is made for
2.4 GHz, and its Wi-Fi calibration file is MediaTek's untouched template. So the Wi-Fi icon shows
fewer bars on 5 GHz; the link itself was clean (no loss, 20–35 ms to the internet with Bluetooth
playing). Keep the 5 GHz access point fairly close.

## Bluetooth sound effects (r40)

Over Bluetooth, music goes through Sony's sound settings too: the **Equalizer** (10-band and
tone), **Vinyl Processor**, **Dynamic Normalizer** and VPT, and Patchman's PEQ where it works
through Sony's equalizer. Sony's sound service has this switch for Bluetooth itself, but the
ZX300's app never turns it on.

- **Switch:** Settings ▸ Sound ▸ **Bluetooth sound effects**, a checkbox after DSEE Ultimate. It
  is on after installing and takes effect within a second.
- **Not DSEE and not DC Phase:** Sony keeps those two off Bluetooth, and so does Patchman. Let
  onto Bluetooth (tried 2026-11-30), DSEE made Sony's sound service restart the player as it set
  DSEE up for the Bluetooth output, twice. While Bluetooth is the output, Sound Settings greys
  their two rows ("Not Supported under Bluetooth Mode"), and their pages cover themselves with
  "Bluetooth Active" and "This feature is not available under Bluetooth", centred, as Sony's
  pages do for Source Direct (whose message is centred now too), and turn the switch off. Swipes
  to the next effect still work. All in English, Traditional Chinese and Japanese.
- Sony's fatal errors in its sound service, and the switch's changes, are written to
  `/data/sony-peq/runtime/pm-dsee.log`, which survives the restart they cause.

## Languages (r36)

Patchman's own text follows Settings ▸ Language: English, Traditional Chinese (Sony's 繁體中文)
and Japanese. In every other language it is English. It uses Sony's own words where Sony has
them (演出者/アーティスト, 專輯/アルバム, 程式庫/ライブラリー).

This covers Patchman v1.5.1's Parametric EQ, Audio Path, Go to, Sorting Options and cassette
settings, including its rows in Settings and its menu items, as well as search, the Bluetooth
receiver panel, Wi-Fi and the network player. DSEE Ultimate uses the ZX500's own name and
description. Technical details on the Go to screen, YouTube's own messages and titles, and
profile file names stay as they are.

## USB DAC: low latency (r40)

Sony's USB DAC (Home ▸ **DAC**) now plays through [llusbdac](https://github.com/zhangboyang/llusbdac)'s
low-latency path: the computer's audio goes from USB straight to the Walkman's DAC, about 4 ms
later, as with Direct Source (no Sony effects). Nothing else changes: you open Sony's USB DAC as
usual, use Sony's volume, and leave it as usual. There is no extra screen and no key to press.

- **On the computer** the Walkman is a USB sound device called **Walkman ZX300 Series** (no
  driver needed on Windows 10 1703 or later, macOS or Linux). It plays PCM at 44.1, 48, 88.2,
  96, 176.4, 192, 352.8 and 384 kHz, 16, 24 or 32 bit. DSD is not supported.
- **On the Walkman**, Sony's USB DAC screen shows the format under "USB DAC" (for example
  "PCM 96 kHz") and moves its level meter, as with Sony's own USB DAC. (r41: the meter no longer
  flickers with Direct on; Sony's idle USB DAC service blanked it between Patchman's updates.)
- **Direct switch.** At the right of the screen's title is a **Direct** switch, Sony's own as on
  its sound settings pages. On (the default): the low-latency path. Off: Sony's own USB DAC, which
  plays the computer's audio through Sony's sound processing (DSEE HX or DSEE Ultimate, EQ and
  the other effects), **about 0.2 s later**. The switch applies at once (the computer sees the
  Walkman go away and come back, as another device: Sony's "WALKMAN"), and is kept for the next
  start. Sony's own USB DAC no longer ignores the first song after you open USB DAC on a Mac.
- **Settings ▸ Function Settings ▸ USB DAC Settings ▸ Direct Mode** (r41), under Sony's "Charge
  from connected device": the same setting as the Direct switch, as a checkbox row with a
  description. Change it in either place and the other follows; it applies at once (also while
  USB DAC is on) and is kept for the next start. The row is greyed and says Sony's own USB DAC is
  in use when the low-latency path is not loaded (see *Sony's own USB DAC only* below).
- **Sound settings while Direct is on:** none of Sony's sound processing applies, so Sony's own
  **Direct Source is switched on** for that time, with everything Sony shows for it (the overlay
  on the sound settings pages, Settings' Sound Settings entry greyed), and its switch and its row
  in Settings are locked. Turn the USB DAC screen's Direct off, or leave USB DAC mode, and your own
  Direct Source setting comes back (it is kept in `sony-peq/runtime/usb-dac-srcdirect.txt` on the
  data partition meanwhile, also across a restart).
- **Unstable connections.** Pulling the cable, a loose plug, or a USB hub that drops the Walkman
  to full speed no longer restart the Walkman; playback continues when the connection is back
  (a Mac going to sleep and waking was fine too). At full speed (some USB 1.1 hubs) the Walkman offers no sound
  formats: use another port.
- **Sony's own USB DAC only:** create the file `sony-peq/runtime/llusbdac-off` on the data
  partition (adb: `touch /data/sony-peq/runtime/llusbdac-off`) and restart; or start with the HOLD
  switch on (Sony's own player). Delete the file to get the low-latency path back.
- **Logs:** with `Nextman-debug` on the internal storage, `sony_llusbdac.log` there after a cable-free start.

## Touch and scrolling (r41)

- **Lists glide** on Qt's own animation (Sony's lists restarted the glide from JavaScript on every
  frame), as far as Sony's lists go, and on whole pixels. The lists that had no glide of their own
  (the High-Resolution and Storage tops, and Artist ▸ Albums in year order) now glide like the album
  list.
- **Swipes** between Sony's screens and the **Home page's snap** ease out over 140–200 ms (less for
  a short distance) instead of finishing in one or two frames.
- **A touch while the Home page snaps** stops it where it is; lifting the finger finishes the snap,
  and a second swipe carries on from where the page is (before, it jumped back first). This works on
  the YouTube Music and DLNA tiles too.
- **Album rows** ask for their cover once (the All row keeps its three covers).
- **Fewer stalls.** Patchman's buttons over Sony's navigation bar were placed again every 1.5 s, each
  time searching Sony's screens up to five times, which held touches for 100–350 ms. They now search
  once per placement, and every 1.5 s only check whether anything moved (a full placement every
  6 s). Only the visible top bar asks for the network player's and Wi-Fi's state, the battery's
  charging sweep steps every 300 ms instead of animating every frame, and YouTube Music's rows lost
  their chevron (never shown) and their jacket clip.
- **Logs off by default.** The network pages' diagnostics (`net-diag.txt`) are written only when
  `/data/sony-peq/runtime/net-debug` (mode 644) exists as the player starts; errors are always
  written. The player's own console log
  (`sony_album_player.log`) is captured only when a file named `Nextman-debug` (or `Patchman-debug`)
  is on the internal storage at start-up. In the final build the helpers (network player, Wi-Fi,
  Bluetooth receiver bridge, list search, USB DAC loader) log to memory only (`/tmp/patchman-log`,
  gone at a restart), the network player only what matters (start, errors, whose turn it is) and at
  most 256 KiB, and nothing is copied to the internal storage. With that file their logs are kept
  on the data partition, the network player's in full, and copied to the internal storage as
  `sony_*.log` at the next start.
- **Fixed animation step: off, not yet tested on the player.** With the file `/data/sony-peq/runtime/fixed-step-on`,
  Patchman's player advances Qt's animations in fixed 16 ms steps (`QSG_FIXED_ANIMATION_STEP`) from
  the next start. It has **not** been compared with the default on the player, so it is off unless
  you create the file. Sony's own player (HOLD at start-up) never uses it.

**Measured** on the player with r40 (Patchman's `pmswipe` harness and
`source/tools/zx300-frames.py`): list glides were uneven (the step between frames varied about as
much as its own size, coefficient of variation about 1), with 67–121 px jumps and stalls, and a drag
ran ahead of the finger. **The same measurement has not yet been repeated with r41 on the player.**
r41's changes were tested in Qt 5.15 on a computer.

**Transitions.** Sony's go-to-player button opens the network player's Now Playing by sliding it up
(240 ms), as inside its page, from Home, Sony's lists, its player screens and Settings; before, the
page came in from the right or Now Playing appeared at once. On Sony's sound-effect screens the
button stays Sony's own slide down. Back slides Now Playing down onto the network page, and Back
again closes the page. Patchman's Wi-Fi, Sorting Options and Parametric EQ pages in Settings open and
close with Sony's own Settings transition (Sony's 100 ms fade; on Back, Settings' list fades in), as
Sony's Device Settings does.

## Album pictures kept (r41)

Sony's library lists read and decode each album picture from the music file again on every visit
(Sony's own picture cache holds only the last 20), which made entering Albums or Folders a CPU spike.
r41 keeps them decoded: the top of the last 4 lists opened (where Albums, Folders, Artists and
Artist ▸ Albums open from the Library, up to 16 pictures each) and the 32 other pictures shown last,
about 2–3 MB, at most about 5 MB. Entering those lists again shows the pictures at once. The file
`/data/sony-peq/runtime/cover-cache-off` (mode 644) turns this off from the next start.

## DSEE logo in the status bar (r41)

While DSEE processes the playing track, Sony's status bar shows **DSEE HX** or **DSEE Ultimate**
(white, redrawn from Sony's logotypes) beside the BALANCED, BLUETOOTH or USB AUDIO badge, centred on
it. With the 3.5 mm jack or line out (no badge) it takes the badge's place, DSEE Ultimate on one line,
and the format text moves to the second row as it does under the badge.

It follows what Sony's sound service actually does with the track, not the switch: no logo for a
track DSEE does not take (hi-res with DSEE Ultimate, Bluetooth) or with Direct Source on. Patchman's
DSEE library in the sound service writes which engine runs to `/tmp/pm-dsee-active` within 0.1 s of a
track's start, at once when Sony refuses a track or closes the DSEE filter, and 1–2 s after the audio
stops going through it. The status bar reads it once a second; while the source it shows is paused
the logo stays for that track, and Sony's Direct Source icon hides it at once.

**USB DAC and the Bluetooth receiver (r41).** Sony shows no format text in these two, so the logo
used never to appear there. Now it shows whenever DSEE processes the computer's or the phone's sound:
in USB DAC with **Direct** off (Sony's route), and in the Bluetooth receiver. With Direct on (no Sony
sound processing, Direct Source on) there is none, and DSEE Ultimate leaves hi-res input alone (a
computer playing above 48 kHz or 16 bit), as for tracks.

## Status bar and mini player follow the last source played (r41)

The status bar's play glyph, format text and hi-res colour, the mini player over Sony's screens, the
swipe up from Home and the go-to-player button now follow the player that **started playing last**:
Sony's player or the network player (YouTube Music, DLNA). Pausing either one keeps it; before, a
paused YouTube Music song took them back from Sony's player. netplayd publishes this as `owner` in its
state; Sony's player starting tells it at once.

- **Side buttons** follow the same turn: after Sony's player starts, play/pause and next/previous
  control Sony's player at once, even with a song paused in the network player (before, play/pause
  could resume YouTube under Sony's player screen).
- **USB DAC** has a turn of its own. Opening USB DAC (from Home, a computer connecting, or USB DAC
  restored at start-up) pauses the network player where it is (song, position and queue kept); the
  side buttons, mini player, go-to-player button and status bar are Sony's while it is on, and only
  the YouTube Music page itself starts the network player again (a DLNA controller is refused).
  Leaving USB DAC gives Sony's player the turn and resumes nothing.
- **The Bluetooth receiver** has a turn of its own the same way: opening it pauses the network player,
  the side buttons go to Sony (and on to the phone), the status bar and mini player are Sony's, and
  leaving it gives Sony's player the turn and resumes nothing.
- **Go-to-player on a player screen** opens the other player when it is that player's turn: on
  Sony's player screen while the network player has the turn, Now Playing slides up; on the network
  player's Now Playing while Sony's player (or USB DAC) has the turn, Now Playing fades out to
  Sony's player screen with Sony's own fade. On the player whose turn it is, the button is greyed.

## Sony's player screen fits (r41)

With Sony's 72 px navigation bar, the player screen's artist line ran under the playback buttons.
The album picture now gives way to the time bar, title and artist: 372 px instead of 400 on the
ZX300, ending just above the buttons. The title is Sony's own size again (as on the digital level
meter screen; Patchman v1.5.1 had made it smaller).

## Device information (r41)

Settings ▸ Device information opens with a drawing of the ZX300, the model, and the "nextman"
wordmark with "by Kevinowo" and the build's date and time beside it; Sony's copyright is under it, and the System software row
shows Walkman One's lines without empty lines. Credits for Patchman, Wampy, Cinder and Rockbox
nwztools are at the end.

## Network player after a network change (r43)

When Wi-Fi drops, the Walkman joins another network or gets another address while the network
player is in the background, it no longer hangs: the network player notices the change within a
few seconds, drops the old connections, picks the song up again where it was (or stops with a
message if the network stays away), and the page in front reads itself again when you come back
to it. Moving between access points of the same network is not a change and does nothing.

## Network player fixes (r41)

- **Change Playback Screen**: Options ▸ Change Playback Screen chooses what Now Playing shows in the
  artwork's place, as on Sony's player: Standard, **Spectrum Analyzer** (Sony's own, 50 Hz to 16 kHz
  and HIGH, with Sony's peak hold) or Digital Peak Meter. The choice is kept. Through Sony's sound
  service the bands are Sony's analyzer's (after DSEE and the EQs); otherwise the network player
  measures them itself, in step with the sound, and only while the spectrum is shown.

- **Search**: the first row of the results shows the query; tapping it opens the keyboard with the
  query in it, to change it and search again. Search still opens on the history.
- **Sony's volume dial** shows over the network pages and Now Playing (it was under them).
- **Show all** under an artist's Albums and Singles & EPs opens the whole discography (YouTube Music's
  artist page lists only the latest few), up to 500 rows.
- **Like counts** no longer show as the album in Now Playing and Up next: a music video's YouTube
  byline is "artist • views • likes", and the Chinese and Japanese counts were not recognised.
- **Up next and Autoplay** list a song once: when a YouTube Music song and its music video are both
  offered, the song is kept.
- **The artist** of a song played from an album, single or EP page is the page's artist; it was the
  release type ("單曲", "Single", "EP") in some languages.
- **Now Playing** fits title, artist and album (three lines): the artwork gives way, as on Sony's
  player screen, and the buttons keep their place.
- **"The Walkman is short of memory"** no longer stops songs with plenty of memory spare: the
  per-song YouTube solver now runs at the low-memory killer's level for under 32 MB cached memory
  (it was taken under 48 MB, which is the Walkman's normal state with Sony's player running).

## New in r42

- **Keyboards.** Settings ▸ Device Settings ▸ Text Input (文字輸入) lists Sony's keyboards and
  Patchman's 注音 (Zhuyin) as checkboxes. Check the ones you use; the last one checked can't be
  unchecked, and the Text Input row names them. Every text field that opens Sony's text popup
  (library and YouTube Music search, playlist and bookmark names, the Wi-Fi password) opens with the
  keyboard you used last; with two or more checked, a globe key goes to the next one, keeping what
  you typed. The globe is drawn like Sony's navigation icons and always sits where Sony's Option
  (toolbox) icon would be, at the bottom right under the keys; in a Sony text popup that shows its
  Option icon, the globe takes its place while two or more keyboards are checked. Hold the globe
  for half a second to list the keyboards checked, drawn as Sony's option menu with radio dots (the
  one in use filled): slide onto one and let go, or tap one; a touch elsewhere closes the list. The
  Zhuyin keyboard uses Taiwan's standard layout; its wide key is space, then 一聲 (first tone) while
  a syllable is typed, then 選字 (its first character); 英 switches to a 26-key English keyboard
  (⇧ once for one capital, twice for caps lock) and 中 back; 123 has numbers and symbols; OK takes
  the syllable being typed. Password and number fields open in English or numbers, without the
  globe. For Japanese, check 日文 and reach it with the globe. Text Input and the keyboards you
  check work in every UI language (outside Chinese the row opens Nextman's own page with Sony's
  keyboard names). The search's old 注音 key over Sony's
  candidate row is gone.
- **Home tiles move.** YouTube Music and DLNA move like Sony's own Home tiles: hold a tile until it
  lifts, drag it to another cell (to a page's edge for the other page) and let go. Sony's tiles keep
  Sony's own order around them; Sony's "initialize icon display" puts YouTube Music and DLNA after
  Sony's tiles again.
- **Battery percentage calibrates itself.** It learns, from normal use, how far each load pulls the
  voltage-based reading down (the screen, DSEE HX and Ultimate, the network player, the Bluetooth
  receiver and USB DAC), from the jump when that load starts or stops; how fast each combination
  drains; and how long the charger takes to finish. Once learned, turning the screen on or starting
  DSEE or the network player no longer lowers the number; it falls smoothly, reaches 99 as the
  charger finishes and 100 at Full. Until a load is learned it behaves as before; at 10% or less it
  follows the battery, and it never shows more than 8 above the battery's reading. Learning needs no
  setup (the screen in an hour or two, a load after it has started and stopped three times, a drain
  rate after about an hour in one activity). With `Nextman-debug` on the internal storage a line a
  minute goes to `battery-history-HH.csv` on the data partition.
- **WPA3.** The ZX300's Wi-Fi driver cannot do WPA3: a WPA2/WPA3 mixed-mode network joins over
  WPA2, and WPA3-only, Enhanced Open, Enterprise and WEP networks are labelled "(not supported)";
  tapping one explains why. A network saved with WPA3 listed is cleaned up once at start.
- **Network player.**
  - Songs start once their first part is in (about 2 s instead of the whole file's scan), and a
    weak connection pauses in silence and carries on, with no repeating sound between or after songs.
  - The queue's songs are kept on the internal storage (`/contents/.nextman-cache`, up to 512 MB) and
    the next two are fetched ahead while one plays, so going back, repeat and Next play without
    downloading. It needs no setting: a song is kept only while the storage keeps 512 MB free
    (otherwise it just plays from the network). A new queue clears the old songs.
  - Turning Autoplay off removes its suggested songs at once; turning it on adds suggestions at once.
  - (r47) Without the Internet, Autoplay is greyed out in Up next ("Off without the Internet") and
    rests: no suggestions are asked for, and the queue ends before suggested songs that cannot play
    offline (they stay in Up next). Your choice is kept, and suggestions follow again once the
    network is back.
  - Fewer "short of memory" refusals: a song waits for memory instead of failing, and the player no
    longer grows over a long session (Qt 5.3 kept every failed file read; the readers now reuse one
    request each).
  - The level meter and the spectrum show the levels as they come again (r41 lowered them by
    YouTube's loudness normalisation).
  - The status bar's processing mark (Sony's, shown while the library updates) now sits in the
    row of icons right after the Wi-Fi mark, and also turns while the network player waits for
    the network or downloads songs.
  - Switching keyboards with the globe no longer restarts the player (it could after 注音 and
    Japanese or English had been used in earlier popups).
  - The DSEE logo in the status bar no longer stays after DSEE stops (for example when DSEE
    Ultimate is switched off while a song plays).
  - YouTube Music opens at once: Home appears immediately from the last visit and refreshes itself
    in place. Search results are titled "Search Result" with the search pinned under the title; tap
    it to change the search.
- **Quicker to respond.** Touching the screen raises the processor to its top speed at once, while
  the finger moves and for a second after it lifts (swipes, scrolling, screen changes, pages
  opening); otherwise it was still at its lowest speed when a swipe began. To turn it off, create
  `/data/sony-peq/runtime/boost-off` (through adb) and restart.
- **Boot splash.** Installing makes a new boot splash on the Walkman from its own: the Walkman's W in
  white, without the WALKMAN text, and "POWERED BY nextman" near the bottom. The installer keeps
  Walkman One's splash and only replaces Walkman One's own; Remove puts it back.

## Card emulator (r43)

Card emulator (a tile on Home beside YouTube Music and DLNA; from r45 no longer in Settings) lets the
Walkman act as one of your own FeliCa cards at a reader: a FeliCa Lite-S card with its card ID, system
code and card key.

- **Adding a card on the Walkman.** Open Card emulator ▸ **Add a card** (the row under the title, which
  stays while the list scrolls), type the card's 16-digit card ID
  (the FeliCa IDm, which a reader app such as felica-tool or NFC Tools shows as the card's serial
  number) or choose **Generate an ID** (a random one; tap it for another), its card key if you have it
  (optional) and a name, and tap Save. The Walkman checks the
  card and says what is wrong if it cannot use it.
- **Reading a card instead of typing it.** In Add a card, tap **Read from a card** and hold the
  card to the Walkman's N mark (NFC on): the form fills in the card ID (and its system code), then
  take the card away — until you do, the Walkman keeps the field to itself, so its own NFC pairing
  never sees the card ("cannot connect"). Then give it a name and tap Save. What went wrong is shown in
  red.
- **Editing or removing a card.** Press and hold a card: **Edit** opens it in the same form (its name
  can change too), **Remove** deletes its file after asking.
- **Challenge-response (the MAC).** A FeliCa Lite-S can prove itself to a reader with its card key:
  the reader writes a challenge (RC) and checks the card's answer (MAC / MAC_A). The Walkman answers
  under the card key you give (**Card key**, or `ck=` in a card file); without one, under a factory
  Lite-S's all-zero key. The card itself never gives its key out, so a reader that checks the MAC
  only accepts the emulated card when you know the key.
- **A card stays emulated in the background** after you leave Card emulator: the status bar shows the
  card emulator's mark (a card with a small N) in place of the NFC mark. **While a card is emulated the
  Walkman's own NFC receiver is off** (so its reader doesn't compete for the field); tap the card again
  to stop it and the receiver comes back.
- **When a reader reads the card** (from r45), the Walkman shows it for 3 seconds whatever screen is
  up: the NFC mark with a check mark that pops in at its lower right, "Card read", and the card's
  name and type, between the status bar and the
  navigation bar. Back closes it sooner. A phone or reader only checking for cards nearby doesn't
  count; a reader actually reading the card does. With **Emulate with screen off** on, a read with
  the screen off wakes the screen (as a press of the power button does) and the splash shows once
  it is lit. No splash while Sony's USB-connected page is up. Turning on **USB mass storage** stops
  the emulated card (start it again afterwards).
- **What a reader sees.** The card answers as a FeliCa Lite-S does, with the system blocks and read
  rules of a real one (felica-tool scans compared on 2026-12-01) and the real chip's PMm. The Walkman
  answers through its NFC chip in a few milliseconds, more slowly than a card's own chip: a reader that
  allows only the real Lite-S chip's time (about 1 ms for a read) may miss its answers. It cannot do
  what needs a card's secret keys (mutual authentication).
- **Adding cards from a computer.** Put card files in the `NFC` folder, one `.txt` file per card,
  with `key=value` lines (cards added on the Walkman are saved there the same way):
  - `idm=` the card's 16-digit ID;
  - `ck=` the card key (32 hex digits), optional;
  - `system=` a FeliCa system code other than `88B4`, optional;
  - `type=felica`, optional (the one type).
- **Using one.** Turn NFC on (Sony's NFC switch), open Card emulator, tap a card, and hold the
  Walkman's N mark to the reader. Tap it again to stop. With NFC off the page says so.
- **With the screen off (r45).** Sony turns NFC's listening off when the screen goes off, so an
  emulated card stops answering until the screen is on again. On the Card emulator page, Sony's
  **Options** button ▸ **Emulate with screen off** (a mark shows when it is on) keeps the card
  answering with the screen off. While a card is emulated with the screen off, the Walkman stays
  awake instead of sleeping, so it uses more battery: stop the card, or turn the option off, when you
  don't need it.
- **Not supported:** MIFARE cards, and secured (encrypted) FeliCa cards such as Suica or Edy.
- **Checked with a phone (felica-tool):** the reader sees the card's own ID.
- **Turning it off:** create `/data/sony-peq/runtime/nfcemu-off` (through adb) and restart; Remove
  takes it off and leaves your `NFC` folder.

## Kernel settings (r44)

Nextman sets a few of the kernel's settings for the ZX300's hardware at every start. They go back to
Sony's as soon as Nextman is removed.

- **Storage.** The internal storage and the microSD card use the deadline scheduler, which suits flash
  memory, instead of one meant for hard disks. The card reads music ahead in larger pieces, so it
  idles longer between reads.
- **No compressed swap.** The Walkman's kernel has an old fault in compressed swap: once swap is used,
  the Walkman freezes and restarts. It stays off.
- **Left as Sony set them:**
  - The processor's speed. During playback Sony's sound driver keeps it at 1040 MHz, which runs at
    the same voltage as the lowest speed. Touching the screen raises it to the top (r42).
  - The scheduler, which Sony tunes for audio.
  - The graphics processor (Mali-450), whose settings are fixed when the Walkman starts.
- **Checking:** `/data/sony-peq/runtime/kernel-tune.txt` lists what was set at the last start.
- **Turning it off:** create `/data/sony-peq/runtime/tune-off` (through adb) and restart.

## Network player: fewer wake-ups (r44)

With the screen off, the network player used to wake the processor about ten times a second even
when nothing was happening. It looked at the network every second, looked for a DLNA controller
three times a second, and so on. Now it sleeps until something actually happens: the network
changes, a controller connects, or a song needs fetching ahead. Network changes are still noticed
at once, and a DLNA controller still finds the Walkman as before.

## Cassette Screen: a tape for each format (r45)

The cassette that shows while HOLD is on now picks its tape by the song's format, as Wampy does,
from Wampy's nine tapes and three kinds of reels. The title and artist go where that tape's label has
them.

| Format | Tape | Reels |
|---|---|---|
| MP3 / AAC 128 kbps | CHF | CHF |
| MP3 / AAC 160 kbps | BHF | Standard |
| MP3 / AAC 256 kbps | AHF | Standard |
| MP3 / AAC 320 kbps | JHF | Standard |
| FLAC / ALAC / APE | UCX | Standard |
| AIFF | UCX-S | Standard |
| WAV | DUAD | Standard |
| Hi-Res (above 44.1 kHz and 16 bit) | METALLIC | Standard |
| DSD | Metal Master | Metal Master |

Other compressed formats (Ogg Vorbis, HE-AAC) go by bit rate like MP3. A song without a known bit
rate gets the 320 kbps tape. **Settings > Cassette Screen** is now a page. It has the on/off switch,
then a row for each format. Tap a format to choose its tape and reels; the change is saved at once.
**Reset to Wampy's choices** puts the table above back. Your choices are kept when you reinstall or
remove Nextman, like the switch.

While the network player has the output (YouTube Music or DLNA), the cassette shows its song: title,
artist, format and whether it is playing.

The tapes and reels are Wampy's (Sony's NW-A100 cassette art). They are not in this repository; the
build takes them from your own copy of Wampy (see [Build the package yourself](#build-the-package-yourself)).

## Card emulator (r45)

- The status ("Emulating …" with "Hold the reader to the N mark", or "NFC is off") stays under Add a
  card while the list of cards scrolls, with Sony's white line under it.
- Card emulator is on Home only: its row in Settings is gone.
- **Emulate with screen off**, in the page's Options menu: see [Card emulator](#card-emulator-r43).

## Lists: Sony's edge glow (r45)

Nextman's own lists (Card emulator, Wi-Fi, Cassette Screen, the YouTube Music and DLNA pages, Up
Next, Favorites and list search) show Sony's white glow at the top or the bottom when you pull past
the end or a fling reaches it, as Sony's own lists do.

## Parametric EQ and Sorting Options: Sony's look (r45)

Settings > Parametric EQ and Settings > Sorting Options now look like Sony's own settings screens:
Sony's title bar, Sony's switch row for PEQ on or off (the profile in use under it), the profiles and
the album orders as Sony's radio rows, and the edge glow. Sony's Back key closes them; their own Back
buttons are gone. What they do has not changed.

## Network player and Card emulator: Sony's transition (r45)

The YouTube Music, DLNA and Card emulator pages now open and close the way Sony's own screens do,
with Sony's own transition: Home fades out and the page appears; Back or Library fades the page
out to Home. Inside YouTube Music, going to an album, an artist or search results, and Back, use the
same fade instead of sliding in from the side.

## YouTube Music: covers and the sign-in page (r45)

- **Covers.** On a Wi-Fi network that gives the Walkman an IPv6 address the Walkman cannot use past
  the router, YouTube Music's pages showed no covers: the network player tried IPv6 first and
  gave up on every picture. It now connects over IPv4 first.
- **Sign-in.** While the Walkman is signed in and YouTube has not refused it, the account row
  shows the account and Sign out only: the sign-in page is not opened on the network, and it refuses
  a new sign-in. To use another account, sign out first. When YouTube updates its player, the page
  opens to prepare it, without asking for cookies again.
- **Language.** The sign-in page on the phone or computer is in the Walkman's language (English,
  Japanese or Traditional Chinese).
- **Stream quality: 256 kbps with Premium.** Signed in, each song is now asked for from YouTube
  Music's own web client first, which offers a Premium account AAC 256 kbps (the TV client used
  before never does: it gave 128 kbps even with Premium). The player screen then says "AAC 256
  kbps". Songs without a 256 kbps version (most music videos) play at 128 kbps. Without Premium, the
  Walkman goes back to the TV client by itself after three songs with no 256 kbps, and also if
  YouTube refuses the web client's stream; that lasts until the next sign-in. Signed out it stays
  AAC 128 kbps. The network player's log says which formats YouTube offered for each song.
- **Refused sign-ins.** When YouTube stops accepting the Walkman's sign-in ("sign in to confirm
  you're not a bot" while signed in), the sign-in page is offered again. On a Walkman set to Chinese
  or Japanese this refusal was not recognised before, because YouTube words it in that language.
- **No more "short of memory" from refused songs.** When YouTube stopped taking the sign-in as
  Premium, every song broke off after its first seconds and was tried again for half a minute
  before being skipped; the many songs asked for ran the Walkman short of memory. Now the song goes
  on at once through the TV client (128 kbps), from where it broke off.
- **Songs the player can't play say why.** A song in a format the network player doesn't play
  (Dolby Digital Plus or other Dolby audio, DTS, DRM-protected, WMA, APE, DSD, …), sent from a DLNA
  app such as BubbleUPnP, opens a dialog on the Walkman naming the format, instead of failing silently.
- **Less memory for pictures.** Video thumbnails are fetched at the size they are shown, the page's
  cover is decoded at its size, and the cassette's pictures are loaded only while it shows.
- **Favourites at a glance.** On Now Playing, the favourites button turns white with black text
  ("In favorites") while the song is in your favourites.
- **The sign-in is kept renewed.** A signed-in browser renews Google's short-lived sign-in cookies
  about every ten minutes; the Walkman kept sending the ones pasted at sign-in, and YouTube refused
  them about half an hour later. Now the Walkman keeps the new cookies YouTube sends back, and
  renews the sign-in itself every ten minutes or so, as YouTube's own pages do (also after the
  Walkman was off or asleep). Only one side can keep a sign-in renewed: export the cookies from a
  private window and close it right away, without signing out in it (the sign-in page says so).

## Restart shows Sony's power-off screen (r45)

Restart in the power menu (hold the power button) takes a while: Sony's system stops its services
before the Walkman restarts. Meanwhile the screen now shows Sony's power-off screen, with
"Restarting" where it says "Power Off".

## Wi-Fi joins again after a failed first try (r45)

Sometimes Wi-Fi stayed off after a restart until you opened the Wi-Fi page and tapped the network:
the Walkman's first try picked a weak 5 GHz access point, failed, and the Wi-Fi software then never
tried again. Now, if Wi-Fi has sat disconnected for 15 seconds with networks saved, the Walkman
scans and joins again by itself (and keeps trying, less and less often, until it is connected).

## HOLD: choose which buttons it locks (r45)

Settings > Device Settings has a new row under "Disable touch screen during HOLD": **Buttons
Locked by HOLD**. It opens a page with four choices:

| Choice | Locked while HOLD is on | Still works |
|---|---|---|
| All (the default) | every side button and holding the power button: Sony's HOLD | nothing |
| Volumes | the volume buttons | play/pause, next, previous, holding power |
| Play Controls | play/pause, next and previous | the volume buttons, holding power |
| Touch Screen Only | only the touch screen | every button, holding power included |

A button that still works acts as it does with HOLD off, also for the network player, and the HOLD
mark in the status bar does not blink for it. The touch screen keeps following Sony's own setting
above the row ("Disable touch screen during HOLD"); with Touch Screen Only that setting has to be
on, or HOLD locks nothing (the page says so then). The page is in English, Traditional Chinese and
Japanese.

With the cassette screen showing, a button HOLD locks no longer makes it flash: the cassette stays,
and Sony's own HOLD mark blinks in the tape's top-left corner instead, as it blinks in the status bar.

## After a hang and restart (r48)

On 2026-12-04 the Walkman grew slow, hung and restarted by itself. Its logs showed three things,
and r48 deals with them:

- **Wi-Fi searches less when no saved network is around.** Away from home, Wi-Fi looked for the
  saved networks every 7 seconds for as long as it was on, even with the screen off, on the chip it
  shares with Bluetooth (that chip then failed to switch Bluetooth off, and Sony's system
  restarted). The search now slows down: every 5 seconds for the first 40 seconds, then every 10,
  20 and at most 30 seconds while the screen is on. With the screen off it pauses, unless the
  network player is playing or downloads are waiting (then it looks at most every 5 minutes). When
  you turn the screen on it looks again within a few seconds, and once connected the next search
  starts fast again. Opening the Wi-Fi page and tapping search still searches at once.
- **The cassette screen reads the screen's state less often.** While HOLD shows the cassette it
  checked the backlight seven times a second with the screen off (twice with it on), with a new
  request each time; now twice a second with the screen off and once with it on, reusing one
  request. The reels still start within half a second of the screen waking.
- **The player's own messages survive a restart.** With `Nextman-debug` on the internal storage,
  Nextman's messages from the player (errors in its pages, and its own notes) are also kept on the
  data partition and copied to the internal storage as `sony_qt.log` at the next start, with the
  time of each, so the last ones before a hang can be read. Without that file nothing changes.

The slowness itself was the player running short of memory after a long day of use (Sony's memory
monitor warned of it); that is being looked into separately.

## Memory and battery while the screen is off (r49)

The slowness before the restart of 2026-12-04 came from the player running short of memory. Measured
on the Walkman since: nothing in the library, Sony's player or the network player's offline pages
keeps growing when used again (the same seven albums played three times over left the player at the
same size). Each screen costs memory once (Albums the most, about 25 MB with its covers), and the
first minutes of the network player online cost the most of all (about 40 MB that day).

Now, each time the screen has been off for 20 seconds, the player clears out what its pages no longer
use, and after 85 seconds gives the freed memory back to the system: about 5 to 7 MB in the tests.
Nothing changes while the screen is on. With `Nextman-debug` on the internal storage, the player's
memory before and after each clear-out goes into `sony_qt.log`, to find out what the network player
holds after a day online.

Battery, measured on the Walkman the same day. Asleep it uses almost nothing: the battery history
shows hours asleep without a percent lost, so the battery goes while the Walkman is awake (playing,
the screen on, or a computer connected). Awake with nothing playing and the screen off, Nextman's own
programs use a quarter of a percent of one processor core. Playing with the screen off, the network
player used about 15 % of a core more than Sony's player, most of it for the digital level meter
(Now Playing's Options ▸ Change Playback Screen), which went on measuring and drawing with nobody
looking. Now the level meter and the spectrum analyzer rest while the screen is off and come back when
it lights; the network player then uses a little less than Sony's own player.

Still costing battery: the card emulator, with **Emulate with screen off** on and a card emulated,
keeps the Walkman from sleeping (stop the card when you don't need it; see
[Card emulator](#card-emulator-r43)).

The search box in Albums now says 検索 or 搜尋 like the other lists, instead of "Search".

## Timed lyrics in Sony's player (r50)

**Look up lyrics.** In Sony's player, Options (the toolbox button) now has **Look up lyrics** right
after **Display Lyrics**. It looks up the song on the player screen on YouTube Music (signed out, so
it does not touch a YouTube sign-in) and saves its timed lyrics next to the song's file, with the
same name and `.lrc` at the end (for `01 Song.flac`, `01 Song.lrc`), where Sony's player reads a
song's lyrics. A box in the middle of the screen says how it went; a tap closes it.

- The song only has to be on the player screen, playing or paused; the Walkman has to be on Wi-Fi.
  Songs on the internal storage and on the microSD card both work.
- The song is matched by its title, artist and length (YouTube Music's own songs, not videos); at
  most two songs are asked for their lyrics.
- Only timed lyrics are saved. When YouTube Music has a song's words without timing, or no lyrics,
  nothing is written and the box says so.
- A lyrics file that is already there and that Nextman did not write is never replaced. One that
  Nextman wrote (it carries `[re:Nextman]`) is written again.

**Display Lyrics** now opens as the network player's Lyrics page, not as Sony's popup: below the
status bar, the screen turns into a header (the song's cover in the corner, its title and artist,
and the play button) with the lyrics under it: the cover, the title and artist and the play button
move into their places in it, while the time bar and the other buttons sink and fade. The line being
sung is bold, larger and white, grows in as its time comes while the one before shrinks back, and
the words scroll to keep it in the middle. A tap on a line plays the song from there (when Sony's
player allows it, as before), and a finger moving the words stops the scrolling for 4 seconds. Back,
or a tap on the header, turns the page back into the player screen. Lyrics without timing show as
Sony showed them: every line white.

**The lyrics mark.** Sony's player screens show Sony's lyrics mark left of the artist when a song
has timed lyrics beside its file (an `.lrc` file with times, such as the ones Look up lyrics saves),
on every player screen. Sony's own mark comes only for lyrics files its library took in with the
song, so it never showed for files saved on the Walkman. A tap on the mark opens Display Lyrics, as
its row in Options does.

## Wi-Fi rests while the Walkman is idle (r51)

A night of the network player playing on battery, read from the Walkman's logs the next morning,
showed two things to fix:

- **Idle on Wi-Fi, the Walkman hardly slept.** On battery, with nothing playing and the screen off,
  the Wi-Fi connection dropped each time the Walkman went to sleep, about every 20 seconds, and
  joining again woke it up. It slept about 3 seconds a minute and lost about 6 % of the battery an
  hour doing nothing. Now, once the screen has been off for 30 seconds and nothing needs the network,
  Wi-Fi leaves the network (it stays switched on) and the Walkman can sleep. "Nothing needs it" means:
  the network player is not playing or loading, no downloads are waiting, and no USB cable or
  charger is connected. Sony's own player does not use Wi-Fi, so playing it does not keep Wi-Fi up.
  Wi-Fi joins again:
  - a few seconds after the screen comes on (usually connected about 5 seconds after);
  - at once when the network player starts playing or loading, a download starts, a cable or
    charger is connected, or you use the Wi-Fi page.

  While Wi-Fi rests, Settings ▸ Wi-Fi shows it on but not connected, and a phone or computer cannot
  find the Walkman on the network (casting to it, for example) until the screen is turned on.
- **The network player no longer keeps old connections.** It kept a connection to every server it
  had fetched a song from, long after the server had closed its end: about 100 after the night. Now
  it keeps at most 8.

The same night, for reference: streaming with the screen off and DSEE Ultimate on used 12.3 % of the
battery an hour (about 8 hours on a charge). Most of the processor time goes to Sony's sound
processing (DSEE Ultimate the largest part); Nextman's network player used about 5 % of one core.
Nothing restarted, nothing ran short of memory, and the player's memory stayed flat all night.

## Recovery and idle work (r52)

**Recovery**

- **Downloaded albums stay after a restart.** They were saved but not read back, so an album left
  Downloads at the next start and its songs were hidden. Songs that lost their album this way now show
  under Songs; downloading the album again brings its row back without fetching the songs again.
- **Downloads survive a power cut.** Songs and the list are written to the storage before they take
  their place, the list before the last change is kept too, and a damaged list is put aside instead of
  being replaced by an empty one. A downloaded song that breaks off because its file is damaged is
  downloaded again.
- **Helpers start again.** A small program, `pmkeep`, starts the Bluetooth receiver, search, Wi-Fi,
  touch boost and card emulator helpers and starts one again if it ends by itself (after 2 seconds,
  then longer each time; after 9 starts in a row it is left alone). Before, only the network player was.
- **Wi-Fi comes back.** If `wpa_supplicant` ends or stops answering, wifid starts it again (five tries,
  over about 20 minutes). A failed start no longer turns the Wi-Fi switch off for the next boot, and one
  late answer no longer shows Wi-Fi as off.
- **After a crash of the network player** the Walkman can sleep again and Sony's player gets its track
  back. A DLNA seek to a time that is not a number no longer ends the player.
- **A network change no longer ends the network player.** With DLNA on, changing the access point or
  coming back into range could stop the music now and then.

**Less work when nothing needs it**

- *Bluetooth receiver.* Its state was written to the flash again and again while a phone played: each
  write woke the helper for the next. It is now in memory, written on a change and once a second while
  its screen shows.
- *Screen off.* The status bar, the card emulator page, the Bluetooth receiver screen, the USB DAC
  meter and the lyrics stop reading files until the screen is on again. Closed sound and card pages no
  longer read either.
- *Wi-Fi.* While connected, the signal is read every 5 seconds (15 with the screen off) instead of
  every tick, and wifid no longer wakes itself with its own state file.
- *Network player.* Level meter files no longer wake its command loop, and it looks at its state once a
  second instead of five times while paused or with the screen off.
- *DSEE and level helpers.* They sleep until there is something to do. The DSEE Ultimate switch is no
  longer read by the audio thread, and the engine is loaded before the audio thread needs it.
- *Home.* While the network player has the output, the search through Sony's screen for its buttons runs
  once a minute instead of every 6 seconds, when nothing else asked for it.

Also fixed: the **Buttons Locked by HOLD** row follows a change of Sony's language at once.

**Not yet checked on a Walkman.** Tested on a computer: the helpers under ARM emulation or in the
simulators, the screens in Qt 5.15.

## Cortex-A7 builds (r41)

Every program and library Patchman compiles itself is now built for the ZX300's processor, the
MediaTek MT8590's Cortex-A7 (ARMv7-A, Thumb-2, VFPv4, NEON with FMA, hardware divide): v1.5.1's PEQ
shim, profile reader, UI helper, audio-daemon wrapper and album-year helpers, and the port's qjs,
wifid, `wpa_supplicant`, `wpa_cli`, `iw` and netplayd were generic ARMv5TE or ARMv7 builds before
(Patchman's own helpers, such as btrx and llusbdac's loader, already were Cortex-A7 builds). They do
the same as before: each one was compared with the build it replaces under ARM emulation (the PEQ
output bit for bit). Not rebuilt: Sony's player and audio daemon, the NW-ZX500's DSEE engine,
v1.5.1's `goto-target` (its source is not available) and the kernel modules. Details:
[ZX300 port notes](source/docs/ZX300-PORT.md#cortex-a7-builds-r41).

Because the PEQ backend changed, the one-time PEQ playback check runs again after installing r41
(see [Install](#install), step 6).

## Requirements

| Item | Requirement |
| --- | --- |
| Player | Sony NW-ZX300 or NW-ZX300A |
| Firmware | Walkman One for ZX300 **01.10**. Its updater says version 3.02. |
| Walkman One mode | Normal player. `NP=0` in `CFW/settings.txt` (the default). NPAudio uses a different player and is refused. |
| Computer | Windows for the included installer, or macOS/Linux with `adb` (see below) |
| Storage | Besides the update file itself, about 18 MB free on the internal storage to extract the package and about 45 MB more to unpack it there; with less, it unpacks on the data partition, which then needs about 34 MB free (r41). The system partition needs about 49 MB; Walkman One for ZX300 leaves about 199 MB before Wampy. |
| Go to setting | Playback Settings > Artist List Display > Album Artist |

Sound signature (Normal, Plus v1/v2, WM1Z, Bright, Neutral & Warm) and the
external tuning do not matter. Patchman does not change them.

**Wampy can stay installed.** See [Using Patchman with Wampy](#using-patchman-with-wampy).

## Install

1. Back up `PEQ`, `ARTIST-PHOTOS`, `CFW` and anything else important from the internal storage.
2. Extract the **whole** `Nextman_NW-ZX300.zip` to a new folder.
3. Keep the microSD card in if your music is on it, and connect the player by USB (Mass Storage).
4. Run `Install/FirmwareUpdateTool.exe` and follow the instructions.
   The tool may call the player **NW-WM1A** or **NW-WM1Z**. That is normal:
   Walkman One makes the ZX300 report itself as a WM1 model to Sony's updater.
   Walkman One's own ZX300 tunings target the same names.
5. Wait for the update to finish. Disconnect USB, fully turn the player off, and turn it on **without USB**.
6. On this first cable-free start, play a normal PCM/FLAC track on wired headphones **before** restarting again. This completes the one-time PEQ playback check, as on the A55.
7. Check the result in **Unit Information**, then read `Patchman-install.log` on the internal storage.

### Starting Sony's own player (r23)

Upstream Patchman starts Sony's own player whenever the Walkman starts with USB
connected (a charger counts too), as a way back if Patchman's player ever fails.
On the ZX300 that is the **HOLD switch** instead:

- **HOLD on** while the Walkman starts (slide it on right after pressing power; the
  launcher looks about 20–30 seconds into start-up): Sony's own player.
- **HOLD off:** Patchman's player, with or without USB or a charger.
- If Patchman's player crashes, the next start in the same boot uses Sony's player,
  as before. A start with USB connected still postpones the one-time PEQ playback
  check (step 6 above).
- With **Wampy**, which shows its screen while HOLD is on: slide HOLD off before the
  Walkman restarts, or it starts Sony's player.

The launcher reads the switch as Sony's own key service does
(`/sys/module/wm_key/parameters/hold_key_value`: 1 = off, 0 = on). If that file
cannot be read, Patchman's player starts.

Unit Information shows **Patchman v1.5.1**. That label is part of the shared
player, so it does not mention the ZX300. The log and
`/system/vendor/patchman/version.txt` say `Patchman v1.5.1 (NW-ZX300 port r41)`.

**Updating from an earlier ZX300 build (r1 to r40):** run this Install package directly; you
do not need to remove the old one first. PEQ profiles, settings and artist photos are kept. Then
restart without USB.
**r41:** the PEQ backend (the PEQ shim, the profile reader and the audio-daemon wrapper) is now
built for the ZX300's own Cortex-A7, so after installing r41 over an earlier build the one-time
PEQ playback check runs once more: do step 6 again on the first cable-free start, before restarting.
If the Walkman restarts first, PEQ switches itself off (and DSEE Ultimate with it, since both run
through Patchman's audio-daemon wrapper); installing r41 again gives it another try.

### Package (r41)

- r39's and r40's changes were installed on the owner's player file by file. r41 is the first package
  that contains them: 19 UI files, `pmlevel`, `llusbdac` and its kernel module, and the edit of
  Sony's screen table that opens Settings from Sony's own sound pages. Each is pinned by its SHA-256,
  like the rest of the package. The screen table is edited only when it is Sony's own, and the
  remover puts Sony's back.
- If an install fails part way, the installer puts the previous PEQ backend back (second names on
  the system partition, no extra space), so PEQ and DSEE Ultimate stay on.
- A fresh install no longer writes a `grep` error to `Patchman-install.log`.
- The progress bar on the update screen now moves through the whole install and removal (with the
  updater's own `fwfb`): 10% after Sony's package check, 20% once the files are unpacked, 25% after
  their checks, then on to 95% while they are put in place, 100% just before the Walkman restarts. Before, it stopped at
  10% for the whole install. A failed install leaves the bar where it stopped.
- The package is unpacked in one pass. Before, the installer decompressed the whole bundle again
  for each of its 128 files, which took about three quarters of the install (about 6½ minutes in all
  on the player); under emulation that step went from 106 s to 1 s. On the player (2026-11-30) the
  whole install, from the restart into the updater to Patchman running again, now takes about a
  minute.

### Install from macOS or Linux (adb)

Sony's update tool is Windows-only. On macOS and Linux, `nextman.sh` in the same ZIP installs and
removes Nextman over adb.

1. In `WALKMAN/CFW/settings.txt` set `ADB=1`. Eject, then restart the player.
2. Install Android platform-tools so that `adb` is available.
3. Connect the player with USB Mass Storage **off**.
4. In the extracted folder, run:

   ```bash
   sh nextman.sh install
   ```

   It checks the package, the Walkman, the battery (30% or more) and the free space, asks before
   starting, restarts the Walkman into the update and shows the result from the log. `-n` only checks
   and changes nothing, `-y` does not ask, and `-s SERIAL` chooses an adb device.
5. Continue from step 5 of [Install](#install). Set `ADB=2` (off) again afterwards if you do not use ADB.

To remove Nextman, run `sh nextman.sh uninstall`.

The same by hand (use `Remove/Data/Device/NW_WM_FW.UPG` to remove):

```bash
adb push Install/Data/Device/NW_WM_FW.UPG /contents/NW_WM_FW.UPG
adb shell nvpflag fup 0x70555766
adb shell reboot
```

## Using Patchman with Wampy

Patchman and Wampy change different files, so either can be installed first.
Reinstalling, updating or uninstalling one does not undo the other.

| Area | What happens |
| --- | --- |
| Audio (PEQ) | Wampy adds its library to Sony's sound service in the boot image. Patchman's audio wrapper **adds** its PEQ library after Wampy's instead of replacing it. Both hook Sony's filter chain and pass the call on, which Patchman's audio code was written for. |
| Player | Wampy's installer patches one byte of the active Sony player to show the CUE Sheets icon. Patchman runs its own player copy, so that icon is not shown in Patchman's interface. Walkman One also restores the original player at every boot. The installer accepts either version. |
| Wampy interface | Wampy loads through Sony's Qt display plugin, which Patchman's player uses too. Wampy itself is unchanged. |
| HOLD | Wampy opens with the HOLD switch. Patchman's optional **Cassette Screen** also uses HOLD. Keep Patchman's Cassette Screen **off** (the default) while you use Wampy. From r23, HOLD on at start-up also starts Sony's own player: slide it off before restarting. |
| EQ | Wampy's and Sony's EQs run inside Sony's chain. Patchman's PEQ runs after them, before the output. Using both stacks the curves, so compare with one switched off if the sound changes more than you expect. |

The installer writes `wampy: installed` to its log when it finds Wampy.

## Remove

Run `Remove/FirmwareUpdateTool.exe` from the same ZIP, or `sh nextman.sh uninstall` on
macOS or Linux ([adb](#install-from-macos-or-linux-adb)). Then disconnect USB and fully restart. This restores the
original Walkman One player configuration, audio dispatcher and boot script, and
(r41) Sony's screen table. It keeps music, PEQ profiles, artist photos, Walkman One and Wampy.
If the Walkman then keeps restarting, see [If the Walkman keeps restarting](#if-the-walkman-keeps-restarting-r41).

## If the installer refuses

`Patchman-install.log` has a line like `player state: native`. Other values:

| State | Meaning and fix |
| --- | --- |
| `not-zx300` | Walkman One for ZX300 was not found. On an NW-A55, use `Patchman_NW-A55.zip`. |
| `npaudio` | Walkman One NPAudio mode is on. Set `NP=0` in `CFW/settings.txt`, restart, install again. |
| `unsupported-walkman-one` | Walkman One's base player is a different version. Install the official Walkman One for ZX300 01.10. |
| `unknown-active-player` | Something else replaced the player. Restart once (Walkman One restores it), then try again. If it remains, use the clean setup below. |

The other checks and messages (space, unknown files, recovery) are the same as
in the A55 README.

### Clean setup for ZX300

If you need to start again: remove Patchman with its Remove package and keep a
backup. Then run `CFW/StockRevert/1_StockRevert_Walkman_One_ZX300.exe`, then
`2_NW-ZX300_V2_02.exe`. Install Walkman One for ZX300 01.10 again with its
external tuning, then install Patchman. Wampy can be reinstalled afterwards.

**Warning: MrWalkman's "NW-ZX300Series stock icons" package** writes a whole image to the `/opt2`
partition (mmcblk0p26). That erases `/opt2/stock/conf_bk` and `nv_bk`, Walkman One's backups of the
player's factory tuning, which StockRevert uses, and `/opt2/systemsound`. To get the stock icons
without that, copy the PNGs from the image's `/appresouce` into `/opt2/appresouce`, or back up `/opt2`
first.

## If the Walkman keeps restarting (r41)

On 2026-11-30, after Patchman was removed, Sony's player crashed while starting (FullLoading) on
every boot, and Sony's framework restarted the Walkman about 40 s later. Patchman's r40 and r41
players did the same. Sony's and Walkman One's system files were byte-identical to the last good
boot, so the trigger was in the player's data. The root cause was not found.

It was recovered, keeping the music, by reflashing Walkman One for ZX300 01.10 and clearing the
player's data stores: `/cache`, `/db/MTPDB.dat`, `/var/log`, and Patchman's and the Bluetooth state
under `/data`. Walkman One's own installer expects stock firmware: over Walkman One, from macOS or
Linux, the 01.10 image has to be re-signed with the Walkman One key first, then installed by the
[adb route](#install-from-macos-or-linux-adb). The [ZX300 port notes](source/docs/ZX300-PORT.md#start-up-crash-loop-after-remove-r41)
have the commands.

## What has and has not been checked

| Area | Status |
| --- | --- |
| Player, audio daemon, boot script, media client identical to the A55 base | Verified from the Walkman One for ZX300 01.10 system image |
| Patched player rebuilt from the ZX300 player equals the released payload | Verified, before the ZX300 edits |
| Payloads reused unchanged, changed and added by the ZX300 edits (first build: 37, 6 and 6; r41: 22, 21 and 78), UPG contents and checksums | Verified by `source/tools/build-zx300.py`; from r41 it also fails when a file under `ui/` or `bin/` does not ship (`source/tools/check-zx300-members.py`) |
| ZX300 installer guard logic (model, NPAudio, Wampy player) | Host-tested with `source/tests/test-zx300-preflight.sh` |
| Installation on a physical ZX300 | First port build installed and running, with Wampy |
| r2 top bar on a physical ZX300 | **Not yet tested.** Checked by hash and with a pixel mockup built from the device screenshot and Sony's own images. |
| r3 search and battery filter | Tested in Qt 5.15 on a computer: matching, result taps, the four patched list screens with stand-ins for Sony's C++ parts, and 18 battery scenarios. On the player (r3): Sony's keyboard opens and an Albums search filters the list. |
| r5 search through Sony's library | Installed and used on the player: an Albums search answered in 87 ms. Over ADB: 15–130 ms per search (about 400 ms for a one-letter search over 1,314 songs), rows matching the Albums list on screen. |
| r4/r5 Bluetooth receiver | Installed and used on the player with a Galaxy Z Fold7 (track information, play/pause/next, volume keys, reconnecting); the half/half layout seen on the player. |
| r6 Sony-style results and receiver panel | Installed on the player: the receiver panel seen there with a phone playing. Search results through Sony's real Album, Artist, Folder and All Songs rows tested in Qt 5.15. |
| r8 larger Walkman picture | Installed and seen on the player (at 93%, which looked too large). |
| r9 Walkman at 80%, v1.5 battery icon | Installed and seen on the player. |
| r10 smaller battery icon, volume-dialog buttons | Installed and seen on the player. |
| r11 Zhuyin keyboard, seeking, high-gain mark, BALANCED without format text | Tested in Qt 5.15 (Zhuyin to pinyin for every syllable shape, typing, candidates, switching keyboards, dragging the seek bar). On the player: the dictionary lookup answers in 10–30 ms; seeking was refused by the phone's app (see above); the Zhuyin keyboard did not load (fixed in r12). |
| r12 Zhuyin keyboard on Qt 5.3 | Installed on the player: the keyboard opens and lists candidates. |
| r13 Zhuyin tones | Tested in Qt 5.15 and against Sony's dictionary on a computer (ㄑㄧˋ: 278 characters read qi down to 65). |
| r14 Wi-Fi driver and tools | Tested on the player over ADB, nothing installed: the modules load, `wlan0` scans (22 networks), joins WPA2 in 3–5 s, gets a DHCP address and reaches the internet; at least 24 Mbit/s on the LAN. |
| r14 wifid (the Wi-Fi daemon) | Run on the player over ADB as the player's user (setuid root): on at start, off, on again, search; connected with an address in 5 s each time. Left extra DHCP clients behind (fixed in r15). |
| r14 Settings ▸ Wi-Fi, top-bar icon, battery FULL | Tested in Qt 5.15 with stand-ins for Sony's parts (`tst_wifi`: commands, keyboard, Forget, Back, icon, row). Installed on the player (installer: SUCCESS); **not yet seen on screen.** |
| r15 wifid: one DHCP client, driver kept loaded, repairs for "joined, no address" | Run on the player from `/tmp` (2026-11-28): on; off, off, on, connect, connect (the sequence that failed on r14); then off/on three more times. Every time: joined with an address in 4 s, exactly one DHCP client, gateway pings answered. Before the fix, the same player had three DHCP clients after two cycles. **Not yet installed.** Open: one of the seven access points broadcasting the owner's network name (2.4 GHz channel 1, the strongest where the player sat) accepts the join but passes no traffic for the player, even from a fresh start; the others work. The driver joins the strongest signal, so near that one Wi-Fi joins but never gets an address. |
| r16 netplayd | Run on the player from `/tmp` (2026-11-28): YouTube Music home over the player's Wi-Fi (2 sections, all artwork); a DLNA control point on a computer found it, subscribed, and played a 24-bit 96 kHz FLAC (play, pause, seek, stop; events for each). The first YouTube Music streams were refused after a burst of requests ("Sign in to confirm you're not a bot"). **Not yet installed.** |
| r16 Home tiles, YouTube Music and DLNA pages, top bar | Tested in Qt 5.15 with stand-ins for Sony's parts (`tst_net`: rows, play, open, Back, errors, the DLNA switch, the tiles' cells, the hand-off with Sony's player, the top bar's play glyph and format). **Not yet installed.** |
| r18 page closing, Back | Installed on the player: Back and Sony's Now Playing / Library buttons close the page; nothing stays over other screens. |
| r19 solver on the player | Run on the player from `/tmp` (2026-11-28), capped: completing a stream address from a prepared player took about 5 s with 56 MB at most, with the right answers. An earlier, uncapped run of the full preparation ran the player out of memory and it restarted. |
| r19 sign-in page, netplayd | On a computer: cookie parsing and the SAPISIDHASH header (unit tests); the pairing page in a browser fetched YouTube's player through netplayd, prepared it in a worker, and netplayd checked and kept it (byte-identical to yt-dlp's own preparation); wrong codes, cookies without SAPISID and cookies YouTube refuses are each answered as such. Signed-in playback needs the owner's cookies and is **not yet tested**. |
| r20 signed-in song on the player | Run on the player from `/tmp` (2026-11-29), signed in, with a public music video: the Samsung TV client answered with an AAC stream (r45: the TV client offers 128 kbit/s at most; "256" here was very likely the size-based estimate); QuickJS solved its address in 4.2 s (51 MB at most; free and cached memory never below 61 MB); 3 s decoded. With r19's TV client the same request was refused ("The page needs to be reloaded."), and an earlier run of this test (r19 memory handling) very likely restarted the player. |
| r21 bytecode solver on the player | Run on the player from `/tmp` (2026-11-29), signed in, with a public music video: compile once 4.1 s (QuickJS 42 MB), solve 0.45 s (about 8 MB), stream opened in 2.1 s, 3 s decoded. ZRAM (tried by hand, not shipped) crashed the kernel: its old driver's "scheduling while atomic" bug; the Walkman restarted. |
| r19 Sign in row and screen | Tested in Qt 5.15 with stand-ins for Sony's parts (`tst_net`: the row, the screen's address and code, Back closing the page, Home reloading after sign-in, Sign out, the page closing with the screen). **Not yet installed.** |
| r36 DSEE Ultimate engine | Run on the player from `/tmp` (2026-11-29), nothing installed: the ZX500 engine (AI mode, 44.1 to 176.4 kHz) took 2.98 s of one core for 10 s of music, Sony's DSEE HX 1.15 s; through Patchman's DSEE layer 3.01 s, and 1.15 s with it switched off. On a computer (ARM emulation, with the ZX300's own `libSoundServiceFw.so`): both engines, switching on and off in the middle of a song, and falling back to DSEE HX. Installed and heard on the player (2026-11-29): the engine loads inside Sony's sound service (with Wampy's and Patchman's PEQ preloads), a song played at 44.1 to 176.4 kHz with the service at about 26% CPU. |
| r39 Now Playing like Sony's player (swipes, Up next options and drag and drop, Favorites, Sony's option menu and settings, level meter, sound settings, mini player) | Tested in Qt 5.15 (`tst_net`, 33 tests, with stand-ins for Sony's swipe grid, screen controller, dialog manager and mini player) and netplayd's queue edits, meter and lengths (cargo tests, 10). Installed on the player file by file (2026-11-29) and checked there: the swipes, Up next's options and drag and drop, the meter (pmlevel's levels against netplayd's own: the same range), Sony's option menu, Settings and back, the sound settings slides up (following the finger) and down, the mini player on Home and the sound pages, Home's swipe up, the 72 px navigation bar (seen on Home, and kept). Found there and fixed: Sony's "An error has occurred" when its Digital Level Meter screen started the analyzer pmlevel had started; Now Playing over Sony's settings; the Library button gone while Sony waited under Now Playing; the page laid out with a wrong bar height (72 px taken for 40) coming back from Sony's settings. The overlay's player rebuilt with the navigation bar edit equals the player tested. The r39 package: not built; r41 is the first package with these files. |
| r40 BLUETOOTH label, DSEE Ultimate off for hi-res tracks, Bluetooth sound effects with their Settings row, DSEE and DC Phase greyed on Bluetooth, settings lists above the navigation bar | The rows and the Bluetooth message tested in Qt 5.15 (`tst_dsee`, 9 tests). Installed on the player (2026-11-30) and checked there: hi-res tracks played without DSEE (the shim's log: "hi-res: no DSEE for this track") and 48 kHz music with DSEE Ultimate; Sony's sound service accepted the Bluetooth switch, and Bluetooth played with Sony's Bluetooth effects. DSEE on Bluetooth restarted the player twice and is not used. Seen on the player: the BLUETOOTH label (first row, format text under it), the DC Phase page's Bluetooth panel (the user swiped across the DSEE and DC Phase pages through it), the Settings list ending at the bar. Not checked there: the greyed Sound Settings rows, Language Settings' buttons, and the effects heard over Bluetooth. |
| r38 screen off during network playback | Caught live on the player with r37 (2026-11-29): power presses reached Sony's app but never turned the screen on; reproduced at will (YouTube through Sony's sound processing, the screen timing out, a press 20 s later: stuck on the first try). With the r38 hook on the player: three such timeouts each woke on one press; Sony's log showed its auto-sleep refusing to start while the network player played. Stopping the network player with the screen off: the Walkman went to sleep 13 s later and woke on one press. Sony's own player after that: it kept playing with the screen off for 25 s and woke on one press. |
| r37 fixes (switch followed by Sony's DSEE screens, Settings rows in Sony's language, row description) | Tested in Qt 5.15 (`tst_dsee`: a change made on another screen shows when the screen is shown again and within a second while it is visible; text follows a change of Sony's language signal). The description's line breaks measured with the player's fonts. Installed on the player (2026-11-29): the Settings rows in Sony's language without a restart, the description wrapped, Sony's DSEE HX page back when the switch is off. |
| r36 DSEE Ultimate switch and screens, three languages | Tested in Qt 5.15 with stand-ins for Sony's parts (`tst_dsee`: the switch file, the Settings row, the DSEE HX page in both states, every language table). Installed on the player (Qt 5.3): the row, both DSEE screens in both states and Patchman's Traditional Chinese text seen there. |
| PEQ on the 4.4 mm balanced output | Not tested. The PEQ code passes through any audio format it does not recognise. |
| r40 USB DAC through llusbdac (low latency, no extra screen) | Run on the player from `/tmp` with a Mac (2026-11-30): Sony's USB DAC mode bound llusbdac; 44.1–384 kHz at 16/24/32 bit reached the DAC (64 kHz did not hold, so it is no longer offered); entering and leaving USB DAC through Sony's screen; 10 gadget off/on cycles and 6 route switches while streaming; about 10 cable pulls and a quick wiggle while playing; a full-speed connection (the original llusbdac reboots the Walkman there); the Mac put to sleep (macOS kept the port awake, so a USB bus suspend itself was not exercised). No restart, no hang; playback came back each time. Installed on the player file by file (2026-11-30): the launcher's helper loads the module at every start, before Sony brings USB DAC mode back. |
| r40 Direct switch, format line and level meter on Sony's USB DAC screen; Sony's Direct Source while Direct is on | Tested in Qt 5.15 (`tst_usbdac`, 9 tests). Installed on the player (player d0eb554b…) and checked there: the switch at the title's right in Sony's style switches the route at once; the direct route shows "PCM 96 kHz" and moves Sony's meter; with Direct on, Sony's Direct Source switches on (Sony's overlay on the sound pages, Sound Settings greyed, its switch and Settings' row locked) and the owner's setting comes back with Direct off. |
| r41 package | Installed clean on the player (2026-11-30) over a freshly reflashed Walkman One 01.10 (WM1Z tuning, stock icons): installer SUCCESS; Patchman's player, btrx, wifid and netplayd running; Wi-Fi associated with the Cortex-A7 `wpa_supplicant` and got a DHCP address. **Not yet checked on the player for r41:** the PEQ playback trial (it needs a cable-free start), the touch and scrolling measurements, the fixed-step comparison, YouTube Music and DLNA playback with the relinked netplayd, and the USB DAC through llusbdac. On a computer: `source/tests/test-zx300-preflight.sh` (31 checks, the Qt 5.15 suites included), `check-zx300-members.py`, and the real installer and remover run on simulated players (over r40, over stock Walkman One, and with an install failing part way). |
| r41 Cortex-A7 builds | Each compared with the build it replaces under ARM emulation (QEMU): the PEQ shim's output bit-exact in 14 scenarios, the profile reader and UI helper identical over 3,338 profile records and 37 UI states, qjs, wifid, the wrapper and the album-year builder identical (qjs's math over about 5 million log, log2 and pow inputs), netplayd's decodes of seven formats byte-identical, `wpa_supplicant`, `wpa_cli` and `iw` the same in every run (only OpenSSL's version line differs: it names the new compiler flags). See the [port notes](source/docs/ZX300-PORT.md#cortex-a7-builds-r41). |
| r41 touch and scrolling | Tested in Qt 5.15 on a computer: list flicks (10 cases: Sony's distance, whole pixels), the Home snap (12 cases: a second swipe, taps and holds during a snap), `tst_net` (43 tests). Measured on the player with r40 only (see [Touch and scrolling](#touch-and-scrolling-r41)); **not yet measured with r41.** |
| Bluetooth, DSD | Not tested, as on the A55 |
| Feature behaviour | Tested by the original author on an NW-A55 with the same player build |

## Open issues (r41)

- While testing r40 on the player (2026-11-30), one tap on the Library button started Sony's SensMe
  Channels: Sony's log shows a Home icon selected right after the tap. How the tap reached Sony's
  Home grid was not found.
- Latent, not fixed: the network player's check for Sony's play controls never matches them (see the
  [port notes](source/docs/ZX300-PORT.md#not-covered)).

## Build the package yourself

From the repository root, with Python 3 and the `cryptography` package:

```bash
python3 source/tools/zx500-dsee.py NW-ZX500_0000_V4_06_00_NW_WM_FW.UPG KEY_FILE zx500-dsee
```

```bash
python3 source/tools/cassette-art.py wampy.2026-06-16.v1.14.6.exe cassette
```

```bash
python3 source/tools/build-zx300.py Patchman_NW-A55.zip out --zx500-dsee zx500-dsee --cassette-art cassette
```

`Patchman_NW-A55.zip` is the official v1.5.1 release asset. The tool checks
its SHA-256 before using it. The first command takes DSEE Ultimate's engine and
model from your own NW-ZX500 firmware (V4.06.00). `KEY_FILE` holds its 48-character
firmware key, which is not part of this repository. Keep both `zx500-dsee` and the key
out of the repository. The second command (r45) writes the cassette screen's tapes and reels from
your own copy of Wampy's Windows installer (or its `cassette.tar.gz`); it needs Pillow. They are
Wampy's art, which is never in this repository either. The prebuilt helpers are
`source/targets/nw-zx300/bin/btrx` and `bin/listsearch`;
`source/targets/nw-zx300/native/build.sh` rebuilds both byte for byte from
their sources (see the port notes). Add `--zx300-player HgrmMediaPlayerApp_n` to the
build command to also rebuild the player from the ZX300 firmware. See
[ZX300 port notes](source/docs/ZX300-PORT.md) for how to extract that file and
for the full evidence.

The other programs under `source/targets/nw-zx300/bin/` have their own build scripts and are
Cortex-A7 builds since r41; the kernel modules there are built for the player's own kernel (see the
port notes' [Cortex-A7 builds](source/docs/ZX300-PORT.md#cortex-a7-builds-r41)).
After changing anything under `ui/`, `bin/` or `patches/` there, regenerate every hash pin (r41;
`--check` only reports stale ones):

```bash
python3 source/tools/pin-zx300.py Patchman_NW-A55.zip --zx500-dsee zx500-dsee --cassette-art cassette
```

`source/tools/make-zx300.sh` does a whole release in one go (r43): it rebuilds the card emulator's
helpers, stamps the version (the date and time), regenerates the pins, builds the package and runs the
preflight test. `WORK` holds `sysroot-zx300/` (the device libraries for `native/build.sh`),
`upstream/Patchman_NW-A55.zip`, `zx500/dsee/`, `cassette/` (r45, from `cassette-art.py`) and, optionally,
`zx300/HgrmMediaPlayerApp_n`:

```bash
sh source/tools/make-zx300.sh normal WORK out
```

`normal` is this repository's build. `personal` is a local build that is never published: it adds
the owner's own parts from a `personal/` folder that git ignores, in a staging copy of the tree, and
changes nothing in the repository; its version is tagged with the commit
(`YYYY.MM.DD.HHMM.pb-XXXXXXXX`).

## McBopomofo data

The Zhuyin keyboard's phrase table (`/system/vendor/patchman/zhuyin-phrases.bin`)
is made from McBopomofo's `BPMFMappings.txt` and `phrase.occ`
(github.com/openvanilla/McBopomofo, `Source/Data`) by
`source/targets/nw-zx300/native/gen-phrases.py`. McBopomofo's notice:

```text
MIT License

Copyright (c) 2011-2026 Mengjuei Hsieh et al.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Unicode data

The Zhuyin keyboard's tone table (`/system/vendor/patchman/zhuyin-tones.bin`)
is made from the Unihan database (Unicode 18.0, `Unihan_Readings.txt`) by
`source/targets/nw-zx300/native/gen-tones.py`. Unicode's notice:

```text
UNICODE LICENSE V3

COPYRIGHT AND PERMISSION NOTICE

Copyright © 1991-2026 Unicode, Inc.

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS.

IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.
```

## Credits

Patchman is by its original author. See the original Patchman [README](README-Patchman.md#credits) for the full credits.
This port relies on MrWalkman's Walkman One for ZX300. It uses Rockbox
nwztools' UPG format and Wampy's research on Walkman One, and keeps Wampy
compatible. It is not an official Sony, MrWalkman or Wampy release.

## Licence

Nextman's own code is licensed under the GNU General Public License, version 3 or (at your option)
any later version. The full text is in `LICENSE`. These parts keep their own licences:

- **Cinder's code** (in `wifid`, `libsony_peq.so`, the `hagodaemon` wrapper, `sony-peq-profile` and
  `sony-peq-ui`) is under the PolyForm Noncommercial License 1.0.0
  (<https://polyformproject.org/licenses/noncommercial/1.0.0>). It may not be used or distributed
  for commercial purposes.

  Required Notice: Copyright (c) 2026 superwilso (https://github.com/superwilso/Cinder)
- **The Wi-Fi kernel modules, `llusbdac.ko` and `dhcp.sh`** are under GPL-2.0, like the kernel
  code they come from.
- **Patchman's original files** remain its author's; upstream Patchman has no licence of its own.
- **Other open-source components** keep their licences, listed with their full texts in
  `THIRD-PARTY-NOTICES.md`.
- **Sony's files** in this package (the Windows updater, the patched player and the DSEE engine)
  belong to Sony and are not under any open licence.

**Source code.** The source for everything Nextman builds is at
<https://github.com/kevin0216/Patchman> (branch `zx300-port`). The Wi-Fi and USB DAC modules are
built from Sony's GPL release for the NW-ZX300,
<https://oss.sony.net/Products/Linux/Audio/NW-ZX300.html>, with the patches in that repository.
