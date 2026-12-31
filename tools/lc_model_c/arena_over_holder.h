/* The same, where the C reads the program's own `HA`, declared alike in each:
 * a: Arena. */
static inline int64_t x_overh(HA* h) { h->a = Arena_new(64); return 0; }
