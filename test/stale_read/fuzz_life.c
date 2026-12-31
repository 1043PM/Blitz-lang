// A randomized arena lifecycle against the generation check: 12 arenas of
// chunk sizes from 4 KB to 4 MB, each step one of an allocation (with a
// string at its start, its last byte and one past its end, and sometimes an
// in-place extension with two more), a reset, a destroy (the next step there
// makes it again) or a malloc/free of up to 600 KB, so chunks are pooled,
// trimmed back to malloc and re-claimed over each other's pages. Every 64
// steps each of the last 4,096 strings is checked against what it must be:
// live exactly when its arena is the one it was made in and has not been
// reset or destroyed since. A string that reads after its arena moved on is
// an unsound pass; a live one that stops is a false stop. Both are counted,
// and either fails the run. Built with -DBLITZ_G_GENBITS=4, chunks also
// retire on the way.
//   ./fuzz_life <steps> <seed>   prints `checks=… false_stale=0 unsound=0`
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"
#define NA 12
#define NS 4096
typedef struct { string s; int arena; long epoch; long serial; int used; } Rec;
static Arena A[NA];
static int alive[NA];
static long epoch[NA], serial[NA];
static Rec R[NS];
static int rn;
static uint64_t x = 88172645463325252ULL;
static uint64_t rnd(void) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return x; }
static const int64_t sizes[] = {4096, 65536, 65536, 200000, 300000, 1 << 20, 4 << 20, 3000000};
static long bad_live, bad_stale, checks;
static void check(void) {
    for (int i = 0; i < NS; i++) {
        if (!R[i].used) continue;
        const int want = alive[R[i].arena] && serial[R[i].arena] == R[i].serial && epoch[R[i].arena] == R[i].epoch;
        const int got = __blitz_gen_ok(R[i].s);
        checks++;
        if (want && !got && bad_live++ < 5) printf("false stop: arena %d\n", R[i].arena);
        if (!want && got && bad_stale++ < 5)
            printf("unsound: a stale string passes, arena %d tag=%u cell=%u\n", R[i].arena,
                   (unsigned)(__BLZ_STAG(R[i].s) >> __BLZ_LEN_BITS), __blitz_shadow_gen(R[i].s.data));
    }
}
static void rec(int a, char* p, int64_t n) {
    Rec* r = &R[rn++ % NS];
    r->s = String_placed((uint8_t*)p, n);
    r->arena = a; r->epoch = epoch[a]; r->serial = serial[a]; r->used = 1;
}
int main(int argc, char** argv) {
    const long steps = argc > 1 ? atol(argv[1]) : 100000;
    if (argc > 2) x = strtoull(argv[2], 0, 10);
    void* junk[64] = {0};
    for (long it = 0; it < steps; it++) {
        const int a = (int)(rnd() % NA);
        const unsigned op = (unsigned)(rnd() % 100);
        if (!alive[a]) { A[a] = Arena_new(sizes[rnd() % 8]); alive[a] = 1; serial[a]++; epoch[a] = 0; continue; }
        if (op < 60) {
            int64_t n = (rnd() % 8 == 0) ? (int64_t)(rnd() % 400000) : (int64_t)(rnd() % 3000);
            if (n == 0) n = 1;
            char* p = (char*)arena_alloc_aligned(&A[a], n, 1);
            p[0] = 'x'; p[n - 1] = 'y';
            rec(a, p, n > 100 ? 100 : n); rec(a, p + n - 1, 1); rec(a, p + n, 0);
            if (rnd() % 4 == 0) {
                const int64_t nn = n + (int64_t)(rnd() % 300000);
                if (arena_try_extend(&A[a], p, n, nn)) { p[nn - 1] = 'z'; rec(a, p + nn - 1, 1); rec(a, p + nn, 0); }
                else A[a].grow_want = 0;
            }
        } else if (op < 85) { Arena_reset(&A[a]); epoch[a]++; }
        else if (op < 95) { Arena_destroy(&A[a]); alive[a] = 0; }
        else { const int j = (int)(rnd() % 64); free(junk[j]); junk[j] = malloc(rnd() % 600000); }
        if (it % 64 == 0) check();
    }
    check();
    printf("checks=%ld false_stale=%ld unsound=%ld retired=%lld\n", checks, bad_live, bad_stale, (long long)__blitz_chunks_retired);
    for (int a = 0; a < NA; a++) if (alive[a]) Arena_destroy(&A[a]);
    for (int j = 0; j < 64; j++) free(junk[j]);
    return bad_live || bad_stale;
}
