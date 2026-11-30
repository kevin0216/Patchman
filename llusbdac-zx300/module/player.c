/*
 * llusbdac for the Patchman NW-ZX300 port: the in-kernel ALSA player that writes the USB audio
 * straight to the DAC (/dev/snd/pcmC0D0p, cxd3778gf hires out), as "Direct Source" would.
 *
 * Derived from llusbdac v3.0 player.c (https://github.com/zhangboyang/llusbdac, commit eeb31d5,
 * Copyright (C) 2021-2025 Zhang Boyang), GNU GPL v2.
 *
 * What the port changes (see README.md):
 *  - No panic(), BUG_ON() or unchecked pointer. Any ALSA failure (open, setup, prepare, a write
 *    that keeps failing) closes the DAC, counts a pcm_error, and tries again after a pause; the
 *    USB side keeps running meanwhile and drops what it cannot place.
 *  - The DAC is opened non-blocking: a busy DAC (Sony's sound service still holding it) used to
 *    block the thread in open() for good, and with it Sony's USB mode switch (the gadget mutex).
 *  - The ring buffers are allocated once, at load (vmalloc); the original allocated 2 x 144 KiB of
 *    contiguous memory on every gadget enable, without checking, and wrote through NULL in the
 *    USB interrupt when the allocation failed.
 *  - The PCM pointer the interrupt paths read is guarded by a lock taken around the close, so a
 *    disconnect cannot free it under them; and they only use it for the buffer it was set up for.
 *  - Stopping first stops the PCM, which wakes a write that waits on a stalled DAC (ALSA would
 *    wait 10 s with the gadget mutex held).
 *  - The debug histories (and their dumps with interrupts off, on every underrun), the CRC32 and
 *    the screen are gone. Sleeps are interruptible (kthreads take no signals).
 *  - The CPU frequency is locked to the highest for the USB DAC session (bind to unbind), from a
 *    work item (not in the gadget's bind with its mutex held), and the previous limits are put
 *    back. Per stream, its change of clock at the start of each stream cost an underrun.
 *  - A stream (and each restart after an underrun) starts at the target latency: audio that piled
 *    up while the DAC was being set up is dropped, instead of being played 16 ms late until the
 *    feedback (at most 0.05 %) slowly brought it down.
 */
#include <linux/module.h>
#include <linux/kthread.h>
#include <linux/kallsyms.h>
#include <linux/slab.h>
#include <linux/vmalloc.h>
#include <linux/fs.h>
#include <linux/kmod.h>
#include <linux/delay.h>
#include <linux/workqueue.h>
#include <linux/rtpm_prio.h>
#include <sound/core.h>
#include <sound/pcm.h>
#include <sound/pcm_params.h>

#include "llusbdac.h"

static const char devpath[] = "/dev/snd/pcmC0D0p";

static struct task_struct *player_thread;
static bool player_stopping;

static unsigned xrun_us;   /* when hw_buffered < xrun_us, xrun occurs */
static unsigned target_us; /* optimal value of inflight_frames */
static unsigned buffer_us; /* max value of rb_buffered */
static unsigned rb_size;   /* ring buffer size in bytes */

#define PERIOD_TIME 1000   /* us */
#define RETRY_MS 500       /* pause after an ALSA failure */
#define MAX_WRITE_ERRORS 20

static inline void set_mask(struct snd_pcm_hw_params *params, int var, unsigned int val)
{
	struct snd_mask *m = hw_param_mask(params, var);
	memset(m, 0, sizeof(*m));
	snd_mask_set(m, val);
}
static inline void set_interval(struct snd_pcm_hw_params *params, int var, unsigned int val)
{
	struct snd_interval *i = hw_param_interval(params, var);
	memset(i, 0, sizeof(*i));
	i->min = i->max = val;
	i->integer = 1;
}

