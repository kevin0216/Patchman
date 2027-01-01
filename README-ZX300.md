# Nextman Lite for NW-ZX300

**Nextman Lite** is the lighter Nextman for the Sony NW-ZX300 / NW-ZX300A with Walkman One for
ZX300, made for performance and battery. It is Nextman (based on Patchman v1.5.1) without:

- **the network player**: no YouTube Music, no DLNA receiver, no network tiles on Home;
- **Wi-Fi**: no Wi-Fi in Settings or the status bar;
- **DSEE**: no DSEE Ultimate, and Sony's own DSEE HX never runs (its row in Sound Settings and its
  page among the player's sound pages are hidden; a small library in Sony's sound service declines
  DSEE HX for every track);
- **Bluetooth**: switched off from the Walkman's start; Sony's Bluetooth category in Settings, the
  quick Bluetooth button and the Bluetooth Receiver icon on Home are hidden;
- **NFC**: switched off the same way; its switch, in Sony's Bluetooth category, is hidden with it,
  and there is no card emulator;
- **Nextman's later screens**: no timed lyrics, no tape for each format on the cassette screen, no
  choice of the buttons HOLD locks, and the Zhuyin keyboard takes one syllable at a time.

It is a **separate package** (`NextmanLite_NW-ZX300.zip`) built from its own branch, and only
[changes to the base system](#base-system-changes-from-nextman-r42-lite2) are brought over from
Nextman: what runs beneath the screens, for stability, memory and battery.

Kept from Nextman: Patchman v1.5.1's features (album total time and Play button,
Parametric EQ, Sorting Options and album years, artist photos, Queue Remaining, Audio Path, Go to
Album / Album Artist, the top bar with battery percentage, the cassette screen), search with the
keyboards and Zhuyin, the self-calibrating battery percentage, the low-latency USB DAC, smoother
lists and swipes, album pictures kept between visits, the power menu, Device information, the boot
splash, the CPU boost while you touch the screen, and staying awake while a computer is connected
(from inside Sony's own USB service).

Nextman Lite can be installed straight over Nextman (up to 2026.12.31.1441). It then removes what
Lite does not have: the network player, QuickJS and its scripts, Wi-Fi (its daemon, drivers and your
saved Wi-Fi networks), the DSEE Ultimate files, the Bluetooth receiver and card emulator, the timed
lyrics pages, your YouTube sign-in and the song cache. Songs you downloaded
(`.nextman-offline`, a hidden folder) and your cards (`NFC`) stay on the internal storage; delete
those folders if you no longer want them. **To go back to Nextman, remove Lite first** (Nextman does
not know Lite's files, so its installer refuses and changes nothing), then install Nextman.

Its version is the build's date and time (YYYY.MM.DD.HHMM), shown by the installer and in
Settings ▸ Device information ("Lite · by Kevinowo" beside the wordmark). Its internal revision is
r42-lite2. The rNN notes below are Nextman's.

> **Status (r42-lite2):** built and checked on the computer. The build before it (r42-lite1,
> 2026.12.01) was installed and checked on an NW-ZX300: the sound pages go round without DSEE HX
> (four dots), Home has no Bluetooth Receiver icon, the Walkman stays on USB with the screen off,
> and Bluetooth and NFC are looked at from the player's start. What r42-lite2 adds runs in Nextman on
> an NW-ZX300; **Lite's own r42-lite2 package has not been installed on a Walkman yet.** Not tried:
> the USB DAC mode's sound pages. Sony's Bluetooth and NFC services still run, idle: Sony restarts
> the Walkman when one of its services stays stopped, so Lite switches them off with Sony's own
> switches instead.

## Base system changes from Nextman (r42-lite2)

- **Kernel settings.** At every start the internal storage and the microSD card get the deadline
  scheduler, which suits flash memory, instead of one meant for hard disks, and the card reads music
  ahead in larger pieces. The processor's speed, Sony's audio scheduling and the graphics processor
  stay as Sony set them, and compressed swap stays off (the Walkman's kernel freezes with it).
  `/data/sony-peq/runtime/kernel-tune.txt` lists what was set; create
  `/data/sony-peq/runtime/tune-off` (through adb) and restart to turn it off.
- **No black screen that nothing wakes.** Sony's player waits without a limit for each of its audio
  sources to answer before it sleeps or wakes, and no button works meanwhile. If one has not
  answered after 3 seconds, Nextman answers for it.
- **Memory given back.** Once the screen has been off for 20 seconds the player clears out what its
  screens no longer use, and at 85 seconds gives that memory back to the system (5 to 7 MB when
  measured with Nextman). Nothing changes while the screen is on.
- **Helpers start again.** A small program, `pmkeep`, starts the search and touch boost helpers and
  starts one again if it ends by itself (after 2 seconds, then longer each time; after 9 starts in a
  row it is left alone).
- **Less work with the screen off.** The USB DAC page no longer reads its level meter for a dark
  screen, and reads it less often while nothing plays; only one of its locks watches in the background.
- **Installs over the current Nextman.** The installer and remover know the files of Nextman up to
  2026.12.31.1441 (the earlier Lite refused them).
- **macOS and Linux.** `nextman.sh` in the package installs and removes Nextman Lite over adb. See
  [Install from macOS or Linux](#install-from-macos-or-linux-adb).

Not brought over, as they belong to features Lite does not have or change its screens: everything for
Wi-Fi, the network player, lyrics, DSEE, the Bluetooth receiver and the card emulator; the tapes, HOLD
choices, several Zhuyin syllables at a time, Sony's volume mark in the status bar, Sony's edge glow on
lists, and the restart screen.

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
- **v1.5.1's own programs** (r41): the PEQ backend and the album-year helpers, from the same
  sources, compiled for the ZX300's Cortex-A7. See [Cortex-A7 builds](#cortex-a7-builds-r41).
- **The package names** shown by Sony's update tool.
- **This README.**

## ZX300 top bar (r2)

| Change | Why |
| --- | --- |
| Sony's **volume bar** is back along the top edge | Patchman v1.5.1 hides it. It shows when Volume Display is set to the numeric style, as in Sony's firmware. |
| With the **4.4 mm balanced** jack, the **BALANCED** badge sits on the first row and the audio format text on the second | The A55 has no balanced jack, so v1.5.1 placed the format text where Sony draws the badge, and the two overlapped. The badge is shown at 75% so both rows fit under the volume bar. With the 3.5 mm jack the format text stays on one row. Without format text (nothing playing), the badge keeps Sony's own position and size (r11). |
| Over USB audio, Sony's **USB AUDIO** label sits on the first row and the format text on the second, as the BALANCED badge does (r40) | Sony draws the label in the badge's place, so it took the left of the row beside the format text. Without format text, the label keeps Sony's own position and size. |
| At **high gain** (4.4 mm balanced), the volume shows Sony's high-gain mark instead of the speaker (r11) | As Sony's own status bar does; v1.5.1's top bar always drew the speaker. |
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

## Battery FULL (r14)

When the charger reports Full, the battery icon says **FULL** inside instead of
100%. Before r14, FULL sat beside the icon.

## Top bar and battery (r16)

- 6 px between the top bar's groups and between the wireless icons (8 before), and
  2 px either side of the volume (6 before). Sony's Wi-Fi image leaves 14 px empty
  on its left; the icon is now cropped to what it draws.
- Sony's high-gain mark is 25% larger, cropped to what it draws.
- The battery is 22 px high (24 before), its text at 80% of the volume digits' size,
  and FULL or the percentage is centred on its letters, not its line.

## Languages (r36)

Patchman's own text follows Settings ▸ Language: English, Traditional Chinese (Sony's 繁體中文)
and Japanese. In every other language it is English. It uses Sony's own words where Sony has
them (演出者/アーティスト, 專輯/アルバム, 程式庫/ライブラリー).

This covers Patchman v1.5.1's Parametric EQ, Audio Path, Go to, Sorting Options and cassette
settings, including its rows in Settings and its menu items, as well as search, the keyboards and
the power menu. Technical details on the Go to screen and profile file names stay as they are.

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
  plays the computer's audio through Sony's sound processing (EQ and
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
  and a second swipe carries on from where the page is (before, it jumped back first).
- **Album rows** ask for their cover once (the All row keeps its three covers).
- **Fewer stalls.** The battery's charging sweep steps every 300 ms instead of animating every frame.
  (Lite has none of Nextman's buttons over Sony's navigation bar and nothing in the status bar asks
  for network player, Wi-Fi or DSEE state.)
- **Logs off by default.** The player's own console log (`sony_album_player.log`) is captured only
  when a file named `Nextman-debug` (or `Patchman-debug`) is on the internal storage at start-up.
  The helpers (list search, USB DAC loader, CPU boost) log to memory only (`/tmp/patchman-log`, gone
  at a restart), and nothing is copied to the internal storage. With that file their logs are kept
  on the data partition and copied to the internal storage as `sony_*.log` at the next start.
- **Fixed animation step: off, not yet tested on the player.** With the file `/data/sony-peq/runtime/fixed-step-on`,
  Patchman's player advances Qt's animations in fixed 16 ms steps (`QSG_FIXED_ANIMATION_STEP`) from
  the next start. It has **not** been compared with the default on the player, so it is off unless
  you create the file. Sony's own player (HOLD at start-up) never uses it.

**Measured** on the player with r40 (Patchman's `pmswipe` harness and
`source/tools/zx300-frames.py`): list glides were uneven (the step between frames varied about as
much as its own size, coefficient of variation about 1), with 67–121 px jumps and stalls, and a drag
ran ahead of the finger. **The same measurement has not yet been repeated with r41 on the player.**
r41's changes were tested in Qt 5.15 on a computer.

**Transitions.** Patchman's Sorting Options and Parametric EQ pages in Settings open and
close with Sony's own Settings transition (Sony's 100 ms fade; on Back, Settings' list fades in), as
Sony's Device Settings does.

## Album pictures kept (r41)

Sony's library lists read and decode each album picture from the music file again on every visit
(Sony's own picture cache holds only the last 20), which made entering Albums or Folders a CPU spike.
r41 keeps them decoded: the top of the last 4 lists opened (where Albums, Folders, Artists and
Artist ▸ Albums open from the Library, up to 16 pictures each) and the 32 other pictures shown last,
about 2–3 MB, at most about 5 MB. Entering those lists again shows the pictures at once. The file
`/data/sony-peq/runtime/cover-cache-off` (mode 644) turns this off from the next start.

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

## From Nextman r42

- **Keyboards.** Settings ▸ Device Settings ▸ Text Input (文字輸入) lists Sony's keyboards and
  Patchman's 注音 (Zhuyin) as checkboxes. Check the ones you use; the last one checked can't be
  unchecked, and the Text Input row names them. Every text field that opens Sony's text popup
  (library search, playlist and bookmark names) opens with the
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
- **Battery percentage calibrates itself.** It learns, from normal use, how far each load pulls the
  voltage-based reading down (in Lite the screen and USB DAC), from the jump when that load starts
  or stops; how fast each combination drains; and how long the charger takes to finish. Once
  learned, turning the screen on no longer lowers the number; it falls smoothly, reaches 99 as the
  charger finishes and 100 at Full. Until a load is learned it behaves as before; at 10% or less it
  follows the battery, and it never shows more than 8 above the battery's reading. Learning needs no
  setup (the screen in an hour or two, a load after it has started and stopped three times, a drain
  rate after about an hour in one activity). With `Nextman-debug` on the internal storage a line a
  minute goes to `battery-history-HH.csv` on the data partition.
- **The status bar's processing mark** (Sony's, shown while the library updates) sits in the row of
  icons instead of alone at the left.
- **Switching keyboards with the globe** no longer restarts the player (it could after 注音 and
  Japanese or English had been used in earlier popups).
- **Fewer file reads**: the status bar and settings readers reuse one request each (Qt 5.3 kept every
  failed file read, so the player grew over a long session).
- **The power menu** (Restart, Power off) appears on every screen when you hold the power button.
- **Quicker to respond.** Touching the screen raises the processor to its top speed at once, while
  the finger moves and for a second after it lifts (swipes, scrolling, screen changes, pages
  opening); otherwise it was still at its lowest speed when a swipe began. To turn it off, create
  `/data/sony-peq/runtime/boost-off` (through adb) and restart.
- **Boot splash.** Installing makes a new boot splash on the Walkman from its own: the Walkman's W in
  white, without the WALKMAN text, and "POWERED BY nextman" near the bottom. The installer keeps
  Walkman One's splash and only replaces Walkman One's own; Remove puts it back.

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
2. Extract the **whole** `NextmanLite_NW-ZX300.zip` to a new folder.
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
`/system/vendor/patchman/version.txt` say `Nextman Lite, Patchman v1.5.1 (NW-ZX300 port r42-lite2)`.

**Updating from Nextman, or an earlier Nextman Lite or ZX300 build:** run this Install package directly; you
do not need to remove the old one first. PEQ profiles, settings and artist photos are kept. Then
restart without USB.
**r41:** the PEQ backend (the PEQ shim, the profile reader and the audio-daemon wrapper) is now
built for the ZX300's own Cortex-A7, so after installing r41 over an earlier build the one-time
PEQ playback check runs once more: do step 6 again on the first cable-free start, before restarting.
If the Walkman restarts first, PEQ switches itself off (and with it Lite's DSEE HX refusal, since
both run through Patchman's audio-daemon wrapper: Sony's DSEE HX then follows Sony's own setting);
installing again gives it another try.

### Package (r41)

- r39's and r40's changes were installed on the owner's player file by file. r41 is the first package
  that contains them: 19 UI files, `pmlevel`, `llusbdac` and its kernel module, and the edit of
  Sony's screen table that opens Settings from Sony's own sound pages. Each is pinned by its SHA-256,
  like the rest of the package. The screen table is edited only when it is Sony's own, and the
  remover puts Sony's back.
- If an install fails part way, the installer puts the previous PEQ backend back (second names on
  the system partition, no extra space), so PEQ stays on.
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

Sony's update tool is Windows-only. On macOS and Linux the package's `nextman.sh` does the same over
adb. It checks the package, the Walkman, the battery and the free space first, asks before it
starts, restarts the Walkman into the update and shows the result from the installer's log.

1. In `CFW/settings.txt` on the internal storage set `ADB=1`. Eject, then restart the player.
2. Install Android platform-tools so that `adb` is available (macOS:
   `brew install --cask android-platform-tools`).
3. Connect the player with USB Mass Storage **off**.
4. In the unpacked package folder:

   ```bash
   sh nextman.sh install
   ```

   `-n` only checks and changes nothing; `-s SERIAL` chooses the Walkman when it has to be named.
   Other adb devices, such as a phone, are left alone.
5. Continue from step 5 of [Install](#install). Set `ADB=2` (off) again afterwards if you do not use ADB.

`sh nextman.sh uninstall` removes Nextman Lite the same way.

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

Run `Remove/FirmwareUpdateTool.exe` from the same ZIP, or `sh nextman.sh uninstall` on macOS or
Linux. Then disconnect USB and fully restart. This restores the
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
| r6 Sony-style results and receiver panel | Installed on the player: the receiver panel seen there with a phone playing. Search results through Sony's real Album, Artist, Folder and All Songs rows tested in Qt 5.15. |
| r8 larger Walkman picture | Installed and seen on the player (at 93%, which looked too large). |
| r9 Walkman at 80%, v1.5 battery icon | Installed and seen on the player. |
| r10 smaller battery icon, volume-dialog buttons | Installed and seen on the player. |
| r11 Zhuyin keyboard, seeking, high-gain mark, BALANCED without format text | Tested in Qt 5.15 (Zhuyin to pinyin for every syllable shape, typing, candidates, switching keyboards, dragging the seek bar). On the player: the dictionary lookup answers in 10–30 ms; seeking was refused by the phone's app (see above); the Zhuyin keyboard did not load (fixed in r12). |
| r12 Zhuyin keyboard on Qt 5.3 | Installed on the player: the keyboard opens and lists candidates. |
| r13 Zhuyin tones | Tested in Qt 5.15 and against Sony's dictionary on a computer (ㄑㄧˋ: 278 characters read qi down to 65). |
| PEQ on the 4.4 mm balanced output | Not tested. The PEQ code passes through any audio format it does not recognise. |
| r40 USB DAC through llusbdac (low latency, no extra screen) | Run on the player from `/tmp` with a Mac (2026-11-30): Sony's USB DAC mode bound llusbdac; 44.1–384 kHz at 16/24/32 bit reached the DAC (64 kHz did not hold, so it is no longer offered); entering and leaving USB DAC through Sony's screen; 10 gadget off/on cycles and 6 route switches while streaming; about 10 cable pulls and a quick wiggle while playing; a full-speed connection (the original llusbdac reboots the Walkman there); the Mac put to sleep (macOS kept the port awake, so a USB bus suspend itself was not exercised). No restart, no hang; playback came back each time. Installed on the player file by file (2026-11-30): the launcher's helper loads the module at every start, before Sony brings USB DAC mode back. |
| r40 Direct switch, format line and level meter on Sony's USB DAC screen; Sony's Direct Source while Direct is on | Tested in Qt 5.15 (`tst_usbdac`, 9 tests). Installed on the player (player d0eb554b…) and checked there: the switch at the title's right in Sony's style switches the route at once; the direct route shows "PCM 96 kHz" and moves Sony's meter; with Direct on, Sony's Direct Source switches on (Sony's overlay on the sound pages, Sound Settings greyed, its switch and Settings' row locked) and the owner's setting comes back with Direct off. |
| r41 package | Installed clean on the player (2026-11-30) over a freshly reflashed Walkman One 01.10 (WM1Z tuning, stock icons): installer SUCCESS; Patchman's player, btrx, wifid and netplayd running; Wi-Fi associated with the Cortex-A7 `wpa_supplicant` and got a DHCP address. **Not yet checked on the player for r41:** the PEQ playback trial (it needs a cable-free start), the touch and scrolling measurements, the fixed-step comparison, YouTube Music and DLNA playback with the relinked netplayd, and the USB DAC through llusbdac. On a computer: `source/tests/test-zx300-preflight.sh` (31 checks, the Qt 5.15 suites included), `check-zx300-members.py`, and the real installer and remover run on simulated players (over r40, over stock Walkman One, and with an install failing part way). |
| r41 Cortex-A7 builds | Each compared with the build it replaces under ARM emulation (QEMU): the PEQ shim's output bit-exact in 14 scenarios, the profile reader and UI helper identical over 3,338 profile records and 37 UI states, qjs, wifid, the wrapper and the album-year builder identical (qjs's math over about 5 million log, log2 and pow inputs), netplayd's decodes of seven formats byte-identical, `wpa_supplicant`, `wpa_cli` and `iw` the same in every run (only OpenSSL's version line differs: it names the new compiler flags). See the [port notes](source/docs/ZX300-PORT.md#cortex-a7-builds-r41). |
| r41 touch and scrolling | Tested in Qt 5.15 on a computer: list flicks (10 cases: Sony's distance, whole pixels), the Home snap (12 cases: a second swipe, taps and holds during a snap), `tst_net` (43 tests). Measured on the player with r40 only (see [Touch and scrolling](#touch-and-scrolling-r41)); **not yet measured with r41.** |
| r42-lite2 package | **Not yet installed on a Walkman.** On a computer: `source/tests/test-zx300-preflight.sh` (36 checks), and the real installers and removers run on a simulated player: Lite on clean Walkman One, over the first Lite and over Nextman 2026.12.31.1441 (none of Nextman's own files left; music, downloads and cards kept), removed (Walkman One's own files back), and Nextman installed again afterwards. |
| Bluetooth, DSD | Not tested, as on the A55 |
| Feature behaviour | Tested by the original author on an NW-A55 with the same player build |

## Open issues (r41)

- While testing r40 on the player (2026-11-30), one tap on the Library button started Sony's SensMe
  Channels: Sony's log shows a Home icon selected right after the tap. How the tap reached Sony's
  Home grid was not found.

## Build the package yourself

Nextman Lite is built from the `nextman-lite` branch. With Python 3, the `cryptography` package and
LLVM, one command does a whole release (the helpers, the version, every hash pin, the package and its
checks):

```bash
sh source/tools/make-zx300.sh WORK out
```

`WORK` holds `upstream/Patchman_NW-A55.zip` (the official v1.5.1 release asset, its SHA-256 checked),
`sysroot-zx300/` (the player's own libraries) and, for more checks, `zx300/HgrmMediaPlayerApp_n`
(Walkman One's player). See the [ZX300 port notes](source/docs/ZX300-PORT.md) for how to extract them.
Nextman Lite needs no NW-ZX500 firmware (it has no DSEE Ultimate). To build only the package from the
tree as it is:

```bash
python3 source/tools/build-zx300.py Patchman_NW-A55.zip out
```

The other programs under `source/targets/nw-zx300/bin/` have their own build scripts and are
Cortex-A7 builds since r41; the kernel modules there are built for the player's own kernel (see the
port notes' [Cortex-A7 builds](source/docs/ZX300-PORT.md#cortex-a7-builds-r41)).
After changing anything under `ui/`, `bin/` or `patches/` there, regenerate every hash pin (r41;
`--check` only reports stale ones):

```bash
python3 source/tools/pin-zx300.py Patchman_NW-A55.zip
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

Patchman is by its original author. See the main [README](README.md#credits) for the full credits.
This port relies on MrWalkman's Walkman One for ZX300. It uses Rockbox
nwztools' UPG format and Wampy's research on Walkman One, and keeps Wampy
compatible. It is not an official Sony, MrWalkman or Wampy release.

## Licence

Nextman's own code is licensed under the GNU General Public License, version 3 or (at your option)
any later version. The full text is in `LICENSE`. These parts keep their own licences:

- **Cinder's code** (in `libsony_peq.so`, the `hagodaemon` wrapper, `sony-peq-profile` and
  `sony-peq-ui`) is under the PolyForm Noncommercial License 1.0.0
  (<https://polyformproject.org/licenses/noncommercial/1.0.0>). It may not be used or distributed
  for commercial purposes.

  Required Notice: Copyright (c) 2026 superwilso (https://github.com/superwilso/Cinder)
- **`llusbdac.ko`** is under GPL-2.0, like the kernel code it comes from.
- **Patchman's original files** remain its author's; upstream Patchman has no licence of its own.
- **Other open-source components** keep their licences, listed with their full texts in
  `THIRD-PARTY-NOTICES.md`.
- **Sony's files** in this package (the Windows updater, the patched player, the audio daemon, the
  boot script and the cassette pictures) belong to Sony and are not under any open licence.

**Source code.** The source for everything Nextman Lite builds is at
<https://github.com/kevin0216/Patchman> (branch `nextman-lite`; the audio-daemon wrapper and album-year
builder are built with `native/build-musl-tools.sh` of branch `zx300-port`, from the sources in this
branch). The USB DAC module is built from Sony's GPL release for the NW-ZX300,
<https://oss.sony.net/Products/Linux/Audio/NW-ZX300.html>, with the sources in `llusbdac-zx300/`.
