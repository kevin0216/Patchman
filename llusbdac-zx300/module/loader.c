/*
 * llusbdac for the Patchman NW-ZX300 port: module entry, and the swap of Sony's own USB DAC
 * function for this one.
 *
 * Sony's kernel registers its USB Audio Class 2 function with the Android gadget as "audio_func"
 * (supported_functions[8] in drivers/usb/gadget/android.c). Sony's USB DAC mode only writes that
 * name: init.usbcfg.rc ("sys.sony.config=uac") and libUsbMgrServiceFw write
 * "audio_func,adb" to /sys/class/android_usb/android0/functions and enable the gadget. This
 * module puts its own function into that slot under the same name, once, while Sony's is not in
 * use, so Sony's mode binds llusbdac's low-latency path instead. Nothing else changes: no screen,
 * no key handler, no kernel text patch (the original llusbdac's GUI and loader are left out).
 *
 * Derived from llusbdac v3.0 loader.c (https://github.com/zhangboyang/llusbdac, commit eeb31d5,
 * Copyright (C) 2021-2025 Zhang Boyang), which is heavily modified from drivers/usb/gadget/android.c:
 *   Copyright (C) 2008 Google, Inc. Author: Mike Lockwood, Benoit Goby
 *   Copyright (C) 2017 Mediatek Inc.
 * GNU GPL v2.
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/kallsyms.h>
#include <linux/device.h>
#include <linux/slab.h>
#include <linux/mutex.h>
#include <linux/list.h>
#include <linux/usb/composite.h>
#include <linux/workqueue.h>

#include "llusbdac.h"

#define AUDIO_FUNC_INDEX 8
#define AUDIO_FUNC_NAME "audio_func"

/* ---- Sony's android.c: these two structures match the ZX300 kernel (CONFIG_ENABLE_USBCONN=y,
 * USBCONN_SUSPEND_ENABLLE not defined); checked against Sony's NW-ZX300 GPL source. ---- */
struct android_dev {
	struct android_usb_function **functions;
	struct list_head enabled_functions;
	struct usb_composite_dev *cdev;
	struct device *dev;

	bool enabled;
	int disable_depth;
	struct mutex mutex;
	bool connected;
	bool configured;
	bool sw_connected;
	bool sw_configured;
	struct work_struct work;
	char ffs_aliases[256];
	int rezero_cmd;
};

struct android_usb_function {
	char *name;
	void *config;
	struct device *dev;
	char *dev_name;
	struct device_attribute **attributes;
	struct list_head enabled_list;
	int (*init)(struct android_usb_function *, struct usb_composite_dev *);
	void (*cleanup)(struct android_usb_function *);
	void (*enable)(struct android_usb_function *);
	void (*disable)(struct android_usb_function *);
	int (*bind_config)(struct android_usb_function *, struct usb_configuration *);
	void (*unbind_config)(struct android_usb_function *, struct usb_configuration *);
	int (*ctrlrequest)(struct android_usb_function *, struct usb_composite_dev *,
			   const struct usb_ctrlrequest *);
};

static struct class **p_android_class;
static struct android_dev **p__android_dev;
static struct android_usb_function **p_supported_functions;

static struct android_usb_function *sony_function;   /* Sony's audio_func, put back on unload */

/* ---- module parameters ---- */
static unsigned fb_low = 10000 - 5;        /* feedback limits, in 1/10000 of the nominal rate */
module_param(fb_low, uint, 0444);
static unsigned fb_high = 10000 + 5;
module_param(fb_high, uint, 0444);
static unsigned xrun_us = 2000;            /* stop when the DAC has less than this left */
module_param(xrun_us, uint, 0444);
static unsigned target_us = 4000;          /* audio in flight the feedback aims at */
module_param(target_us, uint, 0444);
static unsigned buffer_us = 16000;         /* ALSA buffer and ring buffer size */
module_param(buffer_us, uint, 0444);
static ushort usb_vid = LLUSBDAC_IDVENDOR; /* the host sees this id in USB DAC mode (0: Sony's) */
module_param(usb_vid, ushort, 0444);
static ushort usb_pid = LLUSBDAC_IDPRODUCT;
module_param(usb_pid, ushort, 0444);

