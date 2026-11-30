/*
 * llusbdac for the Patchman NW-ZX300 port: the USB Audio Class 2.0 function (playback only).
 *
 * Derived from llusbdac v3.0 uac2.c (https://github.com/zhangboyang/llusbdac, commit eeb31d5),
 * itself from f_uac2.c:
 *   Copyright (C) 2011 Yadwinder Singh (yadi.brar01@gmail.com)
 *                      Jaswinder Singh (jaswinder.singh@linaro.org)
 *   Copyright (C) 2017 Mediatek Inc.
 *   Copyright 2015,2016,2017 Sony Corporation
 *   Copyright (C) 2008 Google, Inc. Author: Mike Lockwood, Benoit Goby
 *   Copyright (C) 2021 Zhang Boyang (zhangboyang.id@gmail.com)
 *
 * This program is free software; you can redistribute it and/or modify it under the terms of the
 * GNU General Public License as published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * What the port changes, for an unstable connection (see README.md):
 *  - Every USB callback here runs in interrupt context (MediaTek musb: setup, set_alt, disconnect
 *    and request completion are all called from its interrupt handler). Nothing here sleeps, and
 *    the per-packet messages are rate-limited: the original printed on every failed or dropped
 *    packet, thousands of lines a second from the interrupt handler while a cable is loose.
 *  - No BUG_ON: on this kernel an oops panics (CONFIG_PANIC_ON_OOPS) and the player restarts.
 *  - Requests are allocated once per bind (process context) and reused; stopping a stream
 *    disables the endpoint first (musb flushes its queue and returns every request), then the
 *    requests stay idle until the next SET_INTERFACE.
 *  - Bind allocates everything before it registers anything and undoes it on failure; unbind is
 *    idempotent and also reclaims a function whose configuration failed to bind.
 *  - The feedback endpoint's callback (called by musb on every frame start) reads only its own
 *    state and is cleared, and waited out, before anything it reads is freed.
 *  - A SET_CUR with more than 4 bytes no longer overflows the stack.
 *  - The function's string id is taken once, not on every bind (the ids ran out after about 250
 *    entries into USB DAC mode).
 *  - Full-speed descriptors exist (control interface and alt 0 only): without them, a link that
 *    fell back to full speed crashed the kernel in Sony's set_config (see fs_audio_desc).
 */
#include <linux/module.h>
#include <linux/dma-mapping.h>
#include <linux/usb/composite.h>
#include <linux/usb/audio.h>
#include <linux/usb/audio-v2.h>
#include <linux/kallsyms.h>
#include <linux/slab.h>
#include <linux/rcupdate.h>
#include <net/net_namespace.h>
#include <net/netlink.h>

#include "llusbdac.h"

#ifndef __LITTLE_ENDIAN
#error
#endif

/* musb's DMA_ADDR_INVALID (linux/musb/musb_core.h) */
#ifndef DMA_ADDR_INVALID
#define DMA_ADDR_INVALID (~(dma_addr_t)0)
#endif

/* Sony's musb calls this on every (micro)frame start while endpoint 1 IN is an isochronous one,
 * and sends the value it returns as the feedback (drivers/usb/host/usb20/musb_core.c). */
static void (**p_pf_get_uac2_buf_status)(u32 *status);
/* Sony's netlink input handler: Sony's USB DAC service opens a NETLINK_UAC2 socket in USB DAC
 * mode, which needs the kernel side to exist. Nothing is ever sent on it. */
static void (*p_uac2_netlink_rcv)(struct sk_buff *skb);

static struct sock *uac2_netlink_init(void)
{
	struct netlink_kernel_cfg cfg = {
		.input = p_uac2_netlink_rcv,
	};
	/* module NULL: the input handler is Sony's, in the kernel (llusbdac 1816dbd) */
	return __netlink_kernel_create(&init_net, NETLINK_UAC2, NULL, &cfg);
}

#define MAX_ALT 3
static const struct {
	u8 bSubslotSize;
	u8 bBitResolution;
} alt_params[1 + MAX_ALT] = {
	{ },        /* alt0: no streaming */
	{2, 16},    /* alt1: 16 bits in 2 bytes */
	{3, 24},    /* alt2: 24 bits in 3 bytes */
	{4, 32},    /* alt3: 32 bits in 4 bytes */
};

/* Eight packets queued (1 ms at 8000 packets/s): margin for the interrupt latency of a busy
 * system, at no cost in latency (each packet is passed on as soon as it arrives). */
#define USB_XFERS 8
#define MAX_ISO_BYTES 512

enum {
	USB_OUT_IT_ID = 1,
	IO_OUT_OT_ID,
	USB_OUT_CLK_ID,
};

#define FL_CHAN 1
#define FR_CHAN 2
#define CHAN_CONF (FL_CHAN | FR_CHAN)

#define CONTROL_ABSENT 0
#define CONTROL_RDONLY 1
#define CONTROL_RDWR 3
#define CLK_FREQ_CTRL 0
#define CLK_VLD_CTRL 2

