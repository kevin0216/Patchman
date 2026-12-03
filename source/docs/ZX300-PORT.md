# NW-ZX300 port notes

How the NW-ZX300 package is derived from Patchman v1.5.1, what was checked,
and how to reproduce every step from the Walkman One download. User
instructions are in [README-ZX300.md](../../README-ZX300.md).

## Result in one paragraph

Walkman One for ZX300 01.10 (inner updater version 3.02) contains the NW-A55
Walkman One 3.02 player that Patchman v1.5.1 was built from, as
`/system/etc/.mod/HgrmMediaPlayerApp_n`. Its `sbin/boot_complete.sh` copies
that file over `/system/vendor/sony/bin/HgrmMediaPlayerApp` on every boot,
unless NPAudio mode is set (`energize()`). `hagodaemon`, `bootswitcher.sh` and
`libMediaStoreServiceClient.so` are also identical to the A55 base. The 43
release payloads therefore apply. The on-device scripts and the package
metadata are re-targeted. r2 adds small top-bar layout edits for the ZX300
(see [Top-bar overlay](#top-bar-overlay-r2)); r3 adds search and a filtered
battery percentage (see [Search and battery](#search-and-battery-r3)); r4 adds
Now Playing for the Bluetooth receiver (see [Bluetooth receiver](#bluetooth-receiver-r4-r5));
r5 answers searches with Sony's own media-store search (see
[Search through Sony's media store](#search-through-sonys-media-store-r5)) and
starts Sony's process framework in the helpers, without which r4's bridge
received nothing; r6 draws search results with the screen's own Sony rows and
styles the receiver panel after Sony's Now Playing (see [Sony styling](#sony-styling-r6));
r8 draws only the drawn parts of Sony's receiver picture, so the Walkman is
almost full size (r7 tried, with a picture size measured from a screenshot
that was 4 px short, and fell back to the old scaling).

## Evidence

| Check | Result |
| --- | --- |
| `HgrmMediaPlayerApp_n` SHA-256 | `f515f75e…49124`, the `input_sha256` in `patches/player.json` |
| `hagodaemon`, `bootswitcher.sh`, `libMediaStoreServiceClient.so` | Equal to `ORIGINAL_HAGO`, `ORIGINAL_BOOT` and the media-client hash in `install.sh` |
| `tools/apply-player-patches.py` on the ZX300 `_n` | Output equals the released `player` payload (`2678b8a5…62ea`) and both external QML files |
| Default image player (`40863ae9…`) | Replaced at first boot. Its 26 patched resources sit at the same offsets. Only the status bar (28 vs 12 px), navigation bar (72 vs 40 px) and option-menu dialog differ, all inside lines Patchman rewrites. It is never the active player after boot. |
| Walkman One update key | ZX300 Walkman One tunings use the `nw-wm1a` Walkman One key and list NW-WM1A/WM1Z, as does the A55 Patchman `SWUpdate.xml` |
| eMMC layout | System p19 and nvp p22 in both Walkman One scripts; `/emmc@usrdata` is tried before the p28 fallback |
| System partition space | About 199 MB free in the Walkman One for ZX300 image. The installer requires 28.5 MB (49,587 KiB from r41). |
| Wampy | Its installer/uninstaller never touch `appcfg`, `bootswitcher.sh`, `hagodaemon` or Patchman paths. Its `LD_PRELOAD` for SoundServiceFw is kept: Patchman's wrapper appends to it (`sony-peq-wrap.c`). Its "Walkman One" player hash `deb923…` (MD5) is the same `_n` file. |
| `tools/nwz-upg.py` | Re-creating both upstream A55 UPGs from their decrypted parts gives byte-identical files |

## What the ZX300 scripts change

`targets/nw-zx300/install.sh` and `remove.sh` are the A55 scripts plus one
`ZX300 PREFLIGHT` block. `target.json` pins the A55 bases they came from.

- Require `/system/etc/.mod/stockrevert/StockRevert_Walkman_One_ZX300.exe`.
  Only Walkman One for ZX300 installs it.
- Require `HgrmMediaPlayerApp_n` to be the supported base (`f515f75e…`).
- Accept the active player as that base, or as the base with Wampy's one-byte
  CUE patch (`deb5e30f…`, offset 2542992 set to 0, outside every
  Patchman-patched resource).
- Refuse NPAudio (`1ab88b1f…`) with a message pointing at `NP=0`.
- Log Wampy's presence and the HOLD advice. Write `Patchman v1.5.1 (NW-ZX300 port)` to `version.txt`
  (with the revision since r13: `NW-ZX300 port r41` now).
- The remover only warns on a missing marker, because every file it restores
  has its own hash check.

From r2 the scripts also pin the rebuilt bundle (size, SHA-256), every changed
or added payload, and the current player in `known_player`. Earlier ZX300
players stay listed, so a newer build installs over an older one. r3 adds two
members to the extraction list and stages them in `$ROOT/ui/search/`.
`BUILD_ID` (the PEQ backend build) and every other check are unchanged, so a
completed PEQ playback check is kept. The remover is unchanged apart from
`known_player`: like the A55 remover it restores Sony's configuration and leaves
Patchman's files inert.

r41 changes the last two points: `BUILD_ID` now follows the PEQ backend's hashes, so the playback
check runs once more (see [Cortex-A7 builds](#cortex-a7-builds-r41)), and the remover also puts
Sony's screen table back (see [Packaging](#packaging-r41)).

## Top-bar overlay (r2)

`targets/nw-zx300/overlay.json` lists the edits and every input and output hash.
`tools/build-zx300.py` applies them with the same line-edit format and helper
functions as `tools/apply-player-patches.py`.

| Payload | Patch | Change |
| --- | --- | --- |
| `player`, resource at offset 6287318 (status bar, slot 2208 bytes, 1691 used) | `patches/5fefd6-status-bar.json`, on top of `patches/qml/5fefd6.json` | Sony's `VolumeBar` is visible again in the Numeric state, as in the original QML. When `visibleBalanceIcon` is true, the 114×46 `ic_volumebar_input_balance.png` canvas is drawn at `scale: 0.75` from x=3, y=−7 (badge ink at x 12–80, y 11–29, under the 8 px bar), and the format label gets `verticalCenterOffset: 8`. |
| `topbar-playbackglyph` | `patches/PlaybackGlyph.json` | The play and pause glyphs use their native ink height (pause 18 px) instead of the 22 px upscale. The 28 px slot is unchanged, so nothing shifts. |
| `topbar-batteryindicator` | `ui/topbar/BatteryIndicator.qml` (r9, r10) | Patchman v1.5's own battery indicator (`385aa1c1…ca76`, first added to this repository in commit `3cd5f6f`): battery outline, white fill, percentage inside, charging bolt and FULL beside it. r10 draws it a little smaller in compact (top-bar) mode: body 24 px high instead of 28, minimum width 50, the percentage at 85% of `numberFontSize`, bolt 19 px, FULL 14 px. It is the only file that differs between v1.5's and v1.5.1's top bars, and it reads the same battery model (`available`, `percent`, `charging`, `full`, `screenOn`, `acquire`/`release`), which the ZX300's filtered `BatteryState.qml` provides. r2–r8 instead patched v1.5.1's half-ring (4 px more room before the percentage). |

The ZX300 reports the 4.4 mm jack as output type `HeadPhone` with
`visibleBalanceIcon` set. v1.5.1 starts the format label at x=12 for
`HeadPhone`, on top of the badge.

The bundle is rebuilt as the release wrote it: ustar, zero uid/gid/mtime,
member order kept, gzip level 9 with mtime 0. The tool first rebuilds the
upstream bundle from its own members and requires a byte-identical result
(`b489cac4…61c3`), then builds the ZX300 bundle. Added payloads are appended
with the same metadata. r13 bundle: `6513cfa8…665f` (9846830 bytes); player
`f4f5d530…8775` (the status-bar edit changed in r11).

## Search and battery (r3)

The device runs Qt 5.3.2 (`libQt5Core.so.5` in the system image), so the new
code is ES5 JavaScript and QtQuick 2.3/QtQml.Models 2.1 only.

**Where the four lists come from.** Resource names are not stored with the
data, so the screens were identified by content:

| Page | Sony QML | ZX300 change |
| --- | --- | --- |
| Album | resource 0x63c7c1 (album rows with artist line; `qrc:/framework` album list) | `patches/63c7c1-album-search.json`: whole-line comments removed (packs to 2729 of 3886 bytes), one `Loader` line added |
| Folders | 0x641ef0 `FolderListView`, used by the eight 151-byte `First…EighthFolderListView` wrappers | `patches/641ef0-folder-search.json`: same (2459 of 3438 bytes) |
| All Songs | 0x6446eb `AllTrackView.qml` = `TrackView { is_exist_initial_char: true }` (91 bytes) | `patches/6446eb-all-songs.json`: replaced by a two-line import of `ui/search/AllTracks.qml` (83 of 95 bytes), which is the same `TrackView` plus the `Loader`. `TrackView` itself (0x64398d, also used by album track lists) is not changed. |
| Artist | 0x642c5e, already Patchman's external `Artists.qml` (photo view) | `patches/Artists-search.json`: one `Loader` line |

The `Loader` line loads `file:///system/vendor/sony-peq/ui/search/ListSearch.qml`
and calls `attach(screen, listView, title_text)`; `AllTracks.qml` passes no ids
and `ListSearch.qml` finds the list view and the title label itself. If the
search file is missing or fails, only the bar is absent.

**`ListSearch.qml`** shows the bar when `controller.screenID` is `AlbumList`,
`ArtistList`, `AllTrackList` or `…LayerFolderList`. It reads the screen's own
`list` model through a `DelegateModel` (as Patchman's `QueueCache.js` does),
240 cached rows per 15 ms tick. A row whose `IsExistContentsCacheRole` is false
is retried (reading it asks Sony's model to load it) and skipped for that
search after about 3 s. `NameQstringRole` and `AdditionalTextQstringRole` are
normalised once per row (case, full/half width, katakana to hiragana including
half-width voiced marks, Latin-1 accents) and cached until the model resets or
rows change. Results are drawn over the list view; tap and hold emit the
screen's `touchListAt(row, name)` and `setScrollPositionResume()` +
`createContextMenu(row, name)`, so Sony opens the original row. The keyboard is
Sony's `qrc:/components/ImePanelPopup.qml` (Sony's 12-key keyboard plugin,
`libsw12keyboardplugin.so`, with the `kncnv*.dic` conversion dictionaries in the
ZX300 image), created over the window with `hasVolumeBar: true`. Its navigation
bar needs Sony's C++ object and is hidden; Cancel and OK remain.

**Battery.** `/sys/class/power_supply/battery/capacity` on this hardware moves
with voltage (the ZX300 kernel uses the `bq24262_wmport` charger driver). The
r3 `BatteryState.qml` (`targets/nw-zx300/ui/topbar/BatteryState.qml`, replacing
the `topbar-batterystate` payload) keeps the raw value in `rawPercent` and the
diagnostic log and shows `nextPercent()`: median of the last three readings
(reset after a gap over 2 minutes); on battery never up and at most 1% per
minute down (unlimited at 10% or below, and after a long gap); on the charger
rescaled from the pre-plug value, `base + (raw − rawAtPlug) × (100 − base) /
(100 − rawAtPlug)`, never down, at most 1% per 30 s up, capped at 99 until
`Full`; upward recalibration on battery only after 10 minutes with all readings
8+ above. The state is saved to `/data/sony-peq/runtime/battery-shown.json` and
reused if the player restarts within 10 minutes.

**Tests** (Qt 5 `qmltestrunner`, run by `tests/test-zx300-preflight.sh`):
`tests/zx300-qml/tst_listsearch.qml` (matching, lazy rows, taps and holds,
keyboard flow with a stand-in popup, model changes, screen IDs),
`tst_battery.qml` (18 scenarios), and `tst_screens.qml`, which loads the four
patched screens written by `prepare-screens.py` from your player with
stand-ins for Sony's C++ components (`tests/zx300-qml/stubs/`).
`targets/nw-zx300/make-patches.py` regenerates every ZX300 patch from the player.

## Bluetooth receiver (r4, r5)

Sony's player shows only the connection state in receiver mode, but
`libBtPlayerService.so` (run by `hagodaemon` as `BtPlayerService`) implements
the AVRCP controller side for the A2DP sink through `libBtCompIf.so`
(`BtAvSnkComponentIf::GetMedia`, `GetPlayStatus`, `SendCommand`,
`SetCurrentVolume`) and exports a client, `BtPlayerServiceClient`, created by
`BtPlayerServiceClientFactory::CreateInstance()` (it calls
`ServiceClientBase::Connect`). No Sony component uses the AVRCP calls.

**btrx** (`targets/nw-zx300/native/btrx.cpp`) is such a client. Facts it relies
on, all read from the device libraries:

| Item | Value |
| --- | --- |
| Listener (`IBtPlayerService::IServiceListener`) | Called by `BtPlayerServiceListenerProxy` on its IPC thread, arguments by const reference. Vtable slots: 0–1 destructors, 2 AvSnkConnectionStatus, 3 AvrcpConnectionStatus, 4 ConnectInformation, 5 ReceiveMedia(type, string), 6 PlayStatus(status, length, position), 7 TrackNumber(string), 8 VolumeDown, 9 VolumeUp, 10 ChangeVolume(uint8), 11 RemoteVersion, 12 SoundStatus, 13 Bitrate, 14 Error, 15 AudioSetting, 16 ReceiveMediaComplete, 17 AudioState, 18 RegisterForAbsVolume |
| `BtMetadataType` | 0 title, 1 artist, 2 album, 3 genre, 4 total tracks (AVRCP attributes 1, 2, 3, 6, 5; table at `libBtCompIf.so` 0x11370) |
| `SendCommand(uint8 op, bool pressed)` | `op` is the AVRCP pass-through ID (0x41/0x42 volume, 0x44 play, 0x46 pause, 0x4B next, 0x4C previous; `AvrcpButton` table at 0x11390); press then release. The service checks the AVRCP connection first. |
| `GetMedia`, `GetPlayStatus` | Answered through ReceiveMedia / PlayStatus; only while AVRCP is connected (status 2) |
| Strings | libc++ `std::__1` 32-bit layout, read and built by hand (no C++ library headers) |

btrx is started by the launcher next to `goto-target` (one per boot, `flock`
on `btrx.lock`), requests the track information on connection and on every
track change, and asks the play position once a second only while the panel
sends `watch` and music plays. It writes `/data/sony-peq/runtime/btrx.json`
atomically and runs one command per file `btrx-cmd.0`–`.7` (inotify). Its log
(`btrx.log`, start-up and the first 64 events) is exported as
`sony_btrx.log` at the next player start. `btrx --probe [command]` prints every
event for 20 s, for testing over ADB.

The receiver screen (resource 0x694701, no root id; `patches/694701-bt-receiver.json`
removes whole-line comments and adds a `Loader`) loads `ui/btrx/BtReceiverPanel.qml`.
The panel finds Sony's title area, picture, device-name label and button by
their properties, and while the AVRCP link is up sets the picture height,
the name's top margin and the button's bottom margin so Sony's content fills the
upper half; it restores them explicitly (Binding's restore behaviour differs
between Qt 5.3 and 5.15).

**Process start-up (r5).** A Sony service client only works inside Sony's
process framework (`libpstcore.so`). r4's btrx skipped it: the IPC driver was
never opened, every call returned 0 without reaching the service, and no
listener event arrived. Sony's player starts the framework through
`libeaselcore` with `pst::core::Framework::StartForApplication(std::function<void()>, true)`;
that opens `/dev/binder`, marks the main thread and starts one receive thread
(`BinderDriver::Loop`). Replies and listener callbacks are queued as jobs, and
the "jobs waiting" callback makes the application run them on its main thread
with `Framework::Pump(true)` (in the player, `libeaselqt` posts QEvent 1000 for
that). The r5 helpers do the same (`native/pstapp.h`): the callback is a
hand-built libc++ `std::function` (16-byte buffer, then the `__base` pointer;
`__base` vtable slots destroy 4, destroy_deallocate 5, call 6) whose target
writes to the main loop's wake pipe, and the main loop calls `Pump`. They leave
with `_exit`, because tearing the running framework down aborts.

Tested on the player over ADB (root and the `system` user, as the launcher
runs it) with a Galaxy Z Fold7 in receiver mode, LDAC: AVRCP status 2, A2DP
sink status 4 (connected) or 5 (streaming); ReceiveMedia for title, artist and
album, also after each track change (TrackNumber); PlayStatus with length and
position in ms; play (0x44), pause (0x46) and next (0x4B) act on the phone, and
the volume keys (0x41/0x42) change its media volume. Disconnecting and
reconnecting the phone gives AVRCP 1 then 2, RemoteVersion, ConnectInformation
and SoundStatus. This phone never sent RegisterForAbsVolume or ChangeVolume, so
the panel shows the volume keys without a level bar.

**Build.** No ARM SDK: `native/build.sh` builds both helpers with Homebrew clang
(`--target=armv7a-linux-gnueabihf -mcpu=cortex-a7`, hard float, freestanding,
no C++ library headers, its own `_start` calling glibc's `__libc_start_main`)
and links with LLD (`ld.lld` or Rust's `rust-lld -flavor gnu`, `--as-needed`)
against the device's glibc 2.23, libpthread, libc++, `libpstcore.so` and the
service client library (`libBtPlayerService.so`, `libMediaStoreServiceClient.so`),
runpath `/system/vendor/sony/lib`. The result is byte-identical between runs
(clang 23.1.4, LLD 21.1.3); `bin/btrx` and `bin/listsearch` are that output.

## Search through Sony's media store (r5)

`libMediaStoreServiceClient.so` (the same file as on the A55) has the client the
player uses: `MediaStoreService::GetInstance()->GetMediaStoreClient()` (returns a
`unique_ptr` through a hidden first argument), then `MediaStoreClient::Search`.
Two overloads are enough: `Search(result_type, IdList&)`, the whole list, and
`Search(result_type, filter_type, std::string, IdList&)`, Sony's keyword search.
The service runs that as `search_str LIKE … ESCAPE '\'` on its own SQLite
database. Values, read from the service on the player (Walkman One 01.10):

| `result_type` | IDs | List |
| --- | --- | --- |
| 3 | `0x83…` | genres |
| 4 | `0x82…` | artists |
| 5 | `0x84…` | album artists |
| 6 | `0x81…` | albums |
| 7 | `0x10…` | songs |

Keyword fields (`filter_type`) accepted per list: albums 4 artist, 5 album
artist, 6 album, 8 composer; songs 4, 5, 6, 7 title, 8; artists 4; album artists
5. Matching is a substring match and ignores case, full/half width and
hiragana/katakana including half-width kana ("ﾓﾅ", "もな" and "モナ" find the
same albums). ASCII `%` and `_` are escaped, but full-width `％` is turned into
`%` after escaping and matches everything, so the helper converts `％`/`＿` to
ASCII first.

The whole list comes back in the order the player shows it: the first rows of
`Search(6)` were compared with the Albums screen on the player and match. A
row's `MainCoverArtRole` is its entry ID (as Patchman's Go to code already
relies on), so the UI can check any loaded row.

**listsearch** (`native/listsearch.cpp`) runs one request per file
`search-req.0`–`.7` (inotify): sequence number, kind (`album`, `artist`,
`track`), the screen's row count, whether row 0 is Sony's "All" row, and the
query. It splits the query on spaces (also U+3000), searches each word in each
field of the list (albums: 6, 5, 4; songs: 7, 4, 6; artists: the list's own),
keeps entries that match every word, and maps them to rows through the whole
list. The list must have the screen's row count (for Artists it tries album
artists, then artists, which follows the player's "Artist list display"
setting); otherwise it answers `list-mismatch`. The answer,
`search-result.json`, holds rows, entry IDs and the first 300 names. On the
player: 14–134 ms per request; a one-letter search over 1,314 songs (1,233
matches) 385 ms. `listsearch --query KIND ROWS ALL TEXT` prints one answer, for
testing. Its log is exported as `sony_listsearch.log`.

`ListSearch.qml` uses it on `AlbumList`, `ArtistList` and `AllTrackList` and
keeps the r3 row reading for folder lists. It falls back to row reading for the
rest of that screen if the helper refuses, does not answer within 1.5 s, or a
result row Sony has already loaded shows another entry ID; the same check runs
again before a tap opens a row.

## Sony styling (r6)

Everything the port draws reuses Sony's own parts where the player has them,
and falls back to a drawn equivalent where it does not (a host test run):

| Part | Sony's source |
| --- | --- |
| Search results | The list screen's own `ListView.delegate`, through a `DelegateModel` on the screen's `list` with `filterOnGroup: "match"`; matching rows are added to the group. Sony's delegate keeps `index` as the row in the whole model, so its own tap (`touchListAt(index, …)`) and hold (`createContextMenu`) open the right entry (tested with Sony's real Album, Artist, Folder and All Songs delegates). A second `ListView` holds Patchman's plain rows: a ListView that has shown an external `DelegateModel` loses its own delegate. |
| Search field | `qrc:/btn_default_normal.png` / `_pressed.png` as `BorderImage` (borders 10), as `GeneralSimpleButton`; `viewstyle.textsize` and `textcolor` (L1, L2) |
| Receiver separator | `qrc:/assets/images/separator_main.png` |
| Transport buttons | `file:/opt2/appresouce/btn_audio_{previous_track,play,pause,next_track}_{normal,pressed}.png`, Walkman One's theme images that Sony's Now Playing (`BasicPlayerControls`, 110 × 110, spacing 10) uses |
| Seek bar | `qrc:/audio_play_track_seek_first.png` (groove), `qrc:/audio_play_track_seek_complete.png` (played part), `qrc:/btn_audio_play_seekbar_current_point_normal.png`; 400 px between 40 px margins, times (75 px, `textsize.M`, L2, Light) centred over its ends, as Now Playing |
| Volume keys | Sony's volume dialog (r10): `qrc:/btn_popup_volume_ctrl_volume_{down,up}_{normal,pressed}.png` (100 × 100, drawn at 76 px), with the label between them in a 180 px area, `textsize.SS`, L1, as the dialog's "VOLUME" |

**Receiver picture (r8).** Sony's connected picture,
`qrc:/bt_receiver/ic_btreceiver_connection.png`, is 480 × 378 px (the PNG at
0x5de529 in the Walkman One for ZX300 player): the Walkman in rows 64–225
(columns 192–287), a transparent gap, and the wireless waves in rows 307–365. The panel keeps Sony's
`Image` in place at opacity 0 (its codec and name labels stay anchored to it)
and draws the two bands from the same source in clipped items, 10 px apart and
at one scale, sized from `sourceSize` (with a fixed height and
PreserveAspectFit, Qt changes an Image's implicit width). A picture of another
size is scaled whole instead. With a phone connected Sony hides its main
button, so no room is kept for it. The receiver screen is 692 px tall on the
player (measured: title 88 px, Sony's bottom bar below the screen); the
divider sits 308 px above its bottom (300 px of controls, 8 px margin), or
halfway, whichever is lower; the transport buttons are 100 px. The Walkman is
capped at 80% of its size (r8's 93% looked too large on the player), against
52% in r6.

## Zhuyin, seeking and high gain (r11)

**Zhuyin keyboard.** The player has Sony's Pinyin and Cangjie keyboards
(`libPinyinSwkb.so`, `libCangjieSwkb.so`) but no Zhuyin. Their dictionary,
`/system/vendor/sony/db/ImePinYin.db`, is SQLite: `IMEChsChar<a..z>(chsChar,
cPY, cFreq)` lists about 30,000 characters by toneless pinyin (ü written `v`),
`IMEChsPhrase` 52,553 phrases, `IMEChtChar*` characters by Cangjie code.
`ui/search/Zhuyin.js` turns a Zhuyin syllable into that pinyin (y/w forms
without an initial, `ㄨㄥ` → `ong`, `ㄩ` after ㄐㄑㄒ → `u`, after ㄋㄌ → `v`);
`listsearch` answers `ime` requests from the dictionary through the player's
`/lib/libsqlite3.so`, ranked by Big5 level (1 frequently used, 2 less used,
then characters Big5 cannot encode, mostly simplified-only forms), then
Sony's frequency. `native/big5level.h` is generated from Python's `big5` codec
by `native/gen-big5.py`. The Zhuyin glyphs come from Sony's
`DFPGothicPW5-BIG5HK` font (40 of the 43 Bopomofo code points and the four
tone marks; U+02C9 is not among them, so the first-tone key reads 一聲).
r11's keyboard did not load on the player: `Zhuyin.js` used `final` as a
parameter name, which Qt 5.15 accepts but the player's Qt 5.3 JavaScript
engine reserves (an ES3 future reserved word), and the search bar fell back to
Sony's keyboard. r12 calls it `rhyme`; a keyboard that fails to load now leaves
its reason in `/data/sony-peq/runtime/search-diag.txt`, since the player's console
output is not logged. The 注音 button is a child of Sony's popup, so it is drawn
in the popup's own layer.

**Tones (r13).** Sony's dictionary has no tones (`cPY` is toneless), so
`ㄑㄧˋ` listed every character read `qi`. `native/gen-tones.py` turns Unicode's
Unihan readings (`kMandarin`, `kHanyuPinyin`, `kXHC1983`; Unihan.zip from
unicode.org, Unicode 18.0, SHA-256 `4c93ea9c…d43e`) for U+3400–4DBF and
U+4E00–9FFF into `bin/zhuyin-tones.bin`: 421 syllables (every syllable in
Sony's tables) and 34,146 character + syllable entries with a tone mask,
270 KB, installed as `/system/vendor/patchman/zhuyin-tones.bin`. The keyboard
asks for `qi4` once a tone is typed; `listsearch` drops characters whose entry
lacks that tone and lists characters without an entry after the rest. Against
Sony's dictionary: qi4 keeps 65 of 278 characters (器 契 棄 氣…), zhong4 25 of
72 (重 眾 種 仲…), ma5 6 of 61 (嗎 嘛…). Unicode's license is in
`targets/nw-zx300/UNICODE-LICENSE.txt` and in README-ZX300.md, which ships with
the package.

**Seeking.** AVRCP 1.x has no absolute seek; `SendCommand` accepts the
pass-through `FAST_FORWARD` (0x49) and `REWIND` (0x48). `btrx` `seek MS` sends
one press per step and a `GetPlayStatus` after each, every 400 ms, until the
reported position passes the target (within 1 s). If three presses move it
less than 2 s each, it holds the key down instead and releases it when the
target is passed, or after 3 s without movement; 20 s at most. `btrx.json`
carries `"seeking"` meanwhile and `"seekRefused"` for 6 s after a seek the phone
ignored. Tested with a Galaxy Z Fold7: its playing app ignored both; while the
key was held the phone reported play status 3 (forward seek) but its position
kept the normal pace and did not jump on release.

**High gain.** Sony's status bar swaps `ic_volumebar_volume_mark.png` for
`ic_volumebar_input_balance_high.png` when `isHighGain` is set. v1.5.1's
`RightCluster.qml` already reads `isHighGain` into `highGain` but never shows
it; `patches/RightCluster.json` shows Sony's image in place of the drawn
speaker then. The BALANCED badge's compact position (`x 3, y −7, scale 0.75`)
now depends on `soundQualityText` being non-empty.

## Wi-Fi, top-bar icon and battery FULL (r14)

**Driver.** The ZX300's kernel has `CONFIG_WIRELESS` but no `cfg80211` and no Wi-Fi driver; Sony's
WMT driver for the MT8590's radio is loaded (`mtk_stp_wmt_soc`, `mtk_wmt_detect`). The four missing
modules (`compat`, `cfg80211`, `mtk_wmt_wifi_soc`, `wlan_mt`) are built from Sony's NW-ZX300 GPL
kernel source, configured from the player's own `/proc/config.gz`, with Cinder's three patches, by
`wifi-zx300/build.sh` (Docker, every input pinned; two builds byte-identical); `wpa_supplicant`
2.12, `wpa_cli` and `iw` are static (musl). Details and measurements: `wifi-zx300/README.md` and
`wifi-zx300/FINDINGS.md`. The binaries are `targets/nw-zx300/bin/wifi/` and `bin/wifid`.

**wifid** (`native/wifid.c`, from Cinder's `cinder-wifi.c`; static musl, built with the
wifi-zx300 toolchain) is installed setuid root, group `system`, mode 4750, and started by the
launcher (one per boot, `flock`). It takes one command per file from the player's QML
(`/tmp/patchman-wifi/ui/cmd.0`–`.7`: `on`, `off`, `scan`, `join` + SSID hex + password,
`connect`, `forget`), talks to wpa_supplicant over its control socket, and writes
`/tmp/patchman-wifi/ui/wifi.json` (state, SSID, signal, Sony icon level 1–4, address, scan list,
saved list) only when it changes. Saved networks and the switch live in `/data/sony-peq/wifi`
(root, 0700). Facts it relies on, measured on the player (2026-11-28):

| Fact | Consequence |
| --- | --- |
| Powered off and on again through `/dev/wmtWifi` with `wlan_mt` kept loaded, the driver removes and re-creates `wlan0` (new ifindex), joins, and passes data (r15 measurement; r14 believed otherwise, see below) | The radio is powered off and on; the driver is loaded once. |
| The driver answers wpa_supplicant's `SIGNAL_POLL` with RSSI −9999 | The signal comes from `iw dev wlan0 link`. |
| busybox `udhcpc -b` blocks for its first attempts (up to 24 s) | It is started without waiting; children are reaped each tick. |
| `/tmp` is a 32 MB tmpfs; `/dev/snd` and `/dev/wmtWifi` belong to `system` | State in `/tmp`, not on the eMMC. |

**r15** (only `bin/wifid` changes). r14's "no data after off and on" was the DHCP client: wifid
found its client through udhcpc's pid file, which names only the newest, so `off` left older
clients running, bound to the destroyed `wlan0`; on the next `on` a live pid kept wifid from
starting a client on the new interface, and every extra client runs `deconfig` (address
0.0.0.0) as it starts. Measured on the player: after two cycles, three `udhcpc` for one `wlan0`;
with them killed, a fresh client got a lease in 3 s on a driver powered off and on without a
reload. r15 finds clients by `/proc/*/cmdline` (`/xbin/busybox udhcpc -i wlan0`), stops all of
them at `off` (SIGKILL after 1 s), starts one only when none runs (3 s grace after a start), and
stops and restarts it if `wlan0`'s ifindex changes under it. The driver is no longer reloaded per
cycle. Watchdog in `tick()`: joined with no address for 20 s → DHCP restarted; 20 s more →
radio off, `wlan_mt` unloaded (retried 5 s, checked against `/proc/modules`), on; then a message.
Failures append the kernel's last Wi-Fi lines (`klogctl`, lines with "ssid" dropped) to
wifid.log. Open: one access point of the owner's network (2.4 GHz channel 1, strongest where the
player sat; seven BSSes from five devices share the name) completes the handshake and delivers
group-addressed frames but nothing else for the player (no DHCP offer even with `-B`, no ARP
reply), also from a fresh power-on; the channel-4 AP works. `mtk_cfg80211_connect` gets no BSSID
and the driver joins by RSSI. A `bssid=` pin steers it but the join comes a minute or more later,
so steering away from such an AP is not shipped.

**UI.** Settings (0x649c14, on top of the v1.5.1 edit; 3,616 of 4,859 bytes) gets one `Loader` line
after the Bluetooth category (`ui/wifi/WifiRows.qml`: Sony's `SettingItemCategory` and
`SettingItemNormal`), a `wifiPanelLoader` for `ui/wifi/WifiPanel.qml`, and `closePeqPanel()`
closes that panel first (the window's back handler already calls it). The page copies Sony's
Bluetooth screen (0x68a5fe): `ScreenTitleArea`, a `SettingItemCheckbox` switch, the name/address
labels (`SCmnLabel` is a `Text`), the 392 px `GeneralSimpleButton` with
`ic_bt_device_searching_anim1–8.png`, `separator_sub.png`, rows with `list_full_pressed.png` and
`separator_sub2.png`, and Sony's keyboard (`ImePanelPopup.qml`, `imeType: "English"`). The player
carries Sony's Wi-Fi status icons, unused on the ZX300 (`stat_sys_wifi_active_signal_level_1–4.png`,
`stat_sys_wifi_not_connected.png`, named in the resource table beside `stat_sys_bluetooth.png`);
`ui/topbar/WifiGlyph.qml` draws them at their own size in RightCluster's wireless row.
`BatteryIndicator.qml` writes FULL inside the battery at Full (the label beside it is gone).
`tests/zx300-qml/tst_wifi.qml` (fixture from `prepare-wifi.py`, stand-ins in `wifi-stubs/`) covers
the state file, every page action and its command file, Back, the icon and FULL.

**Spotify: not included.** librespot 0.8.0 was built (static, rustls, `spotify-zx300/`) and run
on the player as a Spotify Connect receiver, audio through Sony's `/bin/aplay` on `hw:0,4`
(a static tinyalsa writer did not keep time against this kernel). The account authenticated, both
through the phone's Spotify app and through librespot's OAuth sign-in with 2FA, and Spotify refused
the audio key for every track (15 of 15, `error audio key 0 1`; librespot issue #1649). Nothing
in the package refers to it.

## Network player and top bar (r16)

**netplayd** (`netplay-zx300/`, Rust, static musl, built by `netplay-zx300/build.sh`) runs as the
player's own user (it needs only the `inet` group the player has), started by the launcher with
`>/data/sony-peq/runtime/netplayd.log` (exported as `sony_netplayd.log`); settings in
`/data/sony-peq/runtime/netplay.conf` (`/data/sony-peq` itself is root's). It talks to the QML
through `/tmp/patchman-net` (commands `cmd.0`–`.7`, `state.json`, `page-ID.json`, `art/`).
YouTube Music: WEB_REMIX browse/search/next for the layout, the visionOS player client
(`clientName VISIONOS`, `1.02`, id 101) for itag 140; on "Sign in to confirm you're not a bot" or
a 403 it stops and makes no stream requests for 15 minutes. DLNA: SSDP on 0.0.0.0:1900
(SO_REUSEADDR, joined on wlan0's address), HTTP on the first free port from 49494, AVTransport /
RenderingControl / ConnectionManager with GENA. Output: `/bin/aplay -D hw:0,4` (then hw:0,0),
S16_LE stereo at 44.1 or 48 kHz; a busy device is retried for 6 s.

**Home.** The library grid (`qrc:/components/LibraryIcon.qml`, 0x5f7d91, compressed, slot 4,222,
on top of the v1.5.1 edit; 3,128 bytes after r16) gets `extraCount`/`baseCount`, counts the extra
tiles in `p.iconCount`, and loads `ui/net/LibraryTiles.qml`, which draws the two tiles in the cells
after Sony's (Sony's `back_color` under the theme-style 220×88 image, the label at the grid's own
size; images from `native/gen-net-icons.py`). The Home screen (`qrc:/sid_0901_library/
Contents.qml`, 0x633519, **uncompressed**, slot 5,753; 4,350 bytes after r16; whole-line comments
dropped) loads `ui/net/NetHome.qml` and gets `openNetPanel(key)` and `closePeqPanel()`. NetHome
places the YouTube Music / DLNA page in the player window from y 54 to the navigation bar (over
Sony's mini player; Sony's Back reaches it through `closePeqPanel()`), and shares the output:
when netplayd's `want` rises while `playerWindow.basicPlayerControls["playState"]` is true it emits
Sony's `playButtonClicked()`; when that state turns true while netplayd plays it sends `yield`.

**Top bar.** RightCluster (ZX300 edit) has a NetState (`compactNetState`), sets PlaybackGlyph's new
`overrideName` to Sony's play or pause image while the network player is active, and exposes
`netFormat`/`netHiRes`, which the status bar (0x5fefd6 edit) shows instead of Sony's
`soundQualityText`/`isHighResolution` (yellow for hi-res, as Sony). Spacing 8 → 6 px (groups and
wireless row), volume padding 12 → 4 px; WifiGlyph cropped to its ink (x 14–34 of 38 px); the
high-gain mark scaled 1.25× and cropped to its ink (22×18 at 4,3 of 30×28 → 28×23). Battery body
22 px, text 0.8× the volume size, centred on the cap height (`baselineOffset − 0.35 em`).

**Tests.** `tests/zx300-qml/tst_net.qml` (fixture `prepare-net.py`, which also builds the patched
top bar): NetState, page rows and actions, Back, page errors, the DLNA switch, tile cells, the
hand-off with Sony's player, and the top bar's glyph and format. Every patched resource also
passes `qmllint`.

**r17.** r16 put the YouTube Music and DLNA pages on Sony's player window (`cassetteMainWindow.cassettePlayerWindow`); on the player they were created (netplayd received their page requests) but never seen. r17 puts them on the window's top-most item, as ListSearch's and WifiPanel's keyboards (proven on this player), y 54 to the navigation bar, z 900; each opening appends a line to `/data/sony-peq/runtime/net-diag.txt` (the page's parent chain with geometry and visibility, and where it is on screen, then again 1 s later). netplayd writes the format as the status bar shows Sony's ("FLAC 48 kHz / 24 bit", seen on the player) and leaves a command file without its final newline for the next round (up to 2 s).

**r18.** r17's diagnostics on the player showed why r16 failed: `cassettePlayerWindow`, read once when Home loaded, was Sony's `InitialWindow` (480×800, `visible false`). NetHome now reads it live (`liveWindow`, falling back to `windowArea.cache["Player"]` as FrameWork's cassette code does) for Sony's play state, its play button and the navigation bar. netplayd drops duration segments ("2:29") from the album it takes from a search row's byline. The page closes when `screenController` leaves the screen it was opened on (`screenIDChanged`/`updateScreen`), since on the root item it would otherwise stay over every screen; while it is open, a MouseArea over Sony's Back button (x 0–120 of the navigation bar, z 950) sends Back to it, whatever state Sony's Back button is in on Home.

**r19.** YouTube sign-in from the owner's phone or computer (netplayd `pair.rs`, `auth.rs`, `jsc.rs`; `netplay-zx300/README.md` has the design). New payloads: `qjs` (QuickJS-ng 0.18.0, static ARMv7 musl, `$PM/qjs`), yt-dlp/ejs 0.8.0's `yt.solver.lib.min.js` and `yt.solver.core.min.js` (`$PM/yt-solver/`), and `ui/net/SignInView.qml`. MusicPanel's Home gets a Sign in row under Search (red when YouTube's player needs preparing again) that opens the sign-in view over the list; while it is shown netplayd serves the pairing page, and leaving it (Back, another screen) sends `signin-stop`. The remover deletes `/data/sony-peq/runtime/youtube-session` and `yt-player/`. No Sony resource or member patch changed. `tst_net` adds the sign-in flow (row, address and code, Back, Home reload, Sign out, page closing with the screen).

**r20.** On the player, r19 signed in but every song was refused with "The page needs to be reloaded." (both TV clients). The cause was the request, not the player code: YouTube now wants a TV client to name its device, as yt-dlp's `tv_samsung` client does (PR 17723). netplayd asks as that client first, sends the account's user session id in the SAPISIDHASH header (`…_u`) and the visitor id, as yt-dlp does, and keeps the plain TV client as a fallback. The solver no longer has netplayd read or copy the prepared player (QuickJS loads it), runs with `oom_score_adj` 1000 under a 64 MB heap limit, and starts only with ~96 MB spare; netplayd runs at 300. A test of the r19 path beside Sony's player restarted the Walkman once (orderly restart by Sony's `fr_job`, the player log cut mid-line); the r20 path was then measured on the player at 51 MB with ≥ 61 MB left. SignInView hides its "keep this screen open" hint once done.

**r21.** On r20 every signed-in song was refused by the 96 MB memory check (79–90 MB spare beside Sony's player and Wampy). Compiling the 3.6 MB prepared player was most of a solve's memory, so `jsc::compile` now compiles it once per version to stripped QuickJS bytecode (`.qbc`, loaded with `bjson.read` and `std.evalScript(fn, {eval_function: true})`; /data is noexec), and each solve calls `_result.n`/`_result.sig` from it: on the player 42 MB once, then ~8 MB and 0.45 s a song (r20: 51 MB, ~5 s). A refusal or a memory kill stops playback with "short of memory" instead of trying the signed-out client. A player version without a prepared file uses the newest prepared one. ZRAM was tried by hand (128 MB) and crashed the kernel (`zram_slot_free_notify` sleeping in atomic context); it is not used.

**r22.** On r21 the first signed-in song after start-up stayed on Loading: the low-memory killer stopped the compile (cache was 11 MB two minutes after boot) and, in the same pass, netplayd ("cache below limit 49152kB for oom_score_adj 15" for both). This kernel's first level takes every process at oom_score_adj ≥ 15, so r20's 300 for netplayd made it a target; it now keeps 0 and only QuickJS asks for 1000. `netplayd serve` supervises the daemon (restart after 2 s, at most 5 starts in 10 minutes). A background thread compiles a prepared but uncompiled player two minutes after start when 64 MB are spare; compiles take a lock. Stale `netplay-jsc-*.js` in /tmp are removed at start.

**r23.** The launcher (`launcher-helpers.json`, from `src/runtime/player-launch.sh`) no longer starts Sony's player when USB is connected (upstream read `android_usb/android0/state` and `power_supply/usb/online|present`, so a charger counted). It starts it when the HOLD switch is on at start-up: `/sys/module/wm_key/parameters/hold_key_value`, the parameter Sony's `libKeyService.so` reads (the key driver `wm_key.ko`, "Sony ICX Key Driver"), read 1 with HOLD off and 0 with HOLD on on the player. Unreadable means Patchman's player. `boot-guard.sh` still defers the first PEQ playback check on USB starts. The installer pins the new launcher and accepts it as a known launcher.

**r24.** netplayd `library.rs` keeps Recently played (100), Favorites (500) and search history (20) in `ytm-library.json`; pages `library recent|favorites|searches`, commands `fav`, `fav-now`, `queue-add` (an album's or playlist's songs are fetched), `search-forget`, `search-clear`, `autoplay`; rows carry `fav`, the state `autoplay` and `favNow`. The engine gains `Insert` (Play next / Add to queue) and Autoplay (YouTube Music's up-next after any queue's last track; netplay.conf `autoplay`). Wake locks (`/sys/power/wake_lock`, writable by all on the Walkman) while a track loads and while the output is open; a failed write opens the output again once. The account's name is fetched again when Home opens. QML: NetHome draws Sony's `btn_navi_back_*` and `btn_audio_navi_player_*` images over Sony's navigation bar (C++ `NavigationBar`, found by its image sources at run time, else 120 px slots), opens Now Playing from the go-to-player button while the network player is active (on Home or with a page open), and hides the page while `dialogManager` shows a dialog (`dialogOpen` … `closed`/`accepted`/`rejected`/`dialogInitialize`); RowOptions.qml, QueueView.qml; page and Now Playing transitions. Research for routing network audio through Sony's sound service (DSEE, effects): only a `libSoundService.so` music track (as Sony's BT, USB-DAC and FM players use) is realistic; not built yet.

**r25.** On r24 the screen going off stalled playback: the kernel logged `snd_pcm_playback_ioctl1 error:-5` and `mt8590-afe.c lp_cmd_excute … CM4 not respond?` from aplay on hw:0,4 (`cxd3778gf-icx-lowpower`, run by the MT8590's Cortex-M4); hw:0,0 (`cxd3778gf-hires-out`) kept playing with the backlight at 0 (measured), so output.rs opens hw:0,0 first. NetHome finds Sony's main window (the item holding the `qrc:/framework/Dialog.qml` loader, from Home upwards) and puts the page and the button catchers there at z 1, raising Sony's popup, dialog and overlay layers (z 0, stacked by order) to z 2; `dialogManager` signals now only disable the catchers. The go-to-player catcher follows the lowest visible `NavigationBar` under Sony's main window (re-placed on screen changes and every 1.5 s while it applies) whenever the network player played last (`lastSource`, set when either player starts) and Sony's is not playing. NowPlaying keeps a seek target until the reported position is within 1.5 s of it (5 s at most) and netplayd reports a seek target before seeking; dragging Now Playing down past a fifth of its height (or flicking) dismisses it. Icons: `qrc:/ic_option_add_to_bookmark.png`, `qrc:/ic_option_add_to_playlists.png`, `file:/opt2/appresouce/btn_music_library_filter_recently_added_normal.png`. `tst_net` adds gestures (17 tests).

**r26.** `native/sstrack.cpp` (built by `native/build.sh` like btrx, against `libSoundService.so`; 6 KB) plays raw PCM from stdin as a music track of Sony's sound service, so Sony's effect chain applies. Calls and fill are AudioInPlayerExhal's (`libAudioInPlayerService.so`): `SoundService()` (32 bytes), `CreateTrack(music = 0, TrackParam, &err, {})` returning a `unique_ptr<AudioTrack>` through the hidden result pointer; `TrackParam` (0x64 bytes): rate +0, bits +4, channels +8, 2 at +0x0c, 1 at +0x28, bytes per sample +0x2c, 1 at +0x30 and +0x34, 3 at +0x38, the rest 0; then through the vtable (ZX300 `AudioTrack` vtable, from the object's pointer): Init +0x08, GetTrackEnvironment +0x0c, Start +0x10, Write(TrackBuffer{ptr,size}, &written) +0x14, Drop +0x2c, Stop +0x30, delete +0x04. Track types: Music, Beep, Mic, Hfp, Mrmcloop; only Music runs through the effect chain to the jack. On the player: with Sony's player paused, `/dev/shm` holds `MappedShmHolderTK_MUSIC_PID_482_…` (PlayerService) and CreateTrack answers err 1 at once (the service has one music track per type); sstrack then exits 2 and netplayd uses aplay. Sony's app releases its track only through its own function switch (`dmpapp::FunctionMgr::reqSlelctFunction`, `AudioSourceMgr` suspend, `PlayControllerWrapper::Suspend/ClosePlayer`), not exposed to QML; `libPlayerServiceClient.so` has `PlayController::Suspend/Resume` (next step). sstrack deletes its track on end of input, SIGTERM/SIGINT/SIGHUP (main loop) and crash signals (handler), and ends with `_exit` (a normal exit crashed in Sony's framework teardown, exit 139); netplayd stops it by closing its input and SIGTERM, with SIGKILL only after 3 s.

**r27.** On r26 Sony's sound service refused sstrack even right after a restart: Sony's app activates its music source when its database update ends (`AudioSourceMgr … Activated [kSounderMusic]`, `notifyPlayerReady`, `notifyPlayState(kPause)`) and PlayerService then holds `TK_MUSIC`. The app's music player controller is named `MusicPlayerNode` (`QString::fromAscii_helper` literals in HgrmMediaPlayerApp at 0x3e61f7; also `LanguageStudyNode`, `SensMeNode`). A `PlayerService::getPlayController("MusicPlayerNode")` from another process creates a separate controller (`Suspend` answers 5, the app's track stays); that controller was never deleted, and when Sony's player next played, Sony's `fr_job` restarted the Walkman. That route is dropped; sstrack is rebuilt without it. USB: with the screen off the kernel's autosleep suspended with USB connected (`[AUTOSLEEP] pm_suspend`, `usb usb1: bus suspend`, `BQWMP: PHY off`, the gadget's functions disabled, `icx_usbconn … DISCONNECT`); netplayd now holds the wake lock `patchman-usb` while `/sys/class/android_usb/android0/state` is `CONFIGURED` (re-read on every pass of its loop). The drop seen once with the screen on, about 216 s after start-up, is Sony's `UsbMgrServiceFw` rebinding the gadget (mass storage, adb) once.

**r28.** The track hand-off and the side buttons, from inside Sony's app. `libpm_apphook.so` (`native/apphook.cpp`, built by `native/build.sh` without an SDK, looking every Qt and Sony function up with `dlsym`) is preloaded by the launcher into the modified player only; there it drops itself from `LD_PRELOAD`, so the app's child processes do not load it (they did in a first test and re-created its FIFO). It wraps two libQt5Core functions the app imports: the string `QObject::connect` (FunctionMgr's constructor connects its own `reqSlelctFunction(FunctionId)` to `onReqSelectFunction(FunctionId)`, and three objects connect `keyEventSignal(HardKey, HardkeyEventType)`) and `QMetaObject::activate`; both pass everything on unchanged except what is described here.

- *Functions.* `kFuncMusicPlay` 0 … `kFuncBtReceiver` 6, `kFuncNone` 7 (the app's own name table, `FuncControlImpl`). `onReqSelectFunction(kFuncNone)`, invoked with `Qt::BlockingQueuedConnection` (no registered argument type needed), inactivates the music player (`FunctionMgrInActiveWaitingState … function(7)`, `EnterFuncMode(7)`), which frees `TK_MUSIC`: sstrack's `CreateTrack` succeeds (tested). Back to 0 the app reactivates `kSounderMusic` paused on its song (`notifyPlayerReady`, `notifyPlayState(kPause)`). The app stores the function through `FuncMgrService::SetBootFuncMode` (DmpConfig), so after `notifyChangeFunction(7)` the hook calls `SetBootFuncMode(0)` itself (libFuncMgrService.so; its client object is empty). While FunctionMgr is busy — its database update (`state(3)`, `FunctionMgrLifeCycleConfirmState … SelectFunction() is not execute`), a memory card being mounted with Sony's "SD card was not removed safely" dialog open — selections answer 2 and are applied later; a keeper thread asks for the music function again every 2 s until it is back. After its database update ends and when its screens go back to the player (`[EndUpdateDB]`, `[Back]`, `[SettingTop]->…`), the app emits `reqSlelctFunction(0)` itself; while netplayd holds the track that emission is held back. `reqSelectItem` / `reqSelectSounder` (a song or SensMe channel picked) are not: the hook first writes `yield` for netplayd and waits up to 1.5 s for sstrack to end. netplayd asks for `none` before sstrack opens (about 100 ms on the player) and for `music` 1.5 s after the last sony output closed.
- *Keys.* `HardKey` 4 play/pause, 5 next, 6 previous; `HardkeyEventType` 1 press, 2 short release, 3 long press, 5 repeat, 4 end of a long press (logged with keys injected into `/dev/input/event4`, codes 28, 106, 105 as in Wampy's GLFW patch). While netplayd says `keys net` (something playing, paused or loading), these keys' emissions are not passed on (the relays never see them) and a short press becomes `toggle` / `next` / `prev`, a long press or repeat of next/previous `seekby ±5`, written as `/tmp/patchman-net/app-N` files that netplayd reads like the QML's `cmd.N`.
- *Tested on the player* (2026-11-29, the same files installed by hand): YouTube Music started about 60 s after a restart played through `sony` (Sony's processing) while Sony's database update ended and its request was held back; next, pause (Sony's player had its track 1.5 s later), resume (track back in 100 ms), hold next (five `seekby 5`), stop. A first try of holding back requests together with the SD-card dialog left the app answering 2 until the dialog was closed; the keeper thread covers that case.

**r29.** Installed r28 on the player: YouTube Music through `sony` with the app on `kFuncNone`, side buttons (next, pause, resume, hold next, previous) as above. A resume 5 s after a pause found the app still reopening Sony's player from the pause's hand-back: `none` was answered 2 and the app stayed on its music function (the track was still free, since a reopened player takes `TK_MUSIC` only when it plays, so sstrack got it). The keeper thread now also asks for `kFuncNone` again every 2 s while netplayd holds the track, and `reqSelectItem` / `reqSelectSounder` make room whenever netplayd asked for the track, not only once the app is on `kFuncNone`.

**r30.** On r29 the owner saw Sony's database update loop. Every `EnterFuncMode(7)` is followed at once by `AppSystem trigger 9` → state 3 (`StartUpdateDB`), and the way back by error `kMid0049` (the "SD card was not removed safely" dialog), `[UsbConnect]` (the USB mass-storage page, a computer being connected) and `AppSystem trigger 12` → another update; `exfatfuse` was restarted (the SD card handed over and back). The app treats `kFuncNone` like USB mass storage. A pause and resume switched twice, and the keeper's retries during the updates chained them. With the hook idle the triggers stopped (24, unchanged over a minute). r30 removes the function switching from the hook and netplayd: sstrack is used when the track is free, otherwise aplay as in r27. On the installed r30 sstrack was refused (`CreateTrack err 1`) without Sony's player having played: the times it got `TK_MUSIC` on r28–r29 were after the function switches, which reopen Sony's player without its track until it plays, and after Sony's player was stopped by a database update. Installed r30 (2026-11-29): side buttons (play/pause, next) worked, Sony's update triggers stayed at 8 over two pauses and resumes, output `hw:0,0`. The hook keeps the side buttons and, while sstrack runs, stops the network player when a song is picked in Sony's player. `/data/sony-peq/runtime/netplay.conf` had `sound_service=off` set by hand on the player meanwhile; it is removed again after r30 is installed.

**r31.** The track at the player level. `PlayerService::GetInstance()` in the app's own `libPlayerServiceClient.so` lists three controllers, named `StandardPlayer`, `SensMePlayer` and `LanguageStudyPlayer` (not `MusicPlayerNode`). `PlayController::Suspend()` on `StandardPlayer` freed `TK_MUSIC` and `Resume()` took it back, but under the app (a play while suspended gave `track_error:1` and dialog `kMid0000` before the app reopened the player). The app's own route: each audio player's facade connects its signals `reqOpen(TrackSequenceModel*,PlayState,int)` 0, `reqClose()` 1, `reqSuspend()` 2, `reqResume()` 3, `reqPlay()` 4, `reqPause()` 5, `reqPlayPause()` 6, … to its own `OnReq…` slots (the player thread); the app suspends that way during its database update (`AudioPlayerImpl` state 11 or 5 → 1, `OnNotifySuspendedService error : 2` from StandardPlayer) and resumes after it (1 → 5, paused on its song). The hook finds the facades from `connect(x, "2reqSuspend()", x, "1OnReqSuspend()")` (the first is StandardPlayer's: it emits `reqOpen` at start-up and Sony's play/pause goes to it) and emits `reqPause` + `reqSuspend` on `release`, `reqResume` on `restore` (`invokeMethod(…, Qt::DirectConnection)` on the signal from the hook's thread; the connection to the player thread is queued). While the track is the network player's, any other request from the app to a player (open, play, play/pause, seek, next, …) makes the hook write `yield`, wait for sstrack to end (450–550 ms measured) and resume Sony's player before it passes; the app's own `reqResume` is held back while the hook has the player suspended, and `reqClose` ends the hook's suspension. netplayd asks for `release` when sstrack is refused and tries it again (100–600 ms steps), and for `restore` 1.5 s after the last sony output that played closed. Tested on the player (same files installed by hand): Sony's player playing, YouTube started → Sony paused and suspended, YouTube through `sony`, Sony's level meter moving with it; pause → Sony's player had its track 1.5 s later; resume → suspended again; pause and resume 1 s apart → no hand-back; Sony's on-screen play while YouTube played → YouTube stopped, Sony played its song; Sony's update triggers unchanged (3) for the whole boot. The hook's `flush` command flushes the app's buffered log (stderr) for tests like these.

**r32.** Installed r31: Sony's player playing, YouTube started → `sony`; pause → Sony's player had the track again; but the resume 5 s later fell back to `hw:0,0`: sstrack's `CreateTrack` was not refused but left unanswered past netplayd's 3 s (Sony's player had reopened 3.5 s before), so netplayd never asked for `release`. netplayd now asks for `release` before every sstrack start and retries on a refusal or no answer, and gives an sstrack that never answered 8 s (not 3) to end before SIGKILL, since one killed inside its track request could leave the track allocated. Also seen: `AppSystem trigger 0` (not a database update) with the app suspending its own paused player (5 → 1).

**r33.** Installed r32: DSEE HX confirmed by the owner (switching it off and on interrupts the song for a moment, as on Sony's own player). Changes from the owner's list:
- *A skip left the end of the last song audible.* netplayd keeps one sony output across songs of the same rate; up to about 0.6 s of the old song was still queued (the pipe, up to 64 KiB, and the sound service's queue, `GetTrackEnvironment` reporting 40960 bytes). sstrack now flushes on SIGUSR1: it reads its pipe away without waiting, calls the track's `Drop` (vtable +0x2c) and `Start` (+0x10), and prints `flushed DROP START` (`flushed 0 0` on the player; writing went on normally). netplayd flushes on next, previous, a jump in the queue and a seek, not at a natural end; aplay outputs are restarted instead. (Android's toolbox `kill -USR1` sends signal 0 — use `kill -10` when testing by hand.)
- *Now Playing answered a tap a second or two late.* The page read state.json once a second; netplayd's loop slept a second while playing and was not woken by the player thread; a pause closed the output before saying "paused"; and only the text before `"pos"` was compared to decide whether more than the position had changed (fields after it waited up to a second). Now: the page changes its own state at once on a tap (play/pause, shuffle, repeat are kept over netplayd's older readings until netplayd agrees or 2 s pass), reads six times at 150 ms after each command and every 0.5 s while active; netplayd's loop wakes every 0.2 s while playing, paused or loading, says "paused" before it closes the output, and compares the state without the position's value.
- *Shuffle and repeat.* `shuffle on|off` reorders the queue after the current song (Fisher–Yates) and keeps the order before, to put it back (stable, songs added since stay after); a new queue with shuffle on starts with the chosen song and shuffles the rest. `repeat off|one|all` (Sony's RepeatMode numbers 0, 1 track, 2 all): one seeks the same stream back to 0, all wraps the queue and stops Autoplay and radio from adding songs. Both in netplay.conf. Now Playing draws them as Patchman draws them on Sony's player screen (r34: the same canvas paths as `src/ui/controls/ShuffleButton.qml` and `RepeatButton.qml`; Sony's own `btn_audio_play_…shuffle/repeat_…` images, plain and `hp_amp`, are an older style Patchman replaces — extracted from the app, they are a swirl and a U-turn arrow).
- *Up next as Sony's playing list* (the "scheduled list" screen, `ic_music_play_scheduled_list_current_contents_indicator.png`): titled "Up next" (Sony's own title, string 020030, is translated only in its own file's QML context; from Patchman's file it showed "020030" on the player), rows 84 + 1 px with the number, the title (L) and the artist (S), the current song's format and every song's length on the right, Sony's indicator under the current song's number, `list_full_pressed.png` and the right-hand fade masks; Autoplay as the list's footer.

**r34.** Installed r33 on the player: pause shown in state.json 0.46 s after the command and resume (through `sony`) 0.76 s after; next, seek (60 → 63.7 s) without a flush complaint; shuffle on reordered only the songs after the current one and off put back the exact order; repeat and shuffle kept in netplay.conf. Seen on the screen: the plain `btn_audio_play_shuffle_…` / `…repeat_…` images are a different style from Sony's player screen (crossed arrows, a rectangular loop), and the list's title showed "020030". r34 titles the list "Up next" and switched to the `hp_amp` image set, which turned out to be the same artwork (installed and seen on the player).

**r35.** Sony's own `btn_audio_play_…shuffle/repeat_…` images, both sets, are a swirl and a U-turn arrow (extracted from the app binary's resources: PNGs of 65×110 and 65×61). The crossed arrows and rectangular loop on Sony's player screen are Patchman's own (`src/ui/controls/ShuffleButton.qml`, `RepeatButton.qml`, canvas paths, used when not in Sony's simple mode — only the headphone-amp screen uses simple mode). Now Playing draws the same paths.

**r38.** *The screen stayed black after it went off during network playback* (reported on r37: "the screen goes off and never turns on again"; music went on, no button worked until a restart). Caught live on the player and then reproduced at will: YouTube through `sony`, the screen times out (PowerService `SetStatus: kPartialWakeup`), and from then on no power press brings `kPowerOn`; a USB plug or unplug does (PowerService's own path). Nothing was hung (every Sony thread idle in poll or futex; no late_resume started after a press, while the USB-triggered one ran its whole chain; the wlan hooks only log "Skip", `CFG_SUPPORT_WOWLAN` off). Sony's app log (its stderr, kept by the launcher in `/data/sony-album-test/run/player.log.part`; the newest 4 KiB is still in `busybox head`'s buffer, readable from `/proc/<pid>/mem`) shows why. 10 s after the screen goes off with nothing of its own playing, PowerSave's AutoSleepTimer fires (`AutoSleepTimer up`, `suspend`, `AppSystem state change 1 -> 2`, `SystemResumeImpl Suspend()`) and AudioSourceMgr waits for every audio source to stop; normally Sony's player thread logs `AudioPlayerImpl State Change 5 => 1`, then `kSuspend woke up`, FunctionMgr `Suspend()`, `OnSuspend`, and PowerService `kWarmSleep`. A player the hook had already suspended (r31) makes no transition, so the sequence never finished: the app stayed half asleep, and each press logged `Power Key event` and `ResumeProcess()` with no effect. Sony's own playback avoids the timer by voting through PowerSave's `onPowerSaveNotify(PowerSaveTrigger)` slot, which the music source's `PowerSaveNotify` signal reaches: trigger 39 when it plays (`index:1, trigger:39, onoff:0`, and the timer logs `not start:disable`), 40 when it pauses. apphook now finds PowerSave by its string connect and, on the app's main thread (at the next signal the main thread emits when the decision is made on the hook's thread), votes 39 while it has Sony's player suspended (1.5 s after `release`, after the pause's own 40) and 40 when it gives the player back, unless Sony's player has voted itself since; a 40 from Sony while the hook holds is answered with 39 again. The hook's state file adds `sleep held|sony`. Tested on the player (2026-11-29): r37's hook stuck on the first try (screen timeout at 17:18:54, presses at 17:19:16 and 17:19:24 ignored); with the r38 hook three timeouts during YouTube playback each woke on the press 20 s later, the AutoSleepTimer logging `not start:disable` at each.

**r39.** *Now Playing as Sony's player screen* (asked on r38 over many rounds; each round installed file by file and checked on the player, 2026-11-29).

- *Swipes.* Swipe right for Up next (sliding in from the left), left for Favorites (`FavoritesView.qml`, `library/favorites`, from the right). The first try often sprang back: the drag counted as sideways only after 16 px, so the list under it took the press; the release speed came from the last move alone; and it had to reach a quarter of the width. `Swipe.js` now locks the direction after 10 px and measures the speed over the last 100 ms; a sixth of the width, or a flick of 24 px at 0.3 px/ms, is enough. `SwipeArea.qml` (`preventStealing` once sideways) covers the panels, their rows, their context buttons and Up next's Autoplay bar, which passes taps through. The lists are sized to their rows by count: an empty ListView area swallowed swipes, and `contentHeight` looped. No scrollbars. Now Playing and the panels settle without animating when the page opens.
- *Up next.* Every row has Sony's context button: Play next and Remove from Up next (not the current song), favourites. netplayd's `queue-edit INDEX KEY next|remove|move TO` and `fav-q INDEX KEY` (the key, the video id or address, finds a song that moved since the page read the queue) run on the player thread (`Cmd::Edit`, `edit_queue` and `move_queued`, unit-tested); the play loop takes the current index from the player after each song, as a move or a removal before it shifts it. `queue.json` rows carry `fav`; state's `qv` counts changes that keep the length and position (a move, a favourite), so the page reads the queue again. Drag and drop: a row held still for 450 ms (SwipeArea's `holdable`) is lifted (it pops to 104 % on a lighter surface with an outline and a shadow, the others dim to half), follows the finger, the others make room (120 ms), the list scrolls near its ends, and the drop moves it at once on the page and in netplayd (`move`); a refresh is not applied while a row is held.
- *Sony's navigation buttons.* Catchers like r25's Back now cover Library (while the page is open on Home, or while Sony waits under Now Playing for a page of Home's: Sony's enabled image; it closes the page, after Sony is back on Home) and Options (while Now Playing is in front, and on Sony's sound effects). The go-to-player catcher draws Sony's disabled image while Now Playing is in front. Sony's `screenController.screenID` does not notify bindings: Home is read at each placement. A catcher that stands aside puts Sony's image back (Library's stayed hidden on Sony's player screen).
- *Sony's option menu.* Now Playing's Options opens Sony's own option menu: `dialogManager.open("kMid9211", "", "", model)`, as Sony's navigation bar opens its player's options, with a QtObject that has the methods Sony's OptionMenu (and Patchman's patch of it, `patches/qml/60eaae.json`) reads: `count`, `level`, `listData`, `listIndex` (from 100: Patchman's Go to row is 3), `parentIndex`, `type`, `coverIcon`; the choice comes back through `dialogManager.selected(listIndex)`. Rows: Sound settings (an equalizer-sliders icon drawn as Sony's option icons are, 66 × 88, a data URI, since Sony has none), Show/Hide level meter (`ic_option_select_player_style`), Settings (`ic_option_settings`). Sony's menu is narrow and one line a row: the labels are short (the first ones were cut off). On Sony's sound effects the Options button opens Sony's menu for the effect with Settings added: Sony's own model (its navigation bar's `optionMenuModel`) passed through row by row, a row of Sony's going back as the bar's `option(listIndex)`, Patchman's from 200.
- *Sound settings, and Now Playing in Sony's player screen's place.* Sony's sound effects (`…FromPlayer`) are reached only from its player screen (SwipeUp, or the screen dragged up); its grid (`gridArea`, 3 × 3 cells) is animated by a YAnimator on the render thread, so `gridArea.y` changes only at the end, and on the effects Sony's screen area is 536 px instead of 706 (its mini player under it) with the effect drawn over the player screen. Tried and dropped on the player: Settings ▸ Sound settings (a detour); `DoAction` hops with the page put back (Sony's player screen showed); a picture of the page over Sony's screens following `gridArea.y` (it stopped mid-air); a fade (slow). What works: the page's picture (a ShaderEffectSource of the page, a still, refreshed as a slide starts; `on`, not `visible`, keeps the page hidden, as Sony hides the screen it is in when its settings window shows) is put into Sony's player screen's item in the grid, where the page is on screen, so Sony's own slides move it frame by frame and Sony's screens cover it as they cover the player screen. While Now Playing is in front Sony waits on its player screen under it (SwipeUp from Home, NowPlaying from lists, half a second after Now Playing comes; SwipeDown when it goes), not drawn (its cell hidden, again after Sony's own layout). Now Playing dragged up moves Sony's grid with the finger (`gridArea.y`, the picture in the player cell, the effect coming up under it); let go past a quarter (or flicked) Sony's own SwipeUp finishes it from where the grid is (its finishSwipe animates from `gridArea.y`); short of it, it slides back. Options ▸ Sound settings is Sony's SwipeUp at once. Back (Sony's Back, go-to-player, or the effect dragged down) is Sony's slide down; on the player screen the page is itself again. A swipe up on Home (`startedSwipe(2)` with the network player owning the output) puts Now Playing's picture into the lower cell, Sony's player screen, as it comes up. Settings: Sony's SettingTop from its player screen with the picture in it (from an effect, down to the player screen first); Sony's Back from its settings comes back to Now Playing; Library from them takes the page away. The page takes the navigation bar's height even while Sony hides the bar in a transition (it took 72 px for 40 coming back from Sony's settings).
- *Sony's mini player.* Sony's music window shows a bar on Home and under the effects (`basicPlayerControls`, qml-dump 0x5ec469, fed by Sony's player). NetMiniBar.qml goes into each one found (a child filling it, z 100, so it moves, resizes and fades with it, under Sony's dialogs) and shows the network player's title (Sony's SCmnMarquee) and buttons while the network player has the output, on Home and the effects. Its touch area filters its children (a vertical drag on a button is taken over) with a plain area under the content: a press where no button is was otherwise not accepted and reached Sony's bar. On Home a swipe up on it, or a tap on its title, is Sony's SwipeUp (Now Playing comes up as above). The shuffle, repeat and loading mark are files of their own, shared with Now Playing.
- *Level meter.* netplayd measures its own PCM (`meter on`, `<ui dir>/level`, 0.55 s late), which is before Sony's sound processing. Sony's meters are fed by Sony's AudioAnalyzerService (a daemon, `hagodaemon AudioAnalyzerService`, init's hagoromo16): while started, SoundServiceFw's master renderer copies what it writes to the DAC to `libaudiohal-analyzer.so`, which streams it to the daemon; in level mode each listener gets the L and R peak per 1/rate s (full scale 2^31 − 1), delayed to match the output. `native/pmlevel.cpp` (built by `native/build.sh` against `libAudioAnalyzerServiceClient.so` and the device's libm) is started once by netplayd and stays for the session (a client's end or a removed listener makes the service drop results for every client, Sony's app included, which adds its listener once); it adds its listener once, starts the shared session when told `on` through the FIFO `<ui dir>/level-cmd` (netplayd: while the meter is on and the sound goes through Sony's sound service), sets level mode and 20 Hz only when its Start started the session, stops it only then, and starts it again after 1.5 s without levels; it writes `<ui dir>/level-dsp` ("L R" dBFS), removed when it has none. DigitalMeter.qml reads `level-dsp` and, without it, `level`. On the player pmlevel's levels were in netplayd's range (no calibration offset seen). Never call the service's Terminate (the daemon asserts and is not restarted). The sysroot for `native/build.sh` needs `libAudioAnalyzerServiceClient.so` and `libm.so.6` (the boot ramdisk's `libm-2.23.so`); `libcxxrt.so.1` and `libgcc_s.so.1` are its other needs. The full findings: the session notes' `zx300-audio-analyzer.md`.
- *apphook: Sony's analyzer.* The session is shared: with pmlevel's running, Sony's Start answered 1 ("started already") and Sony's app treated that as fatal (AudioAnalyzerImpl "error Start.", ErrorAdmin kMid0152: "An error has occurred … restart", as Sony went to its Digital Level Meter screen under the page). The hook wraps the wrapper's `Start`, `Stop`, `SetMode`, `SetCalcSamples`, `SetPassband` and `SetUpdateRate` (the app imports them dynamically): while the network player has the track (the hook has Sony's player suspended) Sony's meter screens cannot be seen, so their calls are answered without being made (no analyzer copy in the sound service for a hidden meter; Sony's Stop then leaves pmlevel's session alone); otherwise "started already" is answered as a start (Sony's listener is set before its Start, so its meter gets the running session's levels).
- *Navigation bar.* Sony's navigation bar is 72 px again: Patchman v1.5.1's edit of it (resource 0x5ef44c, `patches/qml/5ef44c.json`) set 40. `make-patches.py` adds the change on top (`targets/nw-zx300/patches/5ef44c-navigation-bar.json`, an uncompressed resource in its 2759-byte slot). Sony's windows size their screens to the space above their footer (mini player and bar; `screenController.reconfigureScreen()`), so Sony's screens follow. Sony's own status bar is 54 px in stock too; Patchman's 40 px bar gave Sony's fixed-layout screens 32 px more, and two ran into the bar at 72 (56 was tried: no better): the sound effects (laid out from the top, the window's page dots 10 px over the mini player) and USB DAC (its parts stacked from the top). The mini player (0x5ec469, on top of v1.5.1's edit; `5ec469-mini-player.json`) uses Sony's own dispMode 1 (its buttons, 110 px, without the 48 px title row) on the `…FromPlayer` screens, read from screenController's `screenIDChanged`/`updateScreen` (its screenID does not notify bindings); the USB DAC screen (0x679458, not edited by v1.5.1; `679458-usb-dac.json`, whole-line comments dropped to fit its 2612-byte slot) gives its AVLS row no height while the mark is hidden and its meter a 4 px margin, not 12. The player built from the overlay (17 + 2 resources) equals the one tested on the player (`1a87f96d…`).
- *Power menu.* Holding the power button makes Sony open dialog 0124 (`DialogManager::open() for cpp`), an OkCancelDialog with Sony's text 010096 (context QObject: "Power off? … hold 8 s to restart"); OK powers off. `ui/net/PowerMenu.qml` stands in for it. r39–r41 NetHome put it into Sony's dialog host (`qrc:/framework/Dialog.qml`) from its own placement passes, so it depended on Home having been laid out (owner, r42: missing in later builds; "should be system wide"). Since r42 Sony's main window (FrameWork, 0x611889, `611889-swipe.json`) loads it with a Loader right after its dialog layer, once at start, its `dialog` bound to that layer's host (`POWER_MENU_HOOK` in make-patches.py; 5,807 of the 6,092-byte slot): over every screen and mode. Its "Power off?" text is `qsTranslate("QObject", "010096") + viewstyle.empty_string`, as it may be made before Sony's translation is loaded and follows a language change. It stands in while the host's state is OkCancelDialog with that text (`qsTranslate("QObject", "010096")`): Sony's box drawn the same way (popup_area_center_4r, btn_popup_2button_left/right), Restart and Power off. Sony's own box (the host's Loader) is hidden by a binding to the menu's state, set once: hidden afterwards it showed for a moment, as the host's state is told before its Loader makes the box. Power off emits the host's `accepted()`, which Sony's DialogManager (`acceptedSlot`) takes as OK. Restart writes `reboot` to the hook's FIFO (`/tmp/patchman-app/cmd`); the hook calls `pst::services::funcarch::powermgr::GetPowerMgrServiceClient()->Reboot()` (`libPowerMgrServiceClient.so`; the power manager runs as root; its FactoryReset, beside it, is never called).
- *Volume keys with the screen off.* With the screen off they did nothing while the network player played; Sony's app logged `AppSystem key filter[1] 3, 1` for each press. The filter (in AppSystemStateManager, called only from `AppSystem::keyEventSlot`, which HardkeyModel's `keyEventSignal` reaches) logs only what it drops. In AppSystem's running state (1), any key passes when the screen is on (Display asks DisplayService) or when the current audio source plays (`AudioSourceMgr::GetCurrentAudioSourceBase()`, StandardPlayer's play state); otherwise only a few keys pass. Passed keys go out as AppSystem's own `keyEventSignal` to BridgeModel and the KeyReceivers; `VolumeController::keyActionSlot` turns HardKey 2/3 (actions 2/3, 15/16 held) into `VolumeService::Increment/DecrementVolume(1)`. The hook keeps StandardPlayer suspended while the network player has the track, so with the screen off the volume keys were dropped. The hook now finds AppSystem and HardkeyModel (the connect of `keyEventSlot(dmpapp::HardKey, dmpapp::HardkeyEventType)`) and Display (the sender and receiver of `executeSetLcdValidate(const bool)`). It follows the screen through Display's `notifyLcdValidate(bool)`. When HardkeyModel sends key 2 or 3 with the screen off and Sony's player suspended, the hook emits AppSystem's `keyEventSignal` with the same arguments, as the filter does when it passes a key. The screen does not wake for it. Crossing Sony's volume limit opens its warning dialog, as it would for Sony's own player. Checked on the player: volume changes with the screen off. (Disassembly notes: the session notes' `zx300-volume-screen-off.md`.)
- *Smaller (late) changes.* Library from Now Playing: Sony's SwipeDown with the page's picture in the waiting player screen, as Library on Sony's player screen slides. The YouTube Music page draws Sony's `separator_main.png` above the navigation bar, as Sony's lists do. Its Home tile is YouTube Music's mark (a disc with a ring and a play triangle cut in it; `native/gen-net-icons.py`).
- *Library to Home: Sony's fade.* The transition table (`ScreenSettings.json` `effect`) gives everything but the player's swipes Sony's default "fade" (USB DAC and the Bluetooth receiver have a picture of the function switch of their own, 0x5fc45d). Within a window that is TransitFaderAnimation's faderScreenAnim (0x613474): 100 ms, the screen leaving fading out (Easing.OutCirc), the next one shown only at the end. Filmed on the player at 60 fps (Library from Sony's Folder list): the list is black two frames after the tap, the screen between the status bar and the navigation bar stays black (the mini player too), and Home is there at once about 230 ms after the tap. Library from the page (and the DLNA page's Library icon) now does the same (`fadeToHome`): a black curtain over Home, under the page; the page fades out over it in 100 ms (OutCirc); 130 ms later both go at once. The page takes no touches meanwhile. It was hidden at once before (Home with no transition).
- *Nothing over the navigation bar; the pull without shaking.* The page sits above Sony's navigation bar in Sony's main window, and Now Playing slides up from the page's bottom edge (and is pulled down past it), so with the page unclipped it was drawn over the bar during the slide. The pages clip now, as Sony's grid clips its screens. The pull-down shook: Now Playing's drag area measured the finger on Now Playing, which the pull moves, so each move took the finger back by the pull (the test: 10 px where the finger went 50). The finger is measured on the screen now (`mapToItem(null, …)`), in Now Playing and in SwipeArea (Up next and Favorites move with their own swipe the same way).
- *No view count.* YouTube writes a row's byline in the language asked for (Sony's), so "FLAVOR FOLEY • 525万回視聴" left the views as the album: netplayd only knew "plays", "views", "likes". `split_byline` now knows the kind ("曲", "歌曲", "노래" …) and counts (a number with 回, 次, 회, 視聴, 再生, 觀看, 播放, 조회 …) in those languages, and a song queued before has a count as its album dropped (YouTube songs only).
- *Smaller changes.*
  - The artwork is bigger (330 px; 252 with the meter) and so is the title (Sony's LL size).
  - The format and "Sony sound processing" line is gone; only a playback error shows there.
  - The play button shows a spinner while a song loads.
  - The Recently played and Favorites icons are drawn on a Canvas: a clock with a back arrow, and a heart traced as x = 16 sin³t, y = 13 cos t − 5 cos 2t − 2 cos 3t − cos 4t.
  - The YouTube Music page hides Sony's top-left icon (`visibleMusicLibraryTopicon: false`).
  - The digital level meter's file read is dropped if its page closed meanwhile.
- *Qt 5.3 against the tests.* `DigitalMeter.qml` used `SCmnLabel` without `import "qrc:/parts"`; the Qt 5.15 tests map every qrc folder to the stand-ins, so the page failed only on the player. `prepare-net.py` now checks the imports for Sony's types it knows (SCmnLabel; SCmnMarquee needs both qrc:/parts and qrc:/components), and NetHome writes a page's component errors to `net-diag.txt`. Item's `left`/`right` are FINAL in Qt 5.3 (`levelLeft`/`levelRight`). QML ids are not properties of the root (`home.soundGuard` was undefined). `tst_net` (33 tests) has stand-ins for Sony's swipe grid (cells, `baseY`), screen controller (`startedSwipe`, `lowerController`), dialog manager (`open`, `selected`) and mini player.

## DSEE Ultimate (r36)

**Where it is on the ZX500.** NW-ZX500 firmware V4.06.00 is "NWWM", a 0x7c-byte text
header (hash, size), a 16-byte IV-sized gap at 0x80, then AES-256-CBC (key = the first 32
characters of the 48-character firmware key, IV = the last 16) of a signed Android A/B OTA
ZIP; `payload.bin` (CrAU v2, full operations: REPLACE, BZ, XZ) holds the partitions.
`tools/zx500-dsee.py` decrypts only the blocks it needs (CBC decrypts any block from the one
before it), reads the vendor partition and checks two files against pinned hashes:
`lib/hw/audio.primary.icx1295.so` (32-bit Android 9 audio HAL, 2,390,608 bytes) and
`etc/DseeAi_ICX1295.bin` (60,000 bytes). The HAL's effect processor names the filter
`izm_dsee_ai`; its engine is the C API `EffectInitDPFDSX`, `EffectSetParamDPFDSX`,
`EffectExecuteDPFDSX`, `EffectGetDelaySizeDPFDSX`, `Update`, `Reset`, `Finalize`, `GetParam`,
`GetVersion`, around `dsx_*` (the DSEE engine), `libnn_*` with `SequentialModel` and its layers
(convolution, FFT, pooling, ELU/ReLU, linear regression) and `get_ai_cfg`. The model file is
byte-identical to Walkman One for ZX300's `DseeHxCustom_Mode_0.bin`; the ZX300's own engine has
no network code and uses only its first 1,536 bytes as a parameter table.

**Why it runs on the ZX300.** The call graph from the nine entry points (every direct call,
PLT stubs of the HAL's own functions included) reaches 15 imports only: `powf`, `log10f`,
`log10`, `floor`, `sqrtf`, `cos`, `sin`, `expf`, `__aeabi_memcpy/memclr/memmove` (4/8),
`__stack_chk_fail`, `raise` (division by zero) and the data `__stack_chk_guard`. It has no
ARMv8-only instruction (the HAL is built for ARMv8 AArch32; its one `vrintx` is in the vinyl
effect), no TLS, no system calls, and takes all memory from the caller. The HAL is soft-float
(`e_flags` 0x5000200), the ZX300 hard-float: the math imports are bridged by functions
declared `__attribute__((pcs("aapcs")))`, which take core registers and call glibc. The entry
points take integers and pointers only.

**Loader** (`native/dsxload.h`). Maps the PT_LOAD segments, applies `DT_REL`, Android's packed
`DT_ANDROID_REL` ("APS2": SLEB128 groups, REL flavour) and `DT_JMPREL` (RELATIVE, ABS32,
GLOB_DAT, JUMP_SLOT), binds the 15 imports to the bridges, the other 300 to a trap (functions)
or a zero block (data), flushes the caches and runs no constructors. The HAL loads in 20 ms.

**Shim** (`native/dsee.cpp`, `libpm_dsee.so`, 12 KB). Patchman's `hagodaemon` wrapper already
preloads `sony-peq/preload/<Service>.so` for a service (`sony-peq-wrap.c`); the shim is
installed as `sony-peq/preload/SoundServiceFw.so`. `libSoundServiceFw.so` (DseeHxCustom.cc)
calls its engine through PLT slots (`EffectInitDSX`, `SetParamDSX`, `ExecuteDSX`,
`GetDelaySizeDSX`; Reset, Update and Finalize call each other through the PLT too), so the
shim's nine `Effect*DSX` win and reach Sony's with `dlsym` on the library's own handle. Sony's
engine is always called and kept configured.

- Both engines take the same 72-byte header (`check_dsx_param`, `copy_dsx_param`): mode
  (≤3), channels (ZX300 ≤10, ZX500 ≤24), input and output rate (1×, 2× or 4×), source codec,
  codec rate, VBR flag, bitrate, then the `.dcfg` words (ZX300 `HP_ICX1277`: 0,0,0,1,2; ZX500
  ICX1295: 0,0,0,1,1) and four zero words. The ZX300 appends a 1,536-byte mode table
  (`DseeHxCustom_Mode_N.bin`, 0x648 bytes in all), the ZX500 the 60,000-byte model
  (0xeaa8 bytes). The shim sends Sony's header with mode 3 (what the ZX500's
  `DsxParam::ResolveLibConfig` always sets; mode 2 also runs a network, mode 1 is refused)
  and the model.
- Frames: the ZX300's DSEE HX filter sends interleaved float32 (`frame[0]` input,
  `frame[0x28]` output, u16 channels @0x50, u16 length @0x56, format 1 @0x5b, interleaved 1
  @0x5c; 512 samples at 44.1/48 kHz, 1,024 at 88.2/96). The ZX500 engine takes 24 input
  pointers @0x08, 24 output pointers @0x68, channels @0xc8, length @0xcc, writes the output
  length @0x14c, and works in 64-sample blocks: the shim de-interleaves, runs, re-interleaves.
- Instance memory: 178 KB used of the 256 KB given (the engine checks ≥ 75,000 bytes and keeps
  sizes at 0x1e74c); the scratch buffer is not touched. Delay: 6,420 output samples at
  176.4 kHz (DSEE HX: 276), reported through `GetDelaySizeDSX` so Sony's filter trims it.
- The switch (`/data/sony-peq/runtime/dsee-ultimate.txt`) is read when Sony configures a track
  and every 64 blocks while it plays; on → the ZX500 engine is configured from the last header,
  off → Sony's. Any refusal or error goes back to Sony's engine until the next track.
- Found in emulation: the stored header was a byte array after three `bool`s, and reading it as
  words faulted (SIGBUS, unaligned `ldrd`) when the switch was turned on in the middle of a song.
  It is stored as words.

**Measured** on the ZX300 (2026-11-29, r35, `/tmp`, cpu0 at 1.04 GHz, hotplug governor), 10 s
of 44.1 kHz stereo upscaled ×4: ZX500 engine 2.98 s CPU (mode 2: 1.56 s); Sony's DSEE HX 1.15 s;
through the shim 3.01 s, switched off 1.15 s. In ARM emulation with the ZX300's own libraries,
both engines raise the content above 17 kHz of a signal cut at 16 kHz by about 8 dB.

**Screens** (resources 0x649c14, 0x66ee00, 0x678bb6). Settings gets a Sony checkbox row after
Sound Settings (`ui/dsee/DseeRow.qml`). With the switch on, Sound Settings names the DSEE HX row
"DSEE Ultimate™" with On/Off only, and the DSEE HX page (`ui/dsee/DseePage.qml`) takes the
ZX500's name and description (SoundEffectApp `ID550038`, `ID550504`, in English, zh-rTW and
ja), Sony's DSEE AI picture (`qrc:/ic_se_setting_dsee_AI_tutorial.png`, in the ZX300 player)
and hides the type selection; with it off both are Sony's. The two Sony resources were nearly
full (2 and 3 bytes of room after recompression): comments are removed (0x678bb6 also inline
ones), leaving 337 and 101 bytes.

**r37 fixes** (seen on the player with r36). Sony keeps its sound screens alive, so the switch
state they read when made went stale: `DseeState.qml` reads the file again when its screen is
shown (`onVisibleChanged`) and every second while it is visible (the state is parented into the
screen, so it stops while hidden), and never while its own write is on its way. Sony's checkbox
row (`SettingItemCheckbox`, resource 0x5f01f4) draws its description 376 px wide without wrapping
and grows to five lines; Sony's own descriptions carry `\n`, so the row uses the ZX500 text with
line breaks (`DseeText.ROW`: 354, 330 and 352 px at most in English, Chinese and Japanese with the
player's SST, DFPGothic BIG5HK and SST Japanese fonts at 22 px; Sony's own line measured 280 px on
screen and 286 px this way). The page keeps the unbroken text: its label wraps.

### Hi-res tracks and Bluetooth (r40)

**Hi-res tracks stay out of DSEE Ultimate.** Sony's DSEE filter (`DseeHxCustom::ConfigureEffect`) asks `CheckAudioInfo(const TrackParam &)` through the PLT whether it takes a track, with its own TrackParam at `this + 0x34` (and nothing useful as `this`). Sony's own answer accepts stereo at 44.1, 48, 88.2, 96, 176.4 and 192 kHz. A TrackParam (laid out by `ShowTrackParam`) has the rate DSEE gets at +0x00 and the source's PreAudioInfo at +0x34: `codec_type`, `bitrate_type`, `bitrate_value`, `f_samp` (+0x40) and `bits_per_samp` (+0x44: 16, 24 or 32, as `Heq::ResolveSrcBits` reads it). Which codecs are lossy comes from Sony's own DSEE table (`ResolveCodecType`, pairs at 0x13fb70): types 2, 5, 6, 7 and 9 go to the lossy classes, 1, 3, 4, 8, 12 and 17–20 to class 16 (linear PCM), and 10 and 11 (DSD) are refused. Anything else is PCM too: Sony's USB DAC route hands DSEE the computer's audio as codec 40 (seen at 96 kHz / 24 bit when Sony activated `kSounderUsbMusic` at start-up), and Sony's USB DAC screen calls such input hi-res; a first rule that listed only the class 16 types let DSEE Ultimate take it. The shim answers no for a track that is not lossy, above 48 kHz or 16 bit (Sony's hi-res, the gold format text) while DSEE Ultimate is on, so Sony's DSEE is not set up for it (`ConfigureEffect` takes the path it takes for a mono track). A track that began with DSEE Ultimate off keeps Sony's DSEE HX until it ends. Checked on the player: "hi-res: no DSEE for this track" for a hi-res track, then DSEE Ultimate at 48 → 192 kHz for the next track (48 kHz, not hi-res).

**Bluetooth sound effects.** Sony's sound service has a switch for sound effects on Bluetooth: `EffectCtrlDmp::SetBtAudioSoundEffect(bool)` (libEffectCtrlDmp.so) sends `filter::master:set:btaudiosoundeffect=on|off` through `SoundServiceImpl::SetParamsFilter(const std::string &)`. The ZX300's app never calls it (only the user's effects arrive, such as `filter::master:set:eqtone,type=1,centerfreq=2`). The shim interposes `SetParamsFilter` (`int f(this, const std::string &)`, called through the PLT; libc++ strings are read by hand and built with libc++'s own `__init`). With the app's first parameter it starts a thread that reads `/data/sony-peq/runtime/bt-effects.txt` every second and sends the switch whenever the file changes ("0" off, anything else or no file on); an `off` from the app is passed on as `on` while the file says on. Sony answers 0. Settings ▸ Sound ▸ Bluetooth sound effects (`ui/dsee/BtEffectsRow.qml`, a Loader line in 0x649c14 after the DSEE Ultimate row) writes the file; `DseeState.qml` reads it with `defaultOn`. The file must be readable by Sony's `system` user: one written from adb as root (mode 600) read as missing, so on.

Which effects run on an output is in each effect's own `std::map<OutputDevice, bool>` (filled by static initialisers; libc++ map: begin, root, size; node key at +0x10, value at +0x14). `UpdateProcCond` looks the table up inline, so interposing `IsAdaptedDevice` would change nothing. OutputDevice numbers, from the EQ's volume tables (`Eq6band::FindVolumeTable` jumps on device − 1 to the Se, Btl, LineOut and A2dp tables, and fails for 4): 1 headphones, 2 balanced (Btl), 3 line out, 4 USB audio (no table), 5 A2DP. The tables: DSEE (0x336c64) 1–3; DC Phase (0x33254c) and ClearPhase (0x330804) 1–2; EqTone (0x3345a4), Eq6band (0x333bf4), Dynamic Normalizer (0x32ff00) and VPT (0x331668) 1–3 and 5. `Filter::IsAdaptedDevice`, used by Eq10band and the Vinylizer, is always true. So on Bluetooth, with the switch on, the EQs, Vinyl Processor, Dynamic Normalizer and VPT apply, and DSEE and DC Phase do not.

Letting DSEE and DC Phase onto Bluetooth (their device 5 entries set in memory) was tried on the player and dropped. On an MP3 over Bluetooth, Sony set DSEE up for device 5 ("dcfg file is not found for current output device [5]. use fallback", the headphone profile), and the sound service restarted the player before DSEE Ultimate was configured. That happened twice: once as the user turned DSEE off while playing, once when playback resumed after the restart. The restart came from Sony's framework in the sound service (its `fr_job` thread restarted the system); neither `pst::base::Abort` nor `AssertFail` was reached. DSEE's ×4 output rate (`ConfigureEffect` computes it inline) and the A2DP path were never meant for each other. With only Sony's own Bluetooth effects, playback over Bluetooth ran without a fault.

For the next fault, the shim writes Sony's fatal checks (`pst::base::Abort`, `AssertFail`, interposed and then called) and the switch's changes to `/data/sony-peq/runtime/pm-dsee.log`, fsynced and at most 256 KB, because `/tmp` and the kernel log (7 KB, filled by the Bluetooth chip's debug lines) do not survive the restart. A diagnostic build also logged Sony's error lines (`pst::log::Print`, level ≤ 3); the release build does not, because formatting every Sony log call in the sound service costs CPU. That is how Sony's own complaint at every start became visible: "DseeHxCustom_Mode_0.bin size is invalid" (Walkman One put the 60,000-byte ZX500 model there), so Sony's DSEE HX runs with its parametric data unset.

**DSEE and DC Phase greyed on Bluetooth.** `ui/dsee/BtState.qml` reads the output from Sony's header: `cassetteMainWindow.cassettePlayerWindow.headerArea.outputType`, the player window's header that v1.5.1's main window (0x611889) exposes and the Audio Path panel reads. The settings screens are not in that window's item tree, so a first version, which searched the tree above the screen for the status bar (the item with `outputTypeText` and `visibleBalanceIcon`), never found it on the player; that search is kept only as the fallback. On Bluetooth, Sound Settings (0x66ee00, a second Loader line) gives the DSEE and DC Phase rows `enabled: false` (Sony's row then greys its text, L3) and the description "Not Supported under Bluetooth Mode". The DSEE HX page (0x678bb6, through `DseePage.qml`, whose Loader now also passes `dseeHxSwitch`) and the DC Phase Linearizer page (0x671aa1, a new Loader line, built like the DSEE page) load `ui/dsee/BtUnavailable.qml`: the switch's `enabled` gets Sony's own condition plus "not Bluetooth", and a panel in the style of Sony's `SrcDirectOrClearAudioDialog` (0x670eb3: the page's background under the header, 480 × 452, a heading at 100 px in LL, the message under it in S/L2, a 100 ms fade) says "Bluetooth Active" and, centred, "This feature is not available under Bluetooth". Sony's own message there (0x670eb3) is centred too: its one `horizontalAlignment` edit, 927 of 936 bytes. The panel takes no touches: the controls under it are disabled instead (the switch, and the type pull-down, passed by `DseePage.qml` or found on the DC Phase page by its `dialogTitle` and `listData`), so Sony's swipes to the next effect and down to the player work over it. A first version blocked touches with a MouseArea, and the page could not be swiped. Sony's own Source Direct, ClearAudio+ and USB messages take precedence.

**Settings lists above the 72 px bar.** Sony's settings screens cap their list at `flickableAreaMaxHeight: 612`, which starts under Patchman's 100 px screen title at y 154 (the title's separator is at y 152–153 on the player). The list ends at y 766, and Sony's screen area ends at the 72 px bar (y 728), so the last 38 px were clipped (seen on Device Settings). Every player resource with the property was found by reading all 689 resources: 612 becomes 574 in Settings (0x649c14, in its existing edit), Unit Information (0x65ba26, in its r36 translation edit, because an overlay resource is applied once per offset), Device Settings (0x65ad72) and 0x66d09b, 0x66db67, 0x66f4ba (`valueflickableAreaMaxHeight`) and 0x690cf7 (new resources). The library icon list (0x632325, anchored to its buttons) already fits. Language Settings (0x658e32) has a fixed 501 px list from y 88 of the screen, then its Cancel / OK row (2 px lower, the buttons 14 px into it, 62 px tall), which ended at 667 against the screen's 662 (the screen runs from y 66, under the status bar, to the bar at 728). The list is 489 px now, which leaves Sony's 7 px under the buttons. Seen on the player: Settings ends at the bar, and the DC Phase page (from the player screen, Bluetooth connected) shows the Bluetooth panel.

**Settings on Sony's own player's sound settings.** r39 added Settings to Sony's Options menu on the sound settings pages only when they were reached from the network player's Now Playing (`soundStage` "shown"). On Sony's own player's sound settings (`…FromPlayer`, nothing of the network player's open) Sony's menu stayed without it. NetHome now puts its Options catcher there too and opens the same merged menu. Settings slides back down to Sony's player screen (`SwipeDown`), because there is no way from an effect straight to Sony's settings, and once Sony is there (and 150 ms later, as for the r39 steps) `SettingTop`, so Sony's Back returns to its player screen. Tested in Qt 5.15 (`tst_net` test 36; 36 pass).

**Wi-Fi beside Bluetooth.** "netplayd hangs when the Walkman connects to Bluetooth" was the radio: with Bluetooth connected, Wi-Fi on 2.4 GHz took 2.5–4.5 s per round trip to the router with 20% loss, against 21–35 ms with Bluetooth off; the internet 1.7–2.7 s against 15–34 ms; power save off made it worse (2.8–4.8 s); the CPU was 88% idle. netplayd was waiting on its requests (main thread in `sk_wait_data`), which time out after 10 s (connect) and 20 s (read). Sony's `WMT_SOC.cfg` has only `coex_wmt_ant_mode=1`, and the MT8590 driver (`wmt_ic_soc.c`, `CFG_SUBSYS_COEX_NEED 0`) sends only that one coexistence command; the airtime split is in the firmware. The player's Wi-Fi has 5 GHz (`iw list`: channel 36 enabled, the others usable once heard, no country set). Pinned for a test to the owner's network's 5 GHz access point (−78 dBm): with Bluetooth off 10–27 ms to the internet; with Bluetooth on 12–312 ms (105 on average) to the internet with none lost, the router 18–587 ms with a third of the pings lost at −84 dBm. A per-network `freq_list` did not steer the driver (it joined 2.4 GHz again); a `bssid` pin did, in about 6 s. wifid now takes a `bluetooth 1|0` verb (cmd.9, from NetHome, which reads `headerArea.outputType` of the player window, on change and every 30 s while on). While on, from 2.4 GHz it scans, and pins the strongest BSS of the same SSID at ≥ 4900 MHz heard at −82 dBm or better (`SET_NETWORK id bssid`, `REASSOCIATE`, memory only). The pin goes, with 5 GHz held off for 5 minutes, when the link is lost for 15 s, stays at −88 dBm or under, joins without an address for 20 s, or has not taken after 30 s; Bluetooth off removes it (`bssid any`). Its log names no network and no access point. Seen on the player: pinned at −76 dBm on channel 36 when Bluetooth connected, unpinned when it went.

**Back to Home with Sony's fade.** Sony's Back on the YouTube Music page's first level now leaves it with `fadeToHome`, as Library does (`tst_net` test 35).

**Home from Sony's settings, every way.** Sony's settings (Options ▸ Settings) are a window of their own (`SettingsWindow`): Sony's Back from them is a history back to its player screen (Now Playing again), Library is `NonHistoryBack` (condition 6) to Home, both with Sony's cross-window fade (0x613474 `faderNormalAnim`, 100 ms). Back on the page then dismisses Now Playing, and Sony goes back to Home under the page (`unprepLater`, SwipeDown) about 80 ms later and takes its slide's time. Back or Library in that time found Sony on its player screen: Back closed the page there (`onHome` false: Sony's player screen showed), and Library took the r39 path for Now Playing (the page's picture slid down with Sony's player screen). Now `pageToHome()` does both: when Sony is (or is going) on its player screen under Home's page (`sonyUnderPage`: `soundFrom` is Home and the stage is ready, prep or unprep) it asks Sony back to Home (or lets the slide under way finish) and starts the fade at once; `endFade` holds the black (`fadeHeld`) until Sony is on Home (`soundDone`), and `soundGuard` ends it after 2.5 s if Sony never gets there. Library slides Now Playing down only while Now Playing is in front, as Sony's player screen does. Back from the settings to the page with Now Playing not in front (from an effect) now also sends Sony back to Home under it. `tst_net` test 38.

**Wi-Fi needed on the network pages.** `ui/net/NetNoWifi.qml`, a child of the YouTube Music and DLNA pages (z 16, under their title: found by `titleText`; Now Playing stays above it), covers the page while wifid has a state and Wi-Fi is not connected (`WifiState`, read only while the page is visible): a Wi-Fi mark (the DLNA tile's fan 2.5 times as large, `images/net_wifi_large.png` from `native/gen-net-icons.py`, 112 × 92, at 64 px), a heading under it, "This feature requires an Internet connection over Wi-Fi." (EN/zh/ja), Wi-Fi's state, and a 392 px GeneralSimpleButton "Wi-Fi settings". The button's `openWifi` goes through the panel to NetHome, which makes `ui/wifi/WifiPanel.qml` over the page (z 1.2, the page's place); Sony's Back calls its `close()` first, and closing the page closes it. When Wi-Fi connects again a page that had failed is read again (`connectedAgain`). Without Patchman's Wi-Fi (no wifid state) nothing is covered. `tst_net` test 39.

**Why the 5 GHz switch failed.** All but the first of the day's 5 GHz pins ended "lost" in 15–80 s. The driver's log showed why: wifid's `REASSOCIATE` from a live 2.4 GHz link made the MT8590 driver report the old link's end (`cfg80211_disconnected`) about 120 ms after the new connect had begun; cfg80211's disconnect handling cleared `wdev->ssid_len`, so at the connect result `cfg80211_get_bss` found no BSS (WARNING at backports `net/wireless/sme.c:655`, `__cfg80211_connect_result`), no `current_bss` was kept, the keys could not be set (nl80211 needs it), the access point's first EAPOL message went unanswered, and it disassociated the player (reason 2). wpa_supplicant then marked the network TEMP-DISABLED, and the unpin's REASSOCIATE could not bring it back for minutes: Wi-Fi stayed off. Only 5 GHz joins from a live link hit it (2.4 GHz joins come from DISCONNECTED). wifid now joins by `DISCONNECT`, waiting for DISCONNECTED (≤ 2.5 s), and `RECONNECT` (`rejoin()`); the unpin also sends `ENABLE_NETWORK` (clears TEMP-DISABLED), and after Bluetooth goes a working 5 GHz link is left alone. With Bluetooth streaming, joining 5 GHz is still slow (the access point's authentication answers are often lost: 500 ms timeouts and retries), so the first join gets 30 s; an access point that failed is skipped, and after two failures wifid waits until Bluetooth connects again. Seen on the player: the pin to 5180 MHz joined in about 10 s, 0% loss and 18–34 ms to the internet with Bluetooth playing. To make the change seamless, `rejoin()` first scans until the access point to join (or the one being left) is fresh in wpa_supplicant's table (`BSS <bssid>` age ≤ 1), then DISCONNECT, DISCONNECTED, `RECONNECT` at once: wpa_supplicant's fast-associate joins from scan results under 5 s old instead of scanning again (6–12 s). Measured: about 1 s from DISCONNECTED to COMPLETED on 5805 MHz. The address stays on wlan0 (udhcpc renews after the band change), and wifi.json keeps the last link as "connected" with `"switching": true` until the new one is up (35 s at most to 5 GHz, 15 s back), so the network pages and the icon do not change meanwhile.

**5 GHz is weak on the ZX300.** Next to the router the player reads 2.4 GHz at −30 to −50 dBm and 5 GHz at −61 to −76 dBm, about 30 dB apart where 5–10 is usual. The Wi-Fi calibration file (`/data/nvram/APCFG/APRDEB/WIFI`, 2017, the driver's `WIFI_CFG_PARAM_STRUCT`) is MediaTek's template: 5 GHz supported and enabled, 17 dBm on every rate of both bands, RSSI compensation off, no 5 GHz channel offsets. Sony never tuned Wi-Fi on this model, which has none, and its antenna path is for 2.4 GHz Bluetooth; no setting recovers that. The link runs 40 MHz wide (135 Mbit/s). 20 MHz would give about 3 dB more margin; it was tried on the player (2026-11-30: a driver patch limiting the client through `cnmGetCustomerMaxBw`, `cnm.c`, the switch MediaTek's NVRAM gives with `ucFeatureEnable` bit 1, offset 286; the NVRAM's `uc5GBwFixed20M`, offset 261, is ignored by this driver, `wlan_lib.c` `#if 0`) and taken back at the owner's choice: 5 GHz stays 20/40 MHz. Measured then: 26–39 Mbit/s at −77 to −80 dBm, 0% loss, 23–75 ms; back on 40 MHz, 135 Mbit/s at −62 dBm, 0% loss, 19–32 ms. wpa_supplicant here has no HT overrides (`disable_ht40` fails).

**Try again.** MusicPanel's `reload()` took the failed page off the stack and then read `page` for its kind: by then that was the page under it, or nothing on Home, where it threw and the button did nothing. It reads the failed page first now, and an answer that never came (the panel's own 30 s time-out, which has no kind) keeps the kind and argument it was asked with. `tst_net` test 3.

**The 5 GHz mark.** wifid writes the link's frequency (`freq`, MHz, from STATUS) to wifi.json; `WifiState.fiveGHz` is connected at 4900 MHz or more. `ui/wifi/WifiFiveMark.qml` is a child of Sony's icon Image, in its coordinates: `stat_sys_wifi_active_signal_level_1..4.png` are 38 × 28 (measured in the player's resources), the fan's ink x 14–34, y 4–24, the dot at the lower left with its bottom on row 24 and the arcs ending at row 19 on the right. A 13 px DemiBold "5" in Sony's font stands on the dot's bottom (baseline 25) with its right edge at the ink's (column 34), on a backing of the bar's black that covers the arcs' ends under it. The top bar's glyph keeps its 21 px; on Settings ▸ Wi-Fi it is on the connected network's row (its backing transparent while the row is pressed). `tst_wifi` test 4 and 2.

**The BLUETOOTH label.** Sony's status bar (0x5fefd6) draws `ic_volumebar_output_bluetooth.png` (or USB AUDIO) in the BALANCED badge's 114 px slot (`outputTypeLabel`). r40 gives it the badge's r2 treatment: first row at 75 % (`x 3, y −7, scale 0.75`) with the format text on the second row at 12 px, and Sony's place and size without format text.

## Languages (r36)

Sony's translations (`/vendor/sony/translations/HgrmMediaPlayerApp_*.qm`) have a context per
file (173), so `qsTr` in Patchman's files finds nothing. `ui/i18n/Tr.js` asks
`qsTranslate("DseeHx", "000042")`, Sony's "On", which is 開啟 in `zh_HK`, オン in `ja_JP` and On in
English, and picks Traditional Chinese, Japanese or English. The player installs its translator
without `QLocale::setDefault`, so `Qt.locale()` does not follow the setting. Tables map the
English text to the two translations: `ui/i18n/PatchmanText.js` (v1.5.1 and the port's search
and receiver), `ui/dsee/DseeText.js`, and the Wi-Fi and network player tables next to their QML.
Text not in a table is shown as it is. r37: the player makes Settings (and other screens) before it
loads its translation, and QML in Qt 5.3 does not re-translate by itself; Sony's own text is
evaluated again through `+ viewstyle.empty_string`, which changes when the translation loads or
changes. Patchman's bindings now read it too (in Sony's resources directly, in Patchman's own
files through a `pmLang` property that is empty when there is no `viewstyle`).

- v1.5.1's own screens are patched as payloads (`PeqPanel.qml`, `SortingOptions.qml`,
  `AudioPath.qml`, `GoToNavigator_v11.qml`, `AudioPathLabels.js`); the displayed text is passed
  through the table, so the messages GoToLogic and the PEQ helper return are translated where
  shown.
- Its text inside Sony's screens, on top of the v1.5.1 edits: 0x60db93 and 0x60eaae (menu items,
  through `AudioPathLabels.tr()`, which 0x60eaae already imports: a second import does not fit
  its uncompressed slot), 0x631b5e (inline comments removed), 0x83c118, 0x647534 (7 bytes of
  room left), 0x65ba26 and 0x649c14.

## USB DAC through llusbdac (r40)

**What.** Sony's USB DAC mode plays through [llusbdac](https://github.com/zhangboyang/llusbdac)
v3.0 (`eeb31d5`, GPL-2.0), hardened and without its own UI: `llusbdac-zx300/` (the kernel module,
GPL-2.0, apart from Patchman's files like `wifi-zx300/`; its README has the full list of changes),
`native/llusbdac.cpp` (the loader), `ui/usbdac/` (the Direct switch, Sony's format line and level
meter) and the launcher lines.

**How Sony's USB DAC mode works (read from the ZX300's own files).** Sony's kernel has a UAC2
gadget function, `audio_func` (`supported_functions[8]` in android.c; f_uac2.c). The USB DAC tile
makes `libUsbMgrServiceFw` (or `init.usbcfg.rc` on `sys.sony.config=uac`) write `audio_func,adb`
and enable the gadget (idProduct `0b8c`). When packets arrive, f_uac2 broadcasts text events on
`NETLINK_UAC2` group 1 (`ACTION=PLAY\nFORMAT=PCM\nFREQ=96000\nBITWIDTH=24\n`, `ACTION=STOP…`);
`libUsbDeviceAudioPlayerService` then reads f_uac2's ALSA capture card (`UAC2_Gadget`, card 4,
"Inhal") and writes a sound service track ("Exhal"); the sound service plays it like music, DSEE
included (measured: 44.1 kHz in, `pcm4p` at 176.4 kHz, a 32768-frame buffer, about 190 ms). The
service also writes `f_allow`, `f_valid`, `f_start`, `f_thresh`, `f_plus`, `f_minus` under
`f_audio_func/` (Sony's feedback tuning). The USB DAC page (0x679458) shows `streamingInfo`
("PCM 96 kHz", built from string 000018 " kHz") and calls `frameUpdate(level, hold)` on Sony's
`PeakMeter` (31 segments, index 0 all lit, 31 or more none).

**The module.** It takes `audio_func`'s slot once (refusing while Sony's is selected) and, at each
gadget enable, binds llusbdac's own function or Sony's (the `route` parameter). Sony's attribute
files are passed through to Sony's handlers. llusbdac's own function sends no netlink event: a
PLAY would make Sony's service open a capture card that is not there and a sound service track
on the DAC llusbdac holds. Its in-kernel player writes to `pcmC0D0p` (1 ms periods, 4 ms target,
16 ms buffer, asynchronous feedback through musb's `pf_get_uac2_buf_status`). The host sees
`054c:0b8b`, "Walkman ZX300 Series". Counters and the page's meter line are in
`/sys/module/llusbdac/parameters/`.

**Crash and hang paths found in llusbdac** (this kernel panics on any oops,
`CONFIG_PANIC_ON_OOPS=y`, and reboots 5 s later). The worst for an unstable connection: high-speed
descriptors only, so a link that falls back to full speed makes Sony's composite.c walk a NULL
`fs_descriptors` on SET_CONFIGURATION, in the interrupt handler; `panic()` on any ALSA ioctl
failure; a blocking `filp_open` of a busy DAC that wedged unbind under Android's gadget mutex;
2 × 144 KiB of contiguous memory allocated unchecked on every enable (NULL written from the USB
interrupt under fragmentation); a `printk` per bad packet from the interrupt handler; string ids
exhausted after about 250 USB DAC entries. All fixed; `llusbdac-zx300/README.md` lists each with
its fix. Two found on the player: 64 kHz does not hold on this DAC (about 210 underruns a second;
Sony's function never offers it), so it is not offered; and the first stream of a session has one
underrun about 40 ms after the DAC opens (none after), left as is.

**Sony's own function has a bug on Macs.** It answers a GET CUR of its clock by setting
`c_prm.ep_enabled`, then its SET_INTERFACE sees the flag and starts nothing: the first stream after
entering USB DAC mode at an unchanged rate is silent, with no USB packet at all (seen with the
module unloaded; with Sony's own debug output on, Sony's driver logged no request). On Sony's
route the module wraps Sony's `set_alt` and clears the flag when Sony holds no request for the
endpoint, which is exactly the stale case (`module/sonyfix.c`; Sony's structures checked against
the running kernel first). On the player: the first stream at an unchanged rate played, once per
Sony session (`sony_fixes`).

**The Direct switch** (`ui/usbdac/UsbDacPage.qml`, loaded by one Loader line at the end of the
0x679458 page) is Sony's `SourceDirectSwitchButton` at the right of the title, as on Sony's sound
settings pages. It writes the `route` parameter (the loader makes it group 100, the player's,
mode 664) and `/data/sony-peq/runtime/usb-dac.txt` (read by the loader at the next start). A change
while USB DAC mode is on re-enables the gadget, so the new route binds at once. With llusbdac as
the route, the page writes Sony's format line and drives Sony's meter from the module's `meter`
line (25 reads a second while the page is visible; the scale's labels sit at segments 0.2, 5.5,
10.5, 15.5, 20.5, 25.5 and 30.5; rises at once, falls 20 dB a second, a 1.5 s hold). For 4 s after
a change the line says which way the sound now goes ("Sony's sound processing", "Direct: low
latency").

**Direct Mode in Settings (r41)** (`ui/usbdac/UsbDacSettingRow.qml`). Settings ▸ Function
Settings ▸ USB DAC Settings is Sony's 0x67aa94 (uncompressed, 1110-byte slot, one checkbox row:
charging from the connected device). `67aa94-usb-dac-settings.json` drops its comment lines
(798 bytes left), turns the rows' `Item` into a `Column` and adds one Loader line after Sony's row.
The loaded row is Sony's `SettingItemCheckbox` with a description (title "Direct Mode"; the
text carries its line breaks, as Sony's row does not wrap: at most 356, 338 and 363 px of the 376
in English, Chinese and Japanese, measured with the player's SST, DF and SSTJp fonts). It reads
the `route` parameter once a second while the page shows ("0" on, "1" off; no file: greyed,
"Not available: Sony's own USB DAC is in use") and writes it and `usb-dac.txt` as the switch
does. `tst_usbdac` (12 tests) covers the row; `tst_screens` loads the patched page from the
player and checks the row sits under Sony's.

**Sony's Direct Source while llusbdac plays** (`ui/usbdac/UsbDacDirect.qml`, `UsbDacShared.js`).
While llusbdac's `state` reads 1–3 (USB DAC mode bound to llusbdac's own path), Sony's own Direct
Source is on, as the user asked: Sony's screens then behave as with Direct Source (the overlay on
the sound settings pages, the greyed Sound Settings entry).
- Sony's shared switch panel 0x5fc962 (one Loader line, comments removed to fit: 673 of 682
  bytes) exists in the player window, the USB DAC window (`usbDacDeviceWindow.sourceDirectOrClearAudio`)
  and on the sound pages. Its `directSoundChanged(bool)` goes to Sony's C++ (`OnSourceDirectChanged`,
  `SoundEffect::SetSourceDirectAsynchronously`). When `state` turns 1–3, the user's setting is saved
  (`/data/sony-peq/runtime/usb-dac-srcdirect.txt`, "0"/"1") and Sony is asked for Direct Source
  on. When it turns 0, Sony is asked for the saved value and the file is emptied. A `.pragma
  library` shared by all panels in the app makes the save and the restore happen once; the file
  carries them across a restart of the app. Panels poll every 2 s, hidden ones too.
- While locked, the switch is disabled and held on, and so is the SCmnSwitchButton inside it,
  because Sony's button draws itself off when disabled (`checked && enabled`).
- Settings' Direct Source row (0x649c14): `checked` or'ed with the lock, `enabled` and'ed with its
  negation, and `checkboxHideWhenDisabled` off while locked, so the ticked box stays visible.

Removing Patchman while the setting is forced leaves Direct Source on (the remover cannot ask
Sony's app); the user turns it off in Settings.

**Loading.** The launcher starts `/system/vendor/patchman/llusbdac` (setuid root, 4750, group 100)
with Patchman's player; it loads `/system/vendor/patchman/llusbdac.ko` once per boot (with
`route=1` if the saved route is `sony`) and gives the route file to group 100. Marks in
`/data/sony-peq` (root's, 755): `llusbdac.loading` is written and synced before `init_module` and
removed after it; found at a start, it becomes `llusbdac.failed`, and the module is not loaded
again until Patchman is reinstalled. `/data/sony-peq/runtime/llusbdac-off` keeps Sony's own USB
DAC. Sony's player at a HOLD start-up runs no helper.

**Checked on the player** (2026-11-30, a Mac as the host; the module first loaded from `/tmp`,
then everything installed file by file with player d0eb554b…):

| Check | Result |
| --- | --- |
| Sony's DAC tile binds llusbdac | `audio_func,adb`, CONFIGURED; the Mac lists "Walkman ZX300 Series" |
| Formats | 44.1 / 48 / 88.2 / 96 / 176.4 / 192 / 352.8 / 384 kHz at 16/24/32 bit reached `pcm0p` with no underrun after the first; 64 kHz did not (removed) |
| Leaving USB DAC mode | disable, DAC closed, unbind, player stopped in about 40 ms; CPU limits restored; `rmmod` then gives Sony's function back |
| Gadget off/on while streaming | 10 cycles 0.3–2 s apart, then 6 route switches: 14 binds, 10 streams, no USB or DAC error, no restart |
| Cable | about 10 pulls (3 slow, then a quick wiggle) while playing: each a clean disconnect; the stream came back by itself |
| Full speed | the controller forced to full speed (`musb_hdrc` `speed=0`) and the cable replugged in USB DAC mode: "full-speed config #1", no oops; the Mac lists no audio device |
| Mac asleep and woken | no restart; the stream came back after the wake. macOS kept the port awake (no suspend reached the Walkman), so a bus suspend itself was not exercised |
| Sony's route | Sony's own function bound; format line and meter shown by Sony ("PCM 96 kHz"), DSEE upscaling on; the first-stream correction applied once per session |
| Stock Sony USB DAC (module unloaded) | streams only after a rate change on the Mac (Sony's bug above) |
| Start-up | the launcher's helper loads the module (15 s after boot), before Sony brings USB DAC mode back (21 s); the saved route is used; `route` belongs to group 100 |
| The USB DAC screen | the Direct switch at the title's right, Sony's own; it changes the route at once; the direct route shows "PCM 96 kHz" and moves Sony's meter |
| Direct Source | with Direct on, Sony's own Direct Source switches on (Sony's overlay on the sound pages, Sound Settings greyed; its switch and Settings' row locked); with Direct off, the owner's setting is back and `usb-dac-srcdirect.txt` empty (checked by the owner) |

## Touch and scrolling (r41)

**Measuring.** `native/pmswipe.cpp` is a test tool, never shipped (not in overlay.json or
install.sh): pushed to `/tmp` and run as root over adb, it injects touches into the panel's input
node in the driver's own report order and samples, on one clock, the display's frame interrupts,
the GPU's, cpu0's frequency, the run and wait times of the app's GUI and render threads, and on each
composed frame the shown buffer's offset and a few luminance columns, from which the displacement
between frames follows. `tools/zx300-frames.py` reads its CSV on the host. Measured on the player
with r40: list glides with a frame-step coefficient of variation of about 1, jumps of 67–121 px and
stalls, and a drag running ahead of the finger. **The same measurement has not been repeated with
r41 on the player.**

**Lists** (resource 0x5e9d71, `EdgeDetectListView`, the base of Sony's library lists; new in the
overlay, `patches/5e9d71-list-flick.json`, 2,595 of 5,181 bytes). Sony's `onContent_yChanged`
handler called `base.flick(0, calc_velocity)` again on every frame of a glide, with
`flickDeceleration` 1 as a marker. It is removed. `onFlickStarted` now replaces the release's flick
once, before any frame, with Qt's own: velocity clamped to `maximumFlickVelocity`, deceleration
2000·v/T, where T is the list's `stop_animation_duration` (2,500 ms when it is 100 or less), so the
glide lasts T/2 and travels v·T/4, the distance Sony's code gave. A flag stops re-entry; in Qt 5.3.2
the nested `flick` does not emit a second `flickStarted` (`qquickflickable.cpp` 1534–1564). The list
is `pixelAligned`. The lists that had no glide, whose T is 0 or 100 (the Artist ▸ Albums year view;
0x64474a and 0x645c1e, the High-Resolution and Storage tops), now glide like the album list
(T = 2,500 ms).

**Swipes** (0x611889, FrameWork, on top of v1.5.1's edit; `611889-swipe.json`, 5,786 of 6,092
bytes): both swipe animations OutCirc → OutCubic over `d < 2 ? 1 : max(min(140, 1.5·d), min(200,
d/2))` ms (vertical: d/2.5), d the distance left.

**Home** (0x5f7d91, LibraryIcon, in the net-tiles edit; 3,328 of 4,222 bytes). `snapTo(page)` takes
`min(200, max(min(140, 1.5·d), d/2))` ms, a short snap-back (d < width/10) `min(140, 3·d)`, with
OutCubic, and `onMovementEnded` uses it in every case, so a swipe that starts during a snap past the
first or last page snaps back (Sony's code left the page between two). The jump back: Flickable
takes the press position from the content position in its press filter, before the child's
`onPressed` (`qquickflickable.cpp` 976–978, 1048–1053), so with a snap still running the drag
started from where the content had been at the press. `stopSnap()` disables the Behavior, writes
`contentX = contentX` and enables it again (with `enabled` false, `qquickbehavior.cpp` write()
stops the running animation and writes the value) and clears `pageAnim` by hand; `loc.onPressed`
calls it first, so the content stops where the press found it. A press that stopped a snap finishes
it on release or press-and-hold (on cancel only when the grid is not moving). `ui/net/LibraryTiles.qml`'s
tiles call the same `stopSnap()` in their own `onPressed`, since their MouseArea sits above Sony's.

**Album rows** (0x63c7c1, in the search edit, and the year view, `patches/ArtistAlbums-covers.json`):
`is_coverart_visible` is set before `main_contents_id_text`, and CoverArtAll's `main_contents_id`
is empty while the single cover shows, so a row asks for its cover once. The All row keeps its
three covers.

**Placement of the network page and the catchers** (`ui/net/NetHome.qml`). `currentNavigationBar()`
is remembered within one placement pass only (`beginNavPass`/`endNavPass`: cleared at each pass and
when the outermost pass ends; a call outside a pass always walks). The walk reads `children` once
per item and, in Sony's swipe grid, enters only the current screen's cell (`gridArea.cache[sc.screenID]`):
of the 312 QML files in Sony's resources, only windows, the dialog layer and popups hold a
`NavigationBar`, never a grid screen. The 1.5 s timer calls `checkPlacement(full)`: every 4th tick
(about 6 s) is a full pass; the others run `placementStale()`, which never walks the tree and asks
for a pass when Sony's screen, the sound stage, the last bar's parent, visibility, place or height,
or a caught Sony image changed, or the go-to-player catcher is down where it belongs. The catchers
and the page write only values that differ (each pass had marked the images dirty twice). With r40
a pass walked the tree up to five times every 1.5 s, which held touches for 100–350 ms.
Diagnostics (`/data/sony-peq/runtime/net-diag.txt`) are written only when
`/data/sony-peq/runtime/net-debug` exists (mode 644, read once when Home loads; error lines always);
the line now gives the walk's count, items and time.

**Polling.** NetState polls only while its top bar is visible (`polling: cluster.visible` in the
RightCluster patch) and skips an unchanged `state.json` (each reading re-ran about 30 bindings);
WifiGlyph and Settings' Wi-Fi rows read `wifi.json` only while visible; WifiState assigns
its lists only when their text changes, and its quick reads after a command (8 s) now happen (the
time stamp they compared with overflowed an int). BatteryIndicator's charging sweep is a 300 ms
Timer in eighths instead of a per-frame animation. NetRow's chevron (its condition never held: every
such row has options) and its jacket clip (PreserveAspectCrop already crops) are gone; MusicPanel's
list is `pixelAligned`.

**Logging and the animation step.** `patches/log-policy.json` sets `PATCHMAN_DEBUG=0`: the player's
stderr capture (to `/data/sony-album-test/run/player.log.part`, exported as `sony_album_player.log`)
is off unless `/contents/Patchman-debug` exists at start-up (v1.5.1 shipped it on, for a test). The
launcher (`launcher-helpers.json`) exports `QSG_FIXED_ANIMATION_STEP=1` for Patchman's player only,
after the LD_PRELOAD lines, when `/data/sony-peq/runtime/fixed-step-on` exists. It is opt-in because
the comparison on the player has not run: frame rate in flicks and fades, the wall-clock time of
Sony's fades and swipes (at most +5%), SwipeArea's 450 ms hold, NetState and NetHome polling during
an animation, and one screen-off check (with a fixed step, QML Timers advance in 16 ms frame steps
while any animation runs and lose time during GUI stalls).

**Tests** (Qt 5.15 offscreen, not Qt 5.3.2). A flick harness on the patched 0x5e9d71 (10 of 10:
travel v·T/4 for T 2,500 and 3,000 and both defaults, the 3,000 px/s cap, contentY whole and
monotone, one flickStarted and one flickEnded per flick); a Home harness on the patched 0x5f7d91
(12 of 12: a second swipe 50, 100 and 150 ms after release stops at the press with no backward
step, a tap and a hold during a snap, swipes past either end; the first version of the edit failed
6); `tst_net` 43, `tst_wifi` 12, `tst_battery` 21.

## Cortex-A7 builds (r41)

The MT8590 is a Cortex-A7: ARMv7-A, Thumb-2, VFPv4, NEON with FMA, hardware divide. Every program
and library Patchman builds (19 in the package; the kernel modules aside, see below) now targets it
(`llvm-readelf -A`: Tag_CPU_arch v7, Tag_FP_arch VFPv4, NEON with FMA, Thumb-2, Tag_DIV_use
permitted; GCC-linked programs name the CPU "7-A", from libgcc's merged tags). The sources and their definitions are unchanged; only the code generation changed (and
wifid and the wrapper go from -Os to -O2, and the wrapper is now stripped, as the scripts' headers
say).

| Group | Payload (installed as) | Script | Checked by |
| --- | --- | --- | --- |
| clang / LLD, glibc 2.23 | shim (`libsony_peq.so`, `587e7b08…`), year-shim (`libalbum_years.so`, `04095925…`) | `native/build-glibc-shims.sh` | `targets/nw-zx300/tests/glibc-shims/test-glibc-shims.sh`: v1.5.1 against the new build under QEMU with the device's glibc, PCM through every effect bit-exact (14 scenarios, Bluetooth included), the year shim's four sort orders equal to the reference; `compare-elf.sh` (exports, imports, NEEDED, SONAME) |
| rustc 1.95.0 | profile (`sony-peq-profile`, `6c8b23b3…`), ui-helper (`sony-peq-ui`, `e42373ba…`) | `native/build-upstream-rust.sh` | `source/tests/upstream-rust/equiv.sh`: v1.5.1 against the new pair, every byte identical over 3,338 profile records, 37 UI states and 534 output files |
| rustc 1.92.0 | netplayd (`604147e4…`, r45 IPv4 first, the sign-in page and the bot check in every language, the account asked again, AAC 256 kbps from YouTube Music's web client for Premium, the sign-in kept renewed, Now Playing's lyrics (time-synced), nothing asked again with a refused sign-in, 2026-12-03; before it `3c831271…`, r44 fewer wake-ups, 2026-12-02; before that `68f787d1…`, r43 network changes, 2026-12-01; before that `01a81a3e…`, r42's `6ebb910c…` rebuilt byte for byte first) | `netplay-zx300/build.sh` | the relink (`52336fe1…`): a smoke test under QEMU (not in the repository): usage, an unknown command and seven decodes over HTTP with a seek (WAV, FLAC 44.1/24 and 96 kHz, MP3, AAC, ALAC, Vorbis), every output byte-identical (timings aside) from r40's netplayd through the first A7 build to the relinked one. The shipped build adds r41's network-player fixes (Show all, Up next de-duplication, like counts) and the solver's memory level (`oom_score_adj` 8 per song, 1000 for the compile): `cargo test` (20, with saved YouTube Music answers) |
| musl.cc GCC 11.2.1, static musl | wrapper (`hagodaemon`, `b4d7fa12…`), year-builder (`album-year-cache`, `a5d998ff…`), qjs (`ea09bd79…`), wifid (`5aeeb59b…`) | `native/build-musl-tools.sh` | `verify` first rebuilds each shipped stock binary byte for byte; `source/tests/zx300-musl-tools/test-musl-tools.sh` runs old and new under QEMU as a Cortex-A7: qjs 98 runs the same (QuickJS's own tests; 7 fail identically in both), wifid 51, year-builder 38 (and `test-years.py`, `test-photos.py`), wrapper 25 cases; qjs's log, log2 and pow bit-identical over about 5 million inputs |
| musl.cc GCC 11.2.1, static musl | `wpa_supplicant` (`9bf31931…`), `wpa_cli` (`4be474fd…`), `iw` (`2fea7a56…`) | `wifi-zx300/build.sh` (`container/userland.sh`) | its CPU check (every object ARMv7-A Thumb-2, C files VFPv4, NEON-FMA, DIV; libc from the A7 sysroot, by link map) and reproducible output; old and new under QEMU as a Cortex-A7 (a harness not in the repository): 21 runs the same, only OpenSSL's version line differs (it names the new flags); their link maps hold none of the five libm members that differ; on the player Wi-Fi associated and got an address (r41) |
| `native/build.sh` (clang, already Cortex-A7 before r41) | btrx, listsearch, sstrack, pmlevel, llusbdac, apphook (`libpm_apphook.so`), dsee (`libpm_dsee.so`) | `native/build.sh` | byte-identical rebuilds |

**C runtimes.** The GCC tools link a Cortex-A7 rebuild of musl.cc's own musl (1.2.2-git, the same
commit and headers) from `wifi-zx300/build-musl-a7.sh`; its `verify` ties the snapshot to musl's
signed release and rebuilds musl.cc's `libc.a` byte for byte with the default flags, and
`wifi-zx300/tests/musl-a7/test-musl-a7.sh` links a broad libc test four ways and compares every
output under QEMU. The Rust binaries link Cortex-A7 builds of the musl release their rustc ships,
with Rust's own patches, from `native/build-musl-a7-rust.sh` (gpg-checked tarballs, Rust's
configure call, musl's own optimisation levels): musl 1.2.3 for rustc 1.92.0 (netplayd) with the
two CVE-2025-26519 iconv patches, musl 1.2.5 for rustc 1.95.0 (profile, ui-helper) with those and
CVE-2026-6042 and CVE-2026-40200; patches in `native/musl-rust-patches/`. It has recipes for those
two rustc releases only; any other stops with "no recipe for Rust X" (`A7_LIBC=0` links rustup's
generic runtime). Link maps show every `libc.a` member taken from the A7 archive.

**libm.** With `-mfpu=neon-vfpv4` GCC predefines `__FP_FAST_FMA`, and musl's `log.c`, `log2.c` and
`pow.c` (and the tables in `log_data.c` and `log2_data.c`, whose layout follows the macro) then take
an fma-based path that rounds differently in the last bit for about 1 input in 25,000 to 200,000
(found by comparing qjs's `Math.log`, `Math.log2` and `**`, old against new). Those five are
compiled with `-U__FP_FAST_FMA` in both musl builds, so libm's results are bit-identical to the
stock builds'. The one exception is the NaN results of `fma`/`fmaf` (hardware `vfma` quiets a
signalling NaN and picks payloads differently); none of the binaries links `fma` or `fmaf`.

**Still generic** (prebuilt runtime objects, not rebuilt): in the GCC tools, libgcc's helpers (64-bit
division, double/int64 conversion) and `crtbeginS.o`, ARMv5TE from the musl.cc toolchain; in the Rust
binaries, rustup's `libunwind.a` (reached only when a panic unwinds or a backtrace is printed) and
`crtbegin.o`/`crtend.o`, generic ARMv7 Thumb-2 / VFPv3-D16.

**Not Patchman's to rebuild:** Sony's player, its audio daemon (the recovery copy) and the NW-ZX500
DSEE engine (Sony's code); upstream `goto-target` (ARMv5TE; its source, the B6 helper, is not
available); the kernel modules (Linux 3.10 kernel code, built with the kernel's own flags).

**Boot guard.** `make-patches.py` writes `patches/boot-guard.json` from `src/runtime/boot-guard.sh`:
the guard pins the A7 wrapper (`WRAPPER_SHA`), shim and profile, and `BUILD_ID` is the SHA-256 of
"Patchman NW-ZX300 PEQ backend\n" and one "wrapper|shim|profile <sha256>\n" line each
(`acafa0d2…`; it stays v1.5.1's `29531c4a…` when all three are v1.5.1's). A changed binary must not
inherit a playback confirmation (docs/BUILD.md), so after installing r41 the guard runs one new
first-audio trial: wired PCM/FLAC on the first cable-free start, or `trial-did-not-reach-audio` and
PEQ off (Sony's daemon restored, so DSEE Ultimate is off too); installing again gives a new trial. install.sh's
`known_wrapper`, `known_shim`, `known_profile` and `known_ui_helper` (and remove.sh's
`known_wrapper`) accept the r41 file first and keep the earlier and v1.5.1 ones. After rebuilding a
backend binary: `make-patches.py`, then `tools/pin-zx300.py`.

## Functions, USB DAC and the Bluetooth receiver as owners (r41)

**Functions.** The app changes function only through `FuncMgrService::EnterFuncMode(const FuncMode &)` (libFuncMgrService.so, imported by nothing else), from `FuncControl::setFuncTree` and `Enter/ExitInitalMode`, and only when `GetCurrentFuncMode()` differs. FuncMode (GetName, libFuncMgrServiceFw.so): 0 MediaPlay, 1 UsbDac, 2 Fm, 3 DirectRec, 4 Dmr, 5 Dms, 6 Initial, 7 A2dpSink; the app's map: kFuncMusicPlay and kFuncLanguageStudy 0, kFuncUsbMusic 1, kFuncFmRadio 2, kFuncDirectRec 3, kFuncDlnaDmp 4, kFuncBtReceiver 7, kFuncNone 6. libpm_apphook.so wraps both functions (it only watches; it calls neither itself, unlike r28–r29): entering mode 1 writes `usbdac` for netplayd (owner "usbdac"), mode 7 writes `btrx` (owner "btrx"), modes 2–5 write `away` (owner "sony"); leaving mode 1 or 7 writes `usbdac-end` or `btrx-end` (`end_command`), and going straight from one to the other writes only the new one; the side buttons go to Sony at once, the hook ends its suspension of Sony's player without reqResume, and a player request inside such a function while sstrack runs sends the same command instead of `yield` (which stops). GetCurrentFuncMode's first answer covers an app restarted inside USB DAC. The hook's state gains `func N`.

**netplayd.** `usbdac` and `away` pause where it is (owner "usbdac" or "sony"; a loading track pauses at its start without opening the output); `usbdac-end` sets "sony" again if the owner is still "usbdac", and resumes nothing. While "usbdac" or "btrx" (`State::held`), the hook's toggle/next/prev and DLNA Play/Next/Previous/SetAVTransportURI are refused (UPnP 701); the page's own commands still start playback and make the owner "net"; one function's end never clears the other's owner (`function_ended`). At start-up, `func 1` gives "usbdac" and `func 7` "btrx". Sony's A2DP sink plays through the sound service's one Music track (TrackType 0, libBtPlayerService's `AudioControl::CreateAudioTrack`), so a YouTube start from the page inside the receiver ends in "output busy" while the phone streams. Side buttons: `keys net` only when the owner is "net" and something plays, loads or is paused; a change is sent to the hook at once (repeats every 2 s). NetState reads "usbdac" and "btrx" as "sony" (and sets `usbDac`, `btReceiver`), so NetHome and RightCluster give Sony's player the turn. Tests: `cargo test` (28), `tst_net`, `tst_topbar_source` (`test_4_usbdac_owner`), and a host harness that loads the real hook with the ZX300's glibc under QEMU (27 checks, kept outside the repo).

**The DSEE logo in USB DAC and the Bluetooth receiver.** Sony's status bar has no format text in these functions, and DseeBadge followed the file only with format text. It now reads the hook's state (`func N`) every 2 s while there is no format text, and in modes 1 and 7 takes the function as the track (`func1`, `func7`): the logo follows `/tmp/pm-dsee-active` there as for a track, Direct Source (llusbdac's Direct) hiding it. `tst_dsee_badge` `test_12_usb_dac_and_bluetooth_receiver`.

**USB DAC meter flicker.** With llusbdac as the route, Sony's USB DAC service (idle there) still called the page's `frameUpdate` with nothing to show, between UsbDacPage's frames: the meter flickered between the two (seen at 60 fps). 0x679458 now has `pmMeter` and `pmFrameUpdate`: while `pmMeter` is set Sony's own updates are not drawn, and UsbDacPage sets it while llusbdac plays and draws through `pmFrameUpdate`. A failed or short read of the `meter` line counts as a miss; only three in a row leave the meter to Sony. `tst_usbdac` `test_11_meter_is_ours`.

**Bluetooth receiver without seeking.** The receiver panel's seek bar takes no touches (the bar and times show the phone's position); btrx keeps its `seek` command, unused. `tst_btreceiver` `test_position_without_seek`.

**Go-to-player on the player screens.** NetHome takes Sony's go-to-player button whenever the network player has the turn or its Now Playing is in front (`takesPlayerButton`), and draws it enabled unless Now Playing is in front with the network player's turn (`playerButtonActive`). On Sony's player screen with the network player's turn it slides Now Playing up; on Now Playing with Sony's turn (`toSonyPlayer`) it runs Sony's own `qrc:/framework/TransitFaderAnimation.qml` as FrameWork does for the player's NowPlaying action (effect "fade", one window: the page fades out over 100 ms, OutCirc, Sony's player screen held at 0 and then shown whole), and the hand-off ends without Sony's slide back. `tst_net` `test_46_player_button_on_player_screens` covers each player screen with each owner.

## Spectrum analyzer on the network player's Now Playing (r41)

Sony's player picks its playback screen with Options ▸ Change Playback Screen (kMid9214: Standard, Spectrum Analyzer, Analog Level Meter, Digital Peak Meter; ScreenSettings.json actions SpectrumAnalyzer / DigitalLevelMeter / DefaultPlayerScreen, history 0); SwipeUp opens the sound effects (conditions 1–8). Now Playing's Options has Sony's "Change Playback Screen" row (020255, `ic_option_select_player_style.png`) opening a second option menu (kMid9211, 250 ms after the first closes, as Sony's) with Standard (020027), Spectrum Analyzer (020028) and Digital Peak Meter (020333) and Sony's `btn_radio_on/off` icons, labels through `qsTranslate("dmpapp::MusicPlayerViewModelBase", id)` (NetText.sony, with an en / zh_TW / ja fallback). netplayd's `display cover|spectrum|meter` is stored in netplay.conf (`display=`, `meter=` kept in step) and published in state.json.

`ui/net/SpectrumView.qml` loads Sony's own `qrc:/components/SpectrumAnalyzer.qml` in the artwork's place (480×334, 1:1 with two meta lines, 308/334 with three; Sony's component reports height 24). `ui/net/Spectrum.js` is Sony's view model: 21 ms ticks, levels rise at once and fall 2 dB a tick, a peak held 57 ticks then reset, Sony's 31-step scale (0–7 dB down at 4 dB a segment, 8–13 at 3, 14–57 at 2, 58–63 at 3, 64–71 at 4, 72–76 at 5), a bar one segment lower where it meets its peak, queued frames merged. It reads about 30 times a second while shown, uncovered and playing, and leases the data from netplayd (`spectrum on` every 20 s, `off` when hidden, paused or destroyed; a 60 s lease).

Data: Sony's player gets its spectrum from AudioAnalyzerService in mode 1, set up from its built-in AudioAnalyzerSettings (no JSON file on the device): 2048 samples, 30 updates a second, passbands `{fc, qf}` 50, 100, 160, 250, 500, 750 Hz, 1, 2, 4, 8, 16 kHz at qf 400 and HIGH 28 kHz at qf 300 (a bilinear band-pass with Q = qf, none above fs/2). pmlevel's FIFO takes `spectrum`: it sets the analyzer up the same way and writes `spectrum-dsp` (`SEQ L1…L12`, `ceil(20·log10((a>>16)/32767))`, -81 for nothing), after DSEE and the EQs. Without it (aplay, hi-res, Bluetooth) netplayd's own filter bank (`spectrum.rs`, Sony's band-pass design at Q = qf/100: a Q of 400 would make the 50 Hz band answer over seconds) writes `spectrum`, peaks per 1/30 s published 0.55 s late as the meter is, only while leased, with the backlight on and no fresh `spectrum-dsp`; HIGH stays empty at 44.1/48 kHz. Cost: 6.7 ns a sample on the host, an estimated 0.3–1% of one A7 core. Tests: `cargo test` (band centres, silence, Sony's dB, timing, the lease), `tst_net` test_64/65.

**After the owner's test (r41).** netplayd's spectrum uses Sony's passband Q as is (400, 300 for HIGH), in f64 (at Q 400 the 50 Hz filter is so near instability that f32 rounding lit it): a tone at a band's centre reads its level, broad sound 20–27 dB under a Q of 4, as Sony's analyzer reads it (white noise, unit test `broad_sound_reads_as_sonys`); the bands answer as slowly as Sony's (a steady 50 Hz tone settles in about 13 s, 1 kHz in about 1 s). state.json `meterGain` is minus YouTube's `loudnessDb` when positive (the chosen format's, else `playerConfig.audioConfig`'s; 0 for DLNA), applied in QML to `spectrum`, `spectrum-dsp`, `level` and `level-dsp` (silence stays empty); the sound is unchanged. r42 (owner): reverted; the meter and the spectrum show the levels as they come, and netplayd's `meterGain` is no longer used. SpectrumView: one 33 ms timer driven by the data (Spectrum.js on elapsed time: 2 dB per 21 ms, peaks held 1197 ms), `frameUpdate` only on change; frozen (no read, no step, no frameUpdate) while Up next or Favorites is visible, Now Playing is dragged or slides, or the page is disabled; frames skipped while the view's on-screen position or opacity changes; `spectrum off` after 3 s frozen. Measured in tst_net test_66: 30 frames, 31 reads, 13–23 frameUpdates a second steady; none while Up next peeks. Sony's OptionMenuList stretches every icon to 66×88, so the Change Playback Screen rows use Patchman's 66×88 radio marks (native/gen-radio-marks.py, embedded as data: URIs). Logging (`logq.rs`): debug mode by marker file at start-up; quiet drops `command X` lines (refusals kept), adds one `owner:` line per change and `track N: yt|url` (no title or URL); stderr truncated at 256 KiB, checked at start and every minute (pmlevel shares the file).

**The session is taken over (r41, after the owner's test).** On the first play after a boot, pmlevel's Start answered 1: Sony's app had the analyzer session already, in level mode, so pmlevel never set spectrum mode, and the level updates kept its watchdog content: the view drew netplayd's own bands all along (about 20 dB hotter, HIGH always empty). Seen on the player: `spectrum-dsp` missing with YouTube playing through Sony's sound service; an `off` and `spectrum` on the FIFO gave Sony's bands at once (`-42 -29 … -62 -68`, HIGH lit by DSEE). pmlevel now takes over a session it did not start (Stop, then its own Start and set-up; Sony's app starts the session again when it needs it), and its watchdog counts only the kind of update asked for (levels or spectrum), stopping its own session before starting it again (Start alone left a session as it was).

## Sony's player screen (r41)

Sony's standard player screen (0x634b92) is 552 px tall above the playback controls on the ZX300 (measured on the player: y 66 to 618, with Sony's 72 px navigation bar). v1.5.1's compact metadata (0x6315a1: time bar 20 + 46, title 11 + 43, artist 5 + 37, a 17 px inset, no album line) was sized for the NW-A55's 40 px bars, so under the 8 + 400 px cover the artist line ran 18 px under the controls. `634b92-player.json` makes the cover give way: `coverArtDimension` is `max(300, min(400, height - coverArtTop - meta.height + 11))` (the inset counts 11 of the 6 px left above the controls): 372 px on the ZX300, 400 wherever it fits. `6315a1-player-title.json` puts the title back at Sony's size in the compact layout too (34 px on a 47 px row, as the digital level meter screen, which is not compact, shows it; v1.5.1 had 30 on 43), at the owner's request. `tst_screens` `test_player_screen_cover_gives_way` (stand-ins in `player-stubs/`).

## Device information (r41)

Sony's Unit Information page (0x65ba26, on top of its r36/r40 edit: `info_hooks` in make-patches.py's i18n loop) loads ui/info/InfoHeader.qml in place of its Model row (the row stays for a player without the file: `visible: !pmInfo.item`), and ui/info/InfoCredits.qml after its last row; packed 1698 of the 2319-byte slot. The header takes Sony's version and copyright apart (InfoText.js `split`): the version goes, the Sony line moves to the header, and Walkman One's lines stay in the System software row without empty lines. The model is fixed text ("NW–ZX300"), as Walkman One reports NW-WM1Z. The drawing (`ui/info/images/zx300_line.png`, 43×113 since r42) is native/gen-info-art.py's, shapes measured on Sony's product photo and anti-aliased by distance (no photo pixels kept). The Nextman wordmark (`ui/info/images/nextman_wordmark.png`, 255×46, its baseline on row 45, drawn on the pixel grid) is drawn by the same script: monoline lowercase with round ends (a 5 px stroke on pixel centres; stems, bars, baseline and x-height on whole pixels), 0.75 of its size in the owner's logo, at x 24 with its baseline at y 270 in place of the "Nextman" text (r42). The ZX300 drawing is on the pixel grid too since r42 (43×113: a 2 px outline on whole-pixel columns, 1 px inner lines on pixel centres), as the owner found the first one blurred. `InfoVersion.js` holds the build's date and time (YYYY.MM.DD.HHMM), set when the release is built. Tests: tst_info.qml (fixture prepare-info.py), in the preflight.

## r42

**Keyboards.** Sony's Text Input screen is `qrc:/sid_7202_ime_setting/IMESetting.qml` at 0x657078 (uncompressed, 1196 bytes in a 1200-byte slot), found in the rcc tree at 0x6556f2 (names 0x6558f8, data base 0x65603c; the tree that also holds DeviceSetting 0x65ad72; not in rcc-index.json). Its rows come from Sony's C++ model (label, item_id, isChecked); the labels are QObject 990001–990004 (English, Japanese, PinYin, Changjie), mapped to imeType names by `ui/search/Keyboards.js`. 0x657078 loads `KeyboardChoices.qml`, which hides Sony's radio list and shows checkboxes (`runtime/keyboards.txt`: ids in list order ended by a `.` line, since a Qt PUT to a file need not truncate it) and keeps Sony's C++ choice on a checked Sony keyboard through `keyboardChanged(item_id)`; 0x65ad72's Text Input row describes the checked keyboards (`KeyboardNames.qml`). Sony's ImePanelPopup (0x5f1db4, 1616 of 1630 bytes) loads `PopupKeyboards.qml` with one Loader line: it pre-sets `hasLoaded`, then at the title opens the keyboard used last (`keyboard-last.txt`), Sony's through Sony's own `onImeTypeChanged()` with the field's `inputPanelImh` restored, or ZhuyinKeyboard after `proxyHelper.closeInputContextPlugin()`, typing into `imeInputEdit`; Cancel and OK commit the syllable. Measured from the plugins' embedded qrc: Sony's panel fills the popup moved up 72 px; the 12-key pad is 5×4 cells of 96×80 (y 408–728) under a 60 px candidate row (348–408); Changjie 320 + 60 px, Pinyin 320 + 60 + 60; 728–800 is Sony's navigation bar; so the globe sits in the navigation bar's fourth (Option) slot, x 360–480, y 728–800, on every keyboard (Zhuyin's own globe key off inside the popup), drawn like Sony's nav icons: `native/gen-globe-icon.py` makes `ui/search/images/globe_normal.png` and `globe_pressed.png` (120×72; a 30 px ring with meridians and parallels in 2.5 px lines, white at 60%; pressed at 100% over a 20% white rounded box from (8, 8) to (112, 64), as Sony's `btn_navi_*_pressed` are, measured, not copied). When Sony's popup shows its Option button and two or more keyboards are checked, PopupKeyboards hides it and the globe takes its place (Back, Now Playing, Library untouched). Held for 500 ms (its own Timer: Qt 5.3's MouseArea has a fixed 800 ms pressAndHold), the globe opens the keyboards checked as Sony's option menu (the Settings button's, qml-dump 0x60e22c: `qrc:/popup_option.png` in a 5 px frame, 88 px rows of `list_option_4s_no_separator_normal/pressed.png` with 1 px `separator_option.png`, 349 px wide, its bottom 90 px above the screen's and its right 24 px in, as Sony's OptionMenuBack places it) with Sony's 88 px radio dots on the left (`qrc:/btn_radio_{on,off}_{normal,pressed}_88.png`, 0x6202c8; left radio, text after it, as 0x61511d), on for the keyboard in use and pressed under the finger. Still holding, sliding onto a row and letting go chooses it; let go elsewhere and the menu stays for a tap; a touch anywhere else (a MouseArea over the keyboards, under the globe) or on the globe closes it, as Sony's opacity area does. Choosing saves `keyboard-last.txt` as the globe does (`pick()`; `next()` is `pick(Kb.next(…))`). `createInputPanel` destroys the old panel; `openInputContextPlugin` reloads only when the library changes. Latin-only, password and digit fields get Zhuyin's English or number layout without the globe (WifiPanel declares LatinOnly, SensitiveData, NoPredictiveText). The list applies in every UI language. Device Settings shows the Text Input row whenever Sony would for its own reasons (not for DAC or the Bluetooth receiver); with `isAvailableIME` it opens Sony's screen, otherwise KeyboardNames.qml's own page (Sony's 990000/990007 title and heading and 990001–990004 names, translated in all 13 of Sony's languages; Back through `closePeqPanel()`). KeyboardChoices always lists English, Japanese, PinYin and Changjie by Sony's names, then 注音; Sony's model, when present, only keeps Sony's C++ choice in step. Owner's report: with the UI in Japanese the list had been off and the row hidden (r42 first build). ListSearch and MusicPanel lost their own Zhuyin path; `search-keyboard.txt` is no longer read. Tests: `tst_keyboards` (`prepare-keyboards.py`, `keyboard-stubs/` record Sony's plugin calls), `tst_zhuyin` (QWERTY, symbols).

**Home tiles** (0x5f7d91, 3,502 of 4,222 bytes). Sony's Home already rearranges its tiles (long press; `iconMove(from, to)` → Contents.qml `iconListMove` → `LibraryTopViewModel::OnIconListMove`; `iconMoveEnd` saves). Sony's `loc` now works in display slots: `getIndexAt` asks `pmTiles.at()`, a `list` object inside `loc` makes Sony's `list.get(i)` return the tile in slot i (a Sony row or a network tile, whose lifted image is its pressed image, as Sony's selected images are), and `iconMove`/`iconMoveEnd`/`touchAt` go through `pmTiles.move()`/`moveEnd()`/`touch()`, which send Sony's signals with Sony's row numbers only when a Sony tile changes place among Sony's tiles. Sony's delegates stay in their GridView rows and are shifted by a `Translate` to `pmTiles.slotOf(index)` (sliding 300 ms only while `iconAnimation`). The network tiles have no MouseArea of their own any more. Their slots are saved in `/data/sony-peq/runtime/home-tiles.json` (`{}` or no file: after Sony's), clamped when Sony shows fewer tiles, reset by Sony's `iconListInitialize`. Tests: `tst_screens` `test_home_1..4` (Sony's real grid), `tst_net` `test_5_tiles`.

**Battery.** BatteryState.qml shows one state of charge shared by every BatteryState through `ui/topbar/BatteryHistory.js` (.pragma library). The device offers no current: only capacity (voltage-based), voltage and status. The BatteryState that claims the learner takes a sample a minute, screen on or off (capacity, status, USB and ac online, backlight, `/tmp/pm-dsee-active`, netplayd's st, the hook's func) and learns sag per load (screen, DSEE HX, Ultimate, network player, Bluetooth receiver, USB DAC) from single-load changes (mean of 3 samples before minus 3 after, less drift; plain mean of 3, then a running average over 20 clamped ±4; used from 3), drain per class from least-squares slopes over 15–30 min (running average over 10; used from 3), and the charger's finishing time raw 99 → Full (used from 1). On battery z = median raw + sag; a learned class drains at its rate with a 5%/min pull toward z, otherwise the r3 filter on z; 30 min after unplugging z is not followed; raw ≤ 10 is followed; never above raw + 8. Charging: raw minus the plug-in jump, then a line to 99 over the finishing time (r3's rescale until learned); Full is 100. Files: `battery-learn.json` (about 200 bytes, at most every 10 min), `battery-shown.json` v2; `battery-history-HH.csv` and `battery-diagnostic.json` only with Nextman-debug. Simulated sessions (tst_battery, 32 checks): mean error 0.4 points against 4.6 for the r3 filter.

**Network player.** The QuickJS solve starts only with the low-memory killer's line for its level plus what it needs to spare: 32 MB (read from `/sys/module/lowmemorykiller/parameters`) + 12 MB solve + 4 MB kernel reserve + 10 MB song change = 58 MB; short of that, or killed, the song waits (loading) and is tried again; after two 30 s waits it stops with the old message. Qt 5.3 keeps every XMLHttpRequest whose `file://` read fails (`send()` roots the object, only `finished()` releases it, and `error()` skips `finished()`), so Patchman's periodic readers reuse one request object each (netplayd's state and pages, the meter's level-dsp, the spectrum's spectrum-dsp, the USB DAC screen's meter, llusbdac's state and route, the DSEE logo, Wi-Fi state, the Bluetooth receiver panel, DSEE settings, the search helper's answer); on the player the app had grown about 58 MB in 70 minutes. The YouTube queue's songs are kept in `/contents/.nextman-cache` (FAT; hex names, `.nmc`; opened for each read or write; written once and in order; complete only at full length) while the queue lasts, emptied at start, 512 MB (`cache_mb`), with the next 2 songs fetched ahead at about 1 MB/s while the current one plays from its complete file; The remover deletes the folder. The first r42 builds had a switch under Up next's Autoplay (`cache=off` in netplay.conf); the owner asked for none: netplayd always caches (a song only while `/contents` keeps FREE_FLOOR, 512 MB, free after it; otherwise it plays from the network) and drops a saved `cache=off` at start. state.json `caching` (r42) is true while a song is being written (`AudioCache::busy`). MP4 is probed as a stream, so a song plays once its first 256 KiB range is in rather than after Symphonia's walk through every fragment; a broken range resumes from its byte; seeking past the download uses Range requests. An open output is fed silence whenever netplayd writes nothing, so Sony's music track never runs dry between or under songs (the repeating "blop"), and the queue's end plays its tail out before the output closes. Autoplay's songs are marked: turning it off removes those after the current song at once, and turning it on fetches suggestions at once. netplayd deletes `page-*.json` older than 5 minutes and prunes artwork after each cover.

**WPA3.** wpa_supplicant is built with SAE, but `wpa_cli get_capability key_mgmt` lists no SAE: MediaTek's `wlan_mt` has no cfg80211 `auth` op and no `NL80211_FEATURE_SAE`, backports 3.17 has no SAE offload, `mtk_cfg80211_connect` takes only the 802.1X and PSK AKMs, and the driver is built without 802.11w (RSN capabilities 0, so PMF is never negotiated). A WPA2/WPA3 mixed-mode network joins over WPA2-PSK; WPA3-only, OWE and PSK-SHA256-only networks cannot be joined (wifi-zx300/FINDINGS.md). wifid saves personal networks as `key_mgmt=WPA-PSK` without `ieee80211w`, and at start removes SAE from networks saved by r14–r41 (with SAE listed, wpa_supplicant picked a WPA3-only access point and stopped at "Failed to select authenticated key management type"). It reads each network's security from the scan flags of all its access points (`wifi_conf.h`: `wifi_flags_mask`, `wifi_sec_class`, whole AKM names) into wifi.json `security` (`open`, `wpa`, `wpa2`, `wpa2wpa3`, `wpa3`, `owe`, `eap`, `wep`, `other`) and refuses `join`/`connect` for the unsupported classes at once with the reason. The Wi-Fi page labels each row and shows the reason in a popup (English, Traditional Chinese, Japanese). In debug mode wifid.log adds the driver's key-management capability, the joined network's scan flags, the key management and ciphers in use, and wpa_supplicant's association events from a second attached control socket, filtered to fixed phrases and whitelisted fields (never a name or address). Tests: `tests/zx300-wifid/run-tests.sh` (host C, in the preflight, 163 checks since r43) and `tst_wifi` `test_11_security`.

**Network changes (r43, owner's request: "if the network changes while it's in background … it might go into deadlock").** The hang was ureq 2.12's connection pool: a kept connection has its socket time-outs taken off (`Stream::reset`), and the next request on it read the status line and headers with no time-out; after Wi-Fi dropped, joined another network or got another address, a request the server had acknowledged waited for good, and the player thread (a song's address, or a range through the fetcher) took no command meanwhile (pause, next, stop, `yield`). A 403 after a change also counted as YouTube's bot check (15 minutes without YouTube). netplayd `net.rs` reads once a second the address the kernel would send from (a UDP connect), the default gateway (`/proc/net/route`) and wifi.json's connected state and network (hex), each counted when read the same twice; another network, address or gateway, or the network back after 20 s or more, is a change (roaming, same network, address and gateway, is not). On a change: `netEpoch` up, every TCP connection to another host shut down (`shutdown()` on `/proc/self/fd`, never `close()`), the DLNA renderer restarted, the sign-in address updated. Every request has a deadline (a range 30 s, resumed where it broke; YouTube API 45 s; the TV player 180 s, its page 90 s); each song gets a new agent (its first request a new connection, 20 s time-outs); a range on the old network is tried once more, then `NET_CHANGED` (at once on 403/404/410); the song's address is fetched on its own thread so a command ends the wait; `Flow::Reopen(pos)` fetches the song again and goes on where it was (the output kept open); `wait_for_network` up to 45 s, three times, then "The network connection was lost. Playback stopped."; pages and a row's songs are asked again (`net::retry`). Command `netchange`; `state.json` `netEpoch` and `run`. NetHome watches wifi.json (WifiState: connected, network, address) and `netEpoch`/`run` once a page is made; a change held 4 s sends `netchange` (when Wi-Fi changed) and `panel.networkChanged()`: MusicPanel re-reads the page in front in place (its rows kept until the fresh page comes; a failed or long-loading page asked again with Loading…), marks the pages underneath to re-read when Back brings them up, and re-reads Up next and Favorites if open; nothing twice within 10 s. Tests: `cargo test` 73 (the reused-connection hang reproduced: `http::network_tests::a_kept_connection_had_no_time_out`), `tst_net` `test_73_network_change_reads_the_page_again`. Details: `netplay-zx300/README.md`, "Network changes (r43)".

**Roaming (r43, owner's request for 802.11k/v/r).** None of the three can work with this driver (wifi-zx300/FINDINGS.md, "Roaming", from the driver source, the shipped `wlan_mt.ko` and wpa_supplicant 2.12): 802.11r, `mtk_cfg80211_connect` takes only the 802.1X and PSK AKMs (-EINVAL for FT), no `update_ft_ies` or `auth` op, and the driver builds its own authentication and association frames without FT elements; 802.11k, `CFG_SUPPORT_RRM 0`, no RM Enabled Capabilities element, and `nicRxProcessActionFrame` passes only Public Action frames (category 4) to cfg80211, so Radio Measurement (5) frames are dropped; 802.11v, `CFG_SUPPORT_802_11V 0`, a one-octet Extended Capabilities element (no BSS Transition bit), WNM (10) frames dropped. Worse, nothing roamed at all: the driver sets `WIPHY_FLAG_SUPPORTS_FW_ROAM`, so wpa_supplicant leaves roaming to the driver (it connects by name only, never runs bgscan, never decides to roam: `wpas_driver_bss_selection`), while MediaTek removed the driver's own RSSI roaming ("Remove roaming function due to customer request": `roamingFsmRunEventStart()` has no caller in the shipped module), so the player kept an access point until the link was lost (and why r40's `freq_list` did not steer it but a `bssid` pin did). wpa_supplicant is unchanged. wifid now roams as a phone does: with the link at −70 dBm or weaker it scans 30 s apart (doubling to 5 minutes while nothing better is heard), takes only access points heard in that scan (each `BSS` entry's age checked), of the same network and joinable with the link's key management, at least 10 dB stronger (8 dB below −75 dBm, 5 dB below −81 dBm), and moves with the existing `rejoin()` (BSSID pin in memory, `DISCONNECT`, `RECONNECT`: about 1 s without traffic, the address kept); the pin is dropped once joined. An access point not joined within 20 s is unpinned; with no DHCP renewal through it within 30 s wifid goes back to the previous one; either failure is skipped for 30 minutes. With Bluetooth as the output on a 5 GHz link only 5 GHz candidates count; never during a join, a page scan, a band change or the 5 GHz pin; the page's commands cancel it. A 5 GHz link at −70 dBm or weaker with Bluetooth off may now move to a 2.4 GHz access point 10 dB stronger (r40 assumed wpa_supplicant did this; it never did). The choice is a pure function in `wifi_conf.h` (host tests); `tests/zx300-wifid/run-roam-sim.sh` (Docker, about 2 minutes, not in the preflight) drives the real wifid.c against a simulated wpa_supplicant (six scenarios). The log's `roam:` lines carry dBm and MHz only. On the player, `iw phy` should say "Device supports roaming.".

**YouTube Music first open.** NetHome compiles MusicPanel.qml asynchronously 4 s after Home is made and keeps the component; a tap creates from it, waits for it if it is still compiling (only if Sony is still on that screen), or compiles synchronously if the background compile has not started. SignInView loads on first use. netplayd's `homecache.rs` keeps the last full Home JSON keyed by language and a hash of the session's SAPISID (`/data/sony-peq/runtime/net-home.json`, forgotten on sign-out, deleted by the remover); a Home request gets it at once (`cached`, `follow`), then the fresh Home with its first 8 rows' artwork (3 s budget), then complete; each version replaces the page in place (scroll kept, held while the list moves). NetState polls every 100 ms for the first 0.5 s after a request. Search results are titled "Search Result" (NetText; Sony has no such string) with the query pinned under the title as Sony's text field. Host (Qt 5.15): compile 17–18 ms off the tap, an immediate answer shown in 105 ms (was 366); live signed-out Home fetch about 300 ms, all artwork about 135 ms with 1 idle connection per host and about 90 ms with 4.

**Boot splash.** The bootloader's splash is image 0 of MediaTek's LOGO partition: mmcblk0p12, Walkman One's UPG part 5, 3 MB. A 512-byte header (magic 0x58881688, data size, "LOGO"), then a u32 count (39), the size and the offsets, then zlib streams of RGB565-LE pixels, zeros after. Image 0 is 480×854; images 1–38 are the charging screens, digits and wave frames. `native/pmsplash.cpp` makes the Nextman splash on the player from that partition, so nothing of Sony's ships, and only from Walkman One's own (sha256 069dd510…; anything else exits 2 without output). The W mark (rows 361–450) is recoloured white by its red channel and the WALKMAN text is dropped; "POWERED BY nextman" is drawn from lines and arcs, anti-aliased by distance, with no font, using only +, −, ×, ÷ and sqrt in a fixed order without fused multiply-add, so the player's build, the Mac's and `tests/zx300-splash/reference.py` give the same pixels. The other images' streams are copied unchanged. It runs inside Sony's updater (install.sh), which boots the recovery partition (mmcblk0p9, ramdisk "RECOVERY"): its /lib has glibc **2.19** (the normal boot ramdisk's, `initrd2`, has 2.23 with libc++ and libcxxrt), so pmsplash needs only libc and libm, every symbol at GLIBC_2.4, and no RUNPATH. zlib is built in: a decoder (stored, fixed and dynamic blocks, Adler-32 checked) and an encoder (one block with the fixed codes, greedy LZ77 over 32 KB, the nearest longest of 128 candidates; 9,182 bytes against Walkman One's 5,541), the same bytes on every machine; the new stream is decoded again and compared with the picture before anything is written. install.sh runs it with `LD_LIBRARY_PATH=/lib`. The recovery's init.rc exports `LD_LIBRARY_PATH=/system/lib:/system/lib:/system/usr/local/lib:/usr/lib:/usr/local/lib`, and its `/etc/ld.so.preload` loads `/lib/libc_stubs.so` into every program; libc_stubs needs `liblog.so`, which the loader then takes from `/system/lib` (the system image's, which needs libc++, libcxxrt and Sony's glibc bridge), so any program the updater starts that way stops at once: "libcxxrt.so.1: cannot open shared object file", exit 127. The first two r42 builds failed so on the player (the first also linked the system image's libz.so, with RUNPATH /system/lib) and install.sh left Walkman One's splash, as it should; the stand-in root they had been checked in was the normal boot's ramdisk, without the preload. Reproduced since in Docker's arm/v7 emulation with the recovery ramdisk's /lib and /etc (read from the player's mmcblk0p9) plus the system image's liblog.so in /system/lib: the updater's LD_LIBRARY_PATH gives that error, `LD_LIBRARY_PATH=/lib` gives the Mac's partition, a6715919…, as does the player itself in a normal boot (0.46 s). install.sh keeps Walkman One's partition in `$PM/backup/logo-p12` (hash-checked, 3 MB on /system) and records the sha256 it writes in `logo-p12.made` before writing, reads the partition back and writes Walkman One's back on a mismatch; a reinstall makes the splash again from the backup and writes only a change; a partition that is neither leaves the splash alone. remove.sh checks the backup with its other backups before changing anything and restores Walkman One's first, read back. Tests: `tests/zx300-splash/run-tests.sh` (in the preflight; needs the owner's Walkman One part 5 outside the repository, otherwise skipped).

**Keyboard switch crash (owner's report, r42 build 0332).** In the YouTube Music search, 注音 → globe → English: SIGSEGV in the app's main thread (hagodaemon: `signal=11 pid=580`; Sony's dumpstate and core in /var/log). The core's stack: QML → `InputContextProxy::invokeMethod` → `PlatformInputContext::invokeMethod` → sw12keyboard `InputContext::resetInputContext` → `WnnInputMethod::reset` → `InputContextPrivate::update(QObject*, …)` → `QCoreApplication::notifyInternal` on an object whose d_ptr was null (freed and reused). sw12keyboard's `InputContext` keeps the focused object as a raw pointer (`setFocusObject`, `[this+0x5c]`), and Sony's proxy (`libinputcontextproxyplugin.so`: `CachedPlugin`s, `inactivatePlugin`, `resetInputContext`) forwards `setFocusObject` only to the plugin loaded; a plugin left (for Zhuyin, or inside Sony's `openInputContextPlugin` for another library) kept the popup's field, deleted with the popup, and was reset against it when loaded again. Sony's own UI never switches keyboards inside a popup. PopupKeyboards now leaves the loaded plugin itself before every switch (`leavePlugin()`: `closeInputContextPlugin()`), with the focus on an empty item made once in the window's root item (`patchmanFocusPark`), and the field disabled meanwhile, as Sony's field takes the focus back whenever it loses it (`onFocusChanged: forceActiveFocus()`); then Sony's `createImePanel` (nothing loaded, so nothing left inside it) or the Zhuyin path loads the next and focuses the field. Test: `tst_keyboards` `test_switch_never_leaves_the_field_with_a_plugin` (the stand-in proxy records the field's focus at each close and any open over an open plugin).

**CPU boost on touch (owner's request).** The MT8590's two Cortex-A7 share one clock (`related_cpus 0 1`; 598000, 747500, 1040000, 1196000, 1300000 kHz) under MediaTek's `hotplug` governor: `sampling_rate` 30000 µs, `up_threshold` 85; its `cpu_input_boost_enable 1` / `cpu_input_boost_num 2` only bring the second core online on input. `time_in_state` showed it almost only at 598 or 1300 MHz: a swipe began at 598 MHz until a sample saw the load. `native/pmboost.cpp` (setuid root, 4750 0:100, started by the launcher after llusbdac; glibc only, no RUNPATH) binds an abstract socket (one per boot), finds the touch panel (the input device with ABS_MT_POSITION_X: `himax-hx8526-icx`, event1; `/dev/input/event*` are system:system 660, not the player's), opens cpu0's `scaling_min_freq` (world-writable on the player) and reads `cpuinfo_max_freq`/`cpuinfo_min_freq`, then drops to the real user and groups (`setgroups(0)`, `setresgid`, `setresuid`) before reading any event; it takes no arguments and no environment. At any touch report (BTN_TOUCH or ABS) it writes the top frequency to the floor (cpufreq applies it at once), keeps it 500 ms after the last report while the finger is down and 1000 ms after the lift, then writes back the floor it found (a floor another writer set is kept: raised and then restored to that; one already at the top is left alone). At start a floor at the top (a pmboost killed hard) goes back to the bottom; SIGTERM restores it. `/data/sony-peq/runtime/boost-off` keeps it off. remove.sh drops its setuid bit. On the player (r42): the floor up at the injected tap and back 1.0 s after it. Host test: `tests/zx300-boost/run-tests.sh` (the player's 16-byte input events into a FIFO, plain files for cpufreq; in the preflight).

**Status bar activity mark.** Sony's processing mark (`stat_sys_processing_anim1-8.png`, a status icon of type 1 in Sony's `stateIconList` while the library is updated, Sony's C++ changing the frame's name) was drawn by Sony's own row (0x5e7b36) at the left, apart from the compact cluster. 0x5e7b36 (`5e7b36-status-row.json`, on top of v1.5.1's edit: the frames join the `moved` Bluetooth, NFC and battery icons) no longer draws it, and `ui/topbar/ActivityMark.qml`, in RightCluster right after the Wi-Fi row and before the volume, shows Sony's current frame while Sony has one, else the same eight frames at 8 a second (only while the bar is visible) while netplayd's state.json says `buffering` or `caching`; no width otherwise. Tests: `tst_topbar_source` `test_6_activity_mark`.

**DSEE logo frozen (owner's report, r42 builds).** With DSEE Ultimate switched off during playback the status bar kept the logo, `/tmp/pm-dsee-active` empty. DseeBadge's r42 reader (one request object, reopened) started a read asked for meanwhile from inside the finished request's DONE callback; Qt's XMLHttpRequest clears its QML context after that callback (`finished()`: `m_qmlContext` cleared after `dispatchCallback`), so the new request's callbacks were dropped, `readerBusy` stayed true and no read ran again. The follow-up now starts from a 0 ms Timer, and a request without an answer for 3 s is left for a new object. Reproduced and fixed on the host (Qt 5.15 has the same code): `tst_dsee_badge` `test_06b_follow_up_read_is_not_lost`. The other r42 readers do not send from their own callbacks.

## r43

**Card emulator (owner's request).** Settings ▸ Card emulator makes the Walkman present one of the owner's own FeliCa (NFC-F) cards to a reader: a FeliCa Lite-S card, its card ID, system code and card key. Three parts:

- *The shim* (`native/nfcemu.cpp` → `libpm_nfcemu.so`, installed as `$ROOT/preload/NfcService.so`; `known_nfcemu` in install.sh and remove.sh). Sony's NfcService (init `hagoromo25`) owns the CXD224x and Sony's framework restarts the Walkman when one of its services stays down (seen 2026-12-01: NfcService stopped for about 20 s, a clean software restart by `fr_job`, bootreason `wdt_by_pass_pwk`), so nothing takes the chip from it. The hagodaemon wrapper preloads `preload/<Service>.so` into each Sony service (as `SoundServiceFw.so`, `UsbMgrServiceFw.so`); inside NfcService the shim adds one FeliCa host-card-emulation entry to the libnfc-nci stack the service runs and answers the reader's commands. The stack's interface was read from the player's `/lib/libnfc-nci.so` (BuildID ec4fde65…), not from headers: `NFA_CeRegisterFelicaSystemCodeOnDH(u16 system_code, u8 nfcid2[8], cback)` (three arguments; event 21 `NFA_CE_REGISTERED_EVT` {u8 status @0, u16 handle @2}); `NFA_CE_DATA_EVT` = 23 {u8 status @0, u16 handle @2, u8 *p_data @4, u16 len @8}, freed when the callback returns, so the answer is made inside it; `NFA_CeDeregisterFelicaSystemCodeOnDH(u16)`; `NFA_SendRawFrame(u8*, u16, u16)`; `NFA_Start/StopRfDiscovery()`; `nfa_dm_is_active()`. The shim's static_asserts pin that layout.
- *The bridge* (`native/pmnfc.cpp`, `pmnfc serve`, started by the launcher after pmboost; `$PM_LOG/pmnfc.log`): lists the card files in `/contents/NFC` (made by install.sh; the storage a computer sees; never removed), takes the page's commands (`/tmp/patchman-nfc/ui/cmd.0..7`: refresh, emulate NAME, stop; only names it found itself), hands the chosen card to the shim (`/tmp/patchman-nfc/ui/active`) and turns the shim's status into `state.json`. `pmnfc card FILE` over adb prints what a file describes or why it is refused.
- *The page and the row* (`ui/nfc/`): NfcPanel.qml in Sony's list-screen design (ScreenTitleArea, SCmnLabel, 84 px rows; tap a card to emulate it, again to stop); NfcRow.qml, one of Sony's setting rows loaded right under Sony's NFC checkbox at the end of Settings' Bluetooth category (0x649c14, `NFC_ROW_HOOK`; hidden with that checkbox in the Bluetooth receiver's settings), which opens the page as a panel like the Wi-Fi page (`nfcPanelLoader`, `openNfcPanel()`, Back through `closePeqPanel()`, Sony's transition through `pmOpen`/`pmClose`; 3,873 of the 4,859-byte slot). The row says which card is emulated, that NFC is off, or that pmnfc is not running (then disabled), reading only while Settings shows it. NfcState reuses one request object for its reads (r42's Qt 5.3 file:// leak).

*Card files* (`/contents/NFC/<name>.txt`, `key=value`, `#` comments, CRLF fine; keys it does not know are ignored, the last line of a key counts): `idm=` 16 hex digits; `ck=` the card key, 32 hex digits (optional; see the challenge-response below); `system=` 4 hex digits (default `88B4`, FeliCa Lite-S); `type=felica` (optional: the one type; another is refused).

*Adding a card on the Walkman (owner's request).* Card emulator ▸ Add a card (`ui/nfc/NfcAddCard.qml`, over the page's list; rows `NfcListRow.qml`): the card ID, the card key (optional) and a name, each typed in Sony's keyboard popup as the Wi-Fi password is (English layout for the ID and the key, the keyboard used last for the name), or the ID read from a card (below). Save sends `pmnfc` `add NAME` and the card file's lines (`cmd.N`, at most 256 bytes); `pmnfc` checks them with `card_from_text()`, refuses a name that is not a plain file name (`/ \ : * ? " < > |`, a leading dot, more than 40 characters) or one taken (compared without case, as FAT does), writes `NAME.txt` through a rename and answers in `state.json` `"add"` (a key the page translates: "Card added", or why not) counted by `"addSeq"`, apart from `"message"`, which the emulator's state sets. Its log keeps only a command's first line (the card's lines, its key among them, stay out). Back closes the form before the page. The page's card types (a row's type line, a type's mark, their text) come from `ui/nfc/NfcTypes.js`: here the one type.

*Home tile.* `ui/net/LibraryTiles.qml` has a third entry, `nfc` (`net_card_*.png`, drawn by `native/gen-net-icons.py`: a card with the contactless mark cut out; the label through NetText.js), counted by the grid like the other two; a `home-tiles.json` without `nfc` (saved before r43) keeps the other tiles' places and puts the card emulator after Sony's. NetHome opens it as it opens the YouTube Music and DLNA pages, through `ui/net/NfcHomePage.qml`, NetHome's page contract around `NfcPanel.qml` (no `showNow`: NetHome's player buttons pass it by).

*On the player (r43's first install).* The shim was in NfcService (`LD_PRELOAD`, mapped) but stayed inert: hagodaemon links only libpstcore, which loads `libNfcService.so`, and with it `/system/lib/libnfc-nci.so` (all six functions exported, `FUNC GLOBAL`), after NfcService starts and into that library's own scope, so the shim's global lookup at start found nothing; its "no stack" status then had no folder to go to (pmnfc makes it later), so `state.json` said "Card emulator unavailable" and the shim's log was empty. The shim now looks the stack up by name (`dlopen("libnfc-nci.so", RTLD_NOW | RTLD_NOLOAD)`, which never loads it), then in the global scope (the host test's stand-in), once a second for up to 5 minutes; an inert shim keeps writing its status until the folder is there, and "watching" goes to its log once the launcher has made the log folder.

*Answering as the real card does (owner's request, felica-tool scans of the owner's FeliCa Lite-S, 2026-12-01).* `pmnfc_core.h` follows felica-tool's own probes (github.com/kormax/felica-tool, read for its byte layouts and for how each scan field is decided):
- *FeliCa Lite-S*: answers Polling (host tests only; the controller answers it on the player), Read and Write Without Encryption and Echo (to 75 bytes), and nothing else (the earlier Request Service, Request Response and Request System Code answers are gone: a Lite-S card has none). The full Lite-S block map with a real card's system blocks (REG, RC, MAC, ID with its DFC, D_ID, SER_C, SYS_C, CKV, CK, MC, WCNT, STATE, CRC_CHECK); which blocks read through 0x0009 and 0x000B, and which give an error (S_PAD blocks read-restricted or read-only by the MC), as on the card; one service and four blocks a request, FF A1 / FF A2 beyond, Status Flag 1 a bitmask. A card made from a card file has a plain Lite-S's MC (every S_PAD block read/write).
- *The shim* registers one entry per system the card has and sets the card's PMm with `NFA_SetConfig(0x51 LF_T3T_PMM, 8, pmm)` while discovery is stopped; before, the controller sent its default `02FE FFFFFFFFFFFF`. It sends no answer longer than 251 bytes: felica-tool's Echo search on an emulated card (2026-12-01, the shim's log) got answers of 223 to 251 bytes, but one of 253 bytes, queued without error, never reached the phone (three tries, then "card lost"), nor did 255 (incoming frames of 255 bytes arrive fine: the controller splits the 256-byte NCI payload, frame and status, and the stack joins it). Likely the stack splits a longer answer into two data packets and the controller never takes the second; silence reads as "too long". A Lite-S's answers are at most 77 bytes. The shim logs frames of 200 bytes or more, what became of them, and the stack's other events.
- *PMm timing.* The Lite-S PMm is the real card's, `00F1000000014300` (owner's choice, 2026-12-01; the first r43 builds sent `00F1FFFFFFFFFFFF`, the longest response times): about 0.9 ms for a one-block read, while the Walkman answers in roughly 3 to 6 ms (felica-tool's step times on the player). felica-tool adds 50 ms and reads it; a reader timing strictly by the PMm may miss the answers. The D_ID block follows it.

*Challenge-response (owner's request: "implement RC/ID/CKV/WCNT/MAC_A").* A reader may not only read blocks; it writes a random challenge to RC (block 0x80) and reads blocks such as ID (0x82), CKV (0x86) and WCNT (0x90) together with MAC_A (0x91), checking the MAC under the card key. The engine takes the RC write (through 0x0009; it reads back as zeros, like the real block) and answers a read ending in MAC (0x81, FeliCa Lite's) or MAC_A (0x91, last in the list, after the blocks it covers) with the MAC the reader expects. The MAC follows nfcpy's `FelicaLite.generate_mac` (session key = 2-key 3DES-CBC of the challenge under the card key, IV 0, each 8 bytes little-endian; the MAC = that key's 3DES-CBC over the data, IV rc1, 8-byte chunks reversed, last block reversed), and MAC_A prepends the 8-byte block-number block (each number then 00, 0x91 last, FFh padding) per Qiita's Lite-S write-up — checked in `run-tests.sh` against `lite-mac-ref.py`, a reader-side reference written from nfcpy's and Qiita's code on the Mac's own `cryptography` 3DES, and against nfcpy's own test vectors (`generate_mac`, the authenticate-exchange MAC `cc97f1b97b8bbc79`). The card key is the card file's `ck=` (Add a card's Card key); without one, zeros (a factory Lite-S's). A card never gives its key out, so a reader that checks the MAC accepts the emulated card only when the owner knows the key.

*The receiver, and the background (owner's request).* While a card is registered the shim turns Sony's reader (poll) side off (`NFA_DisablePolling`, keeping card-emulation listening) and back on when the card is dropped (`NFA_EnablePolling`, Sony's 0xE7 poll mask), each with a discovery restart; the `nfcemu-keep-receiver` runtime switch leaves it alone, and a full NFC disable resets the state (Sony reconfigures discovery, so the flag is cleared). A card stays emulated after the page closes (owner's second request; the first builds stopped it on leaving): only tapping it again stops it. Meanwhile the status bar (RightCluster.qml, through make-patches.py) draws the card emulator's mark, `ui/nfc/images/stat_card_emu.png` (31 x 22, the bar's own size, so NativeGlyph draws it unscaled: a card with the Home tile's contactless mark, and the NFC N badge cut into its lower right corner, `native/gen-nfc-icons.py`), in Sony's NFC mark's place; the cluster reads pmnfc's state with its own NfcState (`refreshOnStart: false`, every 2 s while visible).

*The card's menu (owner's request).* Add a card is a row of its own under the title, fixed while the list scrolls, with a plus in a circle (`images/add_card.png`). Pressing and holding a card opens the network player's row options (`ui/net/RowOptions.qml`): Edit (the add form, `startEdit`: pmnfc `open NAME` puts the file's text in state.json `"open"` {seq, name, text}; Save sends `edit OLD` + the new name + the lines: checked as an add, the old file removed unless only the case changed, the emulated card following its new name and lines, answer "Card saved") and Remove (asked first; `remove NAME`, an emulated card stopped, answer "Card removed"). A row's value wraps (the row grows) instead of running off its edge, and a failed read says so in red: the card emulator's own (`NfcText.js errorColor`), since Sony's palette has none (its screens use textcolor L1-L3, Y1, E1 and V1 only; `R1`, which the host fixture had, is undefined on the player). Add a card can generate the card ID (Generate an ID: 0101 and 6 random bytes; a tap on the ID makes another). The card types' marks are line icons (`images/type_felica.png`, 56 x 56: a card's outline with a point and an arc), drawn by `gen-nfc-icons.py` as the ZX300 drawing is (gen-info-art.py, owner's request): every line anti-aliased by its distance to each pixel's centre, the straight 2 px lines centred on pixel edges so they stay sharp.

*Reading a card (owner's request: "enter card info by tapping physical cards").* Add a card's first row, Read from a card: NfcState `read()` → pmnfc `read` → `UI-DIR/read` ("seq=N"); the shim's watcher stops Sony's discovery, takes the reader with `NFA_RequestExclusiveRfControl(NFC-F only, no listening, its own callback)` (the stack then sends every event there, not to Sony's callback), and on the card's activation (event 5) sends Polling with a system code request (`06 00 FFFF 01 00`), then for a FeliCa Lite-S (system 88B4, or a card that did not say) Read Without Encryption of block 0 (S_PAD0) and the ID block (0x82, the issuer's DFC) through 0x000B; the answers (event 9, `{status, p_data, u16 len}`) carry the frame's length byte and may end with the controller's status byte. It writes `SHIM-DIR/read` (seq, state: waiting, done, cancelled, nfc-off, busy, timeout after 30 s, unavailable; IDm, PMm, system code, S_PAD0, ID block) at once, then keeps exclusive control until the card is taken away: Sony's reader given the field back while the card was still there met it, and Sony's NFC pairing said "cannot connect: incompatible device" (owner, 2026-12-02). The stack never reports a card taken away under exclusive control (seen on the player: the first build waited for its deactivation, held the reader 30 s after every read, and a second Read from a card seemed dead), so the shim polls the card every 300 ms (`06 00 FFFF 00 00`): two unanswered mean it is gone (a deactivation also does); a new read asked for meanwhile ends the wait at once and takes the reader without starting Sony's discovery in between; at most 15 s. Then `NFA_ReleaseExclusiveRfControl` (event 20) and `NFA_StartRfDiscovery`: the chosen card's emulation entries were never deregistered and listen again; a card still held after the 15 s keeps Sony's polling off 5 s more. pmnfc puts state.json `read` {seq, state, idm, type, system} (`felica`), and the form takes the IDm and a system code other than 88B4. Tapping the row again (`read-stop`, the request file removed) or leaving the form cancels; an answer after that is ignored. Tests: tst_nfcemu (the stack's exclusive control faked, the card played by the engine), run-tests.sh (serve), tst_nfc.

*NFC off (owner's request).* With Sony's NFC switch off (the shim's status `nfc=off`, the panel's `radioOff`), `ui/nfc/NfcOffNotice.qml` covers the page under its title as NetNoWifi.qml covers the network pages without Wi-Fi: the card mark 2.5 times as large (`images/nfc_large.png`, `native/gen-net-icons.py`), "NFC", the message and a button. Sony's switch is the Settings screen's (649c14) `signal nfcOnOffToggled()` with `property bool isNfcOn` (C++ `OnNfcOnOffToggled`); the notice finds that screen among its ancestors, so opened from Settings its Turn on NFC button emits the signal as Sony's checkbox does (once; again after 8 s if NFC did not come on). Opened from the Home tile there is no Settings screen (Sony's Home opens Settings from C++, and the player switches NFC in its own model, `dmpapp::Nfc` over `INfcService`), so it says where the switch is (Settings, under Bluetooth) and has no button.

*Safety.* The shim does nothing unless the process is NfcService and `/data/sony-peq/runtime/nfcemu-off` is absent (the wrapper's own preload switches apply too); it calls the stack only when a card is chosen and `nfa_dm_is_active()`. The chosen card lives in `/tmp`, so after any restart nothing is chosen and a fault after a choice cannot become a restart loop. It deregisters its previous entry before registering, with RF discovery stopped around the change as Android does (`nfcemu-keep-discovery` leaves discovery alone); every frame length is checked; the card is behind a mutex shared with the NFA thread.

*Verified.* The FeliCa engine (`tst_pmnfc`, 59 checks: answers, status errors in the manual's form, every cut-short frame, 200 000 random frames each ending at an unreadable page, the card-file parser); the MAC and MAC_A against `lite-mac-ref.py` and nfcpy's vectors; the shim against a stand-in libnfc-nci (`tst_nfcemu`); pmnfc serve end to end (`run-tests.sh`; in the preflight); the page and the row (`tst_nfc.qml`, 13 tests; in the preflight); the player builds on the player's glibc 2.23 in ARMv7 (`run-device-tests.sh`, Docker; the shim preloaded into a stand-in NfcService, inert in another service and with the off switch). On the player with felica-tool on a phone (2026-12-01): the controller presents the card's own IDm and the PMm it is given. Not supported: MIFARE (the CXD224x has no Crypto1) and secured FeliCa (keys in a secure element).

*Local builds.* `pmnfc_core.h` built with `-DPMNFC_PERSONAL` includes `pmnfc_personal.h` (and its card state, `pmnfc_personal_card.h`), and `pmnfc.cpp` `pmnfc_personal_helper.h`, which are not part of this tree: three hooks hand such a build the cards whose profile is not Lite-S (`felica_answer`), the card files of its own types (`card_from_text`) and its errors' text. `tools/make-zx300.sh personal WORK OUT` builds one from a git-ignored `personal/` folder (files laid over a staging copy of the tree, its compiler options, its own package members); `make-zx300.sh normal WORK OUT` is this tree's release build. The installer and remover recognise any build of the shim by its soname (`known_nfcemu`), so either installs over the other.

## r44

**Kernel settings (owner's request: "optimize the base kernel with settings suitable for ZX300 CPU/GPU").** Sony's kernel (3.10.26, `#1 SMP PREEMPT Wed Jul 31 2019`, HZ 100, NO_HZ_IDLE) and its command line stay as they are: Nextman doesn't touch the boot image. It only changes runtime settings. `bin/kernel-tune.sh` (`$PM/kernel-tune.sh`, 755) is started once per boot by the boot guard. `make-patches.py` puts the call in `patches/boot-guard.json`, right after `album_mount_data`, before any PEQ rollback, in the background so a slow write can't hold up init's `exec` of bootswitcher.sh. It writes what it set to `/data/sony-peq/runtime/kernel-tune.txt`; `/data/sony-peq/runtime/tune-off` turns it off. remove.sh puts Sony's bootswitcher.sh back, which never runs the guard, and deletes the script and its status file.

*What it sets.* Measured on the Walkman (2026-12-02), mmcblk0 (eMMC) and mmcblk1 (microSD) were both on cfq, the kernel's default (`slice_idle` 10 ms: idling for a disk's seek). Both now use `deadline` with `add_random 0`. mmcblk1's `read_ahead_kb` goes from 128 to 512; mmcblk0 keeps init.rc's 128.

*Compressed swap: tried, and it must never be enabled.* MemTotal is 467 508 kB and there is no swap. `CONFIG_ZRAM`/`CONFIG_ZSMALLOC` are built in, and `/sys/block/zram0` is unused. The first r44 build set zram0 up as 128 MB of swap at boot. The Walkman then restarted about every 35 s. A `/proc/kmsg` capture from a looping boot shows the cause: `BUG: scheduling while atomic: logwrapper` in `swap_entry_free` → `zram_slot_free_notify` → `down_write(&zram->lock)`. 3.10's staging zram takes a sleeping lock under the swap spinlock, which upstream fixed in 3.12. Once swap is really used and that lock is contended, the kernel deadlocks and the watchdog resets it (boot reason `wdt_by_pass_pwk`). Swap was enabled at 10.5 s and the BUG came at 36.7 s, the only fault in the log. A live `swapon` had run fine for half an hour only because no page was swapped. Recovery was `tune-off` written over adb in the ~10 s between adbd starting and the reset. The host test fails if the script mentions zram, mkswap or swapon outside its comments.

*Left alone, measured:*
- **CPU clock.** cpufreq is `mt-cpufreq` with 598000 (1.15 V), 747500 (1.15 V), 1040000 (1.15 V), 1196000 (1.2 V) and 1300000 kHz (1.3 V), under MediaTek's `hotplug` governor. During playback Sony's audio HAL (libaudiohal-adleralsa.so) writes `scaling_min_freq` 1040000 and toggles `/sys/power/dpidle_state`; libUsbDeviceAudioPlayerService.so does the same plus `cpu_num_base`. With the screen off, MediaTek's driver pauses DVFS (`/proc/cpufreq/cpufreq_state`: "DVFS disabled"). So the clock sits at 1040 MHz, the same voltage as 598 MHz: the same energy per cycle. pmboost covers touches.
- **Hotplug and scheduler.** init.rc sets `cpu_up_threshold 96` and `cpu_up_avg_times 20`, and `sched_latency_ns`/`sched_min_granularity_ns`/`sched_wakeup_granularity_ns` to 100000. These are Sony's audio tuning.
- **GPU.** A Mali-450 (Utgard, `mali-utgard.0`). It has two pixel processors (debugfs `pp/pp0`, `pp/pp1`), but `mali_max_pp_cores_group_1=1` (read-only, fixed at boot) makes `num_cores_total` 1. `power/always_on` is 0: it powers down with the screen. The player holds 50–60 MB of Mali memory (`gpu_memory`).
- **Slab debugging.** `slub_debug=O` is on the command line, but `CONFIG_SLUB_DEBUG` is not built in (no `red_zone` in `/sys/kernel/slab/*`, slab_size = object_size), so it costs nothing.
- **Console.** The console is `ram` only (`/proc/consoles`), so printk costs no UART time.

*Wakeups with the screen off* (`/proc/timer_stats`, 10 s, idle): 134 a second in all. The tick accounts for 42, a deferrable kworker for 21, SoundServiceFw for 10, two WMPortService threads for 10 each, `khubd_poll` (USB) for 9, the player for 5, and netplayd's threads (dlna-events, dlna-http, dlna-ssdp, dlna, prefetch, net) for about 10. These are polling loops in user space, not kernel settings; netplayd's are gone in r44 (below).

*Probing hazards.* Reading `/sys/kernel/debug/mali/state_dump` hung the Walkman, and its watchdog restarted it: it reads the GPU's registers, perhaps while the GPU is powered down. `/sys/power/wait_for_fb_sleep` and `wait_for_fb_wake` block until the screen changes state. Don't read either in a loop over the folder.

*Verified.* `tests/zx300-tune/run-tests.sh` (in the preflight, 7 checks) runs the script on a stand-in tree: the flash settings, no zram anywhere in the script, tune-off, no card, a refused write. On the Walkman (personal build 2026.12.02.1818), the install and then a second restart each stayed up for over 3 minutes. `kernel-tune.txt` listed the five settings, `/proc/swaps` was empty, and dmesg had no "scheduling while atomic".

**Network player wake-ups (owner's request).** `/proc/timer_stats` showed netplayd's threads waking the CPU about 10 times a second while idle with the screen off: dlna-events 3.3 (a 300 ms poll of the player's state), dlna-http 2 (tiny_http `recv_timeout(500 ms)` only to look at a stop flag), dlna-ssdp 1.8 (a 500 ms socket read timeout), and dlna, prefetch and net 1 each (one-second polls). r44 (netplayd `3c831271…`):
- *net* (`src/net.rs`). Between changes the watcher sleeps on a NETLINK_ROUTE socket (RTMGRP_LINK, RTMGRP_IPV4_IFADDR, RTMGRP_IPV4_ROUTE) for at most `IDLE_CHECK` (30 s). It reads at once on an address, route or link message, then every second for `HOT` (15 s after the last such message, or while a reading settles), because wifid's wifi.json and DHCP follow the link by a few seconds. Link messages that carry IFLA_WIRELESS (the Wi-Fi driver's wireless events, e.g. scan results) don't count (`relevant`, unit-tested on built messages). Every change and every up/down transition calls `notify()` (a counter and a Condvar); `wait_change(seen, max)` lets other threads sleep until then. Without netlink (a computer run) it reads every second as before.
- *dlna* (the supervisor). It waits in `net::wait_change` (30 s at most) instead of looking every second (every 5 s when off or without an address). The page's switch goes through `Dlna::set`, which notifies.
- *dlna-ssdp*. The supervisor makes the socket and keeps a `try_clone`. The thread reads with a timeout until its next NOTIFY is due (at most 30 s). To stop it, the supervisor shuts the socket for reading: Linux's `inet_shutdown` wakes a reader of an unconnected UDP socket. It then joins the thread, so its byebye goes out before the next renderer's alive.
- *dlna-http*. Blocking `Server::recv()`; the supervisor's `unblock()` (queued in tiny_http 0.12's MessagesQueue) ends it.
- *dlna-events*. While no subscription is live it waits on a Condvar that SUBSCRIBE notifies; it polls every 300 ms only while a controller is subscribed.
- *prefetch* (`src/cache.rs`). Looks every 5 s (`LOOK`) instead of every second; a song plays `SETTLE_SECS` (8 s) before anything is fetched ahead anyway.
`cargo test --offline --locked`: 75 pass (new: `kernel_events_that_count`, `waiting_for_a_change`). The Walkman build compiles with no warnings and is reproducible (two builds, `3c831271…`).

## r45

**Cassette Screen: Wampy's tape for each format (owner's request).** v1.5.1's cassette always showed one tape (UCX, purple) with the standard reels. Wampy (github.com/unknown321/wampy) picks one of nine tapes and three reels by the song's format, from Sony's NW-A100 cassette app.
- *The art.* Wampy ships its tapes and reels as ETC1 textures in `cassette.tar.gz` inside its installer: `tape/NAME/tape.pkm`, 800 × 480, with a `config.txt` giving where the title, artist and reels go; and `reel/NAME/atlas.pkm`, 57 frames of 528 × 116 listed in `atlas.txt`. v1.5.1's `assets/tape.png` is Wampy's `ucx` tape decoded, pixel for pixel. Its `assets/reels.png` is Wampy's `other` reels, each frame halved with Pillow's Lanczos into 264 × 58 and padded with 2 px of its own edge (268 × 62 cells, 4 to a row: 1072 × 930). `tools/cassette-art.py` reproduces both exactly from Wampy v1.14.6's installer (`wampy.2026-06-16.v1.14.6.exe`), and writes the other eight tapes and two reels the same way. It unpacks the NSIS installer (non-solid LZMA), finds the payload tar holding `cassette.tar.gz`, and decodes ETC1 itself; the result matches `etc1tool --decode` on all nine tapes. The art is never in the repository. `overlay.json` names it `$CASSETTE/NAME` and `build-zx300.py`, `pin-zx300.py`, `check-zx300-members.py`, `make-zx300.sh` (`WORK/cassette/`) and the preflight (`CASSETTE_ART`) take the folder, as they take `$ZX500/`. It adds 4.4 MB: tapes of 120 to 340 KB and reels of 0.8 and 1.3 MB, installed beside v1.5.1's in `/system/vendor/sony-cassette/assets/`.
- *The formats* (`ui/cassette/Tapes.js`) are Wampy's `Config::GetDefault` and its codec switch (`src/cassette/cassette.cpp`): lossy by bit rate (below 129, 161 and 257 kbps, then 320), FLAC/ALAC/APE, AIFF, WAV, Hi-Res (above 44.1 kHz *and* 16 bit, Wampy's test) and DSD. One difference: Wampy's code sends every AIFF to Hi-Res, while its own table (`images/cassette-to-format.png`) gives CD-quality AIFF the UCX-S tape. This port follows the table. Lossy songs without a bit rate, and formats Wampy does not know, get the 320 kbps tape (Wampy's default). The text to go by is Sony's status bar text (the window header's `soundQualityText`, as the top bar shows it and v1.5.1's AudioPath reads it: "AIFF 48 kHz / 16 bit"), or, when the bar has none, the player screen's `meta_data["sound_quality_string"]` (what Sony shows under the cover: "FLAC 96kHz/24bit", "MP3 320kbps", "DSD 11.2MHz/1bit"); for the network player, netplayd's `fmt` ("FLAC 48 kHz / 24 bit", "AAC 256 kbps"). The first build read only the player screen's: on the Walkman it was empty away from the player screen while the bar showed the song's format, so every song had the FLAC tape (the diagnostic, `cassette-component.json`, now gives both texts). A song with no format yet keeps the tape it has. Each tape's title, artist and reel positions are Wampy's `config.txt` (artist above title on the five Type I/II tapes, title above artist on UCX and METALLIC, no artist line on Metal Master, whose label is 408 px wide), at v1.5.1's text sizes.
- *Cassette.qml and CassettePreferences.qml* replace v1.5.1's (overlay `members`, sources in `ui/cassette/`); the main window's loader and bindings are v1.5.1's, unchanged. The preferences keep v1.5.1's switch (`cassette-enabled.txt`) and add `cassette-skins.txt`, a line per format (`FORMAT TAPE REELS`), which install.sh writes with Wampy's choices when it is missing. Both survive reinstalling and removal. A choice is shown at once, written and read back; a bad line keeps Wampy's choice.
- *The network player on the cassette.* The cassette used only Sony's player: with the network player playing it showed Sony's last song, paused reels and Sony's format. It now has its own `NetState` (netplayd's `state.json`) and, while netplayd's `owner` is `net` and it is playing, loading or paused (the top bar's test), shows netplayd's title, artist, format and play state. It reads only while the cassette shows with the screen on, so HOLD in a pocket adds no reads.
- *Settings > Cassette Screen* (owner's request: a submenu). The Settings patch replaces v1.5.1's checkbox with a Loader for `ui/cassette/CassetteRow.qml`, a row that says On or Off and opens `CassettePanel.qml` as a panel (`openCassettePanel`, closed by Back through `closePeqPanel` like the card emulator's page). The Settings resource is 63 bytes smaller (1,041 free in its slot). The page has v1.5.1's switch, then a row per format with its tape's picture (decoded at 120 × 72) and its tape and reels, Reset to Wampy's choices, and a note on the rule. A format's page shows the cassette with those reels and lists the tapes (with pictures) and the reels as Sony's radio rows. Its text is in English, Traditional Chinese and Japanese (`CassetteText.js`).
- Tests: `tst_cassette.qml` (7: the formats from both texts, the file, the preferences, the cassette with Sony's song and with the network player's, the row, the page); the preflight also checks that install.sh's first `cassette-skins.txt` is Tapes.js's.

**Card emulator (owner's requests).** `NfcPanel.qml`: the status (the card being emulated and the hint, NFC off, or the helper's message) is the page's own item under Add a card (z 4, under the add form and the menus) instead of the list's first item, so it stays while the cards scroll (tst_nfc checks it is the page's, right under Add a card, with the list below it). `pmnfc_core.h`: a Lite-S card has the ID block's last 6 bytes (`id_data`, after the IDm and DFC) and the WCNT block's write count (`wcnt`), both zeros unless a card type sets them (a local build's types may).

**Card emulator with the screen off (owner's request).** When the screen goes off, Sony's player puts NFC in power save (its log: `Nfc SetPowerSave:1` at `OnEarlySuspend`; `SetPowerSave:0` at `OnLateResume`), and NfcService (`hagodaemon NfcService`, under logwrapper, so its lines are in logcat) calls `NF_end2()`: "calling NF_end2()...". In the player's `/lib/libnfc-nci.so`, `NF_end2` is `nfcManager_disableDiscovery()` when the stack is up (0 on success, -2 otherwise), and `NF_start2(data, len, mode)` is two `configureLocalTag` calls and `nfcManager_enableDiscovery` ("tag polling tech mask=0xE7", "listening tech mask=0x4"). Sony's `libNfcService.so` imports exactly `NF_initialize`, `NF_start2`, `NF_end2` and `NF_terminate` from it (its Open, Start, Stop and Close). Its recovery after a device error calls all four (end, terminate, initialize, start). So with the screen off RF discovery is stopped and an emulated card is silent, while `nfa_dm_is_active` stays true (the shim's status said `nfc=on` throughout). Seen 2026-12-03: the last calls in logcat were `NF_end2` with the screen off.
- *The shim (nfcemu.cpp)* now defines `NF_end2`, `NF_start2` and `NF_terminate` itself. It is in NfcService's `LD_PRELOAD`, so a name libNfcService.so imports resolves to it before libnfc-nci.so, although libpstcore loads libNfcService.so later with dlopen. Each calls the stack's own function, looked up with `dlsym` on libnfc-nci.so's handle (`dlopen(..., RTLD_NOLOAD)`), which searches that library's own scope and never finds the shim's. Without the setting, without a card, or with the shim off (`nfcemu-off`, another process), each is the stack's call as before.
- *The hold.* With `/data/sony-peq/runtime/nfcemu-screen-off` and a card registered, `NF_end2` is not passed on (it returns 0, the stack's success): discovery stays on, listening only (the receiver is off while a card is emulated), and the shim takes the kernel wake lock `patchman-nfc` (`/sys/power/wake_lock`, 0666 on the player; NfcService runs as uid 100). Sony's player still goes through its own sleep after the screen went off (`AutoSleepTimer suspend`, `SystemResumeImpl::Suspend()`), but the kernel's autosleep does not suspend while a wake lock is held, so the shim keeps answering. Sony's player waits for the power key as before (its log: `Power Key event`, then `ResumeProcess()`), as with `patchman-usb`. The stop held back is made at `NF_start2` (the screen on), just before Sony's start, so the stack sees Sony's order. The watcher also makes it once no card is registered or the setting is gone (Sony asked for discovery off). `NF_terminate` (NFC turned off, the recovery) stops discovery itself, so the hold is just dropped, as it is when the stack goes inactive. The wake lock is held exactly while a stop is held back. One mutex covers the three calls and the watcher's own stop.
- *The receiver after Sony's start.* `nfcManager_enableDiscovery` turns Sony's reader (polling, 0xE7) on again, so since r43 the receiver came back on after the first screen off and on while a card stayed emulated. After `NF_start2` the shim clears its "receiver off" flag and the watcher turns polling off again if a card is emulated, under the same mutex.
- *The setting.* `pmnfc serve` takes `screen-off on` (writes `RUNTIME-DIR/nfcemu-screen-off`, `/data/sony-peq/runtime` by default: kept across restarts) and `screen-off off` (deletes it), and its state.json has `"screenOff"`. The page (`NfcPanel.qml`) shows it in its Options menu: Sony's Options button on the card emulator's page is NetHome's catcher (`nfcShown`, as on Now Playing), and `NfcHomePage.showOptions()` opens Sony's option menu (`kMid9211`, the model Now Playing's uses) with one row, "Emulate with screen off", with Patchman's radio mark on or off (now in `ui/common/OptionMarks.js`, shared with Now Playing's Change Playback Screen). Without Sony's dialog manager it is Patchman's own menu. Choosing the row toggles it. The mark follows at once (`NfcState.setScreenOff`), and a state read before pmnfc took the command does not undo it.
- *Not yet seen on the player:* a reader answered with the screen off, and what Sony's service calls after the player's own sleep (the shim's log, `/tmp/patchman-log/nfcemu.log`, says "screen-off hold: …" at each step, and logcat has NfcService's "calling NF_…" lines).
- Tests: tst_nfcemu (both builds) calls the shim's `NF_end2` / `NF_start2` / `NF_terminate` against stand-ins for the stack's: passed through without the setting, Sony's arguments kept, the receiver off again after a start; held with the setting and a card (the card still answers, the wake lock written); the stop made before Sony's start, when the card stops, when the setting goes; dropped on `NF_terminate` and when NFC goes off; all passed through with `nfcemu-off`. pmnfc's serve test: `screen-off on|off`, the file and `"screenOff"`. tst_nfc: the Options menu (Sony's and Patchman's), the toggle, the mark, three languages. tst_net: Sony's Options button on the card emulator's page opens the page's options.

**Card emulator: no row in Settings, a line under the status (owner's requests).** The Settings patch no longer adds the Card emulator row or its page (make-patches.py's row and panel hooks are gone, `ui/nfc/NfcRow.qml` with them). The card emulator is the Home tile's page. Under the status (`patchmanNfcStatusLine`) is Sony's sub separator, as under a category label.

**Sony's list edge glow on Nextman's lists (owner's request).** Sony's lists (EdgeDetectListView; Settings on its own Flickable, `setState`) show Sony's white mask, `qrc:/ic_list_full_end_mask_upper.png` or `_lower.png`, when the list is at that edge and either still moving or being pulled further by a finger. It fades in and out over 100 ms and goes at once when the list leaves the edge; a list shorter than its room shows the edge the finger pulls toward. Sony's rows report the finger (`pressedYPosition`, `movedYPosition`, `edgeReleased`, `edgeCanceled`), since a list at its edge does not move while pulled. `ui/common/ListEdges.qml` does the same for a list it is put beside (`ListEdges { list: flick }`): Sony's states and transitions, its masks over the list, never taking a touch. A row's MouseArea (or a Sony row's signals) calls `ListEdges.js` (`press`, `move`, `release`), which finds the glow beside the nearest list above the row. A MouseArea it puts behind the rows, in the list's content, does the same where no row is (a label, the room under a short list). On: the card emulator (its list and Add a card's form), Wi-Fi, Cassette Screen (the page and a format's choices), the DLNA page, the YouTube Music page, Up Next, Favorites and list search (results and Sony's list in it). tst_listedges (9): placement, a pull at the top and at the bottom, leaving the edge, a fling into it, a short list through the area behind the rows, no list.

**Parametric EQ and Sorting Options in Sony's style (owner's request).** v1.5.1's two pages were drawn from rectangles: boxes for buttons, their own Back button, a #080808 background. r45 replaces them: the overlay members `panel` and `sort-panel` take `source` (`ui/PeqPanel.qml`, `ui/SortingOptions.qml`, installed where v1.5.1's go), and r36's patches `PeqPanel-i18n.json` and `SortingOptions-i18n.json` are gone (the pages translate their own text). They are built from Sony's parts, as the cassette page is: ScreenTitleArea; for PEQ on or off, Sony's SettingItemCheckbox, with the profile chosen last as its description, untouchable without a backend; a category label with Sony's sub separator; rows from `ui/common/ChoiceRow.qml` (new member `choice-row`: Sony's radio dot images, pressed background and separator, up to two lines for a long profile name); a Refresh row; the message in Sony's second text colour; the edge glow and Sony's scroll indicator. There is no Back button: Sony's Back key reaches Settings' closePeqPanel (v1.5.1's, which still waits while a sorting choice is saved). The logic is v1.5.1's, line for line: one request at a time in `ui-command`, the answer matched by request ID in `ui-state.json`, 5 s without an answer; `album-sort.txt` written, then read back. One difference: while a request runs the rows take no touches but keep their look; they are dimmed only while the backend is unavailable (Sorting: until the setting is read), so they do not flash. New text: "Choose a .txt profile below." (the switch with no profile; English only in v1.5.1). tst_screens `test_settings_peq_and_sorting_sony_style`: Sony's parts, no Back button, the protocol against a stand-in backend (refresh, a profile, off, on again, no backend), Sorting in Japanese (saved and read back, Back waiting while it saves).

**Network player and Card emulator pages: Sony's transition (owner's request).** A Home page (YouTube Music, DLNA, Card emulator) came in from the right (r16: x 64 to 0 and a fade in, 200 ms), and YouTube Music's inner pages slid in from the right and back from the left (x ±72 and a fade in, 200 ms; rows arriving faded in). Sony goes from Home to its library lists, and between them, as screens of one window: ScreenSettings.json's `effect` table gives them its default, "fade", which FrameWork runs as TransitFaderAnimation's faderScreenAnim (qml-dump 0x613474): the screen arriving is held at opacity 0, the screen leaving fades to 0 over 100 ms (OutCirc), and both are whole again at the end. The pages now use Sony's own component, driven as FrameWork drives it (as Settings' pages do since r41, and the go-to-player hand-off): `NetHome.pageIn`: Home is the screen leaving. Sony's screens are not touched: `homeHeld` stands in for Home, and the black curtain over Home, under the page, has 1 − its opacity, so Home fades to black; the page is held at 0, then whole. `fadeToHome` (Library, Back): the page is the screen leaving, `homeHeld` the one arriving, over the curtain; then r39's 130 ms of black (Sony putting Home up). A move is completed at once when it is cut short (`stopMove`: Library or Back as the page comes in, Sony leaving Home, the go-to-player hand-off, which completes it before it takes its turn). The page opened again as it goes is whole at once. Without Sony's component a page opens at once and closes with r39's own fade. Inside YouTube Music (`MusicPanel.level`) the page leaving fades out the same way: its title, search field, list, scroll indicator and status follow `levelHeld`, and the change itself (a page pushed, popped, a search replaced) is made at the end, so what fades is the page leaving. Touches wait meanwhile (`patchmanNetLevelMask`), as Sony's touch mask does. Back again meanwhile makes the first change at once, then counts from there. The first page, a page read again in its place (Try again, a network change) and rows arriving show at once. tst_net `test_74_pages_open_with_sony_transition` (DLNA and the card emulator's page, with the stand-in for Sony's component: held at 0, Home's black, no slide, the timings, Back, cut short, opened again, Sony leaving, without the component) and `test_75_music_pages_with_sony_transition` (Home to an album and back, the parts fading together, touches held, Back twice, hidden).

**YouTube Music artwork over IPv4 (owner's report: Home showed no covers).** Every row of YouTube Music's pages came without its picture, and so did the song playing: netplayd's log said `home: fetched in 664 ms, 17 rows, 0 artwork in 20902 ms`, and only three pictures were in `/tmp/patchman-net/art`. On the owner's Wi-Fi the router hands out IPv6 (SLAAC: a global address and a default route on `wlan0`), and the Walkman reaches the router over IPv6 (ping6 to its link-local address and to ff02::1 answer), but nothing past it: ping6 and TCP to Google's hosts time out, while a computer wired to the same router reaches `i.ytimg.com` over IPv6 in 60 ms. The resolver (musl) puts Google's IPv6 addresses first once the Walkman has a global IPv6 address (`i.ytimg.com`: eight IPv6 addresses, then IPv4), and ureq gives a host's addresses one connect deadline (10 s), each address half of what is left: after eight IPv6 addresses (5 s, 2.5 s, … each timing out) IPv4 had about 40 ms, and artwork's whole request (10 s) was over by then, so nearly every picture failed. YouTube's API (45 s a request) reached IPv4 at the end, about 10 s late, and kept that connection. netplayd `604147e4…` resolves IPv4 first for its internet agents (`net::v4_first`, set as the resolver of YouTube's client, the stream agent and the artwork agent; IPv6 is still tried after IPv4, and alone when there is no IPv4 address). Why the Walkman's IPv6 goes no further than the router was not found (the Walkman sends from its EUI-64 address; its temporary address could not be bound by ping6). `cargo test`: `v4_first_orders_ipv4_first`. Not yet seen on the player: covers after the update.

**YouTube sign-in: no page while the sign-in works, the page in the Walkman's language (owner's request).** The account row always opened the sign-in page on the network (netplayd's pairing server, port 49500) and showed its address and code, even when the Walkman was signed in and nothing was needed.
- *netplayd* knows whether the sign-in works: `yt::Client::sign_in_valid()` is signed in, the account confirmed by YouTube's account menu, and not refused since (`refused`: set when the account menu answers signed out at start, or when YouTube's TV client answers a signed-in request with its bot check; cleared by a signed-in stream, a sign-in from the page and Sign out). The owner's log showed why the second matters: about 25 minutes after a sign-in, every signed-in request was answered `LOGIN_REQUIRED: 登入帳戶以確認你不是機器人` with the session sent, while the account menu still named the account. That reason is in Chinese because YouTube answers in the language asked for (`hl`, the Walkman's), and netplayd recognised the bot check in English only, so on a Walkman in Chinese or Japanese the 15-minute pause and the "YouTube refused this Walkman's sign-in" message never came: `yt::is_bot_reason` also knows 機器人 and ボット (not the age check). `cargo test`: `bot_reason_in_each_language`. `state.json` has `signInValid` and `signInRefused`. The `signin` command opens no page while the sign-in works and YouTube's player is prepared ("sign-in page not opened: already signed in" in the log). With the sign-in working but the player to prepare, the page opens in *refresh* mode: no cookies section, "Prepare the player"; `POST /pair` is refused (409, "The Walkman is already signed in.") while the sign-in works, so the account cannot be replaced from the network without Sign out on the Walkman. Once the player is prepared and the sign-in works, the page closes by itself.
- *The page* (`pair.html`) is in the Walkman's language: netplayd fills in `<html lang>` from the language the Walkman's screens told it (`en`, `ja` or `zh-TW`, r36's `lang` command) and the mode; the page holds its Chinese and Japanese text (each part of the page, the progress and the Walkman's answers, with what varies in an answer kept as it comes, such as an error from YouTube). `cargo test`: `page_in_the_walkmans_language`, `page_translations_complete` (each text the page translates has both translations, and nothing else is in the tables), `page_knows_the_walkmans_answers` (each answer in pair.rs has a translation), `sign_in_valid_needs_a_confirmed_account`.
- *SignInView.qml*: shown while the sign-in works and the player is prepared (`settled`), it shows "Signed in as …", "To sign in with another account, sign out first." and Sign out; netplayd is not asked for the page, and the title is "YouTube account". Otherwise it opens the page as before; a refused sign-in says so ("YouTube refused this sign-in (it may have expired)…") and the account row says "YouTube refused the sign-in: sign in again". After Sign out the page opens only from "Open the sign-in page". tst_net `test_76_account_while_the_sign_in_works`. After a restart the first Home came before Wi-Fi had joined: YouTube's account menu could not be asked, the account stayed unknown, and the sign-in page was offered again though the sign-in worked (seen 2026-12-03); `learn_account` now logs a failed answer (`account: …`) and asks again twice, 20 s apart once the network is up, one lookup at a time.

**Restart: Sony's power-off screen saying "Restarting" (owner's report and request).** The power menu's Restart (the hook's `reboot`: Sony's power manager) seemed to hang the Walkman: the menu said "Restarting…" and nothing else happened for a long while, because Sony's power manager stops its services before it restarts (the owner found it does restart). `PowerMenu.qml` now shows Sony's power-off screen first, as Sony's Power off does: Sony's `ShutdownLogo.qml` (qml-dump 0x605e94) is black with `qrc:/sys_shutdown_logo.png` centred, a 480 × 800 picture of the WALKMAN logo over "Power Off" in #999999 (x 156–327, y 527–556, cap height 28 px). The menu's `restartScreen` loads the same picture from Sony's app, covers its "Power Off" with black (y 512–572) and writes "Restarting" there (English only, the owner's choice: SCmnLabel 38 px, light, #999999, baseline at y 556). It is moved to the window's top item (z 100000) and takes every touch; `reboot` is written 150 ms later, once the screen is drawn; if the Walkman still runs 2 minutes later (no hook), the screen goes away. tst_net `test_32_power_menu`: the screen over the whole window, Sony's picture, the text on Sony's baseline, then `reboot`. Not yet seen on the player: whether 38 px matches Sony's lettering.

**Wi-Fi after a restart: a join wpa_supplicant gave up on (owner's report: Wi-Fi off after restarts).** At two starts in a row (2026-12-03) Wi-Fi stayed off until the owner opened the Wi-Fi page and tapped the network: `wifid.log` had one "association rejected status_code=1" and then nothing. The first scan after power-on heard 12 BSSes and not the network's strong 2.4 GHz access point; the driver (which chooses the access point itself by signal: `mtk_cfg80211_connect` gets no BSSID) took a 5 GHz one at −65 dBm that acknowledged none of six authentication frames (TX status 3), and reported status 1 with its own access point (`gl_kal.c` reports every failed join so). wpa_supplicant 2.12 (stock) then put that access point on its ignore list and, the scan being under 5 s old, picked its own choice again from it (`wpa_supplicant_fast_associate`), found itself "already trying to connect" to it (`wpa_supplicant_connect`: still ASSOCIATING, the same pending BSSID) and returned before counting the failure or asking for a scan (`wpas_connection_failed`): DISCONNECTED for good, with no event and no scan. RECONNECT does nothing there (only after DISCONNECT), nor does ENABLE_NETWORK (the network is enabled); the page's `connect` worked because SELECT_NETWORK forces a new scan and join. wifid (`kick_tick`) now asks for that itself: when wpa_supplicant has been DISCONNECTED for 15 s with networks saved and nothing of wifid's own under way (a join, a page scan, a band change, roaming, a 5 GHz pin), it reads STATUS again and sends REASSOCIATE (a fresh scan, then the join, for every saved network), then after 30, 60 … s, at most every 5 minutes, until a link is up; on, connect and join start the count again. It is sent only from DISCONNECTED, where there is no link to leave (r40's fault was REASSOCIATE from a live link). While wpa_supplicant is still trying it is SCANNING, or DISCONNECTED for at most 10 s after a failure, so a network out of range is not kicked. Log: `join again: wpa_supplicant stopped trying (DISCONNECTED for 15 s); REASSOCIATE (1)`, naming no network. `tests/zx300-wifid/run-roam-sim.sh` gains `stall` (wpa_supplicant stuck at start: one REASSOCIATE 15–20 s in, joined, nothing named) and checks that no other scenario sends REASSOCIATE. Not yet seen on the player: the next restart with a rejected first join should log `join again` within about 15 s.

**HOLD: which buttons it locks (owner's request).** Settings > Device Settings gains "Buttons Locked by HOLD" (`ui/settings/HoldKeys.qml`, loaded by one Loader line under Sony's HOLD row, 010027 "Disable touch screen during HOLD", and shown where Sony shows that row: `is_available_hw_hold_sw`; `65ad72-device-settings.json`, 2,341 of the 3,252-byte compressed slot; `closePeqPanel` closes its page too). The row names the choice; its page (Sony's list-screen parts, as Sorting Options) has All, Volumes, Play Controls and Touch Screen Only (owner, later: no button locked, holding power included, only the touch screen by Sony's setting; it replaced "Volumes and Play Controls", which the owner had removed), saved as the first line of `/data/sony-peq/runtime/hold-keys.txt` (`all`, `volumes`, `play`, `touch`; no file, or the earlier `both`: all) and read back (only the first line: Qt's file PUT does not shorten a longer file). How Sony's app applies HOLD, from its code: KeyService passes every key on (it uses `hold_key_value` only to seed KEY_H's state); the app's `HardkeyModel` listener (0x1bd6bc) marks a key pressed under HOLD with 0x8000 (0x1bd8f6: every event of the side buttons 2–6 from the icx_key driver; of the power key 0 only the long press and its end; HOLD itself, 1, and other drivers' keys never) and emits `keyEventSignal` as usual. `KeyReceiver::keyEventSlot` (0x166ba4) finds no marked key in its table (22 entries at 0x8a4c68), so nothing acts on one; `HeaderAreaComponent` (0x272c0c) blinks the HOLD icon for 2 s on a marked key. `libpm_apphook.so` (its `QMetaObject::activate` wrapper, first of all) clears the mark on `HardkeyModel`'s own signal when `hold_lets` says the choice leaves that key free, with a copied argument list (Qt copies the arguments itself for a queued receiver); every receiver then sees an unmarked key: AppSystem's filter applies its HOLD-off rules (with the screen off and nothing playing, Sony's player drops the volume keys as with HOLD off; r39 still passes them on for the network player), Sony's actions run, netplayd's side buttons take play/pause, next and previous, and the icon does not blink. Holding the power button is let through by every choice but All, so the power menu opens. The file is read only when a marked key comes; the hook's log names the first 20 keys let through. Touch Screen Only locks the touch screen only through Sony's own setting (010027: `rootHomeSet.isDisableScreenTouchDuringHold`; turning it on always goes through Sony's question kMid0245, from `DeviceSettingViewModel::OnDisableScreenTouchDuringHoldOnOffToggled`, 0x2d8844), so the page does not turn it on but says, while Touch Screen Only is chosen and that setting is off, that HOLD then locks nothing. Tests: tst_keyboards `test_device_settings_hold_row` (the row under Sony's HOLD row, its translations, the page, Touch Screen Only and its note, a save over a longer choice, an old `both`, Back, hidden without a HOLD switch). On the player (2026-12-03, keys injected on icx_key): with Play Controls, volume + and − were let through (logged) and next stayed locked.

**Now Playing: a favourite shows (owner's request).** The favourites button (`patchmanNetFavoriteNow`, Sony's `GeneralSimpleButton`) is white with black text while the song is in favourites (`favNow`). Sony's button draws its face from an image (`btn_default_normal.png` through `SCmnButton`) and only its text colour can be set, so a white face (radius 6, as Sony's frame) with the button's own text in black goes over it (`patchmanNetFavoriteOn`): it takes no taps, so Sony's button under it still does, and is Sony's L2 grey while pressed (the button's pressed, released and edge signals). Test: tst_net `test_13_up_next`.

**The cassette screen no longer flashes on a locked button (owner's report).** With HOLD on, a key HOLD locks made the cassette screen flash with Sony's screen and its "Touch panel disabled. Use the HOLD switch to enable it." message. Seen on the player (2026-12-03: next pressed under HOLD with Play Controls, the framebuffer read every 0.15 s and the cassette's diagnostic file every 0.05 s): Sony blinks its status bar's HOLD icon for 2 s after a marked key (`HeaderAreaComponent`, the icon's states `["stat_notify_hold_on.png"]` and `["stat_notify_hold_on.png", ""]`), the slot's image empty for about 0.45 s at a time while it keeps its width (58); with HOLD off the slot's image is undefined. v1.5.1's cassette (`ui/cassette/Cassette.qml`, which decides HOLD from that icon, `scanHold`) hid itself on each empty frame; a blocked key with the screen off also lights the screen (Sony shows its message), so the flashing showed then too. Now an empty frame of the slot that had the HOLD icon keeps the cassette (`holdSlot`), and the cassette shows Sony's own HOLD mark instead (`cassetteHoldBadge`: the status bar's `qrc:/assets/images/stat_notify_hold_on.png` at its own size; owner, after a first fading yellow badge: "matching original Sony style, and flashing without fading"), at the tape's top-left (the tape is drawn turned a quarter, so the corner is the screen's top right in portrait), on and off every 0.45 s as Sony's blink (`blinkOn`), until 0.9 s after Sony's last empty frame (`holdBlocked`). Seen on the player (2026-12-03, next pressed under HOLD with Play Controls): the cassette stayed in all 12 frames read over 2 s, the corner blinking. HOLD is off when the slot says anything else, is gone, or stays empty for 1.2 s (`holdGap`). The cassette's diagnostic file (version 11) adds `holdBlocked` and `holdSlot`. Test: tst_cassette `test_8_hold_blink` (two blink frames, the badge, its end, HOLD off by undefined, by an empty slot that stays, by the slot gone).

**Stream quality: which audio YouTube offers (owner's question: only 128 kbps).** Each signed-in TV-client answer now logs the audio formats YouTube offered, `tv VERSION: audio offered ITAG:KBPSk …` (`drm` after an itag with DRM; no addresses), in `netplayd.log`. netplayd takes AAC 256 kbps (itag 141, YouTube Music Premium's) before 128 kbps (itag 140); the songs the owner played were 128 kbps (about 2 MB for two to three minutes), and no 256 kbps stream appears in the logs kept. Signed-out playback (visionOS client, the fallback after the bot check) is 128 kbps by design. The log line tells whether YouTube offers 141 to this account through the TV client at all.

**Stream quality: AAC 256 kbps for Premium (owner: a Premium account, "add the 256kbps client").** The TV client's log (above: `tv 5.20260707: audio offered 140:130k 249:55k 250:72k 251:141k`, every song) showed why the owner heard 128 kbps: YouTube's TVHTML5 clients offer 140 and Opus 249/250/251 only, Premium or not (yt-dlp #12891, #12455; a contributor in #17729: "for Premium audio formats, use `web_music`"). YouTube Music's own web client (WEB_REMIX, `music.youtube.com/youtubei/v1/player`, client 67, version 1.20260707.12.00, signed in with the music.youtube.com SAPISIDHASH, a desktop browser's user agent) offers a Premium account 141 (AAC-LC ≈ 259 kbps) and 774 (Opus 256 kbps), mainly for songs (art tracks, `musicVideoType` ATV), less for music videos; its formats need a GVS PO token unless the account is Premium (yt-dlp `web_music`: `not_required_for_premium`). Its stream addresses are solved with the same prepared TV player (yt-dlp solves every client with `tv-player-ias.js` since 2026.11.23). `yt.rs stream_web`: signed in, before the TV client, one WEB_REMIX player request with the TV request's body (`player_body`: `signatureTimestamp`, contentCheckOk, racyCheckOk); 141 is taken (`web_choice`); 774 is not (no Opus decoder in netplayd: Symphonia has none). Until 141 has come once this sign-in, nothing else is taken from that answer and the TV client is asked as before (two requests for that song); once it came (the account is Premium, `web_proven`), the answer's 140 is taken when it has no 141 (one request per song). Three songs (ATV) in a row without 141 (no Premium formats for this account), or a WEB_REMIX stream address answered with HTTP 403 (`web_refused`: the player's open and the prefetch; the song is asked for again through the TV client, and it is not taken for YouTube's bot check, which any stream 403 otherwise is), turn the web client off until the next sign-in (`reset_web` at sign-in and sign-out). YouTube's bot check in the web client's answer is the bot check as for the TV client: the sign-in is marked refused and no other signed-in client is asked for that song. Both clients now skip YouTube's dynamic-range-compressed copies (`isDrc`) and dubbed tracks that are not the original (`playable_audio`); the log line marks them (`140drc`). Log: `web: audio offered 141:259k 140:130k … (song)`, `web: 256 kbps AAC offered: YouTube Music's web client first from now on`, and the lines that turn it off. The player screen's format reads "AAC 256 kbps" (`sony_format`, from the stream's size and length). Tests: `playable_audio_skips_drm_drc_dubs_and_addressless`, `web_client_takes_256_kbps_and_128_only_once_proven`, `web_client_off_until_the_next_sign_in`. Not yet heard on the player: the sign-in YouTube refused at night must be renewed first.

**"Short of memory" after the web client's addresses were refused (owner's report, 2026-12-03).** The owner, signed in again at 14:08, heard 256 kbps (`web: 256 kbps AAC offered`, 141 on every song). At 14:26, after a 6-minute pause, three things changed together: YouTube's player became 21c1f4b5 (not prepared: `using 05692067`), the web client's answers no longer had 141, and every address it gave (its 140, taken once 141 had come) served the first megabyte and then answered HTTP 403, as YouTube does for that client without a PO token: YouTube no longer took the session as Premium (very likely the session's short-lived cookies, 18 minutes after the paste; renewing them follows below). The stream's fetcher tried each refused range again every 2 s for 30 s (15 times) and the song was then skipped (`Flow::Next`): the r45 fallback to the TV client was only on the open's error, not on a refusal in the middle of the song. 13 songs in 14 minutes, each with its solve, while Sony's app had grown from 121 to about 160 MB with the network player's use: spare memory fell from 74 to 57 MB, the low-memory killer stopped QuickJS twice (14:34, 14:37), and the next solve was refused (58 MB needed): "The Walkman is short of memory right now" (zh-TW: 記憶體不足). Storage was not short (/tmp 24 MB free, /data 22 MB, the song cache 15 MB). r45 now: a range refused (HTTP 403, 404, 410) on the same network ends the stream at once (`Fetching::failed`; a time-out is still tried again for 30 s); a web-client address refused in the middle of a song turns the web client off for the sign-in and opens the same song from there through the TV client (`play_one`, as on the open); and once 141 has come, a song (an art track) without it goes to the TV client instead of the web client's 140 (`web_choice`: YouTube gives a Premium account's songs 141, so its absence means the session is no longer taken as Premium; a music video's 140 is still taken). Tests: `what_a_failure_does_next`, `web_client_takes_256_kbps_and_128_only_once_proven`. Not changed: Sony's app growing by about 55 MB while the network player is used (not yet looked into), and the memory logger's kill list, which stayed empty although dmesg had both kills.

**A Walkman that no power press woke, after the network player gave Sony's player back (2026-12-03, owner: "Why Walkman is not able to wake up again").** Twice, after DLNA stopped with the screen off (a DLNA song that could not play, then the hook's `restore`), the screen stayed black: no press, short or long, woke it, and only a restart did. dmesg showed the presses arriving and no `late_resume`; the app's FunctionMgr and AppSystem threads were in `futex_wait`, every other model thread in `poll`. Sony's warm sleep (10 s after the screen goes off with nothing playing) runs `AudioSourceMgr::Suspend` (0x206ea4) on the function manager's thread: it emits `reqSuspend()` of `dmpapp::AbstractServiceModelAsync` on every audio source, then waits on a QWaitCondition with no time limit (0x206d92) until each has emitted `resSuspend(bool)`, connected to `onResSuspend(bool)` (0x208c14: the count goes down, never below 0, and the wait ends at 0; `sender()` is used only to name the source in Sony's log, by comparing pointers). Waking runs the same for `reqResume`/`resResume`. While it waits, AppSystem waits too (no key reaches PowerSave, so the key-up wake of the screen-off state, trigger 16, never runs) and PowerService stays in partial wakeup, where `ResumeProcess` (0x229308) ignores a press (it acts only in warm sleep, status 2). Sony's music player answers through its state machine; one that is suspended already, or still reopening after the hook's `reqResume`, never does. r38's votes (39/40) only decide whether the auto-sleep timer may start; they cannot stop a sequence that has started, nor help when the timer starts right after `restore` while the player reopens. The hook (apphook.cpp, "Sony's sleep sequence") now knows the audio sources (the string connect of `resSuspend(bool)` to `onResSuspend(bool)`), notes each request before it goes on (a source may answer within the emission) and each answer, and a watchdog thread answers `true` for a source that has not answered within 3 s: first as a queued call of the source's own signal (it runs on the source's thread, as Sony's own answer does), then, if that never ran, 2 s later directly from the hook's thread. A late answer of the source's own is ignored by Sony's count. The app's resume of Sony's player that the hook holds back while the network player has the track is answered after 0.5 s. The hook's log gives each sequence (when it began, the answers that took 1 s or more, every answer of the hook's, how long the whole took), each line with the time since boot as dmesg gives it, and the screen turning on and off. (Found by reading the app's code: the session notes' nowake-re.)

**Patchman's QML messages in a file (r45).** Sony's app writes Qt's messages to its stderr, which is /dev/null on the player, so a QML file of Patchman's that fails to load says nothing (the card emulator's splash, which did not show on the player although its tests passed, 2026-12-03). The app installs its own message handler (it imports `qInstallMessageHandler`); the hook (apphook.cpp, "Qt's messages") wraps that call, puts its own handler in front and passes every message on to Sony's. The messages that name Patchman's files (`/sony-peq/`, which QML errors and warnings do) and those Patchman's QML logs itself (`console.log("patchman: ...")`) go to /tmp/patchman-app/qt.log with the time since boot, 300 at most (the QString read as Qt 5's QArrayData: size at +4, offset at +12 on 32-bit, UTF-16 converted to UTF-8). The card emulator's splash logs a read and its showing there. The same build gives the hook room for 128 audio sources (the player has more than 32) and looks them up only for the signals of the class that declares the sleep sequence's four (found once from a source's class, going up its superclasses).

**The Wi-Fi page searches as it opens (owner: "start scan WiFi when going to Wi-Fi settings").** The page (WifiPanel.qml, made afresh at each opening) asked for a scan only when its first state read found Wi-Fi on with no networks listed; wifid keeps the last scan's list, so in practice opening the page showed the networks of the last search. Now it asks once per opening, as soon as wifid's state says Wi-Fi is on (at once if it does; when Wi-Fi is turned on on the page otherwise), unless a scan is already running; the last list shows meanwhile. Tests: tst_wifi `test_2_page_actions` (the scan first, once, then the page's commands), `test_3_switch_and_empty_states` (none with Wi-Fi off; one when it comes on), `test_11_security`.

**The card emulator's splash when another reader reads the card (owner: "Add a full splash screen for 3 seconds (preserving navbar and status bar) when NFC is scanned by other readers, and can be dismissed with back button").** The shim (`nfcemu.cpp`, NfcService's NFA thread) counts reads: an answered command after 2 s without any begins a new one (`answered()`; the reader's own Polling is answered by the controller, never reaching the shim, so a phone that only looks for cards nearby is not counted), written to `SHIM-DIR/reads` through a rename, nothing for the commands within a read. pmnfc, which wakes on the shim folder's renames, puts it in state.json (`"reads"`). `ui/nfc/NfcSplash.qml`, loaded by the power menu (ui/net/PowerMenu.qml, which Sony's main window loads over every screen) beside it in Sony's main window, reads the state (each second while a card is emulated, every 3 s otherwise; NfcState's new `applied()` once every field is set) and, for a count above the one it saw, covers the screen between Sony's status bar (54 px) and its navigation bar (72 px) for 3 s: the NFC mark with a check badge on its lower right (owner: "add a small check mark with circle background animation in right lower of NFC icon for that splash screen": a 50 px circle in the card emulator's colour for the emulated card, Y1, ringed with the background, that pops in, OutBack, 280 ms after a 120 ms pause, then its check drawn on a Canvas, 260 ms), "Card read" (已讀取卡片 / カードを読み取りました), the card's name and its type's mark and name; touches on it reach nothing under it. Sony's Back button (the bar's first slot) closes it: a catcher over it while the splash shows, drawing Sony's pressed Back image where Sony's own is (found on the bar now on screen). A count from before it first read the state is not shown; a count that went back (NfcService started again) starts over. A read with the screen off (owner: "card emulator scanned screen, when screen is off, wake it up and show that screen", "only when keep emulating while screen is off is enabled"): pmnfc, seeing the count go up while RUNTIME-DIR/nfcemu-screen-off is there (Emulate with screen off) and the backlight (/sys/class/leds/lcd-backlight/brightness) is 0, writes one press and release of KEY_POWER to the power button's input device (the one named mtk-kpd, MediaTek's keypad driver: event0, `system:system 0660`; pmnfc runs as system), which wakes the screen as the button does, from the screen-off state (on the release) and from warm sleep (on the press) alike; never with the screen lit, where the press would turn it off. The splash, finding the backlight at 0 when the read comes, waits for it (every 150 ms, up to 4 s) and then shows for its 3 s; a screen that stays off drops it. Not over Sony's USB-connected page (owner: "Don't show splash over USB-connected page"): that page (Sony's MSC page, `MSCWindow.qml`/`MSC.qml` in the app's resources, its picture `ic_usb_connecting_msc_off.png`) comes up while a computer is connected, in Sony's main window below the power menu's layer, and the splash covered it like any screen. (Its first frames, captured as the page came up after the database was built, had seemed to show the page over the splash; QML's item tree, logged to qt.log, and a query of the app's windows from the hook showed one window and nothing of Sony's above the splash, and frames taken with the page settled showed the splash over it.) Before showing, the splash looks below itself (earlier siblings of the splash and of the items it is in), where that page has its picture (the middle, 235 px down), for a shown item of the MSC page: its QML type (`MSC…`) or its picture. Only items holding that point are looked into (and holders of no size: Sony's window has thousands of items). It looks for what the items are, not what they paint: Sony's pages draw with items of their own, and a first version that took the item drawn on top there (a Rectangle with a colour or an Image) found nothing on the player. If the page is up the read shows nothing, then or after the page goes; Sony hides a page another is opened over. When it is not, qt.log lists the pages' types found there (`nfc splash: no USB page (…)`). A screen of Sony's drawn above the splash at its middle (a later sibling of the splash or of an item it is in, or one with a higher z, a dialog) also takes the read. qt.log says which (`nfc splash: Sony's USB-connected page is up`, `nfc splash: under …`). USB mass storage (owner: "stop NFC Emulation when Mass Storage is on"): pmnfc stops the emulated card (state.json's message "Stopped for USB mass storage", 已因 USB 大型儲存裝置停止 / USBマスストレージのため停止しました, Sony's own words) while the kernel's USB gadget shares a disk with the computer (`/sys/class/android_usb/android0/f_mass_storage/lun/file` or `lun1/file`, the Walkman's storage and its SD card, not empty), and `emulate` starts none meanwhile. The kernel's files say nothing to inotify, so what wakes pmnfc is the hook's state (`/tmp/patchman-app/state`, renamed into place when the app changes Sony's function; mass storage is FuncMode 6, Initial); while a card is on in that mode it looks at the LUNs once a second. It does not start the card again afterwards. Tests: tst_nfcemu ("a reader's answered command counts one read", "another command at once: the same read"), run-tests.sh `reads`, `wake` (a press only with the option on and the backlight at 0) and `mass storage` (the card stops with the message, none starts, one starts again after), tst_nfc `test_9_splash_on_a_read` (with the screen off: shown once lit; dropped when it stays off; a transparent layer above looked through; none under a page drawn above, nor after it closes; none with Sony's MSC page shown under it, shown once it is hidden).

**A song in a format the network player does not play (owner: "DLNA from BubbleUPnP is failing", then "If unsupported format supplied, show dialog mentioning that on Walkman screen").** The song BubbleUPnP sent (2026-12-03, from the phone's own library, `audio/mp4`) was an M4A of Dolby Digital Plus (E-AC-3, sample entry `ec-3` with `dec3`, 48 kHz), which Symphonia has no decoder for: its MP4 reader found the one sound track but no codec it knows, and the player said "no audio track" and left nothing in its log (the renderer, SetAVTransportURI and Play were fine: a FLAC sent the same way played). Sony's player has no Dolby decoder either. Now: (1) decode.rs names the codec of such an MP4 from its sample entry (`mp4_cannot_play`: Dolby Digital Plus, Dolby Digital, Dolby AC-4, DTS, MPEG-H, AMR, or DRM-protected `enca`), so the song's message is "Can't play Dolby Digital Plus (E-AC-3) audio"; (2) any song this player cannot play for its format (that, a container Symphonia has no reader for, or a codec it does not decode; the name from the MIME type or the address's extension: WMA, APE, DSD, AIFF, …) is counted in state.json (`unplayable`, `unplayableSeq`), and NetHome opens Sony's own OK dialog (`kMid0017`, as Sony's Settings opens it for "all icons cannot be hidden") with "This song can't be played: … audio is not supported." over whatever screen shows, once per song (a count from before the page first read the state, or from before netplayd started again, is not shown); (3) a DLNA song that does not play logs why, its address left out (`track N: did not play: …`). Tests: `mp4_codecs_it_cannot_decode_are_named`, `an_m4a_it_cannot_decode_is_named` (the test song with its sample entry renamed `ec-3`, then `enca`), `unplayable_formats_named`, `addresses_left_out_of_the_log`; tst_net `test_75_unplayable_format_dialog`.

**Sony's app memory with the network player (owner: "Investigate Sony's app").** Sony's app (`HgrmMediaPlayerApp`) measured 109 MB right after a restart and 155 MB after about 50 minutes of the network player (2026-12-03, `/proc/<pid>/smaps`, read-only); memlog shows the same in earlier days. The growth is mostly memory that a Qt 5.3 app does not give back: in the grown app, Qt's JavaScript heap (V4 chunks, 64 KB multiples up to 2 MB, merged: 36 MB, all resident), glibc's main heap (59 MB, 99.7 % resident) and thread heaps (21 MB). It rises at UI events (the page opened, Home's versions, a song's Now Playing, the r45 403 storm) and then stays flat for hours, so it is a high-water mark rather than a steady leak; GPU memory (`/dev/mali`, not in RSS) rose from 50 to 73 MB as well. Artwork alive at once is only 2–4 MB. Done now: the cassette's tape and reels (5.4 MB decoded, as much on the GPU) are loaded only while the cassette shows (they were held with HOLD off too); the network page's cover tile is decoded at its height (`sourceSize.height: 128`; a video thumbnail was decoded whole, up to 1280x720, 3.5 MB); and netplayd asks for video thumbnails at YouTube's standard sizes (`art_url`: rows `mqdefault` 320x180, Now Playing `hqdefault` 480x360, not the largest, up to 1280x720), which also keeps less in `/tmp` (the Walkman's memory, counted against the solver's 58 MB). Test: `video_thumbnails_at_standard_sizes`; tst_cassette `test_8_hold_blink` (the images let go while hidden). Not done (each needs measuring on the player first): glibc's and Qt's own settings for giving memory back (`MALLOC_ARENA_MAX`, `MALLOC_TRIM_THRESHOLD_`, `QV4_MM_MAXBLOCK_SHIFT`, or `malloc_trim` from the hook after the page closes), releasing the network page (kept once made) when nothing plays, and fewer JavaScript objects made by the 0.5 s, 60 ms and 33 ms polls. Analysis scripts: `scratch/sony-mem/analysis/` (local).

**Nothing asked again with a refused sign-in (owner: "Stop netplayd from retrying if YouTube already refuse the credential").** After YouTube's bot check on 2026-12-03, netplayd's log showed every later song asking the TV player twice (versions 5 and 7, both refused) and then the signed-out client. Now the refusal holds until the next sign-in: the bot check in a signed-in answer (the web client's or the first TV version's) marks the sign-in refused (`yt::Client::set_refused`) and the other TV version is not asked; the player does not try the song signed out (`is_bot_check`); while refused, `stream_tv` answers `SIGN_IN_REFUSED` without any request (not even the visitor id), the prefetch fetches nothing ahead, the account menu is not asked, and the session is not renewed (as before). A song then stops at once with "YouTube refused this Walkman's sign-in … sign in again". The refusal is kept beside the session (`youtube-session-refused`, `auth.rs`), so a restart does not ask again with it; a sign-in from the page or Sign out clears it. YouTube Music's pages (Home, search, Up next, lyrics) still go out signed in, since YouTube kept answering those for the account. Tests: `nothing_asked_with_a_refused_sign_in`, `a_refused_sign_in_is_the_bot_check`.

**The sign-in kept renewed (owner: "Add it", after YouTube refused each pasted sign-in about 25–30 minutes later, three times).** The saved session (24 cookies; names only were looked at) holds Google's short-lived cookies: `__Secure-1PSIDTS`, `__Secure-3PSIDTS`, `SIDCC`, `__Secure-1PSIDCC`, `__Secure-3PSIDCC`. A signed-in browser replaces them about every ten minutes (YouTube's pages load `accounts.youtube.com/RotateCookiesPage` and post to `RotateCookies`) and from YouTube's answers' Set-Cookie; netplayd sent the pasted values for ever, and the session file was from 04:19 when the refusal came at about 04:50. Not proven to be the cause (Google may also tie a session to the browser it came from), but the likely one, and what other tools keeping a YouTube or Google session found (catbus #59, music-assistant #7075, Gemini-API `rotate_1psidts`). r45: (1) every signed-in answer's Set-Cookie is kept (`yt.rs keep_cookies`: the Music API, the TV and web players, the signed-in pages; `auth.rs Session::renew`: a cookie the session has gets its new value, a new one is added only when set for all of youtube.com, a deleted one, or one for another domain, is ignored; only into the session the request was sent with, `same_account`), and the session file is saved (one writer at a time); (2) a thread (`renew.rs`) renews the session as the browser does: GET `RotateCookiesPage?origin=https://www.youtube.com&yt_pid=1` with the cookies, its `init('<number>', m, o, l)` posted to `RotateCookies` as `[m,"<number>",o,l]` (0 or not a number: null; no such number in the page: Gemini-API's placeholder `[000,"-0000000000000000000"]`), with `Origin: https://accounts.youtube.com` and the cookies; the answer's Set-Cookie is kept, and its `)]}'`-prefixed `[["identity.hfcr", seconds]…]` says when to renew next (5 minutes to an hour; 10 minutes when it does not say). By the wall clock, looked at once a minute (the Walkman's sleep stops the monotonic clock): the first renewal of a start ten minutes after the session file last changed, at least half a minute after the start, so a Walkman that was off renews at once; ten minutes after a sign-in. Not while signed out, while YouTube refuses the sign-in, or without a network. A failure (HTTP 401: the session is over or the request changed; 429: too often) waits 5 minutes, doubled each time, an hour at most; it does not by itself offer the sign-in page (the account check and the bot check do). Log: the first renewal of each start and sign-in by the cookies' names (`renew: the sign-in renewed (new __Secure-1PSIDTS, …); next in 10 min`), later ones in debug mode only; every failure. Only one side may renew a session (a copy that falls two renewals behind is signed out, music-assistant's later finding): the pairing page now says to close the private window at once, without signing out in it (a sign-out ends the session everywhere). `netplayd yt-renew` renews once by hand (cookie names only). Tests: `renew_keeps_youtubes_new_values`, `cookies_txt_prefers_youtubes_cookie` (a cookies.txt with both domains: youtube.com's value of a name, as the renewal renews it), `body_from_the_pages_init`, `next_renewal_as_youtube_says_within_bounds`, `first_renewal_and_backing_off`. Not yet seen on the player: the owner must sign in again first.

**Bluetooth receiver: the stand-by picture after a phone leaves (owner's report).** Once a phone had been connected and left, Sony's stand-by picture (`ic_btreceiver_connection_stand_by.png`: the Walkman, three dots and the Bluetooth badge) was drawn squeezed sideways, the dots as upright ovals. While a phone is connected, BtReceiverPanel.qml fits Sony's picture into the upper half (PreserveAspectFit and a fixed height); on the way back it restored the fill mode and bound the height to the implicit height. Qt 5.3 (the player) keeps the implicit width PreserveAspectFit gave the fixed height once the fill mode is back (it reloads nothing; Qt 5.15 reloads the image then, which is why the host test never saw it), and Sony's stand-by picture arrives while the panel still has the image, so it kept a narrower implicit width. Restored, the picture is now its own size (`sourceSize`, both ways), as Sony leaves it. tst_btreceiver: the stand-by picture after a connection is its size, and a stand-in with the implicit size Qt 5.3 leaves behind (an Image's cannot be set) keeps its own (fails on the old code).

**Now Playing: Lyrics (owner: "adding lyrics function for YouTube Music player UI (add Lyrics button between add to favorite and Up Next)").** Now Playing's row has a Lyrics button between Add to favorites and Up next, opening the song's lyrics as YouTube Music has them.
- *What YouTube Music gives.* Its web client (WEB_REMIX, the client netplayd already uses for Home, search and Up next) has the lyrics as a tab of the song's `next` answer: a tab whose browse endpoint is an `MPLYt…` id with page type `MUSIC_PAGE_TYPE_TRACK_LYRICS`, `unselectable` when the song has none. Browsing that id answers a `musicDescriptionShelfRenderer`: the words in `description` (lines split by `\n`) and the source in `footer` ("Source: Musixmatch", in YouTube's language, from `hl`); a song without lyrics answers a `messageRenderer` ("Lyrics not available"). Seen on 2026-12-03 in anonymous answers for one public song, asked from a computer (no account; the answers are kept outside the repo, and the fixtures have their shape with made-up words). This client gives no timing; the timed lines come from YouTube Music's Android client (the next paragraph).
- *netplayd* (`yt.rs`: `lyrics_tab`, `lyrics_from`, `Client::lyrics_page` and `Client::lyrics`; `serve.rs`: the `lyrics ID` command). It asks only for the song playing, and only for YouTube's (a DLNA song or nothing playing answers `none` at once). First `next` for the song (`videoId`, `isAudioOnly`, no playlist: about 20 KB) to get the tab's id, then `browse` of it: since the timed lyrics, with YouTube Music's Android client, signed out (the next paragraph), and with the web client only when that answer has no words. The web client's requests go through `music()` (signed in when signed in, anonymous after a 401 or 403, as Up next), and each request is asked again once after a network change (`net::retry`). It writes `lyrics.json` in the UI folder: `{"id", "v", "st"}`, where `st` is `loading`, `ok` (with `text` and `source`), `none` or `error`. It keeps the last song's answer (one, in memory, with its language), so opening Lyrics again on the same song asks YouTube nothing; an error is not kept. A second ask for the song while it loads joins the request under way. When the song changes meanwhile, the older answer is neither written nor kept, and it does not make its second request once another song was asked for. The words are capped at 32 KB, cut at a line's end.
- *The row.* Add to favorites (212, as before), Lyrics (100) and Up next (132), 8 apart (before: two of 212, 16 apart), 460 of the 480. With the Walkman's fonts at Sony's small size (22 px Light) the longest texts are お気に入り登録済み (198), 接下來播放 (110) and Lyrics (54). The white "In favorites" face now leaves 6 px each side for its text: with 10, お気に入り登録済み was cut to お気に入り登録… (so it was before Lyrics too).
- *LyricsView.qml* (overlay new member `net-lyrics`) slides in over Now Playing from the left as Up next does. Back (`NowPlaying.back()`, after Up next) or a swipe to the left closes it. It has Sony's title bar ("Lyrics"); the song (title — artist) in Sony's small size and grey; the words centred, in Sony's middle size and first colour, on 52 px lines (Sony's own lyrics view uses 78; 52 shows about ten lines); the source under them in Sony's small size and second colour; Sony's scroll indicator and edge glow. All plain text. While there are no words it says, in the middle, Loading…, "No lyrics for this song." or "YouTube Music did not answer." with Try again ("Connect to Wi-Fi to use YouTube Music." when offline). A song change while it is open asks again, and a network change asks again after a failure. NetState's `requestLyrics` sends the command with an id and reads `lyrics.json` with one request object per ask, re-opened on each tick (Qt 5.3 keeps a failed file read for good), and takes only that id's answer. It stops reading at the answer, after 60 s, or when Lyrics closes. Opened again on the same song, Lyrics shows what it has without asking. The strings are in NetText.js (Lyrics is 歌詞, YouTube Music's own tab name, in both languages).
- *Not yet seen on the player:* a signed-in answer (only anonymous ones were seen), Sony's button faces and fonts with three buttons in the row, and the memory used.
- Tests: `cargo test`: `lyrics_tab_of_a_song`, `lyrics_text_and_source` (made-up fixtures `next-lyrics-tab-constructed.json`, `lyrics-constructed.json` and `lyrics-none-constructed.json`), `answered_kept_and_asked_again_only_when_needed` and `a_song_change_while_they_load`. tst_net: `test_77_lyrics_between_favorites_and_up_next` (the row, the command, the words as plain text and the source, Back, and opening again with nothing asked); `test_78_lyrics_none_song_change_and_error` (in Japanese: no lyrics, a song change, no answer and Try again, closing while it loads); and test_63 with the new button.

**Now Playing: time-synced lyrics (owner: "If possible, make the lyrics timed to track", then "Try to implement time-synced lyrics").** When YouTube has a song's lines timed, Lyrics shows the line being sung in white and follows the song, and a tap on a line plays from it.
- *The request.* YouTube Music's Android app gets the lyrics page with each line's time; ytmusicapi's `get_lyrics(timestamps=True)` asks the same way (its `as_mobile()`: `ANDROID_MUSIC` 7.21.50, with its desktop headers). netplayd (`yt.rs`: `Client::lyrics_timed`, `android_lyrics_request`) sends `POST https://music.youtube.com/youtubei/v1/browse?prettyPrint=false` with `{"context": {"client": {"clientName": "ANDROID_MUSIC", "clientVersion": "9.47.52", "androidSdkVersion": 30, "osName": "Android", "osVersion": "11", "userAgent", "hl", "gl"}}, "browseId": "MPLYt…"}`. The headers are `Content-Type: application/json`, `User-Agent: com.google.android.apps.youtube.music/9.47.52 (Linux; U; Android 11) gzip` (the app's form, as yt-dlp writes its Android client's; 9.47.52 is YouTube Music for Android of 2026-11-26, from APKMirror), `X-YouTube-Client-Name: 21`, `X-YouTube-Client-Version: 9.47.52` and `X-Goog-FieldMask`. It is always signed out: no cookie, no `Authorization`, `X-Goog-AuthUser` or visitor id, and no `Origin`, whatever the Walkman's sign-in. That is the owner's condition: lyrics are public, and it adds nothing to the signed-in traffic YouTube has refused sessions over. Nothing else is asked with this client.
- *The answer* is `contents.elementRenderer.newElement.type.componentType.model.timedLyricsModel.lyricsData`: `timedLyricsData`, one entry a line (`lyricLine`; `cueRange` with `startTimeMilliseconds` and `endTimeMilliseconds` as text, and `metadata.id`), and `sourceMessage` ("Source: Musixmatch", or "來源：Musixmatch" with `hl` zh-TW). The whole answer is large: 944 KB for a song of 39 lines, 848 KB of it `frameworkUpdates` (the app's drawing templates), and netplayd's HTTP client asks for no gzip. With the field mask (Google's partial answers, naming the timed lines, the source, and the plain shelf's `description`, `footer` and `messageRenderer`) YouTube sent 5.9 KB, with the same lines and source, in English and in Chinese. Seen on 2026-12-03 with four signed-out requests from a computer for one public song; the last went through netplayd's own code (`live_android_lyrics`, a test that normal runs skip).
- *Reading it* (`read_android_lyrics`, `lyrics_from_android`). The answer is read as it comes into only the parts named (serde passes over the rest without keeping it), at most 2 MB, so an answer whose mask YouTube ignored costs the download but not the memory. It is timed when every line has its start (as ytmusicapi takes it): the lines in order, each on one line, at most 400 lines and 32 KB. When some lines have no start, the words untimed; with no lines, the shelf's words (`musicDescriptionShelfRenderer`, as the web client's), untimed. With neither, a refusal (an HTTP status) or an answer that cannot be read, the log says so and the web client's page is asked (a third request); when YouTube cannot be reached it is an error, as before. So a song costs two requests (`next` and the Android browse), three only when that has no words; nothing is fetched ahead.
- *lyrics.json* has `"lines": [[start ms, "words"], …]` next to `"text"` (the same lines joined, so the untimed view works as before), and they are kept with the rest of the answer.
- *LyricsView.qml.* With lines, each is a text of its own (Sony's middle size, 52 px lines, centred): the line being sung in Sony's L1 (white), the others in L3. L2, the song name's grey, was too close to white to tell the line at a glance (screenshots of both were compared). The position is netplayd's `pos`, taken when a new reading comes and run on with the clock while playing (not while paused or buffering), plus a lead of 200 ms for the reading's age. `pos` is the decoder's position: published every 0.25 s, written to state.json at most every 0.9 s, read by the page every 0.5 s. The line is found by halving the lines, and one timer is set for the next line's start, so nothing runs between lines and nothing loops over them. A reading a little behind the clock (under 0.4 s) does not take the line back; a jump of more than 1.5 s (a seek) does. The words scroll (400 ms) to put the line at 40 % of the area's height, and when the lines arrive, or Lyrics opens mid-song, they are placed on it at once. A finger moving the words (a drag or a flick) stops the following until 4 s after they stop. A tap on a line (a press on Lyrics' own SwipeArea that hardly moves) sends `seek` to the line's start to the hundredth of a second (`NetState.seekExact`: netplayd takes seconds with a fraction, while NetState's `seek` rounds them for the seek bar), playing or paused; the line shows at once, and readings from before the seek are not taken for up to 3 s. Untimed lyrics show as before.
- *Not yet seen on the player:* how the 200 ms lead matches the Walkman's sound, how smoothly the words scroll in Sony's app, YouTube's Android answer for a song with words but no timing (the shelf is read where ytmusicapi reads it), and whether YouTube keeps honouring the field mask.
- Tests: `cargo test`: `timed_lyrics_from_the_android_app` (the made-up `lyrics-android-timed-constructed.json` in the masked shape; the same read from the whole answer's shape; order; a line without a start; the shelf from `lyrics-android-plain-constructed.json`; neither; an answer cut short; the caps), `the_android_lyrics_request` (signed out: no cookie, sign-in, visitor or Origin header; the client, version, User-Agent and mask) and `timed_lines_in_lyrics_json`. tst_net: `test_79_timed_lyrics_follow_the_song` (the highlight, the clock between readings, a reading, paused, the scroll, a flick holding it for 4 s, an intro before the first line) and `test_80_timed_lyrics_tap_to_seek` (the seek to the hundredth, the line at once, a reading from before the seek ignored, paused, a tap above the lines, a song change, opening mid-song).

## Packaging (r41)

**Awake on USB from Sony's USB daemon (2026-12-01, owner: "a system function, in a system daemon,
for both branches").** r27's wake lock `patchman-usb` (held while
`/sys/class/android_usb/android0/state` is `CONFIGURED`) left netplayd's serve loop
(`netplay.conf usb_awake` is no longer read). `native/usbawake.cpp` (`libpm_usbawake.so`, 3364
bytes, member `usb-awake`) is installed as `$ROOT/preload/UsbMgrServiceFw.so`, the hagodaemon
wrapper's per-service preload door, so it loads into Sony's UsbMgrServiceFw (hagoromo22, user
system); only there (it reads `/proc/self/cmdline`) its constructor starts one thread that waits on
a NETLINK_KOBJECT_UEVENT socket for uevents naming android_usb (and at most 30 s), with no
allocation or stdio. `/data/sony-peq/runtime/usb-awake-off` turns it off; like every preload it
needs the wrapper (PEQ on). install.sh refuses an unknown `UsbMgrServiceFw.so`; remove.sh deletes
its own. The same file ships in Nextman Lite, checked on the player there (screen off for a minute,
adb and the wake lock stayed).

**Little logging (final build).** log-policy.sh's `PATCHMAN_DEBUG` is 1 with `/contents/Patchman-debug` or `/contents/Nextman-debug`, 0 otherwise. The launcher (launcher-helpers.json) puts the helpers' logs in `/tmp/patchman-log` (tmpfs: no flash writes, gone at a restart) and removes the data partition's old ones, unless debugging, when they are in `/data/sony-peq/runtime` as before (wifid's, appended across boots, capped at 256 KiB at each start) and exported to `/contents/sony_*.log` at the next start (the export loop also only runs then). netplayd's log is opened for appending; netplayd drops its routine lines when not debugging and keeps the file under 256 KiB (`ftruncate` at the cap). Already bounded: the hook's log (300 lines, tmpfs), libpm_dsee's (20 lines a second, tmpfs; its kept log of fatal checks 256 KiB), the player's stderr capture (off).

**One progress draw at a time.** `fwfb` sets the frame buffer up itself (`FBIOPUT_VSCREENINFO`) before it draws, so two at once lost segments: Remove's five quick steps (about a second in all) left only the bar's two ends filled on the owner's player. `progress` now starts `fwfb` only when the last one has finished (a finished one may linger as a zombie, state Z, in `/proc/PID/stat`); a step that comes while one draws is left to the next, which draws from where the bar is, and 100 waits its turn (at most 2 s), as does the script's end (`pb_wait`). Checked in a Linux container with a 0.3 s stand-in for `fwfb`: Remove's steps draw 10→20 and 20→100, Install's 90 steps 30 draws, no gap.

**Nextman.** The package is `Nextman_NW-ZX300.zip` (target.json `package_name`). The version people see is the build's date and time, YYYY.MM.DD.HHMM, from `ui/info/InfoVersion.js` (target.json `version_source`; the Device information page shows the same file); rNN stays the internal revision (target.json `revision`, the scripts' logs and `version.txt`). Set it before pinning a release:

    sed -i '' "s/^var version = \".*\"/var version = \"$(date +%Y.%m.%d.%H%M)\"/" source/targets/nw-zx300/ui/info/InfoVersion.js

Sony's updater shows "Nextman YYYY.MM.DD.HHMM for NW-ZX300 - Install" / "- Remove" (SWUpdate.xml `Product`, target.json `products`) and, in its disclaimer box, target.json's `disclaimers`: build-zx300.py writes them to the 12 `disclaimer_*.txt` of each folder (UTF-16 with a BOM, CRLF, as upstream's), Traditional Chinese (`zh-Hant`) its own text and every other language the English, in place of upstream's NW-A55 text. manifest.json has `version` (the date) and `revision`. The installed paths (`/system/vendor/patchman`, `sony-peq`) keep their names.

r39 and r40 were installed on the player file by file. r41 ships all of it, pinned like the rest: 23
new members, of them 19 UI files (`net-swipe`, `net-swipe-area`, `net-favorites`, `net-meter`,
`net-loading`, `net-minibar`, `net-nowifi`, `net-shuffle`, `net-repeat`, `net-powermenu`,
`net-img-wifi-large`, `wifi-fivemark`, `dsee-bt-effects`, `dsee-bt-state`, `dsee-bt-unavailable`,
`usbdac-page`, `usbdac-text`, `usbdac-direct`, `usbdac-shared`), `pmlevel` (755), `llusbdac` (4750,
0:100), `llusbdac-ko` and `screen-settings-sed`. The screen table: install.sh writes
`ScreenSettings-settingtop.sed`'s edit into a copy of `/system/vendor/sony/bin/ScreenSettings.json`
only when the table is Sony's (`c090631e…`), keeps Sony's as `.pm-orig`, checks the result
(`2e5d73b2…`) and moves it in; any other table is logged and left alone. remove.sh moves `.pm-orig`
back when both hashes match. `known_player` adds the r41 player (`456deb91…`) and the r40 player as
installed by hand (`e6901787…`), `known_launcher` the r41 launcher (`33ebff4a…`) and the hand-installed
one (`6a5ace3c…`). Space floors: `/contents` 17,569 KiB, contents extraction from 45,212 KiB free,
the `/data` fallback 34,200 KiB.

`tools/pin-zx300.py Patchman_NW-A55.zip --zx500-dsee DIR --cassette-art DIR` regenerates every pin with
`build-zx300.py`'s own code (overlay.json outputs, bundle hash and size; install.sh's member list,
payload pins, `head -c` sizes, probe and space floors; the `known_*` lists, `WRAPPER_SHA` and
`BUILD_ID` in both scripts), then builds into a temporary folder as its gate; `--check` reports
stale pins and changes nothing. A new member's overlay entry and put line are still written by hand.
`tools/check-zx300-members.py` (run by `build-zx300.py` and `test-zx300-preflight.sh`) fails when a
file under `ui/` or `bin/` is no member's source, a new member has no put line or folder, a pin
differs from what it pins, a `known_*` list misses the shipped, the v1.5.1 or the hand-installed
file, or an echo names another revision than `target.json`.

**A failed install keeps PEQ on.** r41 replaces what the guard pins, so a failure after the guard,
shim and profile were put, with the old wrapper put back by `fail()`, would have left PEQ and DSEE
Ultimate off at the next boot. Before the first change install.sh hard-links `$ROOT/boot.sh`,
`libsony_peq.so` and `sony-peq-profile` to `<name>.peq-before` (same file system: no space; put()'s
`mv -f` keeps the old inode under the link) and notes the armed build. `fail()` moves them back when
the daemon is the one it started with and restores `armed`; a successful install drops the links.
If the links cannot be made, the install goes on with a warning. Simulated with the real install.sh
on r40-like players: failures at three points each left the previous backend in place and armed;
the next install succeeded. Left as is: a failure in the final block gives back the old backend but
not the cleared confirmation, so the old backend runs one new trial.

**Smaller.** The installer no longer logs a `grep` error on a fresh install (`native_config()` tests
that the app-config backup exists before reading it).

**One-pass unpack.** Contents mode used to cut each member out of the bundle with its own pass
(`head -c … | tar -xzOf - MEMBER`): 128 decompressions of the whole 16 MB bundle, about three quarters
of an install (the r41 install took about 6½ minutes on the player). Both modes now unpack the bundle
once (`tar -xzf - -C "$TMP/files"`, as the ext4 fallback already did), and the `for member in` list
only checks that every member is there. Tested with the updater's own busybox (from the recovery
ramdisk) on a FAT image mounted as `/contents` is: the same 128 files, exit 0, 1 s instead of 106 s
under QEMU; busybox only moves the members' 1970 dates to 1980, and `put()` sets every owner and mode.
install.sh now reads the bundle three times (checksum, probe, unpack): `pin-zx300.py`,
`build-zx300.py` and the preflight test expect three `head -c` pins.

## Start-up crash loop after Remove (r41)

On 2026-11-30, after the Remove package, Sony's player crashed at start-up (FullLoading) on every
boot and Sony's framework restarted the Walkman about 40 s later. Patchman's r40 and r41 players did
the same. Sony's and Walkman One's system files were byte-identical to the last good boot, so the
trigger was in the player's data. It was recovered by reflashing Walkman One 01.10 and clearing the
player's data stores (`/cache`, `/db/MTPDB.dat`, `/var/log`; the Patchman and Bluetooth state under
`/data`), keeping the music. The root cause was not found.

**Reflashing Walkman One over Walkman One from macOS or Linux.** Walkman One's own installer expects
stock firmware: its UPG is signed with the stock ZX300 key (see [Reproduce](#reproduce)), while the
updater of a Walkman One system takes the Walkman One key. Re-sign the 01.10 image first and compare
every part before using it:

`Data/Device/NW_WM_FW.UPG` is the one step 1 of [Reproduce](#reproduce) unpacks:

```bash
python3 source/tools/nwz-upg.py extract -m nw-zx300 Data/Device/NW_WM_FW.UPG w1-parts
python3 source/tools/nwz-upg.py create -m nw-wm1a -w NW_WM_FW.UPG w1-parts/0.bin w1-parts/1.bin …   # every part, in order
python3 source/tools/nwz-upg.py extract -m nw-wm1a -w NW_WM_FW.UPG w1-check                          # compare with w1-parts
```

Then the adb route of README-ZX300.md: `adb push NW_WM_FW.UPG /contents/NW_WM_FW.UPG`,
`adb shell nvpflag fup 0x70555766`, `adb shell reboot`.

**Notes for such a session.**
- Stock Walkman One suspends with the screen off and drops USB with it (Patchman's netplayd holds a
  wake lock while USB is configured, r27).
- During the crash loop adb comes up twice per boot: briefly at about 13 s (init restarts adbd when the USB configuration changes), then from about 20 s until Sony's framework restarts the Walkman at about 40 s.
- A stable session: make the launcher sleep instead of starting the app (with `/system` remounted
  read-write, a line inserted after the first line of `/system/vendor/sony/bin/sony-album-launch.sh`,
  `[ -f /data/pm-hold-app ] && exec /system/xbin/busybox sleep 2147483647`, then
  `touch /data/pm-hold-app`), and move the clock back in that boot, so Sony's framework never times
  the app out.

## Reproduce

Requires Python 3 with `cryptography`, and `bsdtar` (`/usr/bin/tar` on macOS;
`bsdtar` from libarchive on Linux). No root, mount or device access.

1. Unpack the Walkman One installer. It is a RAR self-extractor; the archive
   starts after the PE stub (offset 382464 in the 01.10 file):

   ```bash
   tail -c +382465 "Walkman_One_ZX300_(01.10).exe" | tar -xf - Data/Device/NW_WM_FW.UPG
   ```

2. Decrypt the system image (part 7). The stock ZX300 key applies because this
   UPG installs over stock firmware. `-z` undoes `fwpup -z` chunked zlib:

   ```bash
   python3 source/tools/nwz-upg.py extract -m nw-zx300 -z 7 Data/Device/NW_WM_FW.UPG parts --only 7
   ```

   `parts/7.bin` must have MD5 `6bcfd8361a4cfb0f576e55fc85ff45c0`. The UPG's
   own `md5.txt` (part 1) lists it.

3. Read files from the ext4 image:

   ```bash
   python3 source/tools/ext4-read.py parts/7.bin get /etc/.mod/HgrmMediaPlayerApp_n HgrmMediaPlayerApp_n
   ```

4. Take DSEE Ultimate's engine and model from your own NW-ZX500 firmware (V4.06.00) and its
   48-character key (r36; never kept in the repository):

   ```bash
   python3 source/tools/zx500-dsee.py NW-ZX500_0000_V4_06_00_NW_WM_FW.UPG KEY_FILE zx500-dsee
   ```

5. Write the cassette screen's tapes and reels from your own copy of Wampy (r45; its Windows
   installer or its `cassette.tar.gz`; Wampy's art, never kept in the repository; needs Pillow):

   ```bash
   python3 source/tools/cassette-art.py wampy.2026-06-16.v1.14.6.exe cassette
   ```

6. Run the guard tests with the real player, and build the package from the official A55 release:

   ```bash
   ZX500_DSEE=zx500-dsee CASSETTE_ART=cassette sh source/tests/test-zx300-preflight.sh HgrmMediaPlayerApp_n
   ```

   ```bash
   python3 source/tools/build-zx300.py Patchman_NW-A55.zip out --zx500-dsee zx500-dsee --cassette-art cassette --zx300-player HgrmMediaPlayerApp_n
   ```

The build is deterministic. From the v1.5.1 release ZIP
(`67349be8…19938`) and the NW-ZX500 V4.06.00 files it produced the r38 `Patchman_NW-ZX300.zip`
with SHA-256 `a5e60120174b8073312d3e597a2782ff50523de3871269f347569c021bbe7923` (the build installed on
the player had the same UPGs and an older README: `b2d7c87d…5226269a`). The r41 zip's hash is not
recorded here: README-ZX300.md ships in it, so every README change changes it. The bundle inside it
is pinned in install.sh and overlay.json.

The prebuilt binaries in `targets/nw-zx300/bin/` are inputs to this build; their scripts are listed
under [Cortex-A7 builds](#cortex-a7-builds-r41). After changing anything under `ui/`, `bin/` or
`patches/` (a rebuilt PEQ backend binary: run `make-patches.py` first), regenerate the pins and
check them:

```bash
python3 source/tools/pin-zx300.py Patchman_NW-A55.zip --zx500-dsee zx500-dsee --cassette-art cassette
python3 source/tools/check-zx300-members.py --zx500-dsee zx500-dsee --cassette-art cassette
```

## Not covered

- Builds up to r3 are installed and running on one ZX300 with Wampy, and the
  r3 search bar works there (Sony's keyboard, an Albums search). The r2 top bar
  was checked by hash and with a pixel mockup only. r5 is installed and in use
  on the player (search through the helper, the receiver panel with a phone),
  and so are r6 to r9 (the Sony-style receiver panel, the cropped picture and
  the v1.5 battery icon seen there), and so is r10. r11's Zhuyin keyboard,
  seeking, high-gain mark and BALANCED change were tested in Qt 5.15. Qt 5.3 may differ
  from Qt 5.15 in details (for example, `dataChanged` row numbers may not reach
  QML, in which case only a model reset refreshes cached search text).
- The 13-case filesystem installer suite from the original build environment
  (`tests/reference/test-full-installer.py`) depends on private fixtures and
  was not run. `tests/test-zx300-preflight.sh` covers only the ZX300 additions.
- PEQ on the 4.4 mm balanced output and Bluetooth are untested. USB DAC (r40): see
  [USB DAC through llusbdac](#usb-dac-through-llusbdac-r40); a USB bus suspend by the host was not
  exercised, and Windows was not tried.
- r37 is installed and checked on the player (its three fixes). Before it, r36 was installed and in use: DSEE Ultimate heard, its screens and the
  Traditional Chinese text seen (Qt 5.3 finds the language through Sony's translator). Japanese
  and English on the player, and DSEE Ultimate over Bluetooth or USB output, were not checked.
  On a song the engine chose its 156-sample path (the 6,420-sample path with both networks is
  what it took for a 320 kbps lossy source in emulation); the shim sends mode 3 in both cases.
- `SOURCE-MAP.json` and `SHA256SUMS.txt` list `source/.gitignore`, which is
  missing from the repository, so `tools/check-source.py` fails on `main` before
  and after this port. With that one entry skipped, it passes.
- r41 on the player (2026-11-30): the final r41 package was installed clean on a freshly reflashed
  Walkman One 01.10 (WM1Z tuning, stock icons): installer SUCCESS, Patchman's player, btrx, wifid
  and netplayd running, Wi-Fi associated with the Cortex-A7 `wpa_supplicant` and got a DHCP address.
  Not yet checked there for r41: the PEQ playback trial (it needs a cable-free start), the touch and
  scrolling measurements (pmswipe, as for r40), the fixed-step comparison, YouTube Music and DLNA
  playback with the relinked netplayd, and the USB DAC through llusbdac. The Qt changes of
  [Touch and scrolling](#touch-and-scrolling-r41) were tested in Qt 5.15 only.
- Open: while testing r40 on the player (2026-11-30), one tap (injected by pmswipe) on the Library
  catcher started Sony's SensMe Channels. Sony's app log shows, after the tap's slide back to Home
  (`[MusicPlayerDigitalLevelMeter]->[MusicPlayerTop]`), `[selectedIcon]`, then `kSounderMusic`
  stopped and `kSounderSensMe` activated and playing: a Home icon was selected (Sony's grid selects
  with the `index` saved at its own last press, 0x5f7d91). How the grid got a press and release, or
  a stale index, from a tap on the navigation bar's catcher was not found. Candidates: the release
  reaching the grid after the catcher was hidden inside its own click handler (Qt 5.3's touch to
  mouse delivery), an artefact of injection (pmswipe skips the driver's first-report drop), or a
  stale `loc.index`. A reproduction needs the audio made inaudible.
- Latent, documented, not fixed: NetHome's `sonyControls()` looks for an item with
  `playButtonClicked()` and a `playState` property, but Sony's BasicPlayerControls (0x5ec469) keeps
  `playState` in its `properties` map (and in an inner object), so it never matches and NetHome's
  own press of Sony's play button when the network player wants the output never happens.
