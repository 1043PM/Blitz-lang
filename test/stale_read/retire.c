// Retirement, built with -DBLITZ_G_GENBITS=4 (generations 1..14, 15 is RETIRED):
// an arena's kept first chunk runs out of generations after a few resets and
// is retired (__blitz_chunks_retired counts it); a string made before is
// stale and stops, one made in the fresh chunk after is live and reads.
//   ./retire live    reads the fresh string: no stop
//   ./retire stale   reads the string from the retired chunk's first
//                    generation: stops
//   ./retire last    reads the string from its LAST generation, placed in the
//                    cycle the retiring reset ends: stops (its page's cell
//                    held that generation until the retirement cleared it)
//   ./retire raw     places a string through a raw pointer into the retired
//                    chunk: stops at the placement (a cell of 0 is no tag)
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "stale";
    Arena a = Arena_new(4096);
    char* p = (char*)arena_alloc_aligned(&a, 6, 1);
    memcpy(p, "stale", 6);
    string old = String_placed((uint8_t*)p, 5);
    ArenaChunk* first = a.first_chunk;
    string last = old;
    char* last_p = p;
    while (__blitz_chunks_retired == 0) {
        last_p = (char*)arena_alloc_aligned(&a, 6, 1);
        memcpy(last_p, "last!", 6);
        last = String_placed((uint8_t*)last_p, 5);
        Arena_reset(&a);
    }
    for (int i = 0; i < 6; i++) Arena_reset(&a);
    char* q = (char*)arena_alloc_aligned(&a, 6, 1);
    memcpy(q, "fresh", 6);
    string now = String_placed((uint8_t*)q, 5);
    printf("retired=%lld first chunk replaced=%d last tag=%llu\n", (long long)__blitz_chunks_retired, (int)(a.first_chunk != first),
           (unsigned long long)(__BLZ_STAG(last) >> __BLZ_LEN_BITS));
    fflush(stdout);
    __blitz_live(now, "retire.c:live");
    printf("live: %.*s\n", (int)BLZ_LEN(now), (char*)now.data);
    fflush(stdout);
    if (strcmp(m, "stale") == 0) __blitz_live(old, "retire.c:stale");
    if (strcmp(m, "last") == 0) __blitz_live(last, "retire.c:last");
    if (strcmp(m, "raw") == 0) (void)String_placed((uint8_t*)last_p, 5);
    printf("end\n");
    return 0;
}