struct audio_dev {
	u8 ac_intf, ac_alt;
	u8 as_out_intf, as_out_alt;
	unsigned rate, bits;

	bool bound;          /* between afunc_bind and afunc_unbind */
	bool ep_enabled;     /* streaming: endpoints enabled, requests queued */
	struct usb_ep *out_ep;
	struct usb_ep *fb_ep;
	struct usb_function func;

	struct sock *sock;

	void *rbuf;
	unsigned max_psize;
	struct usb_request *req[USB_XFERS];
};

static struct audio_dev *llusbdac_agdev;
static bool player_running;

#define FEEDBACK_PERIOD 8   /* xref: hs_epfb_desc.bInterval */
static unsigned fb_low_limit, fb_high_limit;
static unsigned fb_rate;    /* the feedback callback's only input besides the ring buffer */

static inline struct audio_dev *func_to_agdev(struct usb_function *f)
{
	return container_of(f, struct audio_dev, func);
}

/* Called by musb in its interrupt handler, once per frame start. */
static void feedback_buffer_status(u32 *status)
{
	unsigned rate = READ_ONCE(fb_rate);
	unsigned reference, ref_low, ref_high, inflight_frames, target_frames;
	s64 feedback;

	if (!rate || rate > MAX_RATE) {
		*status = 0;   /* musb sends nothing for 0 */
		return;
	}
	reference = (rate << 13) / 1000;
	ref_low = min_t(unsigned, div_u64((u64)reference * fb_low_limit, 10000), reference - (1 << 3));
	ref_high = max_t(unsigned, div_u64((u64)reference * fb_high_limit, 10000), reference + (1 << 3));

	if (ringbuf_report(&inflight_frames, &target_frames)) {
		feedback = reference + ((s64)((s32)(target_frames - inflight_frames) / FEEDBACK_PERIOD) << 13);
		feedback = max_t(s64, feedback, ref_low);
		feedback = min_t(s64, feedback, ref_high);
	} else {
		feedback = ref_low;
	}
	*status = feedback;
}

static void agdev_iso_complete(struct usb_ep *ep, struct usb_request *req)
{
	struct audio_dev *agdev = req->context;
	int status = req->status;
	void *buf = req->buf;
	unsigned len = req->actual;
	unsigned frame_bytes;
	static u8 cvtd[MAX_ISO_BYTES / 6 * 8];

	/* Stream stopping (SET_INTERFACE 0, disconnect, gadget off): musb returns the request with
	 * -ESHUTDOWN or -ECONNRESET. It stays idle until the next start. */
	if (!agdev || !agdev->ep_enabled)
		return;
	if (status == -ESHUTDOWN || status == -ECONNRESET || status == -ECONNABORTED)
		return;

	/* WORKAROUND BUGGY USB STACK (from llusbdac) */
	if (req->dma && req->dma != DMA_ADDR_INVALID)
		dma_sync_single_for_cpu(NULL, req->dma, ALIGN(req->length, dma_get_cache_alignment()), DMA_FROM_DEVICE);

	if (status) {
		llusbdac_stats.usb_errors++;
		pr_debug_ratelimited("llusbdac: iso packet status %d (%u bytes)\n", status, len);
		goto requeue;
	}

	frame_bytes = agdev->bits / 8 * 2;
	if (!frame_bytes || len > MAX_ISO_BYTES || len % frame_bytes) {
		llusbdac_stats.usb_errors++;
		printk_ratelimited(KERN_WARNING "llusbdac: bad packet length %u\n", len);
		goto requeue;
	}
	if (len) {
		unsigned pushed, i;
		u8 *src = buf, *dst = cvtd;
		bool silent = true;

		if (agdev->bits == 24) {   /* 3-byte samples to 4-byte ones, as the DAC takes them */
			for (i = 0; i < len / 3; i++) {
				*dst++ = 0;
				*dst++ = *src++;
				*dst++ = *src++;
				*dst++ = *src++;
			}
			buf = cvtd;
			len = len / 6 * 8;
		}
		pushed = ringbuf_push(buf, len);
		if (pushed != len) {
			for (i = 0; i < req->actual; i++) {
				if (((u8 *)req->buf)[i]) {
					silent = false;
					break;
				}
			}
			if (!silent) {
				llusbdac_stats.overruns++;
				pr_debug_ratelimited("llusbdac: overrun\n");
			}
		}
	}
requeue:
	if (usb_ep_queue(ep, req, GFP_ATOMIC))
		pr_debug_ratelimited("llusbdac: requeue failed\n");
}

/* ---- descriptors (unchanged from llusbdac) ---- */

