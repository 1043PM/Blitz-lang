// A retirement gives up the pages that spent their generations and nothing
// more (lib/preamble.h, "RETIREMENT"): an arena of 64 MB whose resets reach a
// few hundred bytes is reset until its first chunk retires. Its ready pages —
// the first 64 KB and the page past them — are spent and kept; the chunk
// slides past them and serves on from the pages its arena never reached.
// Built twice by test/api_test_stale_read.sh: with -DBLITZ_G_GENBITS=4
// (generations 1..14, 15 is RETIRED), and as `blz run` builds — pointer tags,
// whose 16-bit generation retires a chunk after 65,534 resets — where the
// pointers are checked too.
//   ./spent_page live    after the retirement, and after 200 arenas made and
//                        destroyed and 64 MB malloc'd and freed around it: a
//                        string and a pointer placed on the page next to the
//                        spent ones read; no chunk's buffer ever covers a
//                        spent page; prints `kept=1 served=1 untouched=1`
//   ./spent_page stale   then reads the first cycle's string, placed on the
//                        first spent page: stops
//   ./spent_page last    the string of the cycle the retiring reset ended,
//                        the last generation the page held: stops
//   ./spent_page ptr     a pointer the first cycle made into that page (the
//                        build with pointer tags): stops at its dereference
// A runtime that handed a spent page out again, under any generation, fails
// the row: `untouched=0`, or a stale read that passes and prints NOT STOPPED.
#include "preamble.h"

#define CAP (64 << 20)

static uintptr_t spent_lo[2], spent_hi[2];   // the pages each retirement spent: [lo, hi)
static int untouched = 1;
// A chunk's buffer must never cover a spent page again.
static void watch(const Arena* a) {
    for (const ArenaChunk* c = a->first_chunk; c != NULL; c = c->next) {
        const uintptr_t lo = (uintptr_t)c->buffer, hi = lo + (uintptr_t)c->capacity;
        for (int r = 0; r < 2; r++) {
            if (lo < spent_hi[r] && hi > spent_lo[r]) {
                if (untouched) printf("a chunk's buffer %p..%p covers a spent page\n", (void*)lo, (void*)hi);
                untouched = 0;
            }
        }
    }
}

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "live";
    Arena a = Arena_new(CAP);
    char* p = (char*)arena_alloc_aligned(&a, 6, 1);
    memcpy(p, "stale", 6);
    const string old = String_placed((uint8_t*)p, 5);
#ifdef __BLZ_PTAGS
    char* const old_ptr = (char*)__blitz_ptag(p);
#endif
    char* const buf = a.first_chunk->buffer;
    // Two retirements: the first moves the chunk to a mapping with a runway
    // (the address space past the first was another mapping's), the second
    // slides it along the runway.
    string last = old;
    long resets = 0;
    int64_t ready = 0;
    for (int r = 0; r < 2; r++) {
        const long r0 = __blitz_chunks_retired;
        while (__blitz_chunks_retired == r0) {
            // The ready pages, every page of [buffer, buffer + ready]: the pages a reset bumps.
            spent_lo[r] = (uintptr_t)a.first_chunk->buffer;
            ready = a.first_chunk->ready;
            spent_hi[r] = (__blitz_shadow_hi(a.first_chunk->buffer, (size_t)ready) + 1) << __BLZ_GRAN_BITS;
            char* q = (char*)arena_alloc_aligned(&a, 6, 1);
            memcpy(q, "last!", 6);
            last = String_placed((uint8_t*)q, 5);
            Arena_reset(&a);
            resets++;
        }
    }
    // The chunk the arena holds now: past the second retirement's spent pages,
    // in the pages that chunk never reached (its header on the first, its
    // buffer from the next).
    const ArenaChunk* now = a.first_chunk;
    const int served = (uintptr_t)now == spent_hi[1] && now->capacity == CAP;
    char* q = (char*)arena_alloc_aligned(&a, 6, 1);
    memcpy(q, "fresh", 6);
    const string fresh = String_placed((uint8_t*)q, 5);
#ifdef __BLZ_PTAGS
    char* const fresh_ptr = (char*)__blitz_ptag(q);
#endif
    printf("resets=%ld ready=%lld spent=%lld KB at %p, the page next to them at %p\n", resets,
           (long long)ready, (long long)((spent_hi[1] - spent_lo[1]) >> 10), (void*)spent_lo[1], (void*)q);
    // Around it: arenas made and destroyed (their chunks pooled, trimmed back
    // to the system, made again), and malloc's churn, while the arena lives.
    static const int64_t sizes[] = {4096, 65536, 200000, 1 << 20, CAP, 40 << 20};
    for (int i = 0; i < 200; i++) {
        Arena x = Arena_new(sizes[i % 6]);
        (void)arena_alloc_aligned(&x, 3000 + 1000 * (i % 7), 1);
        watch(&x);
        if (i % 3 == 0) { Arena_reset(&x); watch(&x); }
        Arena_destroy(&x);
        void* junk = malloc((size_t)(i % 5 + 1) << 18);
        if (junk != NULL && ((uintptr_t)junk < spent_hi[0] && (uintptr_t)junk + ((size_t)(i % 5 + 1) << 18) > spent_lo[0] || (uintptr_t)junk < spent_hi[1] && (uintptr_t)junk + ((size_t)(i % 5 + 1) << 18) > spent_lo[1])) untouched = 0;
        free(junk);
    }
    watch(&a);
    __blitz_live(fresh, "spent_page.c:fresh");
#ifdef __BLZ_PTAGS
    const int ptr_ok = memcmp((char*)__BLZ_PDW(fresh_ptr, "spent_page.c:fresh_ptr"), "fresh", 5) == 0;
#else
    const int ptr_ok = 1;
#endif
    printf("kept=%d served=%d untouched=%d fresh=%.*s pointer=%d\n", (int)(__blitz_shadow_gen(buf) == 0 && __blitz_shadow_gen((const void*)spent_lo[1]) == 0), served, untouched,
           (int)__BLZ_SLEN(fresh), (const char*)fresh.data, ptr_ok);
    fflush(stdout);
    if (strcmp(m, "stale") == 0) __blitz_live(old, "spent_page.c:stale");
    if (strcmp(m, "last") == 0) __blitz_live(last, "spent_page.c:last");
#ifdef __BLZ_PTAGS
    if (strcmp(m, "ptr") == 0) (void)*(volatile char*)__BLZ_PDW(old_ptr, "spent_page.c:ptr");
#else
    if (strcmp(m, "ptr") == 0) { printf("no pointer tags in this build\n"); return 3; }
#endif
    if (strcmp(m, "live") != 0) { printf("NOT STOPPED\n"); return 0; }
    printf("end\n");
    Arena_destroy(&a);
    return 0;
}
