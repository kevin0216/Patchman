# Patchman v1.5.1 source snapshot

Source code and source-level UI edits for **Patchman v1.5.1-stable on Sony NW-A55**.
This folder is for review and development. To install Patchman, use the firmware
ZIP from Releases and the main repository README. Do not copy this source folder
to the Walkman.

## Changes included in v1.5.1

- Sorting Options and the native newest/oldest/A–Z/Z–A album-order code.
- The shared top bar, battery percentage, charging/Full display and speaker icon.
- Now Playing and mini-player spacing, title size and transport image changes.
- Original Sony full/mini title scrolling, restoring the native pause and restart behavior.
- Half-ring battery indicator: white percentage, white remaining arc, dim used arc, charging and FULL labels.
- Flat shuffle/repeat controls and the new Go to icon.
- Current Install and Remove scripts and release component hashes. The public v1.5.1 ZIP has no ReturnTo installer. A legacy return script is retained only for historical reference.
- Source patches that reproduce the exact released v1.5.1 player from the supported
  original Walkman One player supplied by the user.

The v1.1 PEQ source remains unchanged. Reverse Stereo, the abandoned security
experiment and the abandoned Artist-mode navigation extension are not included.

## Included

- Rust PEQ profile reader and file-based UI helper.
- Cinder-derived C audio shim, DSP headers and service wrapper.
- Exact released external QML/JavaScript components in `src/ui/` and runtime
  scripts in `src/runtime/`.
- Embedded custom controls in `src/ui/controls/`. These are already applied by
  the player patch tool; they are also exposed separately for review.
- The Go to PNG as a text/base64 asset in `src/ui/icons/GoToIcon.json`.
- Native album sorting and read-only metadata/photo cache-builder sources.
- Source-level Sony QML patches and external-layout patches in `patches/`.
- Portable validation tools, tests, release hashes, credits and source provenance.
- Original workspace maintenance scripts in `maintenance/` and fixture-dependent
  tests in `tests/reference/`, clearly separated from the portable tools.

## Check the snapshot

From the repository root:

```sh
python3 source/tools/check-source.py
```

With Linux/Ubuntu/WSL, a C compiler, SQLite development headers and Rust:

```sh
bash source/tools/check-host.sh
```

These checks do not access a device. They do not perform a firmware update.

## Reconstruct the player and check UI

Supply your own compatible original Walkman One player:

```sh
python3 source/tools/apply-player-patches.py /path/to/original/HgrmMediaPlayerApp /path/to/local-build
```

The tool checks the input, every source edit and the complete output hash before
writing. It never flashes a device. The result must match the player hash in
`release-manifest.json` exactly; it includes the v1.5.1 Unit Information label.

Optional host Qt checks, using Qt 5 Quick/QML/Gui/Core development packages:

```sh
bash source/tools/check-ui.sh /path/to/original/HgrmMediaPlayerApp
```

The fixture uses the reconstructed player. Unchanged native firmware widgets are
stubbed where necessary. Host tests do not prove that a different device works.

## NW-ZX300 port

Walkman One for ZX300 ships the same player, audio daemon, boot script and media
client as the supported NW-A55 setup. The ZX300 package therefore reuses the
released payloads, changes the on-device scripts and package names, and applies
a small hash-checked top-bar overlay:

- `targets/nw-zx300/`: ZX300 Install/Remove scripts, `target.json` (pinned upstream ZIP, bases, device evidence), `overlay.json` with `patches/` and `ui/` (r2 top bar: Sony volume bar restored, BALANCED badge and format text on two rows, native-size play/pause icon, more room between battery ring and percentage; r3: search bar on Album/Artist/All Songs/Folders, filtered battery percentage; r4: Bluetooth receiver Now Playing; r5: search through Sony's media store), `native/` (the SDK-free helpers: `btrx`, the Bluetooth receiver bridge, and `listsearch`, the list search helper, on the shared base `pstapp.h`, with `build.sh`; `bin/` holds the built helpers), and `make-patches.py`, which regenerates the patches from your player.
- `tools/build-zx300.py`: builds `Patchman_NW-ZX300.zip` from the official `Patchman_NW-A55.zip`, verifying everything first.
- `tools/pin-zx300.py` (r41): regenerates every hash pin in `overlay.json`, `install.sh` and `remove.sh` after a change under `ui/`, `bin/` or `patches/`; `tools/check-zx300-members.py` (r41, run by the build and the preflight test) fails when a file under `ui/` or `bin/` does not ship or a pin is stale.
- Cortex-A7 builds (r41): every program and library Patchman builds (not the kernel modules) targets the ZX300's Cortex-A7. `targets/nw-zx300/native/build-glibc-shims.sh` (PEQ shim, album-year shim), `build-upstream-rust.sh` (profile reader, UI helper), `build-musl-tools.sh` (audio-daemon wrapper, album-year builder, qjs, wifid), `build-musl-a7-rust.sh` (the Rust binaries' musl), `build.sh` (the SDK-free helpers), `../wifi-zx300/build-musl-a7.sh` (the Cortex-A7 musl the GCC-built tools link) and `../wifi-zx300/build.sh` (the Wi-Fi tools), `../netplay-zx300/build.sh` (netplayd). Each was compared with the build it replaces under ARM emulation; the harnesses in the repository are `targets/nw-zx300/tests/glibc-shims/`, `tests/upstream-rust/` and `tests/zx300-musl-tools/`, and `../wifi-zx300/tests/musl-a7/` tests the Cortex-A7 musl itself.
- `tools/zx300-frames.py` (r41): reads the CSV of `targets/nw-zx300/native/pmswipe.cpp`, the on-device scrolling harness (a test tool, never shipped).
- `tools/nwz-upg.py` and `tools/ext4-read.py`: read/write Walkman One UPGs and read firmware images without a device, on macOS or Linux.
- `tests/test-zx300-preflight.sh`: host test of the ZX300 guard logic and overlay pins; with Qt 5 it also runs `tests/zx300-qml/` (search and its helper protocol, battery filter, Bluetooth receiver panel, patched list screens).

See [ZX300 port notes](docs/ZX300-PORT.md) for evidence and reproduction steps.

## Build limit

**This is a source snapshot, not yet a complete one-command firmware build.**
The exact historical C source for the released B6 `goto-target` metadata helper
was not retained separately. The later abandoned Artist-mode source is excluded.
The released helper's hash is recorded. Other firmware libraries, the original
Sony executables, artwork and toolchains must be supplied separately.

The `outputs/Patchman-v1.5.1/build.sh` command in the main release README
belongs to the original workspace. It is not a build command supplied by this
source checkout. See [build notes](docs/BUILD.md) and [provenance](SOURCE-MAP.json).
Do not claim every compiled binary can be rebuilt from this snapshot alone.

## Excluded files

No Sony/MrWalkman firmware executable, Windows installer executable, Sony library,
Wampy artwork, toolchain, personal EQ profile, device log or music database is
included. Sony UI changes are distributed as edits against a user-supplied image.

## License and attribution

This snapshot has mixed ownership. It is not a blanket MIT or GPL relicensing.
Cinder-derived files keep the **PolyForm Noncommercial License 1.0.0** and required
notice. See [third-party notices](THIRD_PARTY_NOTICES.md) and `LICENSES/`.
This source export does not grant rights to Sony firmware or Wampy artwork.

The no-op `patches/qml/61f1db.json` is retained for compatibility with older source uploads. It is not part of the active patch list: the original Sony marquee is restored.