static inline void calc_period_info(unsigned sample_rate,
	unsigned *xrun_frames, unsigned *target_frames, unsigned *buffer_frames,
	unsigned *period_frames, unsigned *period_count)
{
	*period_frames = div_u64((u64)sample_rate * PERIOD_TIME, 1000000);
	*xrun_frames = div_u64((u64)sample_rate * xrun_us, 1000000);
	*target_frames = div_u64((u64)sample_rate * target_us, 1000000);
	*period_count = buffer_us / PERIOD_TIME;
	*buffer_frames = *period_count * *period_frames;
}
static inline unsigned bytes_per_sample(unsigned bits)
{
	return bits == 16 ? 2 : 4;
}
static inline unsigned frame_bytes(unsigned bits)
{
	return 2 /* channels */ * bytes_per_sample(bits);
}
static inline unsigned f2bytes(unsigned frames, unsigned bits)
{
	return frames * frame_bytes(bits);
}
static inline unsigned bytes2f(unsigned bytes, unsigned bits)
{
	return bytes / frame_bytes(bits);
}

typedef struct {
	void *buf;
	unsigned bufsz;
	unsigned cap;

	u64 n_read;    /* consumer only */
	unsigned head;
	u64 n_write;   /* producer only */
	unsigned tail;

	int pcm_valid;            /* the PCM is set up for this buffer */
	unsigned inflight_at_isr;

	unsigned sample_rate, sample_bits;
	unsigned xrun_frames, target_frames, buffer_frames;
	unsigned period_frames, period_count;
} ringbuf_t;
static ringbuf_t ringbuf[2];
#define another_ringbuf(b) (&ringbuf[((b) - ringbuf) ^ 1])

static DEFINE_SPINLOCK(bufptr_lock);
static ringbuf_t *writer_buf, *reader_buf;   /* protected by bufptr_lock */
static DECLARE_WAIT_QUEUE_HEAD(ringbuf_wq);

/* The open PCM, for the interrupt paths (USB completion, musb's feedback, the DAC's period
 * interrupt). pcm_lock is taken before the stream lock, never inside it. */
static DEFINE_SPINLOCK(pcm_lock);
static struct snd_pcm_substream *pcm_substream;
static s64 inflight_fixup;   /* protected by pcm_lock */

/* level meter: the largest |sample| per channel since the last read, 32-bit scale */
static unsigned peak_l, peak_r;
void player_take_peaks(unsigned *left, unsigned *right)
{
	*left = xchg(&peak_l, 0);
	*right = xchg(&peak_r, 0);
}
static void update_peaks(const void *data, unsigned bytes, unsigned bits)
{
	unsigned l = 0, r = 0, i;

	if (bits == 16) {
		const s16 *p = data;
		for (i = 0; i + 1 < bytes / 2; i += 2) {
			unsigned a = abs(p[i]), b = abs(p[i + 1]);
			if (a > l) l = a;
			if (b > r) r = b;
		}
		l <<= 16;
		r <<= 16;
	} else {
		const s32 *p = data;
		for (i = 0; i + 1 < bytes / 4; i += 2) {
			s32 x = p[i], y = p[i + 1];
			unsigned a = x == INT_MIN ? INT_MAX : abs(x), b = y == INT_MIN ? INT_MAX : abs(y);
			if (a > l) l = a;
			if (b > r) r = b;
		}
	}
	if (l > READ_ONCE(peak_l))
		WRITE_ONCE(peak_l, l);
	if (r > READ_ONCE(peak_r))
		WRITE_ONCE(peak_r, r);
}

static inline bool should_stop(void)
{
	return kthread_should_stop() || READ_ONCE(player_stopping);
}

