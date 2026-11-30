/*
 * llusbdac for the Patchman NW-ZX300 port: shared declarations.
 *
 * Derived from llusbdac v3.0 (https://github.com/zhangboyang/llusbdac, commit eeb31d5,
 * Copyright (C) 2021-2025 Zhang Boyang), GNU GPL v2. See README.md for what this port changes.
 */
#pragma once

#include <linux/types.h>
#include <linux/hrtimer.h>
#include <linux/ktime.h>

#define LLUSBDAC_NAME "Walkman ZX300 Series"   /* what the computer calls the sound device */
#define LLUSBDAC_IDVENDOR 0x054C
#define LLUSBDAC_IDPRODUCT 0x0B8B
#define MAX_RATE 384000

#define IMPORT_KALLSYMS(x) do { \
	if (!p_ ## x) \
		p_ ## x = (void *) kallsyms_lookup_name(#x); \
} while (0)

/* loader.c */
extern int llusbdac_get_module(void);
extern void llusbdac_put_module(void);

/* player.c: peaks of what went to the DAC since the last read (|sample|, 32-bit scale) */
extern void player_take_peaks(unsigned *left, unsigned *right);
extern void invoke_sh(char *script);   /* busybox sh -c, waits for it */

/* sonyfix.c: Sony's own function, corrected (see there) */
struct usb_configuration;
extern void sonyfix_bound(struct usb_configuration *c);
extern void sonyfix_unbound(void);

/* uac2.c */
struct usb_configuration;
extern int uac2_init(unsigned fb_low, unsigned fb_high);
extern int audio_bind_config(struct usb_configuration *cfg);
extern void uac2_unbind_config(struct usb_configuration *cfg);

/* player.c */
extern int player_init(unsigned xrun_us, unsigned target_us, unsigned buffer_us);
extern void player_exit(void);
extern void ringbuf_clear(unsigned rate, unsigned bits);
extern int ringbuf_report(unsigned *inflight_frames, unsigned *target_frames);
extern unsigned ringbuf_push(const void *data, unsigned len);
extern int start_player(void);
extern void stop_player(void);

/*
 * Counters, readable in /sys/module/llusbdac/parameters/ (no user interface).
 *   state: 0 not bound (Walkman not in USB DAC mode), 1 bound and idle, 2 host streaming,
 *          3 streaming to the DAC
 */
struct llusbdac_stats {
	unsigned route;        /* 0 llusbdac, 1 Sony's function (USB DAC mode through Sony's sound) */
	unsigned state;
	unsigned rate;
	unsigned bits;
	unsigned streams;      /* times the host started streaming */
	unsigned overruns;     /* USB data dropped: ring buffer full */
	unsigned underruns;    /* DAC ran dry: ALSA xrun, then prepared again */
	unsigned usb_errors;   /* bad or failed isochronous packets */
	unsigned pcm_errors;   /* ALSA open/setup failures (each followed by a retry) */
	unsigned binds;        /* times Sony's USB DAC mode bound this function */
	unsigned sony_fixes;   /* Sony's route: stale "stream running" flags cleared (sonyfix.c) */
};
extern struct llusbdac_stats llusbdac_stats;

/* import __future__ :) (from llusbdac: these are missing from Linux 3.10) */
#ifndef READ_ONCE
#define READ_ONCE(x) (*(const volatile typeof(x) *)&(x))
#endif
#ifndef WRITE_ONCE
#define WRITE_ONCE(x, val) do { *(volatile typeof(x) *)&(x) = (val); } while (0)
#endif
#ifndef smp_store_release
#define smp_store_release(p, v) do { smp_mb(); WRITE_ONCE(*p, v); } while (0)
#endif
#ifndef smp_load_acquire
#define smp_load_acquire(p) ({ typeof(*p) ___p1 = READ_ONCE(*p); smp_mb(); ___p1; })
#endif
