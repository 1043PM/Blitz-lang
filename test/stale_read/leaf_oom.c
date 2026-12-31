// A leaf that cannot be allocated is the chunk take's out of memory: the take
// returns NULL (and an arena's take stops as its OOM), it never hands out an
// untagged chunk. The address-space limit is set so that the chunk's own
// malloc (4 MB, an mmap of its own) fits and the 1 MB leaf its GB needs does not.
//   ./leaf_oom take    __blitz_chunk_take under the limit: NULL
//   ./leaf_oom arena   Arena_new under the limit: the arena's OOM stop
//   ./leaf_oom none    no limit (the control): a claimed chunk, generation >= 1,
//                      and one leaf for each GB its pages fall in — `spans`,
//                      derived from the buffer's address, since the buffer is an
//                      mmap of its own that ASLR may place across a GB boundary
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"
#include <sys/resource.h>

static long vm_kb(void) {
    FILE* f = fopen("/proc/self/status", "r");
    char line[256]; long kb = -1;
    while (f && fgets(line, sizeof line, f)) if (sscanf(line, "VmSize: %ld kB", &kb) == 1) break;
    if (f) fclose(f);
    return kb;
}

// The GBs (one leaf each) the pages of a chunk buffer [p, p + n] fall in — one
// past the end included, the range the runtime documents a chunk's pages as
// (__blitz_shadow_lo/hi); computed here from the layout, not by those functions,
// so that the count checks them rather than repeats them.
static int spans(const void* p, int64_t n) {
    const unsigned gb = __BLZ_GRAN_BITS + __BLZ_LEAF_BITS;
    return (int)((((uintptr_t)p + (uintptr_t)n) >> gb) - ((uintptr_t)p >> gb) + 1);
}

static int leaves(void) {
    int n = 0;
    for (size_t i = 0; i < ((size_t)1 << __BLZ_TOP_BITS); i++) n += __blitz_shadow_top[i] != NULL;
    return n;
}

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "take";
    const int64_t size = (int64_t)4 << 20;
    printf("%s: leaves at start=%d\n", m, leaves());
    if (strcmp(m, "none") != 0) {
        const long kb = vm_kb();
        struct rlimit r;
        r.rlim_cur = r.rlim_max = (rlim_t)(kb + 4 * 1024 + 512) * 1024;   // the chunk fits, the leaf does not
        if (setrlimit(RLIMIT_AS, &r) != 0) { perror("setrlimit"); return 2; }
        printf("%s: RLIMIT_AS = VmSize %ld kB + 4.5 MB\n", m, kb);
    }
    fflush(stdout);
    if (strcmp(m, "arena") == 0) {
        Arena a = Arena_new(size);
        printf("arena: NOT STOPPED, gen=%u\n", (unsigned)a.first_chunk->gen);
        return 0;
    }
    ArenaChunk* c = __blitz_chunk_take(size);
    if (c == NULL) printf("%s: take=NULL (out of memory), leaves=%d\n", m, leaves());
    else printf("%s: take=chunk gen=%u tag_at(buffer)=%llu leaves=%d spans=%d\n", m, (unsigned)c->gen,
                (unsigned long long)(__blitz_tag_at(c->buffer) >> __BLZ_LEN_BITS), leaves(),
                spans(c->buffer, c->capacity));
    return 0;
}