#define STR_ASSOC 0
#define STR_IF_CTRL 0
#define STR_CLKSRC_OUT 0
#define STR_USB_IT 0
#define STR_IO_OT 0
#define STR_AS_OUT_ALT0 0
#define STR_AS_OUT_ALTN 0
static struct usb_string strings_fn[] = {
	[0].s = LLUSBDAC_NAME,
	{ },
};
static struct usb_gadget_strings str_fn = {
	.language = 0x0409,
	.strings = strings_fn,
};
static struct usb_gadget_strings *fn_strings[] = {
	&str_fn,
	NULL,
};

static struct usb_interface_assoc_descriptor iad_desc = {
	.bLength = sizeof iad_desc,
	.bDescriptorType = USB_DT_INTERFACE_ASSOCIATION,
	.bFirstInterface = 0,
	.bInterfaceCount = 2,
	.bFunctionClass = USB_CLASS_AUDIO,
	.bFunctionSubClass = UAC2_FUNCTION_SUBCLASS_UNDEFINED,
	.bFunctionProtocol = UAC_VERSION_2,
};

static struct usb_interface_descriptor std_ac_if_desc = {
	.bLength = sizeof std_ac_if_desc,
	.bDescriptorType = USB_DT_INTERFACE,
	.bAlternateSetting = 0,
	.bNumEndpoints = 0,
	.bInterfaceClass = USB_CLASS_AUDIO,
	.bInterfaceSubClass = USB_SUBCLASS_AUDIOCONTROL,
	.bInterfaceProtocol = UAC_VERSION_2,
};

static struct uac_clock_source_descriptor out_clk_src_desc = {
	.bLength = sizeof out_clk_src_desc,
	.bDescriptorType = USB_DT_CS_INTERFACE,
	.bDescriptorSubtype = UAC2_CLOCK_SOURCE,
	.bClockID = USB_OUT_CLK_ID,
	.bmAttributes = UAC_CLOCK_SOURCE_TYPE_INT_PROG,
	.bmControls = (CONTROL_RDWR << CLK_FREQ_CTRL) | (CONTROL_RDONLY << CLK_VLD_CTRL),
	.bAssocTerminal = IO_OUT_OT_ID,
};

static struct uac2_input_terminal_descriptor usb_out_it_desc = {
	.bLength = sizeof usb_out_it_desc,
	.bDescriptorType = USB_DT_CS_INTERFACE,
	.bDescriptorSubtype = UAC_INPUT_TERMINAL,
	.bTerminalID = USB_OUT_IT_ID,
	.wTerminalType = cpu_to_le16(UAC_TERMINAL_STREAMING),
	.bAssocTerminal = IO_OUT_OT_ID,
	.bCSourceID = USB_OUT_CLK_ID,
	.bNrChannels = hweight32(CHAN_CONF),
	.bmChannelConfig = CHAN_CONF,
	.iChannelNames = 0,
	.bmControls = 0,
};

static struct uac2_output_terminal_descriptor io_out_ot_desc = {
	.bLength = sizeof io_out_ot_desc,
	.bDescriptorType = USB_DT_CS_INTERFACE,
	.bDescriptorSubtype = UAC_OUTPUT_TERMINAL,
	.bTerminalID = IO_OUT_OT_ID,
	.wTerminalType = cpu_to_le16(UAC_OUTPUT_TERMINAL_HEADPHONES),
	.bAssocTerminal = USB_OUT_IT_ID,
	.bSourceID = USB_OUT_IT_ID,
	.bCSourceID = USB_OUT_CLK_ID,
	.bmControls = 0,
};

static struct uac2_ac_header_descriptor ac_hdr_desc = {
	.bLength = sizeof ac_hdr_desc,
	.bDescriptorType = USB_DT_CS_INTERFACE,
	.bDescriptorSubtype = UAC_MS_HEADER,
	.bcdADC = cpu_to_le16(0x200),
	.bCategory = UAC2_FUNCTION_IO_BOX,
	.wTotalLength = sizeof out_clk_src_desc + sizeof usb_out_it_desc + sizeof io_out_ot_desc,
	.bmControls = 0,
};

static struct usb_interface_descriptor std_as_out_if0_desc = {
	.bLength = sizeof std_as_out_if0_desc,
	.bDescriptorType = USB_DT_INTERFACE,
	.bAlternateSetting = 0,
	.bNumEndpoints = 0,
	.bInterfaceClass = USB_CLASS_AUDIO,
	.bInterfaceSubClass = USB_SUBCLASS_AUDIOSTREAMING,
	.bInterfaceProtocol = UAC_VERSION_2,
};
#define MAKE_STD_AS_OUT_IF_DESC(altid) \
static struct usb_interface_descriptor std_as_out_if##altid##_desc = { \
	.bLength = sizeof std_as_out_if##altid##_desc, \
	.bDescriptorType = USB_DT_INTERFACE, \
	.bAlternateSetting = altid, \
	.bNumEndpoints = 2, \
	.bInterfaceClass = USB_CLASS_AUDIO, \
	.bInterfaceSubClass = USB_SUBCLASS_AUDIOSTREAMING, \
	.bInterfaceProtocol = UAC_VERSION_2, \
}
MAKE_STD_AS_OUT_IF_DESC(1);
MAKE_STD_AS_OUT_IF_DESC(2);
MAKE_STD_AS_OUT_IF_DESC(3);

