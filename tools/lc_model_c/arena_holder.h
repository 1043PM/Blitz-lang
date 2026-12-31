/* The same, where the C reads the program's own `ArenaRef`, declared alike in
 * each: p: *Arena. */
static inline int64_t lcm_overwrite_held(ArenaRef* h) { *h->p = Arena_new(64); return 0; }
