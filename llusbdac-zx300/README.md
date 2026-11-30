# llusbdac-zx300

[llusbdac](https://github.com/zhangboyang/llusbdac) (Zhang Boyang, GPL-2.0), the low-latency USB
DAC for the NW-ZX300, adopted for the Patchman NW-ZX300 port as the Walkman's own USB DAC mode:
there is no llusbdac screen and no key sequence. The user opens Sony's USB DAC (Sony's tile and
screen) and the computer gets llusbdac's path: USB Audio Class 2.0, 44.1–384 kHz, 16/24/32 bit
PCM, written by the kernel straight to the DAC (`/dev/snd/pcmC0D0p`), about 4 ms in flight on the
Walkman, sound as with Direct Source (no Sony effects, no DSD). The computer calls the device
**Walkman ZX300 Series**.

Patchman adds a **Direct** switch to Sony's USB DAC screen, Sony's own switch as on its sound
settings pages. On (the default): llusbdac. Off: Sony's own USB DAC, which plays the stream
through Sony's sound service (DSEE HX / DSEE Ultimate, EQ and the other effects) with Sony's
buffering, about 0.2 s more delay. The switch applies at once.

Based on llusbdac v3.0 at commit `eeb31d53310c9cbf159f84a18de493cd2c31fcfc` (2025-01-18).
GPL-2.0 ([LICENSE](LICENSE)), the licence of llusbdac and of the kernel code it comes from (Sony's
f_uac2.c structures in [module/sonyfix.c](module/sonyfix.c) too); kept apart from Patchman's own
files for that reason, like [`wifi-zx300/`](../wifi-zx300).

## How it hooks in

Sony's kernel registers its UAC2 gadget function with the Android USB gadget as `audio_func`
(`supported_functions[8]` in `drivers/usb/gadget/android.c`). Sony's USB DAC mode only selects that
name: `init.usbcfg.rc` (`sys.sony.config=uac`) and `libUsbMgrServiceFw.so` write `audio_func,adb`
to `/sys/class/android_usb/android0/functions` and enable the gadget. The module puts its own
`audio_func` into that slot, once, while Sony's is not selected. Each time the gadget is enabled
with it, it binds either its own function (route 0, Direct on) or Sony's own (route 1, Direct
off); leaving USB DAC mode unbinds it.