static struct uac2_as_header_descriptor as_out_hdr_desc = {
	.bLength = sizeof as_out_hdr_desc,
	.bDescriptorType = USB_DT_CS_INTERFACE,
	.bDescriptorSubtype = UAC_AS_GENERAL,
	.bTerminalLink = USB_OUT_IT_ID,
	.bmControls = 0,
	.bFormatType = UAC_FORMAT_TYPE_I,
	.bmFormats = cpu_to_le32(UAC_FORMAT_TYPE_I_PCM),
	.bNrChannels = hweight32(CHAN_CONF),
	.bmChannelConfig = CHAN_CONF,
	.iChannelNames = 0,
};
#define MAKE_AS_OUT_FMT_DESC(altid) \
static struct uac2_format_type_i_descriptor as_out_fmt##altid##_desc = { \
	.bLength = sizeof as_out_fmt##altid##_desc, \
	.bDescriptorType = USB_DT_CS_INTERFACE, \
	.bDescriptorSubtype = UAC_FORMAT_TYPE, \
	.bFormatType = UAC_FORMAT_TYPE_I, \
}
MAKE_AS_OUT_FMT_DESC(1);
MAKE_AS_OUT_FMT_DESC(2);
MAKE_AS_OUT_FMT_DESC(3);

static struct usb_endpoint_descriptor hs_epout_desc = {
	.bLength = USB_DT_ENDPOINT_SIZE,
	.bDescriptorType = USB_DT_ENDPOINT,
	.bEndpointAddress = USB_DIR_OUT,
	.bmAttributes = USB_ENDPOINT_XFER_ISOC | USB_ENDPOINT_SYNC_ASYNC,
	.wMaxPacketSize = cpu_to_le16(512),
	.bInterval = 1,
};
static struct uac2_iso_endpoint_descriptor as_iso_out_desc = {
	.bLength = sizeof as_iso_out_desc,
	.bDescriptorType = USB_DT_CS_ENDPOINT,
	.bDescriptorSubtype = UAC_EP_GENERAL,
	.bmAttributes = 0,
	.bmControls = 0,
	.bLockDelayUnits = 0,
	.wLockDelay = 0,
};
static struct usb_endpoint_descriptor hs_epfb_desc = {
	.bLength = USB_DT_ENDPOINT_SIZE,
	.bDescriptorType = USB_DT_ENDPOINT,
	.bEndpointAddress = USB_DIR_IN,
	.bmAttributes = USB_ENDPOINT_XFER_ISOC | USB_ENDPOINT_USAGE_FEEDBACK,
	.wMaxPacketSize = cpu_to_le16(512),
	.bInterval = 4,   /* xref: FEEDBACK_PERIOD */
};

static struct usb_descriptor_header *hs_audio_desc[] = {
	(struct usb_descriptor_header *)&iad_desc,
	(struct usb_descriptor_header *)&std_ac_if_desc,
	(struct usb_descriptor_header *)&ac_hdr_desc,
	(struct usb_descriptor_header *)&out_clk_src_desc,
	(struct usb_descriptor_header *)&usb_out_it_desc,
	(struct usb_descriptor_header *)&io_out_ot_desc,
	(struct usb_descriptor_header *)&std_as_out_if0_desc,
#define MAKE_ALT_DESCRIPTOR(altid) \
	(struct usb_descriptor_header *)&std_as_out_if##altid##_desc, \
	(struct usb_descriptor_header *)&as_out_hdr_desc, \
	(struct usb_descriptor_header *)&as_out_fmt##altid##_desc, \
	(struct usb_descriptor_header *)&hs_epout_desc, \
	(struct usb_descriptor_header *)&as_iso_out_desc, \
	(struct usb_descriptor_header *)&hs_epfb_desc
	MAKE_ALT_DESCRIPTOR(1),
	MAKE_ALT_DESCRIPTOR(2),
	MAKE_ALT_DESCRIPTOR(3),
	NULL
};

/* Full speed (a USB 1.1 hub, or a link that fell back from high speed): the interfaces without
 * their streaming alternate settings. Streaming is high speed only (the feedback and the packet
 * sizes are for 125 us microframes), but the function needs descriptors at every speed: on a
 * SET_CONFIGURATION, Sony's composite.c walks f->fs_descriptors without a NULL check, and the
 * original llusbdac had none, so a full-speed link oopsed in the interrupt handler (= a reboot,
 * CONFIG_PANIC_ON_OOPS). A full-speed host now sees an audio device with no formats. */
