// An arena past its first chunk goes on in a warm chunk the pool holds rather
// than make cold pages of its own ready (lib/preamble.h, _arena_grow_slow), and
// a trim gives back the end of a kept mapping, not all of it
// (__blitz_pool_trim). Every string of the chunk's last arena is stale in the
// next one's hands, whichever of the two its pages went through.
// Every chunk is 40 MB: a mapping of its own in every build that has mappings.
//   ./warm_move bytes   the stale string's own bytes were written again by the
//                       arena that goes on in the chunk
//   ./warm_move far     a string deep in the chunk, which that arena never reached
//   ./warm_move trimmed a string in the part a trim gave back
//   ./warm_move first   an arena still in its FIRST chunk stays there, whatever
//                       the pool holds: a reset keeps that chunk, so it is
//                       made ready once, where a chunk taken for its warm pages
//                       would be taken and given back on every turn
//   ./warm_move live    the arena's own strings, before and after it moved, read
//   ./warm_move retaken a chunk a trim cut down, taken back: the arenas then
//                       hold more than the pool counted of it, and their peak
//                       rises with them — below it, the next trim's room was
//                       negative and it emptied the pool. And before that the
//                       give that pooled it held the pool to half what the
//                       arenas hold, with room under the peak for all of it
//                       ("halved": the inline check that skips the walk)
//   ./warm_move unkept  (built with -DBLITZ_UNKEPT_RETIRE=1) an `unkept` free
//                       retires the arena's chunks past its first and slides
//                       the first in place, with no take after it: those
//                       retirements alone hold the pool to the lower bounds
//   ./warm_move retired (built with -DBLITZ_G_GENBITS=4) a malloc block given
//                       back with no generation left retires, and nothing is
//                       kept in its place: that give alone holds the pool to
//                       the lower bounds
// "moved" says that the arena went on in that chunk (its address, its
// capacity), "trimmed" that the trim lowered what the pool counts of it and
// kept it, so a run that did neither fails, whatever its strings do.
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"

#define CAP ((int64_t)40 << 20)
#define MB ((int64_t)1 << 20)

static string put(Arena* a, const char* text) {
    char* p = (char*)arena_alloc_aligned(a, 4, 1);
    memcpy(p, text, 4);
    return String_placed((uint8_t*)p, 4);
}
// `n` bytes of `a`, 64 KB at a time, every page written.
static void fill(Arena* a, int64_t n) {
    for (int64_t i = 0; i < n; i += 65536) memset(arena_alloc_aligned(a, 65536, 1), 'x', 65536);
}