/* Bytes pushed into wb and not yet played. Interrupt context. */
static unsigned get_inflight(ringbuf_t *wb, unsigned size, int *is_running)
{
	s64 inflight = -1;
	unsigned long flags;
	struct snd_pcm_substream *substream;

	spin_lock_irqsave(&pcm_lock, flags);
	substream = pcm_substream;
	if (substream && smp_load_acquire(&wb->pcm_valid)) {
		struct snd_pcm_runtime *runtime;
		snd_pcm_stream_lock(substream);
		runtime = substream->runtime;
		if (runtime && runtime->status->state == SNDRV_PCM_STATE_RUNNING) {
			u64 hw_ptr64 = f2bytes(runtime->hw_ptr_wrap + runtime->status->hw_ptr, wb->sample_bits);
			inflight = (s64)wb->n_write - (s64)hw_ptr64 + inflight_fixup;
		}
		snd_pcm_stream_unlock(substream);
	}
	spin_unlock_irqrestore(&pcm_lock, flags);

	if (is_running)
		*is_running = inflight >= 0;
	if (inflight < 0 || (u64)inflight < size)
		return size;   /* not running, or the consumer has not caught up with the hardware */
	if ((u64)inflight > wb->cap)
		return wb->cap;
	return (unsigned)inflight;
}

/* Player thread, after PREPARE: played-bytes origin for rb. */
static void reset_inflight(ringbuf_t *rb)
{
	unsigned long flags;
	struct snd_pcm_substream *substream;

	spin_lock_irqsave(&pcm_lock, flags);
	substream = pcm_substream;
	if (substream) {
		struct snd_pcm_runtime *runtime;
		snd_pcm_stream_lock(substream);
		runtime = substream->runtime;
		if (runtime)
			inflight_fixup = (s64)f2bytes(runtime->hw_ptr_wrap + runtime->status->hw_ptr, rb->sample_bits) - (s64)rb->n_read;
		snd_pcm_stream_unlock(substream);
	}
	spin_unlock_irqrestore(&pcm_lock, flags);
}

/* producer: feedback (musb's frame-start interrupt) */
int ringbuf_report(unsigned *inflight_frames, unsigned *target_frames)
{
	ringbuf_t *wb = READ_ONCE(writer_buf);
	unsigned at_isr;

	if (!wb || !wb->buf || !wb->sample_bits || wb->sample_bits == -1)
		return 0;
	at_isr = READ_ONCE(wb->inflight_at_isr);
	if (at_isr == -1)
		return 0;
	*inflight_frames = bytes2f(at_isr, wb->sample_bits);
	*target_frames = wb->target_frames;
	return 1;
}

/* A new buffer for the producer (rate 0: idle; bits -1: off). Any context. */
void ringbuf_clear(unsigned sample_rate, unsigned sample_bits)
{
	ringbuf_t b;
	unsigned long flags;

	if (!ringbuf[0].buf)
		return;
	memset(&b, 0, sizeof(b));
	b.inflight_at_isr = -1;
	calc_period_info(sample_rate, &b.xrun_frames, &b.target_frames, &b.buffer_frames, &b.period_frames, &b.period_count);
	b.sample_rate = sample_rate;
	b.sample_bits = sample_bits;
	b.cap = (sample_bits && sample_bits != -1) ? f2bytes(b.buffer_frames, sample_bits) : 0;

	spin_lock_irqsave(&bufptr_lock, flags);
	writer_buf = another_ringbuf(reader_buf);
	b.buf = writer_buf->buf;
	b.bufsz = writer_buf->bufsz;
	if (b.cap >= b.bufsz)
		b.cap = 0;   /* cannot happen with the sizes from player_init */
	*writer_buf = b;
	spin_unlock_irqrestore(&bufptr_lock, flags);

	wake_up(&ringbuf_wq);
	pr_debug("llusbdac: ringbuf_clear %u Hz %d bits cap %u\n", sample_rate, (int)sample_bits, b.cap);
}

