// The READY pages of a chunk (lib/preamble.h, __BLZ_READY_MIN): a chunk past
// 64 KB holds its generation on its first 64 KB only, and its ready bytes grow
// as the arena reaches them — by the slow path, and by an in-place extension.
// A reset moves the ready pages alone, so every string placed before it, at
// any depth of the chunk, must still stop after it. A 4 MB arena:
//   ./ready grow     1 KB allocations to 3 MB, a string in each: all live,
//                    then all stale after a reset, then live again in the
//                    next cycle (prints `live=3072 stale=3072 again=3072`)
//   ./ready extend   one buffer grown in place by arena_try_extend from 1 KB
//                    to 2 MB (no move), a string at its end: live, then stale
//   ./ready unready  a string placed by a raw pointer 1 MB into the chunk,
//                    past every allocation: stops at the placement
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "grow";
    Arena a = Arena_new(4 << 20);
    printf("ready at the start: %lld of %lld\n", (long long)a.first_chunk->ready, (long long)a.first_chunk->capacity);
    if (strcmp(m, "grow") == 0) {
        enum { N = 3072 };
        static string s[N];
        for (int i = 0; i < N; i++) {
            char* p = (char*)arena_alloc_aligned(&a, 1024, 1);
            memset(p, 'a' + i % 26, 1024);
            s[i] = String_placed((uint8_t*)p, 1024);
        }
        int live = 0, stale = 0, again = 0;
        for (int i = 0; i < N; i++) live += __blitz_gen_ok(s[i]);
        printf("one chunk: %d, ready after: %lld\n", (int)(a.first_chunk == a.current_chunk), (long long)a.first_chunk->ready);
        Arena_reset(&a);
        for (int i = 0; i < N; i++) stale += !__blitz_gen_ok(s[i]);
        static string t[N];
        for (int i = 0; i < N; i++) {
            char* p = (char*)arena_alloc_aligned(&a, 1024, 1);
            t[i] = String_placed((uint8_t*)p, 1024);
        }
        for (int i = 0; i < N; i++) again += __blitz_gen_ok(t[i]) && !__blitz_gen_ok(s[i]);
        printf("live=%d stale=%d again=%d\n", live, stale, again);
        fflush(stdout);
        __blitz_live(s[N - 1], "ready.c:grow");
    } else if (strcmp(m, "extend") == 0) {
        char* p = (char*)arena_alloc_aligned(&a, 1024, 1);
        int64_t have = 1024;
        int moved = 0;
        while (have < (2 << 20)) {
            if (!arena_try_extend(&a, p, have, have * 2)) { moved = 1; break; }
            have *= 2;
        }
        memcpy(p + have - 4, "tail", 4);
        string t = String_placed((uint8_t*)p + have - 4, 4);
        printf("extended to %lld, moved=%d, live=%d\n", (long long)have, moved, (int)__blitz_gen_ok(t));
        Arena_reset(&a);
        printf("after reset: live=%d\n", (int)__blitz_gen_ok(t));
        fflush(stdout);
        __blitz_live(t, "ready.c:extend");
    } else {
        char* p = a.first_chunk->buffer + (1 << 20);
        printf("placing past the ready bytes\n");
        fflush(stdout);
        string t = String_placed((uint8_t*)p, 4);
        printf("NOT STOPPED: %lld\n", (long long)BLZ_LEN(t));
    }
    printf("end\n");
    Arena_destroy(&a);
    return 0;
}
