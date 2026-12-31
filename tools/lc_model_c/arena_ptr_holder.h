/* The C that the cases of a task's join (test/test_lc_model_task_join_rejects.blz) bind
 * with `@extern`, where the C reads the program's own `Hold`, declared alike in each:
 * p: *Arena. Each hands back or stores a pointer to an arena of its own, which it was never
 * handed — a `*Arena` that the program has no name for. */
static inline Arena* x_hold_arena(void) { static Arena g; static int made = 0; if (!made) { g = Arena_new(1024); made = 1; } return &g; }
static inline Hold x_hold_of(void) { Hold h; h.p = x_hold_arena(); return h; }
static inline Hold* x_new_hold(Arena* a) { Hold* h = (Hold*)arena_alloc(a, sizeof(Hold)); h->p = x_hold_arena(); return h; }
static inline int64_t x_set_hold(Hold* h) { h->p = x_hold_arena(); return 0; }