/* producer: USB completion (interrupt context). Returns the bytes taken. */
unsigned ringbuf_push(const void *data, unsigned len)
{
	ringbuf_t *wb = writer_buf;
	unsigned head, tail, size, inflight, room, fb;

	if (!wb || !wb->buf || !wb->cap)
		return 0;
	head = READ_ONCE(wb->head);
	tail = wb->tail;
	size = (tail - head + wb->bufsz) % wb->bufsz;
	if (size > wb->cap)
		return 0;
	inflight = get_inflight(wb, size, NULL);
	room = wb->cap - inflight;
	fb = frame_bytes(wb->sample_bits);
	room -= room % fb;
	len = min(len, room);
	if (len) {
		unsigned l1 = min(len, wb->bufsz - tail);
		unsigned l2 = len - l1;
		memcpy(wb->buf + tail, data, l1);
		memcpy(wb->buf, data + l1, l2);
		smp_store_release(&wb->tail, (tail + len) % wb->bufsz);
		wb->n_write += len;
		wake_up(&ringbuf_wq);
	}
	return len;
}

/* consumer */
static unsigned ringbuf_peek(void **d1, unsigned *l1, void **d2, unsigned *l2)
{
	ringbuf_t *rb = reader_buf;
	unsigned head = rb->head;
	unsigned tail = smp_load_acquire(&rb->tail);
	unsigned size = (tail - head + rb->bufsz) % rb->bufsz;

	*l1 = min(rb->bufsz - head, size);
	*l2 = size - *l1;
	*d1 = rb->buf + head;
	*d2 = rb->buf;
	return tail;
}
static void ringbuf_pop(unsigned len)
{
	ringbuf_t *rb = reader_buf;
	smp_store_release(&rb->head, (rb->head + len) % rb->bufsz);
	rb->n_read += len;
}
/* Takes the producer's newest buffer. Returns 1 if its format differs. */
static int ringbuf_param(unsigned *sample_rate, unsigned *sample_bits)
{
	unsigned long flags;
	ringbuf_t *rb;
	int changed;

	spin_lock_irqsave(&bufptr_lock, flags);
	reader_buf = writer_buf;
	spin_unlock_irqrestore(&bufptr_lock, flags);
	rb = reader_buf;
	changed = *sample_rate != rb->sample_rate || *sample_bits != rb->sample_bits;
	*sample_rate = rb->sample_rate;
	*sample_bits = rb->sample_bits;
	return changed;
}

/* The DAC's period interrupt (runtime->transfer_ack_end, called outside the stream lock): the
 * in-flight amount the feedback steers by. */
static void audio_isr_hook(struct snd_pcm_substream *substream)
{
	ringbuf_t *wb = READ_ONCE(writer_buf);
	unsigned head, tail, size, inflight;
	int is_running;

	if (!wb || !wb->buf || !smp_load_acquire(&wb->pcm_valid))
		return;
	head = READ_ONCE(wb->head);
	tail = wb->tail;
	size = (tail - head + wb->bufsz) % wb->bufsz;
	inflight = get_inflight(wb, size, &is_running);
	if (is_running)
		WRITE_ONCE(wb->inflight_at_isr, inflight);
}

static void try_make_kernel_more_real_time(void)
{
	static void (*p___purge_vmap_area_lazy)(unsigned long *start, unsigned long *end, int sync, int force_flush);
	unsigned long start = ULONG_MAX, end = 0;

	IMPORT_KALLSYMS(__purge_vmap_area_lazy);
	if (p___purge_vmap_area_lazy)
		p___purge_vmap_area_lazy(&start, &end, 0, 0);   /* don't be lazy :) (llusbdac) */
}

/* ---- CPU frequency: the highest while streaming, then the previous limits ---- */
void invoke_sh(char *script)
{
	char *argv[] = { "/xbin/busybox", "sh", "-c", script, NULL };
	char *envp[] = { "HOME=/", "TERM=linux", "PATH=/xbin:/bin:/sbin:/system/bin", NULL };
	call_usermodehelper(argv[0], argv, envp, UMH_WAIT_PROC);
}
#define CPUFREQ "/sys/devices/system/cpu/cpu0/cpufreq"
#define CPUFREQ_SAVE "/tmp/llusbdac.cpufreq"
/* Applied by a work item, so the player never waits for the shell (audio would pile up at the
 * start of a stream); one work item runs once at a time, so the changes stay in order. */