static struct usb_descriptor_header *fs_audio_desc[] = {
	(struct usb_descriptor_header *)&iad_desc,
	(struct usb_descriptor_header *)&std_ac_if_desc,
	(struct usb_descriptor_header *)&ac_hdr_desc,
	(struct usb_descriptor_header *)&out_clk_src_desc,
	(struct usb_descriptor_header *)&usb_out_it_desc,
	(struct usb_descriptor_header *)&io_out_ot_desc,
	(struct usb_descriptor_header *)&std_as_out_if0_desc,
	NULL
};

struct cntrl_cur_lay3 {
	__u32 dCUR;
};

/* 8-32 kHz are left out: they crash Windows 10's usbaudio2.sys (llusbdac). 64 kHz too: the
 * ZX300's DAC does not hold it (continuous underruns, measured), and Sony's UAC2 never offers it. */
#define N_SUPPORTED_RATES 8
static const struct {
	__u16 wNumSubRanges;
	struct { __u32 dMIN, dMAX, dRES; } __packed SubRanges[N_SUPPORTED_RATES];
} __packed supported_rates = {
	N_SUPPORTED_RATES, {
		{ 44100, 44100, 0 },
		{ 48000, 48000, 0 },
		{ 88200, 88200, 0 },
		{ 96000, 96000, 0 },
		{ 176400, 176400, 0 },
		{ 192000, 192000, 0 },
		{ 352800, 352800, 0 },
		{ 384000, 384000, 0 },   /* xref: MAX_RATE */
	},
};

static bool rate_supported(u32 rate)
{
	int i;
	for (i = 0; i < N_SUPPORTED_RATES; i++)
		if (supported_rates.SubRanges[i].dMIN == rate)
			return true;
	return false;
}

/* ---- streaming ---- */

/* Interrupt context. Disabling the endpoint makes musb flush its queue and give every request
 * back (-ESHUTDOWN; the completion leaves it idle). */
static void stop_stream(struct audio_dev *agdev)
{
	bool was = agdev->ep_enabled;

	agdev->ep_enabled = false;
	if (agdev->out_ep && agdev->out_ep->desc)
		usb_ep_disable(agdev->out_ep);
	if (agdev->fb_ep && agdev->fb_ep->desc)
		usb_ep_disable(agdev->fb_ep);
	if (was) {
		ringbuf_clear(0, 0);
		llusbdac_stats.state = 1;
	}
}

static int start_stream(struct audio_dev *agdev, struct usb_function *fn)
{
	struct usb_gadget *gadget = fn->config->cdev->gadget;
	int i, err;

	err = config_ep_by_speed(gadget, fn, agdev->out_ep);
	if (!err)
		err = config_ep_by_speed(gadget, fn, agdev->fb_ep);
	if (err) {
		pr_err("llusbdac: no endpoint descriptors for this speed (%d)\n", err);
		return err;
	}
	err = usb_ep_enable(agdev->out_ep);
	if (err) {
		pr_err("llusbdac: data endpoint not enabled (%d)\n", err);
		return err;
	}
	err = usb_ep_enable(agdev->fb_ep);
	if (err) {
		pr_err("llusbdac: feedback endpoint not enabled (%d)\n", err);
		usb_ep_disable(agdev->out_ep);
		return err;
	}
	agdev->ep_enabled = true;
	for (i = 0; i < USB_XFERS; i++) {
		struct usb_request *req = agdev->req[i];
		req->zero = 0;
		req->context = agdev;
		req->length = agdev->max_psize;
		req->complete = agdev_iso_complete;
		req->buf = agdev->rbuf + i * agdev->max_psize;
		req->status = 0;
		req->actual = 0;
		if (usb_ep_queue(agdev->out_ep, req, GFP_ATOMIC))
			pr_debug_ratelimited("llusbdac: queue failed\n");
	}
	return 0;
}

