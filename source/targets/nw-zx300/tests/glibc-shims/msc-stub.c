/* Pass-through stand-ins for the Sony media-store calls libalbum_years.so forwards to with
 * dlsym(RTLD_NEXT) (after the repository's tests/media-client-mock.c). Linked BEFORE Sony's real
 * libMediaStoreServiceClient.so, so the shim reaches these, while IdList::GetCount (not defined here)
 * is Sony's own: the device build checks that GetCount sits at 0xe348 in its library and that the
 * list's vtable is that library's IdList vtable (base + 0xd6610), and the lists made here use it. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include "symbols.h"
#include "list-layout.h"
static uint32_t def_ids[3], def_ini[3];
static const uint32_t* bulk_ids; static const uint32_t* bulk_ini; static unsigned bulk_n;
static uint32_t work_ids[8192], work_ini[8192];
static struct NativeList list;
static int mode;
void mock_mode(int value) { mode = value; }
void mock_bulk(const uint32_t* ids, const uint32_t* ini, unsigned n) { bulk_ids = ids; bulk_ini = ini; bulk_n = n; }
static void* sony_vtable(void)
{
    void* get = dlsym(RTLD_NEXT, SYM_GET_COUNT);
    Dl_info di;
    if (!get || !dladdr(get, &di)) return (void*)0;
    return (char*)di.dli_fbase + 0xd6610u;
}
void* ctor(void*, int, void*, int) __asm__(SYM_FILTER_CTOR);
void* ctor(void* self, int pid, void* service, int handle) { (void)pid; (void)service; (void)handle; return self; }
int clear(void*) __asm__(SYM_FILTER_CLEAR);
int clear(void* self) { return self ? 0 : 9; }
int set(void*, int, unsigned) __asm__(SYM_SET_FILTER);
int set(void* self, int type, unsigned id) { (void)id; return self && type != 31 ? 0 : 9; }
int full(void*, int, void**, void**) __asm__(SYM_SEARCH_FILTER);
int full(void* self, int type, void** filter, void** out)
{
    if (!self || !filter || !*filter || mode == 9) return 9;
    uint32_t *ids = def_ids, *ini = def_ini;
    unsigned n = 3;
    if (bulk_n) {
        n = bulk_n; ids = work_ids; ini = work_ini;
        for (unsigned i = 0; i < n; i++) { ids[i] = bulk_ids[i]; ini[i] = bulk_ini[i]; }
    } else {
        ids[0] = 0x81000001; ids[1] = 0x81000002; ids[2] = mode == 1 ? 0x81000001 : 0x81000003;
        ini[0] = 'A'; ini[1] = 'B'; ini[2] = 'C';
    }
    list = (struct NativeList){ .vtable = mode == 2 ? (void*)0xfeed : sony_vtable(), .type = (unsigned char)type,
        .begin = ids, .end = ids + n, .capacity = ids + n, .initial = ini, .initial_end = ini + n,
        .initial_capacity = ini + n, .cursor = mode == 3 ? ids + 1 : ids };
    *out = &list;
    return 0;
}
int range(void*, int, void**, unsigned, unsigned, void**) __asm__(SYM_SEARCH_RANGE);
int range(void* self, int type, void** filter, unsigned start, unsigned count, void** out)
{
    return start == 5 && count == 9 ? full(self, type, filter, out) : 9;
}
void* d1(void*) __asm__("_ZN3pst8services10mediastore6FilterD1Ev");
void* d1(void* p) { return p; }
void* d2(void*) __asm__("_ZN3pst8services10mediastore6FilterD2Ev");
void* d2(void* p) { return p; }
void* d0(void*) __asm__("_ZN3pst8services10mediastore6FilterD0Ev");
void* d0(void* p) { return p; }
