/* libSoundServiceFw.so stand-in: Sony's FilterChain::Create, which the PEQ shim must pass through
 * unchanged (the Sony PEQ build adds no filters). It records what reached it. */
#include <stddef.h>
#include <string.h>
#define FC_CREATE "_ZN3pst8services5sound6mobile11FilterChain6CreateEPKNS1_22DynamicAllocPacketPoolERKNSt3__16vectorINS7_12basic_stringIcNS7_11char_traitsIcEENS7_9allocatorIcEEEENSC_ISE_EEEE"
static void* g_self; static const void* g_pool; static const void* g_names; static int g_calls;
void fc_create(void* self, const void* pool, const void* names) __asm__(FC_CREATE);
void fc_create(void* self, const void* pool, const void* names) { g_self = self; g_pool = pool; g_names = names; g_calls++; }
int pm_fc_report(void** self, const void** pool, const void** names) { *self = g_self; *pool = g_pool; *names = g_names; return g_calls; }

/* r41: for the DSEE shim (libpm_dsee.so, dsee-harness.c): Sony's DSX engine (the shim finds it with
 * dlopen("libSoundServiceFw.so", RTLD_NOLOAD) + dlsym and falls back to it), DseeHxCustom::CheckAudioInfo
 * (it takes every track unless told otherwise: pm_set_check_audio; EffectSetParamDSX fails when told:
 * pm_set_setparam) and SoundServiceImpl::SetParamsFilter / SetParams, which keep the last text
 * they were given (libc++ std::__1::string, 32-bit: short form byte 0 = size << 1, long form
 * {capacity | 1, size, data}). Sony's frames are counted. */
static int g_dsx_frames, g_check_audio = 1, g_setparam = 0;
void pm_set_check_audio(int r) { g_check_audio = r; }
void pm_set_setparam(int r) { g_setparam = r; }
int EffectInitDSX(unsigned* u, void* w, unsigned ws, void* s, unsigned ss) { (void)u; (void)w; (void)ws; (void)s; (void)ss; return 0; }
int EffectSetParamDSX(unsigned* u, const void* p, unsigned n, unsigned up) { (void)u; (void)p; (void)n; (void)up; return g_setparam; }
int EffectExecuteDSX(unsigned* u, void* f) { (void)u; (void)f; g_dsx_frames++; return 0; }
int EffectGetDelaySizeDSX(unsigned* u, unsigned len) { (void)u; (void)len; return 276; }
int EffectUpdateDSX(unsigned* u) { (void)u; return 0; }
int EffectResetDSX(unsigned* u) { (void)u; return 0; }
int EffectFinalizeDSX(unsigned* u) { (void)u; return 0; }
int EffectGetParamDSX(unsigned* u, void* o, unsigned n) { (void)u; (void)o; (void)n; return 0; }
int EffectGetVersionDSX(void* o) { (void)o; return 0; }
int pm_dsx_frames(void) { return g_dsx_frames; }
#define CHECK_AUDIO "_ZN3pst8services5sound6mobile12DseeHxCustom14CheckAudioInfoERKNS1_10TrackParamE"
int check_audio(void* self, const unsigned char* tp) __asm__(CHECK_AUDIO);
int check_audio(void* self, const unsigned char* tp) { (void)self; (void)tp; return g_check_audio; }
#define SET_FILTER "_ZN3pst8services5sound16SoundServiceImpl15SetParamsFilterERKNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE"
#define SET_PARAMS "_ZN3pst8services5sound16SoundServiceImpl9SetParamsERKNSt3__112basic_stringIcNS3_11char_traitsIcEENS3_9allocatorIcEEEE"
static char g_last_filter[512];
static void* g_last_self;
static int g_filter_calls;
static void keep_text(char* to, const void* str)
{
    const unsigned char* b = (const unsigned char*)str;
    const unsigned* w = (const unsigned*)str;
    size_t n = (b[0] & 1) ? w[1] : (size_t)(b[0] >> 1);
    const char* d = (b[0] & 1) ? (const char*)w[2] : (const char*)b + 1;
    if (n > 511) n = 511;
    memcpy(to, d, n);
    to[n] = 0;
}
int set_filter(void* self, const void* str) __asm__(SET_FILTER);
int set_filter(void* self, const void* str) { g_last_self = self; g_filter_calls++; keep_text(g_last_filter, str); return 0; }
int set_params(void* self, const void* str) __asm__(SET_PARAMS);
int set_params(void* self, const void* str) { (void)self; (void)str; return 0; }
int pm_filter_report(const char** last, void** self) { *last = g_last_filter; *self = g_last_self; return g_filter_calls; }