static int afunc_bind(struct usb_configuration *cfg, struct usb_function *fn)
{
	struct audio_dev *agdev = func_to_agdev(fn);
	struct usb_gadget *gadget = cfg->cdev->gadget;
	int ret, i;

	ret = usb_interface_id(cfg, fn);
	if (ret < 0)
		return ret;
	std_ac_if_desc.bInterfaceNumber = ret;
	agdev->ac_intf = ret;
	agdev->ac_alt = 0;

	ret = usb_interface_id(cfg, fn);
	if (ret < 0)
		return ret;
	std_as_out_if0_desc.bInterfaceNumber = ret;
	std_as_out_if1_desc.bInterfaceNumber = ret;
	std_as_out_if2_desc.bInterfaceNumber = ret;
	std_as_out_if3_desc.bInterfaceNumber = ret;
	agdev->as_out_intf = ret;
	agdev->as_out_alt = 0;

	agdev->out_ep = usb_ep_autoconfig(gadget, &hs_epout_desc);
	if (!agdev->out_ep)
		goto err;
	agdev->out_ep->driver_data = agdev;
	agdev->fb_ep = usb_ep_autoconfig(gadget, &hs_epfb_desc);
	if (!agdev->fb_ep)
		goto err;
	agdev->fb_ep->driver_data = agdev;

	ret = usb_assign_descriptors(fn, fs_audio_desc, hs_audio_desc, NULL);
	if (ret)
		goto err;

	agdev->max_psize = le16_to_cpu(hs_epout_desc.wMaxPacketSize) & 0x7ff;
	if (!agdev->max_psize || agdev->max_psize > MAX_ISO_BYTES)
		goto err_desc;
	agdev->rbuf = kzalloc(agdev->max_psize * USB_XFERS, GFP_KERNEL);
	if (!agdev->rbuf)
		goto err_desc;
	for (i = 0; i < USB_XFERS; i++) {
		agdev->req[i] = usb_ep_alloc_request(agdev->out_ep, GFP_KERNEL);
		if (!agdev->req[i])
			goto err_req;
	}

	agdev->sock = uac2_netlink_init();   /* Sony's service only logs if it is missing */
	agdev->bound = true;
	return 0;

err_req:
	for (i = 0; i < USB_XFERS; i++) {
		if (agdev->req[i])
			usb_ep_free_request(agdev->out_ep, agdev->req[i]);
		agdev->req[i] = NULL;
	}
	kfree(agdev->rbuf);
	agdev->rbuf = NULL;
err_desc:
	usb_free_all_descriptors(fn);
err:
	pr_err("llusbdac: bind failed\n");
	if (agdev->out_ep)
		agdev->out_ep->driver_data = NULL;
	if (agdev->fb_ep)
		agdev->fb_ep->driver_data = NULL;
	return -EINVAL;
}

static void afunc_unbind(struct usb_configuration *cfg, struct usb_function *fn)
{
	struct audio_dev *agdev = func_to_agdev(fn);
	int i;

	stop_stream(agdev);   /* normally done already, by disable */
	agdev->bound = false;
	if (agdev->sock) {
		netlink_kernel_release(agdev->sock);
		agdev->sock = NULL;
	}
	for (i = 0; i < USB_XFERS; i++) {
		if (agdev->req[i])
			usb_ep_free_request(agdev->out_ep, agdev->req[i]);
		agdev->req[i] = NULL;
	}
	kfree(agdev->rbuf);
	agdev->rbuf = NULL;
	usb_free_all_descriptors(fn);
	if (agdev->out_ep)
		agdev->out_ep->driver_data = NULL;
	if (agdev->fb_ep)
		agdev->fb_ep->driver_data = NULL;
}

static int afunc_set_alt(struct usb_function *fn, unsigned intf, unsigned alt)
{
	struct audio_dev *agdev = func_to_agdev(fn);

	pr_debug("llusbdac: set_alt intf=%u alt=%u\n", intf, alt);
	if (intf == agdev->ac_intf)
		return alt ? -EINVAL : 0;
	if (intf != agdev->as_out_intf || alt > MAX_ALT)
		return -EINVAL;
	if (alt && fn->config->cdev->gadget->speed != USB_SPEED_HIGH)
		return -EINVAL;   /* streaming is high speed only (see fs_audio_desc) */

	if (alt == 0) {
		stop_stream(agdev);
		agdev->as_out_alt = 0;
		return 0;
	}

	agdev->as_out_alt = alt;
	agdev->bits = alt_params[alt].bBitResolution;
	llusbdac_stats.bits = agdev->bits;
	llusbdac_stats.rate = agdev->rate;
	ringbuf_clear(agdev->rate, agdev->bits);
	if (!agdev->ep_enabled) {
		int err = start_stream(agdev, fn);
		if (err) {
			stop_stream(agdev);
			ringbuf_clear(0, 0);
			agdev->as_out_alt = 0;
			return err;
		}
		llusbdac_stats.streams++;
	}
	llusbdac_stats.state = 2;
	return 0;
}

static int afunc_get_alt(struct usb_function *fn, unsigned intf)
{
	struct audio_dev *agdev = func_to_agdev(fn);

	if (intf == agdev->ac_intf)
		return agdev->ac_alt;
	if (intf == agdev->as_out_intf)
		return agdev->as_out_alt;
	return -EINVAL;
}

/* Disconnect, bus reset, or the configuration going away. */
static void afunc_disable(struct usb_function *fn)
{
	struct audio_dev *agdev = func_to_agdev(fn);

	stop_stream(agdev);
	agdev->as_out_alt = 0;
	ringbuf_clear(0, -1);   /* closes the DAC until the next start */
}

