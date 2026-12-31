// A chunk buffer that straddles a 1 GB boundary spans two leaves of the
// two-level shadow: its claim installs both, a string placed on either side of
// the boundary is tagged with the chunk's generation, and a bump makes both
// stale. The buffer is placed by hand (mmap at a fixed address no chunk has
// used), and claimed, tagged and bumped through the runtime's own functions.
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"
#include <sys/mman.h>

static int leaf_of(const void* p) { return __blitz_shadow_top[((uintptr_t)p >> __BLZ_GRAN_BITS) >> __BLZ_LEAF_BITS] != NULL; }

int main(void) {
    const uintptr_t gb = (uintptr_t)1 << 30;
    const uintptr_t boundary = ((uintptr_t)1 << 45) + 7 * gb;   // 32 TB + 7 GB: below 2^47, far from the heap and the libraries
    const size_t len = (size_t)1 << 20;
    char* m = (char*)mmap((void*)(boundary - len / 2), len, PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
    if (m == MAP_FAILED) { perror("mmap"); return 2; }
    const int64_t size = 16 * 4096;   // 64 KB: 8 pages below the boundary, 8 above
    ArenaChunk* c = (ArenaChunk*)(boundary - 8 * 4096 - sizeof(ArenaChunk));
    printf("before claim: leaf below=%d above=%d\n", leaf_of((void*)(boundary - 1)), leaf_of((void*)boundary));
    const int k = __blitz_chunk_claim(c, size);
    printf("claim=%d buffer=%p..%p straddles=%d gen=%u\n", k, (void*)c->buffer, (void*)(c->buffer + c->capacity),
           (int)((uintptr_t)c->buffer < boundary && (uintptr_t)(c->buffer + c->capacity) > boundary), (unsigned)c->gen);
    printf("after claim: leaf below=%d above=%d\n", leaf_of((void*)(boundary - 1)), leaf_of((void*)boundary));
    char* lo = c->buffer + 100;                 // below the boundary
    char* hi = (char*)boundary + 3 * 4096 + 5;  // above it
    char* end = c->buffer + c->capacity;        // one past the end: its page is the chunk's too
    memcpy(lo, "low", 4); memcpy(hi, "high", 5);
    string sl = { .data = BLZ_BYTES(lo), .tlen = __BLZ_TLEN(3, __blitz_tag_at(lo)) };
    string sh = { .data = BLZ_BYTES(hi), .tlen = __BLZ_TLEN(4, __blitz_tag_at(hi)) };
    string se = { .data = BLZ_BYTES(end), .tlen = __BLZ_TLEN(0, __BLZ_STAG(sh)) };
    printf("tags equal the chunk's generation: low=%d high=%d\n",
           (int)(__BLZ_STAG(sl) >> __BLZ_LEN_BITS == c->gen), (int)(__BLZ_STAG(sh) >> __BLZ_LEN_BITS == c->gen));
    printf("live: low ok=%d high ok=%d end view ok=%d\n", __blitz_gen_ok(sl), __blitz_gen_ok(sh), __blitz_gen_ok(se));
    const int b = __blitz_chunk_bump(c);
    printf("bump=%d gen=%u\n", b, (unsigned)c->gen);
    printf("after bump: low ok=%d high ok=%d end view ok=%d\n", __blitz_gen_ok(sl), __blitz_gen_ok(sh), __blitz_gen_ok(se));
    // Re-claimed (as by a take after a free): above every generation either side held.
    const uint32_t before = c->gen;
    const int rk = __blitz_chunk_claim(c, size);
    printf("reclaim=%d gen=%u above the bumped one=%d\n", rk, (unsigned)c->gen, (int)(c->gen > before));
    printf("a stale read through the check:\n");
    fflush(stdout);
    __blitz_live(sh, "gb_straddle.c:high");
    printf("NOT STOPPED\n");
    return 0;
}
