// What a retirement costs, built with -DBLITZ_G_GENBITS=4 (generations 1..14,
// 15 is RETIRED): an arena whose first chunk is <cap> KB, reset until that
// chunk has retired <n> times, each cycle writing <fill> bytes and placing a
// string in them. A spent page can never hold a chunk again (a string tagged
// with any of its generations may still be live, and nothing traces strings:
// DEBT(gen-retire-leak)), so each retirement keeps the address range of the
// pages it spent: a malloc block's whole range (a release build's chunk under
// 32 MB), a mapping's ready pages and the page below them
// (lib/preamble.h, "RETIREMENT"), the rest of which slides past them and serves
// the arena on. The kept pages, and the shadow's whole pages of their cells,
// go back to the kernel; what stays resident is the page holding a malloc
// block's header (the C allocator reads it when a neighbour is freed) and the
// shadow pages at the two ends of the range. This row holds the costs to a
// bound per retirement — in address space, the KEPT bytes and their shadow,
// whatever the chunk's capacity beyond them; 8 pages of resident memory; and
// one mapping per 64 retirements (a retirement that left its pages a mapping
// of their own would add one each) — and a string from the first retired
// chunk still stops after all of them.
// Measured: 4.1 KB of resident anonymous memory per retirement of a 64 KB
// chunk and 0.1 to 0.2 KB of a 64 MB and a 1 GB one (where the address space
// kept was the whole chunk, 8.6 and 17 KB; before the ready pages, 4.1, 68 and
// 1,033 KB: every cell of the chunk stayed resident). Linux: the sizes are read from /proc/self/status,
// with transparent huge pages off for the process (as the nightly's harness
// runs every program: .github/scripts/bench.py), so a resident page is 4 KB on
// every host and not a large folio the host's THP policy chose. Resident
// memory is RssAnon, the process's anonymous memory, which is all the runtime
// allocates: VmRSS also counts RssFile, the executable's and libraries' pages,
// which a busy host drops and faults back in while the row runs — on the
// merge train's runner, +36.2 KB of RssFile per retirement beside the same
// +17.0 KB of RssAnon measured here. Address space is VmSize less what the
// arena's own chunk reserves now (its mapping and the runway past it), which
// no retirement gave up. RssAnon is the aggregate; what the row holds exactly is read off the kept
// ranges themselves: no whole page of one, and no whole page of
// the shadow's cells for it, is memory of this process — a page mapped
// exclusively by it (/proc/self/pagemap, bits 63 and 56), which is what RSS
// counts. Not mincore, and not the present bit alone: the merge train's
// runner (kernel 7.0.0-1019-azure) maps the shared ZERO page into a retired
// block's range — 1,533 to 1,790 pages from its start, varying run to run,
// present in the page tables while the block's whole VMA held 1.4 MB of RSS;
// each reads as zeros, is mapped exclusively by no one (bit 56 clear), is no
// file or shared page (bit 61 clear), and is no KSM page (ksm off) — a
// read-only page the kernel shares across processes, not memory the runtime
// holds or could give back.
//   ./retire_cost live|stale <cap KB> <n> <fill>
//     live    measures, prints `bounded=1`, no stop
//     stale   the same, then reads the first chunk's string: stops
// Built and run by test/api_test_stale_read.sh.
#include "preamble.h"
#include <sys/prctl.h>
#include <fcntl.h>

static int pagemap_fd = -1;

// The kept ranges, read back after the run, and the most bytes one keeps.
static char* ret_lo[4096];
static char* ret_hi[4096];
static long ret_n, slid;
static int64_t kept_max;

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
// The address space the arena's own first chunk reserves now: no retirement's.
static long own_kb(const Arena* a) {
    const ArenaChunk* c = a->first_chunk;
    return (long)((c->maplen + c->runway) / 1024);
}

static void cycle(Arena* a, int64_t fill) {
    // Every page of the fill written: a retirement that kept its pages
    // resident would cost them, past the bound.
    char* p = (char*)arena_alloc_aligned(a, fill, 1);
    memset(p, 'c', (size_t)fill);
    (void)String_placed((uint8_t*)p, 5);
    const ArenaChunk* c = a->first_chunk;
    char* const buf = c->buffer;
    // What a retirement keeps: a malloc block's buffer, or a mapping's ready
    // pages (every page of [buf, buf + ready] that is the mapping's: the one
    // past its end may be the first of the mapping above) and its header page
    // below them.
    const int64_t pages = (int64_t)(__blitz_shadow_hi(buf, (size_t)c->ready) - __blitz_shadow_lo(buf) + 1);
    char* const map_end = (char*)c + c->maplen;
    char* const lo = c->maplen != 0 ? buf - __BLZ_PAGE : buf;
    char* const ready_end = buf + pages * (int64_t)__BLZ_PAGE;
    char* const hi = c->maplen != 0 ? (ready_end < map_end ? ready_end : map_end) : buf + c->capacity;
    const long r = __blitz_chunks_retired;
    Arena_reset(a);
    if (__blitz_chunks_retired > r) {
        if (hi - lo > kept_max) kept_max = hi - lo;
        if ((char*)a->first_chunk == hi) slid++;   // it serves on, past what it kept
        if (ret_n < 4096) { ret_lo[ret_n] = lo; ret_hi[ret_n] = hi; ret_n++; }
    }
}

