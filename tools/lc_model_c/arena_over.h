/* The C that the cases of a task's join (test/test_lc_model_overwrite_rejects.blz,
 * test/test_lc_model_task_join_rejects.blz) bind with `@extern` and mark `@writes`:
 * each writes a new arena over the one its pointer reaches — but `x_same`, which hands back
 * the pointer it is given, and `x_global`, which hands back an arena of its own it was never
 * handed: a `*Arena` that the program has no name for. */
static inline int64_t x_over(Arena* a) { *a = Arena_new(64); return 0; }
static inline int64_t x_over2(Arena** pp) { **pp = Arena_new(64); return 0; }
static inline void x_over_void(Arena* a) { *a = Arena_new(64); }
static inline bool x_over_bool(Arena* a) { *a = Arena_new(64); return true; }
static inline int64_t x_over_two(Arena* a, Arena* keep) { (void)keep; *a = Arena_new(64); return 0; }
static inline Arena* x_same(Arena* a) { return a; }
static inline Arena* x_global(void) { static Arena g; static int made = 0; if (!made) { g = Arena_new(1024); made = 1; } return &g; }
static inline Arena* x_global_handed(Arena* a) { (void)a; return x_global(); }
/* Two arenas of the C's own behind one function: each call hands back the other one. */
static inline Arena* x_two(void) { static Arena g[2]; static int made = 0, k = 0; if (!made) { g[0] = Arena_new(1024); g[1] = Arena_new(1024); made = 1; } k ^= 1; return &g[k]; }
/* Resets the arena of the C's own that `x_global` hands out: it is handed nothing. */
static inline int64_t x_global_reset(void) { Arena_reset(x_global()); return 0; }
/* Reads nothing and frees nothing. */
static inline int64_t x_idle(void) { return 0; }