struct llusbdac_stats llusbdac_stats;
module_param_named(state, llusbdac_stats.state, uint, 0444);
module_param_named(rate, llusbdac_stats.rate, uint, 0444);
module_param_named(bits, llusbdac_stats.bits, uint, 0444);
module_param_named(streams, llusbdac_stats.streams, uint, 0444);
module_param_named(overruns, llusbdac_stats.overruns, uint, 0444);
module_param_named(underruns, llusbdac_stats.underruns, uint, 0444);
module_param_named(usb_errors, llusbdac_stats.usb_errors, uint, 0444);
module_param_named(pcm_errors, llusbdac_stats.pcm_errors, uint, 0444);
module_param_named(binds, llusbdac_stats.binds, uint, 0444);
module_param_named(sony_fixes, llusbdac_stats.sony_fixes, uint, 0444);

/* One line for Patchman's USB DAC page (read about 25 times a second while it is shown):
 * "bound state rate bits peakL peakR route": the route USB DAC mode uses now (0 llusbdac, 1 Sony's
 * function), llusbdac's state (see llusbdac.h), the host's rate and bits, the largest |sample| per
 * channel sent to the DAC since the previous read on a 32-bit scale (2147483647 = 0 dBFS; reading
 * takes them), and the route setting (the Direct switch: 0 on, 1 off). */
static unsigned route;   /* the route setting, defined below */
static int meter_get(char *buffer, const struct kernel_param *kp)
{
	unsigned l, r;
	player_take_peaks(&l, &r);
	return sprintf(buffer, "%u %u %u %u %u %u %u", llusbdac_stats.route, llusbdac_stats.state,
		       llusbdac_stats.rate, llusbdac_stats.bits, l, r, route);
}
static const struct kernel_param_ops meter_ops = { .get = meter_get };
module_param_cb(meter, &meter_ops, NULL, 0444);
module_param_named(route_bound, llusbdac_stats.route, uint, 0444);

/* A reference held while the function is bound, so the module cannot be removed under it. */
int llusbdac_get_module(void)
{
	return try_module_get(THIS_MODULE) ? 0 : -ENODEV;
}
void llusbdac_put_module(void)
{
	module_put(THIS_MODULE);
}

/* ---- which path Sony's USB DAC mode gets ----
 * route 0 "direct": llusbdac (low latency, straight to the DAC, no Sony sound processing).
 * route 1 "sony":   Sony's own UAC2 function: Sony's USB DAC service plays the stream through
 *                   Sony's sound service (DSEE HX / DSEE Ultimate, EQ and the other effects,
 *                   Sony's format text and level meter), with Sony's buffering (more latency).
 * Taken each time the gadget is enabled with "audio_func". The loader passes the saved choice
 * (route=1 for "sony" in /data/sony-peq/runtime/usb-dac.txt) and gives this file to the player's
 * group; Patchman's Direct switch on the USB DAC screen writes it. Written while USB DAC mode is
 * on with the other route, the gadget is enabled again (as Sony does when it switches), so the new
 * route applies at once; the host sees the device go and come back. */
enum { ROUTE_DIRECT, ROUTE_SONY };
static unsigned route = ROUTE_DIRECT;
static int enabled_route = ROUTE_DIRECT;   /* latched by enable(), for bind and disable */
static int bound_route = -1;               /* what bind_config bound, for unbind_config */

static void reenable_fn(struct work_struct *work)
{
	invoke_sh("F=/sys/class/android_usb/android0; grep -q audio_func $F/functions || exit 0;"
		  "echo 0 > $F/enable; echo 1 > $F/enable; exit 0");
}
static DECLARE_WORK(reenable_work, reenable_fn);