static int in_rq_cur(struct usb_function *fn, const struct usb_ctrlrequest *cr)
{
	struct audio_dev *agdev = func_to_agdev(fn);
	struct usb_request *req = fn->config->cdev->req;
	u16 w_length = le16_to_cpu(cr->wLength);
	u16 w_index = le16_to_cpu(cr->wIndex);
	u16 w_value = le16_to_cpu(cr->wValue);
	u8 entity_id = (w_index >> 8) & 0xff;
	u8 control_selector = w_value >> 8;

	if (control_selector == UAC2_CS_CONTROL_SAM_FREQ) {
		struct cntrl_cur_lay3 c = { 0 };
		int value;
		if (entity_id == USB_OUT_CLK_ID)
			c.dCUR = agdev->rate;
		value = min_t(unsigned, w_length, sizeof c);
		memcpy(req->buf, &c, value);
		return value;
	}
	if (control_selector == UAC2_CS_CONTROL_CLOCK_VALID) {
		*(u8 *)req->buf = 1;
		return min_t(unsigned, w_length, 1);
	}
	return -EOPNOTSUPP;
}

static int in_rq_range(struct usb_function *fn, const struct usb_ctrlrequest *cr)
{
	struct usb_request *req = fn->config->cdev->req;
	u16 w_length = le16_to_cpu(cr->wLength);
	u16 w_index = le16_to_cpu(cr->wIndex);
	u16 w_value = le16_to_cpu(cr->wValue);
	u8 entity_id = (w_index >> 8) & 0xff;
	u8 control_selector = w_value >> 8;
	int value;

	if (control_selector != UAC2_CS_CONTROL_SAM_FREQ || entity_id != USB_OUT_CLK_ID)
		return -EOPNOTSUPP;
	value = min_t(unsigned, w_length, sizeof supported_rates);
	memcpy(req->buf, &supported_rates, value);
	return value;
}

static int ac_rq_in(struct usb_function *fn, const struct usb_ctrlrequest *cr)
{
	if (cr->bRequest == UAC2_CS_CUR)
		return in_rq_cur(fn, cr);
	if (cr->bRequest == UAC2_CS_RANGE)
		return in_rq_range(fn, cr);
	return -EOPNOTSUPP;
}

/* ep0 completion of the host's SET_CUR sampling frequency (interrupt context). */
static void set_srate_complete(struct usb_ep *ep, struct usb_request *req)
{
	struct audio_dev *agdev = req->context;
	struct cntrl_cur_lay3 c = { 0 };

	if (req->status || agdev != llusbdac_agdev || !agdev || !agdev->bound)
		return;
	memcpy(&c, req->buf, min_t(unsigned, req->actual, sizeof c));
	if (!rate_supported(c.dCUR)) {
		printk_ratelimited(KERN_WARNING "llusbdac: unsupported sample rate %u\n", c.dCUR);
		return;
	}
	agdev->rate = c.dCUR;
	WRITE_ONCE(fb_rate, c.dCUR);
	llusbdac_stats.rate = c.dCUR;
	/* Streaming: change now. Idle: the next SET_INTERFACE starts at this rate. */
	if (agdev->ep_enabled)
		ringbuf_clear(agdev->rate, agdev->bits);
}

static int out_rq_cur(struct usb_function *fn, const struct usb_ctrlrequest *cr)
{
	struct audio_dev *agdev = func_to_agdev(fn);
	struct usb_request *req = fn->config->cdev->req;
	u16 w_index = le16_to_cpu(cr->wIndex);
	u16 w_length = le16_to_cpu(cr->wLength);
	u16 w_value = le16_to_cpu(cr->wValue);
	u8 entity_id = (w_index >> 8) & 0xff;
	u8 control_selector = w_value >> 8;

	if (entity_id != USB_OUT_CLK_ID || control_selector != UAC2_CS_CONTROL_SAM_FREQ)
		return -EOPNOTSUPP;
	req->complete = set_srate_complete;
	req->context = agdev;
	return w_length;
}

static int setup_rq_inf(struct usb_function *fn, const struct usb_ctrlrequest *cr)
{
	struct audio_dev *agdev = func_to_agdev(fn);
	u8 intf = le16_to_cpu(cr->wIndex) & 0xff;

	if (intf != agdev->ac_intf)
		return -EOPNOTSUPP;
	if (cr->bRequestType & USB_DIR_IN)
		return ac_rq_in(fn, cr);
	if (cr->bRequest == UAC2_CS_CUR)
		return out_rq_cur(fn, cr);
	return -EOPNOTSUPP;
}

static int afunc_setup(struct usb_function *fn, const struct usb_ctrlrequest *cr)
{
	struct usb_composite_dev *cdev = fn->config->cdev;
	struct usb_request *req = cdev->req;
	u16 w_length = le16_to_cpu(cr->wLength);
	int value = -EOPNOTSUPP;

	if ((cr->bRequestType & USB_TYPE_MASK) != USB_TYPE_CLASS)
		return -EOPNOTSUPP;
	if ((cr->bRequestType & USB_RECIP_MASK) == USB_RECIP_INTERFACE)
		value = setup_rq_inf(fn, cr);
	if (value >= 0) {
		req->length = value;
		req->zero = value < w_length;
		value = usb_ep_queue(cdev->gadget->ep0, req, GFP_ATOMIC);
		if (value < 0) {
			pr_debug_ratelimited("llusbdac: ep0 queue failed\n");
			req->status = 0;
		}
	}
	return value;
}

