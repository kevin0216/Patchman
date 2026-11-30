/* libSoundServiceFw.so stand-in: Sony's FilterChain::Create, which the PEQ shim must pass through
 * unchanged (the Sony PEQ build adds no filters). It records what reached it. */
#include <stddef.h>
#define FC_CREATE "_ZN3pst8services5sound6mobile11FilterChain6CreateEPKNS1_22DynamicAllocPacketPoolERKNSt3__16vectorINS7_12basic_stringIcNS7_11char_traitsIcEENS7_9allocatorIcEEEENSC_ISE_EEEE"
static void* g_self; static const void* g_pool; static const void* g_names; static int g_calls;
void fc_create(void* self, const void* pool, const void* names) __asm__(FC_CREATE);
void fc_create(void* self, const void* pool, const void* names) { g_self = self; g_pool = pool; g_names = names; g_calls++; }
int pm_fc_report(void** self, const void** pool, const void** names) { *self = g_self; *pool = g_pool; *names = g_names; return g_calls; }
