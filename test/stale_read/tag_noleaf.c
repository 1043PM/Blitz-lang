// __blitz_tag_at on memory no chunk has held is a runtime defect: it stops,
// naming itself and the address, and never answers 0 (an untagged string).
//   ./tag_noleaf noleaf   a page in a GB no chunk has claimed a page of
//   ./tag_noleaf beyond   an address at 2^48, past what the shadow covers
//   ./tag_noleaf chunk    a page of a live arena's chunk (the control: no stop)
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "noleaf";
    Arena a = Arena_new(4096);
    char* p = (char*)arena_alloc_aligned(&a, 8, 1);
    const void* q = p;
    if (strcmp(m, "noleaf") == 0) q = (const void*)(((uintptr_t)1 << 46) + 12345);
    else if (strcmp(m, "beyond") == 0) q = (const void*)((uintptr_t)1 << 48);
    printf("%s: tag_at(%p)\n", m, q);
    fflush(stdout);
    const uint64_t t = __blitz_tag_at(q);
    printf("%s: tag=%llu (nonzero=%d)\n", m, (unsigned long long)(t >> __BLZ_LEN_BITS), (int)(t != 0));
    Arena_destroy(&a);
    return 0;
}
