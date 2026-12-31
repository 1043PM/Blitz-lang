// padded.blz's C: the two kinds of byte a C program never writes, made on
// purpose and copied into arena memory over a stack full of a pointer into
// the scratch arena. tools/dangle_scan.sh builds the fixture with and without
// the flags that define those bytes (-ftrivial-auto-var-init=zero
// -fzero-init-padding-bits=all): without them the copies keep the pointer's
// bytes, with them they keep zeros.
//
// Why C and not Blitz. Blitz never writes an automatic without initializing
// it, and whether the C compiler fills an initializer's padding is the C
// compiler's choice: GCC 16 leaves the padding of a Blitz struct literal
// undefined (#705 found it there), GCC 15 — CI's ubuntu-26.04 — fills it, so
// a Blitz-only control planted a stale word on one and nothing on the other
// (#746). Here the first kind is undefined under every compiler, so the
// control plants at least one word wherever the scan runs; the second and the
// third (a struct assigned from a call, which the compiler may copy field by
// field) are planted where the compiler leaves them, and must be cleared there
// too.

// Every word of a frame below the caller's: the pointer.
static __attribute__((noinline)) void padded_flood(const void* p) {
    const void* volatile w[64];
    for (int i = 0; i < 64; i++) w[i] = p;
}

// An automatic never initialized: every byte the stores below do not reach —
// the seven after `ok` — is whatever the flood left there.
static __attribute__((noinline)) void padded_uninit(Iv* dst, i64 n) {
    Iv v;
    __asm__ volatile("" : "+m"(v)); // v is in memory, and its bytes are not known
    v.ok = true;
    v.lo = n;
    v.hi = n;
    memcpy(dst, &v, sizeof v);
}

// An initializer: its padding is undefined unless the compiler fills it.
static __attribute__((noinline)) void padded_init(Iv* dst, i64 n) {
    Iv v = { .ok = true, .lo = n, .hi = n };
    __asm__ volatile("" : "+m"(v));
    memcpy(dst, &v, sizeof v);
}

// A struct returned by value and assigned: the copy may be made field by field
// (GCC's scalar replacement of aggregates writes a returned `Iv` through the
// hidden return pointer one field at a time), which leaves the destination's
// padding as it was — here, the pointer.
static __attribute__((noinline)) Iv padded_value(i64 n) {
    Iv v = { .ok = true, .lo = n, .hi = n };
    return v;
}

static __attribute__((noinline)) void padded_assign(Iv* dst, const void* p, i64 n) {
    const void* volatile* w = (const void* volatile*)dst;
    for (size_t i = 0; i < sizeof(Iv) / sizeof(void*); i++) w[i] = p;
    *dst = padded_value(n);
}

// The grid: each way a C compiler copies a struct value into arena memory,
// over a destination flooded with the pointer, for a struct whose padding is
// a tail (`Tl`: two i64, then a bool and seven bytes) and one whose padding is
// interior (`Ip`: an i32, four bytes, an i64). Whatever the compiler does with
// each copy, the scan build must leave no stale byte in any slot.
static __attribute__((noinline)) void padded_flood_at(void* dst, size_t size, const void* p) {
    const void* volatile* w = (const void* volatile*)dst;
    for (size_t i = 0; i < size / sizeof(void*); i++) w[i] = p;
}

#define PADDED_FORMS(T, ...)                                                         \
static __attribute__((noinline)) T T##_value(i64 n) {                                \
    T v = __VA_ARGS__;                                                                    \
    return v;                                                                        \
}                                                                                    \
static __attribute__((noinline)) void T##_local(T* dst, i64 n) {                     \
    T v = __VA_ARGS__;                                                                    \
    __asm__ volatile("" : "+m"(v));                                                  \
    *dst = v;                                                                        \
}                                                                                    \
static __attribute__((noinline)) void T##_literal(T* dst, i64 n) {                   \
    *dst = (T)__VA_ARGS__;                                                                \
}                                                                                    \
static __attribute__((noinline)) void T##_param(T* dst, T v) {                       \
    *dst = v;                                                                        \
}                                                                                    \
static __attribute__((noinline)) void T##_element(T* dst, const T* src) {            \
    *dst = *src;                                                                     \
}                                                                                    \
static __attribute__((noinline)) void T##_grid(T* dst, const void* p, i64 n) {      \
    /* return by value */                                                            \
    padded_flood(p); padded_flood_at(&dst[0], sizeof(T), p); dst[0] = T##_value(n); \
    /* assignment from a local */                                                    \
    padded_flood(p); padded_flood_at(&dst[1], sizeof(T), p); T##_local(&dst[1], n);  \
    /* a struct literal */                                                           \
    padded_flood(p); padded_flood_at(&dst[2], sizeof(T), p); T##_literal(&dst[2], n);\
    /* a by-value parameter */                                                       \
    padded_flood(p); padded_flood_at(&dst[3], sizeof(T), p); T##_param(&dst[3], T##_value(n)); \
    /* an element of a vector of them, copied to another */                          \
    padded_flood(p); padded_flood_at(&dst[4], sizeof(T), p); T##_element(&dst[4], &dst[2]); \
}

PADDED_FORMS(Tl, { .a = n, .b = n, .ok = true })
PADDED_FORMS(Ip, { .x = 1, .y = n })

static inline void padded_grid(Tl* tl, Ip* ip, string near, i64 n) {
    Tl_grid(tl, near.data, n);
    Ip_grid(ip, near.data, n);
}

static inline void padded_fill(Iv* dst, string near, i64 n) {
    padded_flood(near.data);
    padded_uninit(&dst[0], n);
    padded_flood(near.data);
    padded_init(&dst[1], n);
    padded_assign(&dst[2], near.data, n);
}
