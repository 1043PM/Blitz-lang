// A chunk whose READY bytes grew (lib/preamble.h, __BLZ_READY_MIN), through
// the three ways a chunk leaves its arena, built with -DBLITZ_G_GENBITS=4
// (generations 1..14, 15 is RETIRED). Every chunk is 4 MB and is filled to
// 2 MB, so its ready bytes have grown past the first 64 KB and it still has
// marked pages past them.
//   ./ready_life deep   reset until the chunk retires, a string 1.9 MB deep
//                       in each cycle: the one from the last cycle before the
//                       retirement stops
//   ./ready_life pool   another arena kept alive, so each destroyed arena's
//                       chunk is pooled and the next arena takes it: every
//                       string of an earlier arena is stale, every string of
//                       the current one live, and the retirements stay within
//                       one per 4 arenas (a take, the destroy's reset and the
//                       give use 3 generations of 14; a claim that misread a
//                       marked page as a generation would retire the chunk at
//                       every take)
//   ./ready_life free   no other arena, so a destroyed arena's chunk goes back
//                       to malloc, and the next arena's chunk comes from it:
//                       the first arena's string stops
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"

#define CAP (4 << 20)
#define FILL (2 << 20)
#define DEEP (FILL - 100000)

static string deep_string(Arena* a) {
    char* p = (char*)arena_alloc_aligned(a, FILL, 1);
    memcpy(p + DEEP, "deep", 4);
    return String_placed((uint8_t*)p + DEEP, 4);
}

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "deep";
    if (strcmp(m, "deep") == 0) {
        Arena a = Arena_new(CAP);
        string last;
        int64_t ready = 0;
        while (__blitz_chunks_retired == 0) {
            last = deep_string(&a);
            ready = a.first_chunk->ready;
            Arena_reset(&a);
        }
        printf("ready before the retirement: %lld of %d, retired=%lld\n", (long long)ready, CAP, (long long)__blitz_chunks_retired);
        fflush(stdout);
        __blitz_live(last, "ready_life.c:deep");
    } else if (strcmp(m, "pool") == 0) {
        enum { N = 130 };
        Arena hold = Arena_new(CAP);
        static string s[N];
        int stale_ok = 1, live_ok = 1;
        for (int i = 0; i < N; i++) {
            Arena x = Arena_new(CAP);
            s[i] = deep_string(&x);
            live_ok &= __blitz_gen_ok(s[i]);
            for (int j = 0; j < i; j++) stale_ok &= !__blitz_gen_ok(s[j]);
            Arena_destroy(&x);
        }
        const long bound = N / 4 + 2;
        printf("arenas=%d live=%d stale=%d retired=%lld bound=%ld within=%d\n", N, live_ok, stale_ok,
               (long long)__blitz_chunks_retired, bound, (int)(__blitz_chunks_retired <= bound));
        fflush(stdout);
        Arena_destroy(&hold);
        __blitz_live(s[N - 1], "ready_life.c:pool");
    } else {
        Arena x = Arena_new(CAP);
        string s = deep_string(&x);
        Arena_destroy(&x);
        Arena y = Arena_new(CAP);
        string t = deep_string(&y);
        printf("the next arena's string: live=%d; the first one's: live=%d\n", (int)__blitz_gen_ok(t), (int)__blitz_gen_ok(s));
        fflush(stdout);
        __blitz_live(s, "ready_life.c:free");
    }
    printf("end\n");
    return 0;
}
