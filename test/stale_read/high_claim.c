// A chunk whose buffer reaches 1 << 48 or beyond stops at its claim, naming the
// address: it never indexes past the shadow's top table.
//   ./high_claim hint      mmap with a hint above 2^47; if the kernel hands out an
//                          address that high (LA57, or arm64 with a hint), a chunk
//                          there is claimed (and must stop); otherwise says where it landed
//   ./high_claim edge      __blitz_chunk_claim_at with a synthetic buffer whose
//                          one-past-end page is the last the shadow covers: claimed
//   ./high_claim beyond    the same buffer one page higher: it reaches 2^48, stops
// The synthetic claims touch only the shadow, never the buffer's memory.
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"
#include <sys/mman.h>

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "beyond";
    const uintptr_t top = (uintptr_t)1 << 48;
    const int64_t size = 2 * 4096;
    if (strcmp(m, "hint") == 0) {
        const size_t len = (size_t)1 << 20;
        char* p = (char*)mmap((void*)((uintptr_t)1 << 52), len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (p == MAP_FAILED) { perror("mmap"); return 2; }
        printf("hint: mmap(2^52 hint) = %p, at or above 2^47: %d, at or above 2^48: %d\n", (void*)p,
               (int)((uintptr_t)p >= ((uintptr_t)1 << 47)), (int)((uintptr_t)p >= top));
        fflush(stdout);
        if ((uintptr_t)p >= top) {
            ArenaChunk* c = (ArenaChunk*)p;
            const int k = __blitz_chunk_claim(c, size);
            printf("hint: NOT STOPPED claim=%d\n", k);
        } else {
            printf("hint: the kernel did not place the mapping at or above 2^48, so a real chunk there cannot be made on this host\n");
        }
        return 0;
    }
    ArenaChunk fake;
    memset(&fake, 0, sizeof fake);
    // [buf, buf + size]: the one-past-end page is buf + size's
    char* buf = strcmp(m, "edge") == 0 ? (char*)(top - 4096 - size) : (char*)(top - size);
    printf("%s: claim_at(%p, %lld): one past the end = %p\n", m, (void*)buf, (long long)size, (void*)(buf + size));
    fflush(stdout);
    const int k = __blitz_chunk_claim_at(&fake, buf, size);
    printf("%s: claim=%d gen=%u tag_at(last page)=%llu\n", m, k, (unsigned)fake.gen,
           (unsigned long long)(__blitz_tag_at(buf + size) >> __BLZ_LEN_BITS));
    return 0;
}