static bool freq_want, freq_applied;
static void cpufreq_work_fn(struct work_struct *work)
{
	bool want = READ_ONCE(freq_want);

	if (want == freq_applied)
		return;
	freq_applied = want;
	if (want)
		invoke_sh(
			"exec >/dev/null 2>&1; F=" CPUFREQ ";"
			"[ -f " CPUFREQ_SAVE " ] || echo $(cat $F/scaling_min_freq) $(cat $F/scaling_max_freq) > " CPUFREQ_SAVE ";"
			"M=$(tr ' ' '\\n' < $F/scaling_available_frequencies | sed '/^$/d' | sort -n | tail -n1);"
			"[ -n \"$M\" ] && echo $M > $F/scaling_max_freq && echo $M > $F/scaling_min_freq;"
			"exit 0");
	else
		invoke_sh(
			"exec >/dev/null 2>&1; F=" CPUFREQ ";"
			"if [ -f " CPUFREQ_SAVE " ]; then read MIN MAX < " CPUFREQ_SAVE ";"
			"  [ -n \"$MIN\" ] && echo $MIN > $F/scaling_min_freq; [ -n \"$MAX\" ] && echo $MAX > $F/scaling_max_freq;"
			"  rm -f " CPUFREQ_SAVE "; fi;"
			"exit 0");
}
static DECLARE_WORK(cpufreq_work, cpufreq_work_fn);
static void lock_cpufreq(bool on)
{
	if (READ_ONCE(freq_want) == on)
		return;
	WRITE_ONCE(freq_want, on);
	schedule_work(&cpufreq_work);
}

/* ---- the PCM ---- */
static struct file *pcm_file;

#define pcm_ioctl(cmd, arg) snd_pcm_kernel_ioctl(((struct snd_pcm_file *)pcm_file->private_data)->substream, cmd, arg)

static void pcm_close(void)
{
	unsigned long flags;
	struct file *f = pcm_file;

	if (!f)
		return;
	pcm_ioctl(SNDRV_PCM_IOCTL_DROP, NULL);
	spin_lock_irqsave(&pcm_lock, flags);
	pcm_substream = NULL;
	spin_unlock_irqrestore(&pcm_lock, flags);
	pcm_file = NULL;
	filp_close(f, NULL);
	pr_info("llusbdac: DAC closed\n");
}

static int pcm_open(void)
{
	struct file *f;
	struct snd_pcm_substream *substream;
	unsigned long flags;

	if (pcm_file)
		return 0;
	/* Non-blocking: a busy DAC returns -EBUSY at once (a blocking open waits for it forever). */
	f = filp_open(devpath, O_RDWR | O_NONBLOCK, 0);
	if (IS_ERR(f)) {
		printk_ratelimited(KERN_WARNING "llusbdac: %s not opened (%ld)\n", devpath, PTR_ERR(f));
		return PTR_ERR(f);
	}
	if (!f->private_data || !((struct snd_pcm_file *)f->private_data)->substream) {
		filp_close(f, NULL);
		return -ENODEV;
	}
	substream = ((struct snd_pcm_file *)f->private_data)->substream;
	/* writes block again (they wait for room, as the original's did) */
	spin_lock(&f->f_lock);
	f->f_flags &= ~O_NONBLOCK;
	spin_unlock(&f->f_lock);
	substream->f_flags &= ~O_NONBLOCK;
	substream->runtime->transfer_ack_end = audio_isr_hook;
	pcm_file = f;
	spin_lock_irqsave(&pcm_lock, flags);
	pcm_substream = substream;
	spin_unlock_irqrestore(&pcm_lock, flags);
	pr_info("llusbdac: DAC opened\n");
	return 0;
}