/* Undo what audio_bind_config set up. Safe to call more than once. */
static void release_binding(void)
{
	struct audio_dev *agdev = llusbdac_agdev;

	WRITE_ONCE(*p_pf_get_uac2_buf_status, NULL);
	WRITE_ONCE(fb_rate, 0);
	synchronize_sched();   /* musb's frame-start interrupt is done with the callback */
	if (player_running) {
		stop_player();
		player_running = false;
	}
	llusbdac_agdev = NULL;
	kfree(agdev);
	llusbdac_stats.state = 0;
	{
		unsigned l, r;
		player_take_peaks(&l, &r);   /* no stale level for the next session */
	}
}

/* android.c's bind_config for "audio_func": the gadget is being enabled with Sony's USB DAC
 * functions (process context, Android's mutex held). */
int audio_bind_config(struct usb_configuration *cfg)
{
	struct audio_dev *agdev;
	int res;

	if (llusbdac_agdev) {
		if (llusbdac_agdev->bound) {
			pr_err("llusbdac: already bound\n");
			return -EBUSY;
		}
		/* A configuration that failed after this function bound: its unbind_config never ran. */
		release_binding();
	}

	agdev = kzalloc(sizeof *agdev, GFP_KERNEL);
	if (!agdev) {
		res = -ENOMEM;
		goto fail;
	}
	agdev->rate = 44100;
	llusbdac_agdev = agdev;

	/* Once: this kernel resets the string id counter only when the gadget driver goes away, so
	 * an id per bind would run out after about 250 USB DAC mode entries (Sony's f_uac2 does the
	 * same; the original llusbdac took a new one every time). */
	if (strings_fn[0].id == 0) {
		res = usb_string_ids_tab(cfg->cdev, strings_fn);
		if (res)
			goto fail;
	}
	iad_desc.iFunction = strings_fn[STR_ASSOC].id;
	std_ac_if_desc.iInterface = strings_fn[STR_IF_CTRL].id;
	out_clk_src_desc.iClockSource = strings_fn[STR_CLKSRC_OUT].id;
	usb_out_it_desc.iTerminal = strings_fn[STR_USB_IT].id;
	io_out_ot_desc.iTerminal = strings_fn[STR_IO_OT].id;
	std_as_out_if0_desc.iInterface = strings_fn[STR_AS_OUT_ALT0].id;
#define INIT_ALT_DESCRIPTOR(altid) do { \
	std_as_out_if##altid##_desc.iInterface = strings_fn[STR_AS_OUT_ALTN].id; \
	as_out_fmt##altid##_desc.bSubslotSize = alt_params[altid].bSubslotSize; \
	as_out_fmt##altid##_desc.bBitResolution = alt_params[altid].bBitResolution; \
} while (0)
	INIT_ALT_DESCRIPTOR(1);
	INIT_ALT_DESCRIPTOR(2);
	INIT_ALT_DESCRIPTOR(3);

	ringbuf_clear(0, -1);
	res = start_player();
	if (res)
		goto fail;
	player_running = true;

	agdev->func.name = "llusbdac";
	agdev->func.strings = fn_strings;
	agdev->func.bind = afunc_bind;
	agdev->func.unbind = afunc_unbind;
	agdev->func.set_alt = afunc_set_alt;
	agdev->func.get_alt = afunc_get_alt;
	agdev->func.disable = afunc_disable;
	agdev->func.setup = afunc_setup;
	res = usb_add_function(cfg, &agdev->func);   /* calls afunc_bind */
	if (res < 0)
		goto fail;

	WRITE_ONCE(fb_rate, agdev->rate);
	WRITE_ONCE(*p_pf_get_uac2_buf_status, feedback_buffer_status);
	llusbdac_stats.binds++;
	llusbdac_stats.state = 1;
	llusbdac_stats.rate = agdev->rate;
	pr_info("llusbdac: bound (Sony's USB DAC mode)\n");
	return 0;

fail:
	pr_err("llusbdac: bind_config failed (%d)\n", res);
	release_binding();
	return res;
}

/* android.c's unbind_config: the gadget is being disabled (process context). */
void uac2_unbind_config(struct usb_configuration *cfg)
{
	if (!llusbdac_agdev && !player_running)
		return;
	release_binding();
	pr_info("llusbdac: unbound\n");
}

int uac2_init(unsigned fb_low, unsigned fb_high)
{
	IMPORT_KALLSYMS(pf_get_uac2_buf_status);
	IMPORT_KALLSYMS(uac2_netlink_rcv);
	if (!p_pf_get_uac2_buf_status || !p_uac2_netlink_rcv) {
		pr_err("llusbdac: Sony's musb feedback hook not found\n");
		return -ENOENT;
	}
	fb_low_limit = fb_low;
	fb_high_limit = fb_high;
	return 0;
}