static int route_set(const char *val, const struct kernel_param *kp)
{
	unsigned v;

	if (!strncmp(val, "sony", 4))
		v = ROUTE_SONY;
	else if (!strncmp(val, "direct", 6))
		v = ROUTE_DIRECT;
	else if (kstrtouint(val, 0, &v) || v > 1)
		return -EINVAL;
	route = v;
	if (bound_route >= 0 && bound_route != (int)v)
		schedule_work(&reenable_work);
	return 0;
}
static int route_get(char *buffer, const struct kernel_param *kp)
{
	return sprintf(buffer, "%u", route);
}
static const struct kernel_param_ops route_ops = { .set = route_set, .get = route_get };
module_param_cb(route, &route_ops, NULL, 0664);

/* ---- the files Sony's USB DAC service writes ----
 * libUsbDeviceAudioPlayerService writes f_allow, f_valid, f_start, f_thresh, f_plus and f_minus
 * under f_audio_func/ to tune Sony's own feedback. They go to Sony's own attribute handlers (Sony's
 * variables in android.c), so Sony's route keeps working as stock; llusbdac's feedback ignores
 * them. */
static ssize_t f_show(struct device *dev, struct device_attribute *attr, char *buf);
static ssize_t f_store(struct device *dev, struct device_attribute *attr, const char *buf, size_t size);
static DEVICE_ATTR(f_plus, S_IRUGO | S_IWUSR, f_show, f_store);
static DEVICE_ATTR(f_minus, S_IRUGO | S_IWUSR, f_show, f_store);
static DEVICE_ATTR(f_thresh, S_IRUGO | S_IWUSR, f_show, f_store);
static DEVICE_ATTR(f_start, S_IRUGO | S_IWUSR, f_show, f_store);
static DEVICE_ATTR(f_valid, S_IRUGO | S_IWUSR, f_show, f_store);
static DEVICE_ATTR(f_allow, S_IRUGO | S_IWUSR, f_show, f_store);
static struct device_attribute *audio_function_attributes[] = {
	&dev_attr_f_plus, &dev_attr_f_minus, &dev_attr_f_thresh,
	&dev_attr_f_start, &dev_attr_f_valid, &dev_attr_f_allow,
	NULL
};
static struct device_attribute *sony_attr(struct device_attribute *attr)
{
	struct device_attribute **a;
	if (!sony_function)
		return NULL;
	for (a = sony_function->attributes; a && *a; a++)
		if (!strcmp((*a)->attr.name, attr->attr.name))
			return *a;
	return NULL;
}
static ssize_t f_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct device_attribute *s = sony_attr(attr);
	return s && s->show ? s->show(dev, s, buf) : snprintf(buf, PAGE_SIZE, "0\n");
}
static ssize_t f_store(struct device *dev, struct device_attribute *attr, const char *buf, size_t size)
{
	struct device_attribute *s = sony_attr(attr);
	return s && s->store ? s->store(dev, s, buf, size) : size;
}

/* ---- the function: a switch between llusbdac and Sony's ---- */
static int audio_function_bind_config(struct android_usb_function *f, struct usb_configuration *c)
{
	int err;

	if (llusbdac_get_module())
		return -ENODEV;
	if (enabled_route == ROUTE_SONY && sony_function && sony_function->bind_config) {
		err = sony_function->bind_config(sony_function, c);
		if (!err) {
			sonyfix_bound(c);
			bound_route = ROUTE_SONY;
			llusbdac_stats.route = ROUTE_SONY;
			pr_info("llusbdac: USB DAC mode through Sony's sound processing (Sony's function)\n");
			return 0;
		}
	} else {
		err = audio_bind_config(c);
		if (!err) {
			bound_route = ROUTE_DIRECT;
			llusbdac_stats.route = ROUTE_DIRECT;
			return 0;
		}
	}
	llusbdac_put_module();
	return err;
}
static void audio_function_unbind_config(struct android_usb_function *f, struct usb_configuration *c)
{
	if (bound_route == ROUTE_SONY) {
		sonyfix_unbound();
		if (sony_function->unbind_config)
			sony_function->unbind_config(sony_function, c);
	} else if (bound_route == ROUTE_DIRECT) {
		uac2_unbind_config(c);
	} else {
		return;
	}
	bound_route = -1;
	llusbdac_put_module();
}