| Piece | Where | What |
|---|---|---|
| `llusbdac.ko` | `module/` here, built by [build.sh](build.sh) | the switch, the UAC2 function and its feedback, the in-kernel player, the fix to Sony's function |
| `llusbdac` | `source/targets/nw-zx300/native/llusbdac.cpp` (Patchman) | setuid-root helper the launcher starts: loads the module once per boot with the saved route |
| launcher lines | `source/targets/nw-zx300/patches/launcher-helpers.json` | start the helper with Patchman's player; its log is exported as `sony_llusbdac.log` |
| USB DAC screen | `source/targets/nw-zx300/ui/usbdac/UsbDacPage.qml` (Patchman), loaded by the 0x679458 page | the Direct switch; Sony's format line and level meter while llusbdac plays |
| Sound settings | `source/targets/nw-zx300/ui/usbdac/UsbDacDirect.qml`, `UsbDacShared.js` (Patchman), loaded by Sony's switch panel 0x5fc962 and by Settings 0x649c14 | Sony's own Direct Source is switched on (through Sony's own signal) and locked while llusbdac plays; the user's setting is saved and restored afterwards |

- Sony's own player (HOLD at start-up) runs no Patchman helper: Sony's own USB DAC.
- `/data/sony-peq/runtime/llusbdac-off` (any content) keeps the module from loading at the next
  start: Sony's own USB DAC, no Direct switch.
- A load that never finishes (the kernel stopping in `init_module`) leaves
  `/data/sony-peq/llusbdac.loading`; the next start renames it `llusbdac.failed` and never loads
  the module again until Patchman is installed again. One bad boot, not a boot loop.
- The module refuses to load (`EBUSY`) while Sony's function is selected, and holds a module
  reference while bound, so `rmmod` works only outside USB DAC mode and then gives Sony's back.
- Direct on, the computer sees `054c:0b8b` (Sony's USB DAC mode is `054c:0b8c`), as with the
  original llusbdac: a Windows PC with Sony's driver for `0b8c` uses its built-in UAC2 driver for
  this one. Direct off, Sony's id and name ("WALKMAN").
- Sony's USB DAC service writes `f_allow`, `f_valid`, `f_start`, `f_thresh`, `f_plus` and `f_minus`
  under `f_audio_func/`; the module's files pass them to Sony's own handlers, so Sony's route works
  as stock. Direct on, the module also keeps Sony's `NETLINK_UAC2` socket, which the service opens,
  and sends nothing on it: an `ACTION=PLAY` would make the service open Sony's UAC2 capture card
  (absent) and a sound service track (the DAC llusbdac holds).

### The route

`/sys/module/llusbdac/parameters/route`: `0`/`direct` or `1`/`sony`. The helper loads the module
with `route=1` when `/data/sony-peq/runtime/usb-dac.txt` starts with `sony`, and gives the file to
the player's group (gid 100, mode 664). The Direct switch writes both. Written while USB DAC mode
is on with the other route, the module enables the gadget again (`enable` 0 then 1, as Sony does
when it switches USB modes), so the new route binds at once; the computer sees the device go and
come back as the other one.

### Sony's route: Sony's first-stream bug, corrected

Sony's f_uac2.c answers a host's GET CUR of its clock by setting `c_prm.ep_enabled = true`; its
SET_INTERFACE then takes the flag for a running stream and neither enables the endpoint nor queues
a request. macOS reads the clock before it starts a stream, so the first stream after USB DAC mode
starts at an unchanged rate got no sound (the Mac plays, no packet arrives: seen on the player
with stock Sony, module unloaded). [module/sonyfix.c](module/sonyfix.c) wraps Sony's `set_alt`:
the flag is stale exactly when it is set and Sony holds no request for the endpoint (a running
stream always has its requests), and it is then cleared before Sony's handler runs. Sony's
structures are compiled from Sony's source against the same tree, and checked before use against
the running kernel (Sony's `agdev_g` is in the configuration's function list; its `pdev.name` and
`pdrv.driver.name` are Sony's `uac2_name` pointer); nothing is changed if a check fails.
Counter: `sony_fixes`.

### Sony's screen in the direct route

`/sys/module/llusbdac/parameters/meter`, one line: `bound state rate bits peakL peakR route`
(the route bound now, llusbdac's state, the host's rate and bits, the largest |sample| per
channel sent to the DAC since the previous read on a 32-bit scale, the route setting). Patchman's
UsbDacPage.qml reads it 25 times a second while the screen is shown and, in the direct route only,
writes Sony's format line ("PCM 96 kHz", as Sony's service writes it) and feeds Sony's own level
meter (PeakMeter: 31 segments; the scale -∞ -40 -30 -20 -10 -5 0) through the page's
`frameUpdate`, with a peak hold.

### Counters

For checking without a screen, `/sys/module/llusbdac/parameters/`: `state` (0 not in USB DAC mode
on llusbdac, 1 bound and idle, 2 host streaming, 3 playing), `route_bound`, `rate`, `bits`,
`streams`, `binds`, `overruns`, `underruns`, `usb_errors`, `pcm_errors`, `sony_fixes`.

## What changed from llusbdac, and why

The original is a hot-loaded tool: the user enters USB DAC mode, presses a key three times, and a
`safeloader` module runs `insmod`; it draws its own overlay on the screen by patching the display
driver's code, and stays until a reboot. On this kernel any oops panics (`CONFIG_PANIC_ON_OOPS=y`,
reboot after 5 s), so every `BUG_ON` and every NULL dereference is a reboot of the Walkman.
Found in the source, with what an unstable connection does to each:

| Path | Original | Now |
|---|---|---|
| **Full-speed link** | descriptors for high speed only. When a weak cable or hub makes the Walkman connect at full speed, the host's SET_CONFIGURATION reaches Sony's `composite.c`, which walks `f->fs_descriptors` without a NULL check: an oops in the interrupt handler, a reboot | full-speed descriptors (the control interface and the streaming interface's alt 0): the host sees an audio device with no formats. Streaming stays high speed only. Checked on the player with the controller forced to full speed |
| ALSA errors in the player thread | `panic()` on any failed ioctl (open, hw/sw params, prepare) and `BUG_ON` on an unexpected period size: a DAC that refuses a setup, or fails a prepare after an underrun, reboots the Walkman | each failure closes the DAC, counts `pcm_errors` and is retried after 500 ms; 20 failed writes in a row reopen the DAC |
| Opening the DAC | blocking `filp_open`, unchecked: a busy DAC (Sony's sound service still holding it) blocks the thread forever, then `kthread_stop` in unbind blocks with Android's gadget mutex held (USB and Sony's mode switch hang); an error pointer is dereferenced | opened `O_NONBLOCK` (then writes block again), errors checked and retried |
| Ring buffers | `kzalloc` of 2 × 144 KiB contiguous memory on every gadget enable, unchecked; under fragmentation it fails and the USB interrupt writes through NULL | allocated once at load with `vzalloc` |
| Printing in the USB interrupt | a line per failed, short or dropped packet (and `-DDEBUG` on): a loose cable means thousands of `printk` per second from the interrupt handler | counters, rate-limited messages, no `DEBUG` |
| Underrun | dumps three 20-line histories with interrupts disabled, every time | one rate-limited line; the histories are gone |
| `BUG_ON` in the interrupt paths | in-flight above capacity, odd byte counts | clamped |
| PCM pointer used by interrupts | read without a lock while the thread closes the PCM on a disconnect | a spinlock around the close; and it is only used for the buffer the PCM was set up for (`pcm_valid`) |
| USB string id | a new one on every bind; this kernel resets the counter only when the gadget driver goes away, so binds fail after about 250 entries into USB DAC mode | taken once, as Sony's own function does |
| Format repeated by the host | in-flight accounting kept the old buffer's origin (wrong feedback until the next underrun) | carried over |
| Stopping | `kthread_stop` waits out a write to a stalled DAC (ALSA waits up to 10 s) with the gadget mutex held | the PCM is stopped first, which wakes the write |
| Sleeps | uninterruptible | interruptible (a kthread takes no signals) |
| Stream stop | `usb_ep_dequeue` of each request (MediaTek's QMU flushes and restarts the queue for each) then free, then disable | disable the endpoint (one flush, every request back), requests reused until unbind |
| Bind | starts the player and locks the CPU clock before anything can fail; on failure leaks them (and `agdev_g` dangles after `usb_add_function` fails) | allocates first, undoes everything on failure; also reclaims a function whose configuration failed to bind (its unbind_config never runs) |
| Feedback callback | reads `agdev_g->rate` from musb's frame-start interrupt; cleared without waiting | reads its own copy of the rate; cleared and `synchronize_sched()` before anything is freed |
| `SET_CUR` sample rate | `memcpy` of the host's whole data stage into a 4-byte stack variable; rate change applied even when idle, with a stale bit depth | at most 4 bytes; status checked; applied at the next start when idle |
| CPU clock | locked from bind by a usermode helper with the gadget mutex held, "restored" to min..max | locked from a work item for the USB DAC session; the previous limits are saved and put back |
| Start of a stream | everything that piled up while the DAC was set up (up to 16 ms) played as latency, brought down by the feedback at 0.05 % | dropped down to the 4 ms target at each start |
| 64 kHz | offered | not offered: the ZX300's DAC does not hold it (about 200 underruns a second, measured), and Sony's function never offers it |
| GUI, key handler, safeloader, CRC32 | overlay drawn by patching `disp_ovl_engine_wake_up_ovl_engine_thread` with `stop_machine` | removed |
| Queue depth | 4 isochronous requests (0.5 ms of interrupt latency) | 8 (1 ms), no added latency |

Unchanged: the descriptors at high speed (UAC2, one clock, alt 1–3 = 16/24/32 bit, rates 44.1–384
kHz without 8–32 kHz, which crash Windows 10's `usbaudio2.sys`), the asynchronous feedback scheme
and its limits (±0.05 %), the 1 ms periods, 2/4/16 ms xrun/target/buffer, the real-time player
thread on CPU 0. All are module parameters (`fb_low`, `fb_high`, `xrun_us`, `target_us`,
`buffer_us`, `usb_vid`, `usb_pid`); the helper passes only `route`.

Known: the first stream of a USB DAC session has one underrun (about 40 ms after the DAC opens;
later streams none). It looks like the codec powering up; not investigated further.

## Build

```sh
../wifi-zx300/build.sh modules   # once: prepares Sony's kernel tree and GCC 4.9.3 (Docker)
./build.sh                       # out/llusbdac.ko, .undef, SHA256SUMS
```

The kernel tree is Sony's NW-ZX300 GPL release configured from the player's own `/proc/config.gz`
(see `wifi-zx300/`); the module checks its vermagic (`3.10.26 SMP preempt mod_unload ARMv7`). Two
builds are byte-identical. `llusbdac.undef` lists the kernel symbols it needs; all are exported by
the player's kernel (checked against `/proc/kallsyms`, `__ksymtab_*`). It also looks up, with
`kallsyms_lookup_name`, `android_class`, `_android_dev`, `supported_functions`,
`pf_get_uac2_buf_status`, `uac2_netlink_rcv`, `__purge_vmap_area_lazy`, and Sony's `agdev_g` and
`uac2_name`; init fails cleanly if one of the first five is missing, and the Sony fix is skipped
without the last two.

The helper is built with Patchman's other ZX300 helpers: `sh source/targets/nw-zx300/native/build.sh SYSROOT OUT`.
The screen part is tested in Qt 5.15: `source/tests/zx300-qml/prepare-usbdac.py OUT`, then
`QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_usbdac.qml`.

## Test on the player

See `source/docs/ZX300-PORT.md` (llusbdac, r40) for what was run and the results.