/* Wakes a write that waits for the DAC (stalled hardware): it returns -EPIPE. */
static void pcm_kick(void)
{
	unsigned long flags;
	struct snd_pcm_substream *substream;

	spin_lock_irqsave(&pcm_lock, flags);
	substream = pcm_substream;
	if (substream) {
		snd_pcm_stream_lock(substream);
		if (substream->runtime && snd_pcm_running(substream))
			snd_pcm_stop(substream, SNDRV_PCM_STATE_XRUN);
		snd_pcm_stream_unlock(substream);
	}
	spin_unlock_irqrestore(&pcm_lock, flags);
}

/* HW and SW parameters for rb's format. 0 on success. */
static int pcm_setup(ringbuf_t *rb)
{
	static struct snd_pcm_hw_params hw;
	static struct snd_pcm_sw_params sw;
	int ttstamp = SNDRV_PCM_TSTAMP_TYPE_MONOTONIC;
	int err;

	pcm_ioctl(SNDRV_PCM_IOCTL_DROP, NULL);
	err = pcm_ioctl(SNDRV_PCM_IOCTL_TTSTAMP, &ttstamp);
	if (err)
		return err;

	memset(&hw, 0, sizeof(hw));
	_snd_pcm_hw_params_any(&hw);
	hw.flags |= SNDRV_PCM_HW_PARAMS_NORESAMPLE;
	set_mask(&hw, SNDRV_PCM_HW_PARAM_ACCESS, SNDRV_PCM_ACCESS_RW_INTERLEAVED);
	set_mask(&hw, SNDRV_PCM_HW_PARAM_FORMAT, rb->sample_bits != 16 ? SNDRV_PCM_FORMAT_S32_LE : SNDRV_PCM_FORMAT_S16_LE);
	set_interval(&hw, SNDRV_PCM_HW_PARAM_CHANNELS, 2);
	set_interval(&hw, SNDRV_PCM_HW_PARAM_RATE, rb->sample_rate);
	set_interval(&hw, SNDRV_PCM_HW_PARAM_PERIOD_SIZE, rb->period_frames);
	set_interval(&hw, SNDRV_PCM_HW_PARAM_PERIODS, rb->period_count);
	err = pcm_ioctl(SNDRV_PCM_IOCTL_HW_PARAMS, &hw);
	if (err)
		return err;
	if (hw_param_interval(&hw, SNDRV_PCM_HW_PARAM_PERIOD_SIZE)->min != rb->period_frames ||
	    hw_param_interval(&hw, SNDRV_PCM_HW_PARAM_BUFFER_SIZE)->min != rb->buffer_frames)
		return -EINVAL;

	memset(&sw, 0, sizeof(sw));
	sw.proto = SNDRV_PCM_VERSION;
	sw.tstamp_mode = SNDRV_PCM_TSTAMP_NONE;
	sw.tstamp_type = ttstamp;
	sw.period_step = 1;
	sw.avail_min = rb->period_frames;
	sw.xfer_align = 1;
	sw.start_threshold = rb->target_frames;
	sw.stop_threshold = rb->buffer_frames - rb->xrun_frames;
	sw.boundary = rb->buffer_frames;
	while (sw.boundary * 2 <= LONG_MAX - rb->buffer_frames)
		sw.boundary *= 2;
	return pcm_ioctl(SNDRV_PCM_IOCTL_SW_PARAMS, &sw);
}

/* Interruptible waits: a kthread takes no signals, and a long uninterruptible sleep would count
 * as load. */
#define wait_ring(cond) wait_event_interruptible(ringbuf_wq, (cond) || should_stop())
static void pause_ms(unsigned ms)
{
	wait_event_interruptible_timeout(ringbuf_wq, writer_buf != reader_buf || should_stop(), msecs_to_jiffies(ms));
}

enum { STREAM_STOP, STREAM_CHANGED, STREAM_FAILED };

