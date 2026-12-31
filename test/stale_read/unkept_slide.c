// What an `unkept` free of an arena retires when it cannot reuse its memory
// (lib/preamble.h, "What an `unkept` free retires"): built with
// -DBLITZ_UNKEPT_RETIRE=1 and without a unit emitted --checked, so every such
// free retires. An arena whose first chunk is 64 KB is freed <n> times under
// `unkept`, each turn writing <fill> bytes. The free gives up the pages its
// turn reached — its chunk's header page and the pages under its offset —
// and the chunk serves on from the rest of its pages
// (__blitz_chunk_unkept_slide). This row holds it to that:
//   - the address space a turn takes is the pages it used, not a mapping:
//     at most those pages and a page more, a turn (it was the whole 64 KB
//     chunk and its header page, 68 KB);
//   - its memory goes back: what stays resident is a page of the shadow's
//     cells where the run of retired pages starts over — at a move to a new
//     runway, which doubles each time (so O(log n) of them), and at each
//     shadow leaf it crosses (one per GB of address space) — and 8 pages:
//     8 + 2 * (log2 n + GB crossed) pages in all (it was 68 KB of address
//     space a turn, a mapping each 7,600 turns and a resident page each
//     5,000: 508 KB for 640,000 turns, where this keeps 84);
//   - mappings by the same count, one per move or leaf (not a turn's);
//   - every turn's chunk is the one past what the turn before retired;
//   - a node kept from the first turn and one from the last are each a use
//     of retired memory that stops, naming the free (`stale_first`,
//     `stale_last`), and so is a write (`write_last`).
//   ./unkept_slide live|stale_first|stale_last|write_last <n> <fill>
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"
#include <sys/prctl.h>

static long status_kb(const char* key) {
    FILE* f = fopen("/proc/self/status", "r");
    if (f == NULL) return -1;
    char line[256];
    long v = -1;
    const size_t k = strlen(key);
    while (fgets(line, sizeof line, f) != NULL)
        if (strncmp(line, key, k) == 0) { v = atol(line + k); break; }
    fclose(f);
    return v;
}
static long mappings(void) {
    FILE* f = fopen("/proc/self/maps", "r");
    if (f == NULL) return -1;
    long n = 0;
    for (int ch; (ch = fgetc(f)) != EOF;) n += ch == '\n';
    fclose(f);
    return n;
}
// The address space the arena's own first chunk reserves now: no free's.
static long own_kb(const Arena* a) {
    const ArenaChunk* c = a->first_chunk;
    return (long)((c->maplen + c->runway) / 1024);
}

static long slid, turns;
// One turn: <fill> bytes written, the node at their start returned, and the
// arena freed under `unkept`.
static volatile char* turn(Arena* a, int64_t fill) {
    char* p = (char*)arena_alloc_aligned(a, fill, 16);
    memset(p, 'n', (size_t)fill);
    const ArenaChunk* c = a->first_chunk;
    const uintptr_t kend = ((uintptr_t)c->buffer + (uintptr_t)a->offset + __BLZ_PAGE - 1) & ~(uintptr_t)(__BLZ_PAGE - 1);
    __blitz_unkept_at = "unkept(sc.reset()) at unkept_slide.c:free";
    Arena_reset(a);
    if ((uintptr_t)a->first_chunk == kend) slid++;
    turns++;
    return p;
}

int main(int argc, char** argv) {
    if (argc != 4) { fprintf(stderr, "usage: unkept_slide live|stale_first|stale_last|write_last <n> <fill>\n"); return 2; }
    const char* m = argv[1];
    const long n = atol(argv[2]);
    const int64_t fill = atol(argv[3]);
    if (prctl(PR_SET_THP_DISABLE, 1, 0, 0, 0) != 0) { perror("PR_SET_THP_DISABLE"); return 2; }
    Arena a = Arena_new(65536);
    volatile char* first = turn(&a, fill);
    // Warm up: the shadow's leaves, the record's first block, the first runway.
    for (int i = 0; i < 64; i++) (void)turn(&a, fill);
    const long vm0 = status_kb("VmSize:") - own_kb(&a), rss0 = status_kb("RssAnon:"), mp0 = mappings();
    slid = 0; turns = 0;
    volatile char* last = NULL;
    for (long i = 0; i < n; i++) last = turn(&a, fill);
    const long vm1 = status_kb("VmSize:") - own_kb(&a), rss1 = status_kb("RssAnon:"), mp1 = mappings();
    if (vm0 < 0 || vm1 < 0 || rss0 < 0 || rss1 < 0 || mp0 < 0 || mp1 < 0) { printf("unmeasured: no /proc/self/status or maps\n"); return 1; }
    // The chunk the arena serves on from holds what it is given.
    char* q = (char*)arena_alloc_aligned(&a, fill, 16);
    memset(q, 'q', (size_t)fill);
    const int serves = q[0] == 'q' && q[fill - 1] == 'q';
    const double page_kb = (double)__BLZ_PAGE / 1024.0;
    const double used_kb = (double)((fill + (int64_t)__BLZ_PAGE - 1) / (int64_t)__BLZ_PAGE + 1) * page_kb;
    const double vm_per = (double)(vm1 - vm0) / (double)n, vm_bound = used_kb + page_kb;
    long log2n = 0;
    while ((1L << log2n) < n) log2n++;
    const long gb = (long)((double)n * used_kb / (1024.0 * 1024.0)) + 1;
    const long moves = log2n + gb;
    const double rss_kb = (double)(rss1 - rss0), rss_bound = (double)(8 + 2 * moves) * page_kb;
    const long map_bound = moves + 2;
    printf("turns=%ld slid=%ld vm=%.2fKB/turn (bound %.0f) anon=%+.0fKB (bound %.0f) mappings=%+ld (bound %ld) serves=%d bounded=%d\n",
           turns, slid, vm_per, vm_bound, rss_kb, rss_bound, mp1 - mp0, map_bound, serves,
           (int)(vm_per <= vm_bound && rss_kb <= rss_bound && mp1 - mp0 <= map_bound && slid >= n - map_bound && serves));
    fflush(stdout);
    if (strcmp(m, "stale_first") == 0) printf("read %c\n", first[0]);
    if (strcmp(m, "stale_last") == 0) printf("read %c\n", last[fill - 1]);
    if (strcmp(m, "write_last") == 0) last[0] = 'w';
    printf("end\n");
    Arena_destroy(&a);
    return 0;
}
