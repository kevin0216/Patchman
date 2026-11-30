/*
 * llusbdac for the Patchman NW-ZX300 port: fix for Sony's own USB DAC function (Direct off)
 *
 * Derived from Sony's f_uac2.c: Copyright (C) 2011 Yadwinder Singh, Jaswinder Singh;
 * Copyright (C) 2017 Mediatek Inc.; Copyright 2015,2016,2017 Sony Corporation. GNU GPL v2.
 */
#include <linux/module.h>
#include <linux/kallsyms.h>
#include <linux/platform_device.h>
#include <linux/spinlock.h>
#include <linux/usb/composite.h>
#include <sound/pcm.h>

#include "llusbdac.h"

#define SONY_USB_XFERS 4

struct sony_uac2_rtd_params;
struct sony_uac2_req {
	struct sony_uac2_rtd_params *pp;
	struct usb_request *req;
};
struct sony_uac2_rtd_params {
	bool ep_enabled;
	size_t dma_bytes;
	unsigned char *dma_area;
	struct snd_pcm_substream *ss;
	ssize_t hw_ptr;
	void *rbuf;
	size_t period_size;
	unsigned max_psize;
	struct sony_uac2_req ureq[SONY_USB_XFERS];
	spinlock_t lock;
};
// only the start of Sony's struct snd_uac2_chip is used
struct sony_snd_uac2_chip {
	struct platform_device pdev;
	struct platform_driver pdrv;
	struct sony_uac2_rtd_params p_prm;
	struct sony_uac2_rtd_params c_prm;
};
struct sony_audio_dev {
	u8 ac_intf, ac_alt;
	u8 as_out_intf, as_out_alt;
	u8 as_in_intf, as_in_alt;
	struct usb_ep *in_ep, *out_ep;
	struct usb_function func;
	struct sony_snd_uac2_chip uac2;
};

static struct sony_audio_dev **p_agdev_g;          // Sony's f_uac2.c agdev_g
static const char **p_uac2_name;                   // Sony's f_uac2.c uac2_name
static struct sony_audio_dev *wrapped;
static int (*sony_set_alt)(struct usb_function *, unsigned, unsigned);

// Interrupt context (ep0 setup), like Sony's set_alt
static int fixed_set_alt(struct usb_function *fn, unsigned intf, unsigned alt)
{
	struct sony_audio_dev *a = container_of(fn, struct sony_audio_dev, func);

	if (a == wrapped && intf == a->as_out_intf && alt > 0 && a->uac2.c_prm.ep_enabled) {
		int i, held = 0;
		for (i = 0; i < SONY_USB_XFERS; i++)
			if (a->uac2.c_prm.ureq[i].req)
				held = 1;
		if (!held) {
			a->uac2.c_prm.ep_enabled = false;
			llusbdac_stats.sony_fixes++;
		}
	}
	return sony_set_alt(fn, intf, alt);
}

// After Sony's bind_config succeeded (process context, Android's mutex held)
void sonyfix_bound(struct usb_configuration *c)
{
	struct sony_audio_dev *a;
	struct usb_function *f;
	bool listed = false;

	wrapped = NULL;
	IMPORT_KALLSYMS(agdev_g);
	IMPORT_KALLSYMS(uac2_name);
	if (!p_agdev_g || !p_uac2_name)
		goto skip;
	a = *p_agdev_g;
	if (!a)
		goto skip;
	list_for_each_entry(f, &c->functions, list)
		if (f == &a->func)
			listed = true;
	if (!listed || a->uac2.pdev.name != *p_uac2_name || a->uac2.pdrv.driver.name != *p_uac2_name ||
	    !a->func.set_alt || a->func.set_alt == fixed_set_alt)
		goto skip;
	sony_set_alt = a->func.set_alt;
	a->func.set_alt = fixed_set_alt;
	wrapped = a;
	pr_info("llusbdac: Sony's function: first-stream correction on\n");
	return;
skip:
	pr_warn("llusbdac: Sony's function does not look as expected; no correction\n");
}

// Before Sony's unbind_config frees its function
void sonyfix_unbound(void)
{
	wrapped = NULL;
}
