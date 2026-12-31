// C functions that test/test_extern_ok.blz binds: a value of each kind that
// crosses to C as it is.
static inline int64_t xc_widths(int8_t a, int16_t b, int32_t c, int64_t d, uint8_t e, uint16_t f, uint32_t g, uint64_t h) {
    return a + b + c + d + e + f + (int64_t)g + (int64_t)h;
}
static inline float xc_half(float x) { return x / 2.0f; }
static inline bool xc_not(bool b) { return !b; }
static inline int64_t xc_box(XcBox b) { return b.v; }
static inline int64_t xc_kind(XcKind k) { return (int64_t)k; }
static inline XcVal xc_same(XcVal v) { return v; }
