# wifi-zx300

Wi-Fi for the Sony NW-ZX300 (Walkman One for ZX300 01.10, with or without Patchman). The ZX300's
MT8590 has a Wi-Fi radio and the system image ships its firmware (`/etc/firmware/WIFI_RAM_CODE_8590`),
but Sony built the kernel without the driver and without `cfg80211`. This folder builds the missing
pieces from **Sony's own GPL source release for the NW-ZX300**, following
[Cinder's `wifi/`](../../Cinder/wifi) for the NW-A50 series (same SoC, same kernel version).

Status, 2026-11-28: tested over ADB from `/tmp` on one NW-ZX300. It scans, joins a WPA2 network,
gets an address over DHCP and reaches the internet. Nothing here is installed on the player, and
nothing in `source/targets/nw-zx300/` uses it yet. Results and open points:
[FINDINGS.md](FINDINGS.md).

GPL-2.0 ([LICENSE](LICENSE)), the licence of the kernel source it comes from; kept apart from
Patchman's own files for that reason. Third-party licences of what it builds: [NOTICE](NOTICE).

## What it builds

| File | From | What it does |
|---|---|---|
| `compat.ko`, `cfg80211.ko` | `backports-3.17.1-1/` in Sony's ZX300 kernel tree | the wireless core the kernel lacks |
| `mtk_wmt_wifi_soc.ko` | `drivers/misc/mediatek/conn_soc/common/linux/pub/wmt_chrdev_wifi.c`, same tree | `/dev/wmtWifi`: powers the Wi-Fi function through Sony's WMT driver |
| `wlan_mt.ko` | MediaTek's `mt_soc` CONSYS driver in the same backports tree, with [patches/](patches) | the driver; makes `wlan0` |
| `wpa_supplicant`, `wpa_cli` | wpa_supplicant 2.12 + OpenSSL 3.5.9 + libnl-tiny, static (musl) | joins open, WPA2 and WPA2-enterprise networks; built with SAE and OWE, which this driver cannot use ([FINDINGS.md](FINDINGS.md), WPA3), and without 802.11r, 802.11v and bgscan, which it cannot use either (FINDINGS.md, Roaming: Patchman's wifid roams instead) |
| `iw` | iw 5.19 + libnl 3.7, static | link status, power save |
| `wifiscan` | [tools/wifiscan.c](tools/wifiscan.c) (from Cinder) | a scan with no libraries, for bring-up |

The patches are Cinder's, unchanged; all three apply cleanly to the ZX300 tree:

1. `0001` — the driver on Sony's kernel: no wireless extensions in the kernel, so the driver's few
   wext calls go to a no-op stub; its WMT assert call gets the chip-type argument the kernel's WMT
   API takes.
2. `0002` — a `mac=` module parameter, so the player keeps one address instead of a new random
   one every power-on (the driver has no calibration file).
3. `0003` — no build date in the module, so builds are byte-for-byte reproducible.

## Build

```sh
./build.sh            # modules and userland
./build.sh modules    # just the four modules
./build.sh userland   # just the programs
```

Needs Docker (Docker Desktop on a Mac is fine, Apple silicon included: the build runs in an amd64
container). The first run downloads about 530 MB, every file pinned by SHA-256, into
`$ZX300_WIFI_WORK/dl` (default `/Volumes/Data/patchman-zx300-work/wifi`):

| Download | Size | From |
|---|---|---|
| Sony NW-ZX300 `linux-kernel-3.10.26.tar.gz` | 159.5 MB | prodgpl.blob.core.windows.net, linked from [oss.sony.net](https://oss.sony.net/Products/Linux/Audio/NW-ZX300.html) |
| GCC 4.9.3 ARM cross compiler, 6 Ubuntu 16.04 packages | 11.5 MB | archive.ubuntu.com |
| musl ARM cross compiler | 102 MB | musl.cc |
| OpenSSL, wpa_supplicant, libnl, libnl-tiny, iw sources | 60 MB | their own sites (the versions and hashes Cinder uses) |
| Ubuntu 22.04 base image (pinned by digest) and apt build tools | ~230 MB | Docker Hub, archive.ubuntu.com |

The programs are compiled for the ZX300's Cortex-A7 (`-O2 -mcpu=cortex-a7 -mfpu=neon-vfpv4
-mfloat-abi=hard -mthumb`) and linked against musl rebuilt with the same flags by
[build-musl-a7.sh](build-musl-a7.sh) (r41; `build.sh userland` runs it first; it also needs the musl
snapshot it pins, from git.musl-libc.org). [tests/musl-a7/test-musl-a7.sh](tests/musl-a7/test-musl-a7.sh)
compares a libc test linked old and new under qemu.

Outputs go to `$ZX300_WIFI_WORK/out`, with `SHA256SUMS-modules.txt` and `SHA256SUMS-userland.txt`.
The kernel tree is unpacked in the Docker volume `patchman-zx300-wifi-work`, not on the Mac's disk,
because it has file names that differ only in case.

Two runs of `./build.sh modules` gave byte-identical modules:

```
760bc06fedf4ee96e733ac15b3726ff7584b97a16c57c5987c6832cfb489925a  compat.ko
59d2aabcc03df154d62ca010f41c729b2ff171486f716c3b13f9bf1bc38ff221  cfg80211.ko
924c5432bb5dfe583e74168117a08aab62e35f2c9e398d1397dedc374993f253  mtk_wmt_wifi_soc.ko
105daedc705a14dbdf565fc036699d9076d5ef1eebca6f0532f95af3fa90087e  wlan_mt.ko
```

The apt packages in the build image are not pinned (only the base image is), so a much later
rebuild may get newer binutils; the compiler, the kernel and every source are pinned.

### Why the modules are safe to load

- **Same configuration as the running kernel.** The tree is configured from the ZX300's own
  `/proc/config.gz` ([device/zx300-proc-config.txt](device/zx300-proc-config.txt), read over ADB),
  and `container/modules.sh` stops unless every option the tree knows matches the player exactly.
  20 of the player's options have no Kconfig entry in Sony's release (drivers left out of it); only
  two of those are on, both for the NFC chip (`NFC_CXD22XX`). Sony's own `BBDMP3_linux_debug_defconfig`
  differs from the shipped kernel in one option, `CONFIG_MMC_FFU`.
- **vermagic** `3.10.26 SMP preempt mod_unload ARMv7`, checked on every module.
- **Every imported symbol exists.** [tools/check-symbols.sh](tools/check-symbols.sh) compares what
  each module imports with the player's exported symbols plus the modules loaded before it.
- **The WMT calls match.** The ZX300 builds WMT as modules (`CONFIG_MTK_COMBO=m`), which selects
  MediaTek's "abstract" WMT API: `mtk_wmt_detect.ko` exports `mtk_wcn_wmt_func_on/off`,
  `msgcb_reg/unreg` and `assert` with an extra chip-type argument. The disassembled modules pass
  `CHIP_TYPE_SOC` (0) at every call site.

## On the player (test over ADB, nothing installed)

As root over ADB, with the outputs and `device/*.sh` in `/tmp/wifi`:

```sh
tools/push-network.sh        # on the computer: asks for the network name and password,
                             # writes /tmp/wifi/wpa.conf on the player (derived key only)
adb shell sh /tmp/wifi/wifi-up.sh      # load modules, power on, join, DHCP
adb shell sh /tmp/wifi/wifi-down.sh    # leave, power off (modules stay loaded)
```

[device/wifi-up.sh](device/wifi-up.sh), [wifi-down.sh](device/wifi-down.sh) and
[dhcp.sh](device/dhcp.sh) are Cinder's, with busybox found where the ZX300 keeps it (`/xbin`) and
the state directory renamed `/tmp/zx300-wifi`. The ZX300 already has `/etc/resolv.conf ->
/tmp/resolv.conf`, which `dhcp.sh` writes.

`/tmp` on the ZX300 is a 32 MB tmpfs; the whole set takes 7.9 MB. A restart clears it and unloads
the modules.
