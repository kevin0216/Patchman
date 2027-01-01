<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/nextman-dark.svg">
    <img src="docs/logo/nextman.svg" alt="Nextman" width="340">
  </picture>
</h1>

<p align="center"><a href="README.md">繁體中文</a> ｜ <b>English</b></p>
<div align="center">

***The next-generation Walkman, redefined***<br/>
***Bringing every feature we can think of, while staying true to Sony's style***

</div>

**Nextman is a feature add-on for the Sony Walkman.** It is a fork of
[Patchman v1.5.1](https://github.com/farukuruc/Patchman) and runs on MrWalkman's **Walkman One** custom
firmware. It keeps Sony's own interface and controls, and adds Wi-Fi, YouTube Music and DLNA playback,
DSEE Ultimate, Zhuyin input, list search and more.

> Nextman is a community project. It is not an official release by Sony, MrWalkman or Patchman's author.
> Before installing, back up your music and the `CFW` folder from the internal storage.

## Supported models

| Model | Status |
| --- | --- |
| **NW-ZX300 / NW-ZX300A** (Walkman One for ZX300 01.10) | ✅ **Full support**: every feature has been installed and checked on a real player |
| **NW-A35 / NW-A45 / NW-A55** (Walkman One 3.02) | ⚠️ **Partial support**: has Patchman v1.5.1's features; Nextman's additions have had little testing on these players |
| **NW-WM1A / NW-WM1Z** | ⏳ **Not supported yet**: no player available for testing |

## Nextman and Nextman Lite

There are two separate packages for the NW-ZX300 / ZX300A. Install one of them:

| | **Nextman** | **Nextman Lite** |
| --- | :---: | :---: |
| Package | `Nextman_NW-ZX300.zip` | `NextmanLite_NW-ZX300.zip` |
| Made for | Every feature | Music on the Walkman only, with performance and battery first |
| Wi-Fi, YouTube Music, DLNA, timed lyrics | ✅ | – |
| DSEE Ultimate and Sony's DSEE HX | ✅ | – (DSEE HX is turned off too) |
| Bluetooth, NFC and the card emulator | ✅ | – (Bluetooth and NFC are switched off at start) |
| A tape for each format, HOLD button choices | ✅ | – |
| Zhuyin keyboard | Several syllables in a row | One syllable at a time |
| Patchman's own features, list search, USB DAC Direct mode | ✅ | ✅ |
| Base system (kernel settings, sleep and memory handling, helpers that start again) | ✅ | ✅ |

From now on Nextman Lite **only takes changes to the base system**, not Nextman's new features. You can
install it straight over Nextman. That removes what Lite does not have, including your saved Wi-Fi networks
and YouTube sign-in, and keeps your music, downloaded songs and cards. To go back to Nextman, remove Lite
first. See [Nextman Lite's manual](https://github.com/kevin0216/Patchman/blob/nextman-lite/README-ZX300.md); its source is on the
[`nextman-lite` branch](https://github.com/kevin0216/Patchman/tree/nextman-lite).

## Screenshots

The screenshots show the Traditional Chinese interface. Nextman's own pages are also available in English
and Japanese.

| Home | Continuous Zhuyin typing | Choosing keyboards |
| :---: | :---: | :---: |
| ![Home: YouTube Music, DLNA and the card emulator](docs/screenshots/home.png) | ![Zhuyin keyboard](docs/screenshots/zhuyin.png) | ![Text input: English, Japanese, Zhuyin](docs/screenshots/keyboards.png) |
| **Sound settings** | **Wi-Fi** | **USB DAC Direct mode** |
| ![DSEE Ultimate and Bluetooth sound effects](docs/screenshots/settings-sound.png) | ![Wi-Fi settings page](docs/screenshots/wifi.png) | ![Low-latency Direct mode for USB DAC](docs/screenshots/usbdac.png) |

### YouTube Music

| Home | Search results | Album |
| :---: | :---: | :---: |
| ![YouTube Music home: search, recently played, favourites and downloads](docs/screenshots/ytm-home.png) | ![YouTube Music search results](docs/screenshots/ytm-search.png) | ![Album page, with a button to download the whole album](docs/screenshots/ytm-album.png) |
| **Now Playing** | **Up next** | **Without Wi-Fi** |
| ![Now Playing: AAC 256 kbps with DSEE Ultimate](docs/screenshots/ytm-playing.png) | ![The play queue and Autoplay](docs/screenshots/ytm-queue.png) | ![Downloads still play without Wi-Fi](docs/screenshots/ytm-offline.png) |

### Status bar

DSEE logo, audio format, NFC, Wi-Fi, Sony's own volume icon and battery percentage:

![Status bar](docs/screenshots/statusbar.png)

## What Nextman adds

These are the features Nextman adds on top of Patchman v1.5.1. Patchman's own features, such as album
information, Parametric EQ, sorting options, the cassette screen, Audio Path and Go to Album / Album
Artist, are all kept. See [README-Patchman.md](README-Patchman.md).

### Network and playback

- **Wi-Fi**: a Wi-Fi page in Sony's settings, where you can search for, join and remove networks. Works on
  5 GHz and alongside Bluetooth. Once connected, the clock is set over the network (a wrong clock makes
  every HTTPS connection fail).
- **YouTube Music**: a new tile on Home. Sign in from your phone or computer, then browse the home page,
  search, recently played, your library, playlists and the play queue, and **download songs for offline
  listening**.
- **DLNA receiver**: lets a phone or computer send music to the Walkman.
- Network playback also goes through **Sony's sound processing** (DSEE HX, equalizer and so on), and works
  with the side buttons and with the screen off.
- **Timed lyrics**: a new "Look up lyrics" item in the options of Sony's player gets timed lyrics from
  YouTube Music and saves them as an `.lrc` file with the same name as the song.

### Sound

- **DSEE Ultimate™**: the AI upscaling of the NW-ZX500, ported to the ZX300. It can be turned on or off in
  the settings, and does not apply to high-resolution sources.
- **Bluetooth sound effects**: the equalizer, Vinyl Processor and Dynamic Normalizer also work over
  Bluetooth.
- **USB DAC Direct mode**: low latency. The computer's audio goes straight to the DAC, without Sony's sound
  processing.

### Input and search

- **List search**: a search bar above the music lists. It uses Sony's own library search and shows the
  results as Sony's own lists.
- **Zhuyin keyboard**: the standard Taiwanese (Dachen) layout, with tones to narrow the results. You can
  **type several syllables in a row** (for example ㄊㄧㄢㄑㄧ → 天氣, ㄊㄧㄢㄑㄧㄏㄣㄏㄠ → 天氣很好), and
  tones are optional. Phrases come from McBopomofo, single characters from Sony's built-in dictionary.
- **Keyboard switching**: the globe key switches between Zhuyin, English and Japanese. Choose which
  keyboards to use under "Text Input".

### Interface

- **Traditional Chinese and Japanese**: Nextman's own pages follow Sony's language setting.
- **Status bar**: battery percentage, DSEE logo, Wi-Fi icon and Sony's own volume and high-gain icons. It
  follows the source played last.
- **Home icon colours** follow Walkman One's colour setting.
- Sony's glow at the edges of lists, Sony-style transitions, and Sony's look for Parametric EQ and the
  sorting options.
- **HOLD button lock**: choose whether HOLD locks everything, only the volume buttons or only the playback
  buttons.

### Other

- **Bluetooth receiver**: while the Walkman is a Bluetooth receiver, it shows the song, artist, album and
  playback position from your phone, and can control play/pause, previous, next and the phone's volume.
- **Card emulator**: lets the Walkman act as your own FeliCa Lite-S card over NFC.
- **System tuning**: kernel settings for the ZX300 (such as the storage scheduler), builds optimised for
  the Cortex-A7, and lower memory use and standby power.

## Installation

You need an NW-ZX300 or ZX300A with **Walkman One for ZX300 01.10** (in normal player mode, `NP=0`), and a
Windows computer, or a macOS or Linux computer with `adb`.

1. Back up `PEQ`, `ARTIST-PHOTOS`, `CFW` and anything else important from the internal storage.
2. Extract **everything** in `Nextman_NW-ZX300.zip` (or `NextmanLite_NW-ZX300.zip`) to a new folder.
3. **Windows**: connect the Walkman by USB (Mass Storage) and run `Install/FirmwareUpdateTool.exe`.
   The tool may show the Walkman as an NW-WM1A or NW-WM1Z. This is normal.

   **macOS / Linux**: set `ADB=1` in `CFW/settings.txt` and restart. Turn USB Mass Storage off, connect the
   Walkman and run:

   ```bash
   sh nextman.sh install
   ```

4. When the update has finished, unplug USB, turn the Walkman fully off and on again, and play a PCM/FLAC
   song on wired headphones **before** the next restart (this completes a one-time equalizer check).
5. Check the version under "Unit Information", and read `Patchman-install.log` on the internal storage.

**To remove Nextman**, run `Remove/FirmwareUpdateTool.exe` from the same ZIP, or `sh nextman.sh uninstall`.
Your music, equalizer profiles, Walkman One and Wampy are all kept.

For the full manual, with troubleshooting and the details of each feature, see
[README-ZX300.md](README-ZX300.md) (also included in the package).

## Building it yourself

Building needs the Walkman One for ZX300 firmware file and the original Patchman v1.5.1 package. For the
steps, see [Build the package yourself](README-ZX300.md#build-the-package-yourself) in README-ZX300.md.
Sony's firmware, programs and interface files are not in this repository. The build takes them from your
own firmware and patches them in place.

## Credits

- **[Patchman](https://github.com/farukuruc/Patchman)**'s author: the base of Nextman.
- **MrWalkman**: the Walkman One custom firmware, which Nextman needs.
- **Sony**: the Walkman hardware and its own software.
- **Wampy**: research on Walkman One. Nextman is compatible with Wampy.
- **Cinder**: research and tools for the parametric equalizer and the firmware.
- **Rockbox nwztools**: the UPG firmware format.
- **McBopomofo**: the Zhuyin phrase data. **Unicode Unihan**: the Zhuyin tone data.
- For the other open-source components, see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Licence

Nextman's own code is licensed under the **GNU GPL, version 3 or (at your option) any later version**. The
full text is in [LICENSE](LICENSE). These parts keep their own licences: the Wi-Fi kernel modules,
`llusbdac.ko` and `dhcp.sh` are under GPL-2.0, and Patchman's original files belong to their author
(upstream Patchman has not set a licence).

The third-party components Nextman uses, and their licences (PolyForm Noncommercial, GPL, LGPL, MPL, MIT,
BSD, ISC, Apache 2.0, Unicode and others), are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

Some of the code comes from Cinder and is under PolyForm Noncommercial 1.0.0. It **may not be used for
commercial purposes**.

### Sony's files

This repository does not contain Sony's firmware, programs or interface files, but the **release package**
contains these files from Sony:

| File | What it is | Where it comes from |
| --- | --- | --- |
| `FirmwareUpdateTool.exe`, `WmFwUpdater.dll` | Windows firmware updater | Patchman v1.5.1 package |
| `HgrmMediaPlayerApp` | The Walkman's player, with its interface modified by Patchman and Nextman | Walkman One firmware |
| `hagodaemon`, `bootswitcher.sh` | Audio daemon and boot script | Walkman One firmware |
| `audio.primary.icx1295.so`, `DseeAi.bin` | DSEE Ultimate engine and AI model | NW-ZX500 firmware |
| `tape*.png`, `reels*.png` | Tape and reel pictures for the cassette screen | NW-A100 firmware, extracted by Wampy |

Nextman Lite's package has no `audio.primary.icx1295.so` or `DseeAi.bin`, and only one set of cassette pictures.

**These files are copyrighted by Sony, all rights reserved.** Sony has not released them under an open
licence, so neither Nextman's GPL-3.0 nor any other licence above applies to them, and Nextman cannot give
you the right to use, modify or redistribute them. For Sony's terms, see
[Notes on the software](https://helpguide.sony.net/dmp/nwzx300/v1/en/contents/TP0001449066.html) and the
"Important Information" supplied with the Walkman. For the full list, see
[section 7 of THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md#7-not-covered-sony-walkman-one-microsoft-patchman).

### Trademarks

Walkman, DSEE, DSEE HX, DSEE Ultimate and FeliCa are trademarks or registered trademarks of Sony.
YouTube and YouTube Music are trademarks of Google LLC. Other names belong to their respective owners and are
used here only to describe compatibility and features.