int main(int argc, char** argv) {
    const char* m = argc > 1 ? argv[1] : "bytes";
    if (strcmp(m, "first") == 0) {
        // `held` keeps what the arenas hold at two chunks, so the pool may keep
        // all of the warm one (it keeps no more than half what they hold).
        Arena held = Arena_new(CAP);
        Arena a = Arena_new(CAP);
        Arena b = Arena_new(CAP);
        fill(&b, 38 * MB);
        ArenaChunk* const warm = b.first_chunk;
        Arena_destroy(&b);
        fill(&a, 8 * MB);
        printf("kept warm=%d stayed=%d\n", warm->kept == CAP && warm->warm >= 38 * MB, a.current_chunk == a.first_chunk);
        Arena_destroy(&a);
        Arena_destroy(&held);
        return 0;
    }
    if (strcmp(m, "retaken") == 0) {
        // `held` and `b` take the peak to two chunks; `b`'s, kept, is cut to
        // half what `held` holds (20 MB), and then to the 10 MB the 30 MB
        // chunk of `e` leaves under the peak.
        Arena held = Arena_new(CAP);
        Arena b = Arena_new(CAP);
        fill(&b, 38 * MB);
        ArenaChunk* const cut = b.first_chunk;
        Arena_destroy(&b);
        const int halved = __blitz_pool_kept == CAP / 2 && cut->kept == CAP / 2;
        Arena e = Arena_new(30 * MB);
        const int trimmed = __blitz_pool_kept == cut->kept && cut->kept > 0 && cut->kept <= 10 * MB;
        Arena f = Arena_new(CAP);
        printf("halved=%d trimmed=%d retaken=%d within=%d\n", halved, trimmed, f.first_chunk == cut, __blitz_pool_live <= __blitz_pool_peak);
        Arena_destroy(&f);
        Arena_destroy(&e);
        Arena_destroy(&held);
        return 0;
    }
#ifdef __BLZ_RETIRES
    if (strcmp(m, "unkept") == 0) {
        // `a`'s first `unkept` free moves its first chunk to a mapping with a
        // runway past it, so the next one slides it in place.
        Arena held = Arena_new(CAP);
        Arena a = Arena_new(MB);
        (void)put(&a, "turn");
        __blitz_unkept_at = "unkept(a.reset()) at warm_move.c:first";
        Arena_reset(&a);
        // 24 MB past its first chunk, by allocations larger than it, so the
        // first keeps pages no allocation reached, to slide into; then `b`'s
        // chunk, pooled while they are held, is kept to half what the arenas
        // hold.
        (void)put(&a, "next");
        for (int i = 0; i < 12; i++) memset(arena_alloc_aligned(&a, 2 * MB, 1), 'x', (size_t)(2 * MB));
        Arena b = Arena_new(CAP);
        fill(&b, 38 * MB);
        Arena_destroy(&b);
        const int64_t past = a.total_capacity - a.first_chunk->capacity;
        const int64_t before = __blitz_pool_kept;
        const ArenaChunk* const first = a.first_chunk;
        const uintptr_t kend = ((uintptr_t)first->buffer + (uintptr_t)(a.current_chunk == first ? a.offset : first->offset) + __BLZ_PAGE - 1) & ~(uintptr_t)(__BLZ_PAGE - 1);
        __blitz_unkept_at = "unkept(a.reset()) at warm_move.c:second";
        Arena_reset(&a);
        const int64_t room = __blitz_pool_peak - __blitz_pool_live, keep = __blitz_pool_live / __BLZ_POOL_MAP_DIV;
        printf("over=%d slid=%d within=%d\n", before > keep && past >= 20 * MB,
               (uintptr_t)a.first_chunk == kend, __blitz_pool_kept <= (room < keep ? room : keep));
        Arena_destroy(&a);
        Arena_destroy(&held);
        return 0;
    }
#endif
#if defined(BLITZ_G_GENBITS) && !defined(__BLZ_RETIRES)
    if (strcmp(m, "retired") == 0) {
        // `x`'s 16 MB chunk, a malloc block, is reset to its last generation
        // but one: each reset moves it to the next. Its destroy's reset takes
        // the last, so the give that follows has none: it retires there, not
        // in the reset (__blitz_chunk_restart).
        Arena held = Arena_new(CAP);
        Arena x = Arena_new(16 * MB);
        while (x.first_chunk->gen + 2 < __BLZ_GEN_RETIRED) {
            fill(&x, MB);
            Arena_reset(&x);
        }
        // `b`'s chunk, pooled while `x` is held, is kept to half what the
        // arenas hold: 28 MB, over the 20 MB of `held` alone.
        Arena b = Arena_new(CAP);
        fill(&b, 38 * MB);
        Arena_destroy(&b);
        const int64_t before = __blitz_pool_kept, retired = __blitz_chunks_retired;
        Arena_destroy(&x);
        const int64_t room = __blitz_pool_peak - __blitz_pool_live, keep = __blitz_pool_live / __BLZ_POOL_MAP_DIV;
        printf("over=%d retired=%d within=%d\n", before > keep, __blitz_chunks_retired == retired + 1,
               __blitz_pool_kept <= (room < keep ? room : keep));
        Arena_destroy(&held);
        return 0;
    }
#endif
    // `grown` fills its first chunk while `scratch` holds the warm one, so its
    // second chunk is a cold mapping, of which it reaches 1 MB.
    Arena grown = Arena_new(CAP);
    const string first = put(&grown, "frst");
    fill(&grown, CAP - MB);
    Arena scratch = Arena_new(CAP);
    const string bytes = put(&scratch, "byte");
    fill(&scratch, 20 * MB);
    const string far = put(&scratch, "far.");
    fill(&scratch, 18 * MB);
    const string trimmed = put(&scratch, "trim");
    fill(&grown, 2 * MB);
    const string second = put(&grown, "scnd");
    ArenaChunk* const warm = scratch.first_chunk;
    ArenaChunk* const cold = grown.current_chunk;
    Arena_destroy(&scratch);
    // 4 MB of small chunks put the pool over its bound.
    Arena over = Arena_new(65536);
    fill(&over, 4 * MB);
    const int cut = __blitz_pool_kept > 0 && warm->kept < CAP && warm->kept > 30 * MB;
    const string next = put(&grown, "next");
    fill(&grown, 8 * MB);
    printf("second chunk=%d trimmed=%d moved=%d live=%d stale=%d\n", cold != grown.first_chunk, cut,
           cold->next == warm && grown.current_chunk == warm && warm->capacity == CAP,
           __blitz_gen_ok(first) && __blitz_gen_ok(second) && __blitz_gen_ok(next),
           !__blitz_gen_ok(bytes) && !__blitz_gen_ok(far) && !__blitz_gen_ok(trimmed));
    fflush(stdout);
    if (strcmp(m, "bytes") == 0) __blitz_live(bytes, "warm_move.c:bytes");
    if (strcmp(m, "far") == 0) __blitz_live(far, "warm_move.c:far");
    if (strcmp(m, "trimmed") == 0) __blitz_live(trimmed, "warm_move.c:trimmed");
    __blitz_live(first, "warm_move.c:first");
    __blitz_live(second, "warm_move.c:second");
    __blitz_live(next, "warm_move.c:next");
    Arena_destroy(&over);
    Arena_destroy(&grown);
    printf("end\n");
    return 0;
}