/* Plays reader_buf until the format changes, the thread stops or ALSA keeps failing. */
static int stream(unsigned *cur_rate, unsigned *cur_bits)
{
	unsigned wait_bytes;
	int errors = 0;

prepare:
	if (pcm_ioctl(SNDRV_PCM_IOCTL_PREPARE, NULL))
		return STREAM_FAILED;
	wait_bytes = f2bytes(reader_buf->target_frames, reader_buf->sample_bits) - 1;
	{
		/* Start at the target: what piled up while the DAC was set up (or before an underrun)
		 * beyond it is dropped, oldest first, rather than played as latency. */
		void *d1, *d2;
		unsigned l1, l2, fb = frame_bytes(reader_buf->sample_bits);
		ringbuf_peek(&d1, &l1, &d2, &l2);
		if (l1 + l2 > wait_bytes + 1) {
			unsigned skip = l1 + l2 - (wait_bytes + 1);
			ringbuf_pop(skip - skip % fb);
		}
	}
	reset_inflight(reader_buf);

	for (;;) {
		void *d1, *d2;
		unsigned l1, l2, len, old_tail, result_bytes;
		static struct snd_xferi xferi;
		int ret;

		old_tail = ringbuf_peek(&d1, &l1, &d2, &l2);
		len = l1 + l2;
		wait_ring(len > wait_bytes || writer_buf != reader_buf || READ_ONCE(reader_buf->tail) != old_tail);
		if (should_stop())
			return STREAM_STOP;
		if (writer_buf != reader_buf) {
			ringbuf_t *old = reader_buf;
			unsigned long flags;
			if (ringbuf_param(cur_rate, cur_bits))
				return STREAM_CHANGED;
			/* Same format again (the host repeated SET_CUR or SET_INTERFACE): keep playing.
			 * What the old buffer sent to ALSA still counts as in flight. */
			spin_lock_irqsave(&pcm_lock, flags);
			inflight_fixup += (s64)old->n_read;
			spin_unlock_irqrestore(&pcm_lock, flags);
			smp_store_release(&reader_buf->pcm_valid, 1);
			continue;
		}
		if (len <= wait_bytes)
			continue;
		if (wait_bytes > 0 && l2 > 0) {
			/* before the start threshold: put d2 after d1, to work around an ALSA bug (llusbdac) */
			memcpy(d1 + l1, d2, l2);
			l1 += l2;
		}
		wait_bytes = 0;

		memset(&xferi, 0, sizeof(xferi));
		xferi.buf = d1;
		xferi.frames = bytes2f(l1, reader_buf->sample_bits);
		ret = pcm_ioctl(SNDRV_PCM_IOCTL_WRITEI_FRAMES, &xferi);
		if (ret < 0) {
			if (should_stop())
				return STREAM_STOP;
			llusbdac_stats.underruns++;
			printk_ratelimited(KERN_INFO "llusbdac: underrun (%d), %u so far\n", ret, llusbdac_stats.underruns);
			if (++errors > MAX_WRITE_ERRORS)
				return STREAM_FAILED;
			goto prepare;
		}
		errors = 0;
		result_bytes = f2bytes(xferi.result, reader_buf->sample_bits);
		update_peaks(d1, result_bytes, reader_buf->sample_bits);
		ringbuf_pop(result_bytes);
		llusbdac_stats.state = 3;
		try_make_kernel_more_real_time();
	}
}

