/* The C a wrapper is written in. */
#include <string.h>
static inline string upper_twice(Arena* a, string s) {
    const i64 n = BLZ_LEN(s);
    u8* b = arenaAllocTyped(a, 2 * n + 1, u8);
    for (i64 i = 0; i < 2 * n; i++) b[i] = (u8)(s.data[i % n] & 0xDF);
    return String_placed(b, 2 * n);
}
static inline int64_t scratch_sum(int64_t n) {
    Arena a = Arena_new(1024);
    f64* v = arenaAllocTyped(&a, n, f64);
    for (i64 i = 0; i < n; i++) v[i] = (f64)i;
    f64 sum = 0;
    for (i64 i = 0; i < n; i++) sum += v[i];
    Arena_reset(&a);
    string t = String_new(&a, String_lit("kept"));
    const i64 k = BLZ_LEN(t);
    Arena_destroy(&a);
    return (int64_t)sum + k;
}
