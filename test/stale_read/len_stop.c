// A string's length stops at 2^40: the one constructor of a length word
// (__BLZ_TLEN) stops on a count it cannot hold, and an arena allocation of
// 2^40 bytes or more stops at the allocation, before any memory is asked for.
//   ./len_stop max-1        __BLZ_TLEN((1 << 40) - 1, tag): no stop, the count and the tag read back
//   ./len_stop max          __BLZ_TLEN(1 << 40, 0): stops
//   ./len_stop neg          __BLZ_TLEN(-1, 0): stops
//   ./len_stop alloc        arena_alloc of 1 << 40 bytes: stops
//   ./len_stop try-alloc    Arena_tryAllocBytes of 1 << 40 bytes: stops
//   ./len_stop alloc-neg    arena_alloc of -1 bytes: stops
//   ./len_stop arena-limit  Arena_new(1 << 40): a chunk that large stops at its claim
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "max";
    const int64_t lim = (int64_t)1 << 40;
    Arena a = Arena_new(4096);
    char* p = (char*)arena_alloc_aligned(&a, 16, 1);
    const uint64_t tag = __blitz_tag_at(p);
    printf("%s: limit=%lld tag=%llu\n", m, (long long)lim, (unsigned long long)(tag >> __BLZ_LEN_BITS));
    fflush(stdout);
    if (strcmp(m, "max-1") == 0) {
        string s = { .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(lim - 1, tag) };
        printf("max-1: count=%lld (equal=%d) tag kept=%d\n", (long long)__BLZ_SLEN(s), (int)(__BLZ_SLEN(s) == lim - 1),
               (int)(__BLZ_STAG(s) == tag));
    } else if (strcmp(m, "max") == 0) {
        string s = { .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(lim, 0) };
        printf("max: NOT STOPPED count=%lld\n", (long long)__BLZ_SLEN(s));
    } else if (strcmp(m, "neg") == 0) {
        string s = { .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(-1, 0) };
        printf("neg: NOT STOPPED count=%lld\n", (long long)__BLZ_SLEN(s));
    } else if (strcmp(m, "alloc") == 0) {
        void* q = arena_alloc(&a, lim);
        printf("alloc: NOT STOPPED %p\n", q);
    } else if (strcmp(m, "try-alloc") == 0) {
        void* q = Arena_tryAllocBytes(&a, lim);
        printf("try-alloc: NOT STOPPED %p\n", q);
    } else if (strcmp(m, "alloc-neg") == 0) {
        void* q = arena_alloc(&a, -1);
        printf("alloc-neg: NOT STOPPED %p\n", q);
    } else if (strcmp(m, "arena-limit") == 0) {
        // the invariant the fast paths rest on: no chunk of 2^40 bytes or more
        Arena b = Arena_new(lim);
        printf("arena-limit: NOT STOPPED capacity=%lld\n", (long long)b.capacity);
    }
    Arena_destroy(&a);
    return 0;
}