static int player_thread_fn(void *data)
{
	struct sched_param param = { .sched_priority = RTPM_PRIO_AUDIO_PLAYBACK };
	unsigned cur_rate = 0, cur_bits = -1;

	sched_setscheduler(current, SCHED_RR, &param);
	pr_info("llusbdac: player started\n");

	while (!should_stop()) {
		int r;

		if (writer_buf != reader_buf)
			ringbuf_param(&cur_rate, &cur_bits);

		if (cur_bits == -1) {             /* off: disconnected or not configured */
			pcm_close();
			wait_ring(writer_buf != reader_buf);
			continue;
		}
		if (cur_rate == 0 || cur_bits == 0) {   /* idle: keep the DAC open for a quick start */
			if (pcm_open())
				pause_ms(RETRY_MS);
			else
				wait_ring(writer_buf != reader_buf);
			continue;
		}

		/* the host is streaming */
		if (pcm_open() || pcm_setup(reader_buf)) {
			llusbdac_stats.pcm_errors++;
			printk_ratelimited(KERN_WARNING "llusbdac: DAC setup failed (%u Hz, %u bits)\n", cur_rate, cur_bits);
			pcm_close();
			pause_ms(RETRY_MS);
			continue;   /* same format: tried again; a new one: taken at the top */
		}
		smp_store_release(&reader_buf->pcm_valid, 1);
		r = stream(&cur_rate, &cur_bits);
		pcm_ioctl(SNDRV_PCM_IOCTL_DROP, NULL);
		if (r == STREAM_FAILED) {
			llusbdac_stats.pcm_errors++;
			printk_ratelimited(KERN_WARNING "llusbdac: DAC keeps failing; reopening\n");
			pcm_close();
			pause_ms(RETRY_MS);
		}
		if (llusbdac_stats.state == 3)
			llusbdac_stats.state = 2;
	}

	pcm_close();
	pr_info("llusbdac: player stopped\n");
	/* kthread_stop() may not have been called yet (player_stopping): wait for it */
	while (!kthread_should_stop()) {
		set_current_state(TASK_INTERRUPTIBLE);
		if (!kthread_should_stop())
			schedule();
		__set_current_state(TASK_RUNNING);
	}
	return 0;
}

/* Process context (bind). */
int start_player(void)
{
	struct task_struct *t;

	if (player_thread)
		return 0;
	if (!ringbuf[0].buf)
		return -ENOMEM;
	WRITE_ONCE(player_stopping, false);
	t = kthread_create(player_thread_fn, NULL, "llusbdac_player");
	if (IS_ERR(t))
		return PTR_ERR(t);
	kthread_bind(t, 0);
	player_thread = t;
	wake_up_process(t);
	lock_cpufreq(true);
	return 0;
}

/* Process context (unbind). Returns once the DAC is closed. */
void stop_player(void)
{
	if (!player_thread)
		return;
	WRITE_ONCE(player_stopping, true);
	pcm_kick();
	wake_up(&ringbuf_wq);
	kthread_stop(player_thread);
	player_thread = NULL;
	ringbuf_clear(0, -1);
	lock_cpufreq(false);
}

int player_init(unsigned new_xrun_us, unsigned new_target_us, unsigned new_buffer_us)
{
	int i;

	xrun_us = new_xrun_us;
	target_us = new_target_us;
	buffer_us = new_buffer_us;
	rb_size = div_u64((u64)8 * MAX_RATE * buffer_us, 1000000);
	rb_size = ALIGN(rb_size, 8);

	memset(ringbuf, 0, sizeof(ringbuf));
	for (i = 0; i < 2; i++) {
		ringbuf[i].buf = vzalloc(3 /* room for the concat */ * rb_size);
		ringbuf[i].bufsz = 2 /* keeps cap below bufsz */ * rb_size;
		if (!ringbuf[i].buf) {
			player_exit();
			return -ENOMEM;
		}
	}
	reader_buf = writer_buf = &ringbuf[0];
	ringbuf_clear(0, -1);
	return 0;
}

void player_exit(void)
{
	int i;

	stop_player();
	lock_cpufreq(false);
	flush_work(&cpufreq_work);
	for (i = 0; i < 2; i++) {
		vfree(ringbuf[i].buf);
		ringbuf[i].buf = NULL;
	}
	memset(ringbuf, 0, sizeof(ringbuf));
	reader_buf = writer_buf = NULL;
}
