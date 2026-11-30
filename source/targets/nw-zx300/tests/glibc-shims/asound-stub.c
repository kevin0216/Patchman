/* libasound.so stand-in for the PEQ shim harness. The shim reaches ALSA "by handle"
 * (dlopen("libasound.so", RTLD_NOLOAD) + dlsym), so this library is loaded under that SONAME.
 * It does what the shim needs of ALSA and nothing more: remembers format/channels/rate in the
 * params block, and snd_pcm_writei appends the frames it is given to the pcm's capture file. */
#include <stddef.h>
#include <unistd.h>
#include <sys/syscall.h>
#include "pcm-stub.h"
int snd_pcm_hw_params_set_format(void* pcm, void* params, int fmt) { (void)pcm; ((pm_params*)params)->fmt = fmt; return 0; }
int snd_pcm_hw_params_set_channels(void* pcm, void* params, unsigned ch) { (void)pcm; ((pm_params*)params)->ch = ch; return 0; }
int snd_pcm_hw_params(void* pcm, void* params) { (void)pcm; (void)params; return 0; }
int snd_pcm_hw_params_get_rate(const void* params, unsigned* rate, int* dir) { *rate = ((const pm_params*)params)->rate; if (dir) *dir = 0; return 0; }
int snd_pcm_hw_params_set_rate_near(void* pcm, void* params, unsigned* val, int* dir) { (void)pcm; (void)dir; ((pm_params*)params)->rate = *val; return 0; }
int snd_pcm_hw_params_set_rate(void* pcm, void* params, unsigned val, int dir) { (void)pcm; (void)dir; ((pm_params*)params)->rate = val; return 0; }
int snd_pcm_close(void* pcm) { (void)pcm; return 0; }
long snd_pcm_writei(void* pcm, const void* buf, unsigned long frames)
{
    const pm_pcm* p = (const pm_pcm*)pcm;
    const char* b = (const char*)buf;
    size_t n = (size_t)frames * (size_t)p->frame_bytes;
    while (n) {
        long r = syscall(SYS_write, p->fd, b, n);
        if (r <= 0) return -5;
        b += r; n -= (size_t)r;
    }
    return (long)frames;
}