/* Direct route: the original llusbdac's USB id, so a host does not apply a driver it bound to
 * Sony's USB DAC id (Windows with Sony's driver installed) to these descriptors. Sony's route
 * keeps Sony's id. Android's enable_store copies the ids from its own descriptor before calling
 * enable(), so this lasts one enable. */
static u16 saved_vid, saved_pid;
static bool ids_changed;
static void audio_function_enable(struct android_usb_function *f)
{
	struct usb_composite_dev *cdev = (*p__android_dev)->cdev;

	enabled_route = route ? ROUTE_SONY : ROUTE_DIRECT;
	if (enabled_route == ROUTE_SONY) {
		if (sony_function && sony_function->enable)
			sony_function->enable(sony_function);
		return;
	}
	if (!cdev || !usb_vid || !usb_pid)
		return;
	saved_vid = cdev->desc.idVendor;
	saved_pid = cdev->desc.idProduct;
	cdev->desc.idVendor = cpu_to_le16(usb_vid);
	cdev->desc.idProduct = cpu_to_le16(usb_pid);
	ids_changed = true;
}
static void audio_function_disable(struct android_usb_function *f)
{
	struct usb_composite_dev *cdev = (*p__android_dev)->cdev;

	if (enabled_route == ROUTE_SONY && sony_function && sony_function->disable)
		sony_function->disable(sony_function);
	if (!cdev || !ids_changed)
		return;
	cdev->desc.idVendor = saved_vid;
	cdev->desc.idProduct = saved_pid;
	ids_changed = false;
}

static struct android_usb_function audio_function = {
	.name		= AUDIO_FUNC_NAME,
	.bind_config	= audio_function_bind_config,
	.unbind_config	= audio_function_unbind_config,
	.attributes	= audio_function_attributes,
	.enable		= audio_function_enable,
	.disable	= audio_function_disable,
};

/* android.c's android_init_functions() and android_cleanup_functions() for one slot. */
static int android_init_one_function(struct android_usb_function *f, int index)
{
	struct android_dev *dev = *p__android_dev;
	struct device_attribute **attrs;
	int err = 0;

	f->dev_name = kasprintf(GFP_KERNEL, "f_%s", f->name);
	if (!f->dev_name)
		return -ENOMEM;
	f->dev = device_create(*p_android_class, dev->dev, MKDEV(0, index), f, f->dev_name);
	if (IS_ERR(f->dev)) {
		err = PTR_ERR(f->dev);
		f->dev = NULL;
		goto err_name;
	}
	if (f->init) {
		err = f->init(f, NULL);   /* Sony's audio_function_init only logs */
		if (err)
			goto err_dev;
	}
	for (attrs = f->attributes; attrs && *attrs && !err; attrs++)
		err = device_create_file(f->dev, *attrs);
	if (err)
		goto err_dev;
	return 0;
err_dev:
	device_destroy(*p_android_class, f->dev->devt);
	f->dev = NULL;
err_name:
	kfree(f->dev_name);
	f->dev_name = NULL;
	return err;
}
static void android_cleanup_one_function(struct android_usb_function *f)
{
	if (f->dev) {
		device_destroy(*p_android_class, f->dev->devt);
		f->dev = NULL;
		kfree(f->dev_name);
		f->dev_name = NULL;
	}
	if (f->cleanup)
		f->cleanup(f);
}