// The whole pages of [lo, hi) that are this process's memory: present
// (pagemap bit 63) and mapped exclusively by it (bit 56) — not the shared
// zero page; -1 when pagemap cannot be read.
static long resident(uintptr_t lo, uintptr_t hi) {
    const uintptr_t pg = (uintptr_t)1 << __BLZ_GRAN_BITS;
    lo = (lo + pg - 1) & ~(pg - 1);
    hi &= ~(pg - 1);
    long k = 0;
    static uint64_t e[4096];
    for (uintptr_t a = lo; a < hi;) {
        size_t np = (hi - a) / pg;
        if (np > 4096) np = 4096;
        const ssize_t got = pread(pagemap_fd, e, np * sizeof e[0], (off_t)(a / pg * sizeof e[0]));
        if (got != (ssize_t)(np * sizeof e[0])) return -1;
        for (size_t i = 0; i < np; i++) k += (long)((e[i] >> 63) & (e[i] >> 56) & 1);
        a += np * pg;
    }
    return k;
}
// The resident whole pages of the shadow's cells for the pages of [p, p + n].
static long cells_resident(const char* p, int64_t n) {
    long k = 0;
    uintptr_t g = (uintptr_t)p >> __BLZ_GRAN_BITS;
    const uintptr_t hi = ((uintptr_t)p + (uintptr_t)n) >> __BLZ_GRAN_BITS;
    while (g <= hi) {
        const uintptr_t last = (g | __BLZ_LEAF_MASK) < hi ? (g | __BLZ_LEAF_MASK) : hi;
        const uint32_t* first = __blitz_shadow_cell(g);
        const long r = resident((uintptr_t)first, (uintptr_t)(first + (last - g) + 1));
        if (r < 0) return -1;
        k += r;
        g = last + 1;
    }
    return k;
}

int main(int argc, char** argv) {
    if (argc != 5) { fprintf(stderr, "usage: retire_cost live|stale <cap KB> <n> <fill>\n"); return 2; }
    const char* m = argv[1];
    const int64_t cap = atol(argv[2]) * 1024;
    const long n = atol(argv[3]);
    const int64_t fill = atol(argv[4]);
    if (prctl(PR_SET_THP_DISABLE, 1, 0, 0, 0) != 0) { perror("PR_SET_THP_DISABLE"); return 2; }
    Arena a = Arena_new(cap);
    const int mapped = a.first_chunk->maplen != 0;   // a malloc block is kept whole
    char* p = (char*)arena_alloc_aligned(&a, 6, 1);
    memcpy(p, "stale", 6);
    string old = String_placed((uint8_t*)p, 5);
    // Warm up: the first retirements make the shadow's leaves, the heap's first
    // growth, and a mapping's runway.
    while (__blitz_chunks_retired < 4) cycle(&a, fill);
    const long r0 = __blitz_chunks_retired, vm0 = status_kb("VmSize:") - own_kb(&a), rss0 = status_kb("RssAnon:"), mp0 = mappings();
    ret_n = 0; slid = 0; kept_max = 0;
    while (__blitz_chunks_retired - r0 < n) cycle(&a, fill);
    const long vm1 = status_kb("VmSize:") - own_kb(&a), rss1 = status_kb("RssAnon:"), mp1 = mappings();
    pagemap_fd = open("/proc/self/pagemap", O_RDONLY);
    if (pagemap_fd < 0) { printf("unmeasured: no /proc/self/pagemap\n"); return 1; }
    long buf_res = 0, cell_res = 0;
    for (long i = 0; i < ret_n; i++) {
        const long b = resident((uintptr_t)ret_lo[i], (uintptr_t)ret_hi[i]);
        const long c = cells_resident(ret_lo[i], ret_hi[i] - ret_lo[i]);
        if (b < 0 || c < 0) { printf("unmeasured: /proc/self/pagemap read short\n"); return 1; }
        if (b > 0 && buf_res == 0) printf("kept range %ld at %p: %ld of its pages are the process's\n", i, (void*)ret_lo[i], b);
        buf_res += b;
        cell_res += c;
    }
    close(pagemap_fd);
    if (vm0 < 0 || vm1 < 0 || rss0 < 0 || rss1 < 0 || mp0 < 0 || mp1 < 0) { printf("unmeasured: no /proc/self/status or maps\n"); return 1; }
    const double vm_per = (double)(vm1 - vm0) / n, rss_per = (double)(rss1 - rss0) / n;
    const double page_kb = (double)((size_t)1 << __BLZ_GRAN_BITS) / 1024.0;
    // What a retirement keeps, the shadow leaf its address range needs (4
    // bytes a page), and a malloc block's slack page; resident, a constant
    // number of pages whatever the capacity: a malloc header's page and the
    // shadow's cells at the two ends of the range, in each leaf it crosses.
    const double vm_bound = (double)kept_max / 1024.0 * (1.0 + 4.0 / 4096.0) + 16 * page_kb, rss_bound = 8 * page_kb;
    const long map_bound = n / 64 + 2;
    // A chunk with pages its arena never reached serves on past what it kept,
    // but where a runway ran out (at most one in 64 of these).
    const int served_on = !mapped || cap <= __BLZ_READY_MIN || slid >= n - map_bound;
    printf("cap=%lldKB retired=%ld slid=%ld kept<=%lldKB vm=%.2fKB/retirement (bound %.0f) anon=%.2fKB/retirement (bound %.0f) "
           "mappings=%+ld (bound %ld) own whole pages of %ld kept ranges=%ld, of their cells=%ld bounded=%d\n",
           (long long)(cap / 1024), n, slid, (long long)(kept_max / 1024), vm_per, vm_bound, rss_per, rss_bound,
           mp1 - mp0, map_bound, ret_n, buf_res, cell_res,
           (int)(vm_per <= vm_bound && rss_per <= rss_bound && mp1 - mp0 <= map_bound && served_on && buf_res == 0 && cell_res == 0 && ret_n > 0));
    fflush(stdout);
    if (strcmp(m, "stale") == 0) __blitz_live(old, "retire_cost.c:stale");
    printf("end\n");
    Arena_destroy(&a);
    return 0;
}