static bool function_listed(struct android_dev *dev, struct android_usb_function *f)
{
	struct android_usb_function *it;
	list_for_each_entry(it, &dev->enabled_functions, enabled_list)
		if (it == f)
			return true;
	return false;
}

static int __init llusbdac_init(void)
{
	struct android_dev *dev;
	struct android_usb_function *old;
	int err;

	IMPORT_KALLSYMS(android_class);
	IMPORT_KALLSYMS(_android_dev);
	IMPORT_KALLSYMS(supported_functions);
	if (!p_android_class || !p__android_dev || !p_supported_functions || !*p_android_class) {
		pr_err("llusbdac: Sony's android gadget symbols not found\n");
		return -ENOENT;
	}
	dev = *p__android_dev;
	if (!dev || !dev->cdev) {
		pr_err("llusbdac: android gadget not set up\n");
		return -ENODEV;
	}
	old = p_supported_functions[AUDIO_FUNC_INDEX];
	if (!old || !old->name || strcmp(old->name, AUDIO_FUNC_NAME) != 0) {
		pr_err("llusbdac: slot %d is not Sony's %s\n", AUDIO_FUNC_INDEX, AUDIO_FUNC_NAME);
		return -ENODEV;
	}
	if (fb_low > 10000 || fb_high < 10000 || !target_us || xrun_us >= buffer_us ||
	    target_us >= buffer_us || buffer_us < 4000 || buffer_us > 100000) {
		pr_err("llusbdac: bad parameters\n");
		return -EINVAL;
	}
	err = uac2_init(fb_low, fb_high);
	if (err)
		return err;
	err = player_init(xrun_us, target_us, buffer_us);
	if (err)
		return err;

	mutex_lock(&dev->mutex);
	if (function_listed(dev, old)) {
		/* Sony's function is selected (USB DAC mode now): swapping it would pull it from under
		 * the gadget. The launcher loads this module at start-up, before that can happen. */
		pr_err("llusbdac: Sony's USB DAC function is in use; not loaded\n");
		err = -EBUSY;
		goto out;
	}
	android_cleanup_one_function(old);
	p_supported_functions[AUDIO_FUNC_INDEX] = &audio_function;
	err = android_init_one_function(&audio_function, AUDIO_FUNC_INDEX);
	if (err) {
		pr_err("llusbdac: could not register the function (%d); Sony's is back\n", err);
		p_supported_functions[AUDIO_FUNC_INDEX] = old;
		android_init_one_function(old, AUDIO_FUNC_INDEX);
		goto out;
	}
	sony_function = old;
	pr_info("llusbdac: Sony's USB DAC mode now uses llusbdac (usb id %04x:%04x)\n", usb_vid, usb_pid);
out:
	mutex_unlock(&dev->mutex);
	if (err)
		player_exit();
	return err;
}

/* Runs only while the function is not bound (bound, it holds a module reference). */
static void __exit llusbdac_exit(void)
{
	struct android_dev *dev = *p__android_dev;

	mutex_lock(&dev->mutex);
	/* Selected but not bound (functions written, gadget off): Sony's takes its list place. */
	if (function_listed(dev, &audio_function)) {
		audio_function_disable(&audio_function);
		list_replace(&audio_function.enabled_list, &sony_function->enabled_list);
	}
	android_cleanup_one_function(&audio_function);
	p_supported_functions[AUDIO_FUNC_INDEX] = sony_function;
	if (android_init_one_function(sony_function, AUDIO_FUNC_INDEX))
		pr_err("llusbdac: Sony's function files could not be made again\n");
	mutex_unlock(&dev->mutex);
	cancel_work_sync(&reenable_work);
	player_exit();
	pr_info("llusbdac: unloaded; Sony's USB DAC function is back\n");
}

module_init(llusbdac_init);
module_exit(llusbdac_exit);
MODULE_DESCRIPTION("llusbdac: low-latency USB DAC for Sony's USB DAC mode (Patchman NW-ZX300)");
MODULE_LICENSE("GPL");
