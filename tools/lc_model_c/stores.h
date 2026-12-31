#ifndef LCM_STORES_H
#define LCM_STORES_H
/* The C that the cases of what a C function stores in memory it kept bind (#1519): each keeps a
 * pointer it is handed, or stores one it holds in memory an earlier call kept. The declarations
 * that bind them are true: one that stores never says `@writes(none)`, which speaks of the kept
 * memory too. */
/* The memory it kept: a slot, the slot a holder points to, two slots side by side. */
static void** lcm_st_slot;
static inline int64_t lcm_st_keep(void* p) { lcm_st_slot = (void**)p; return 0; }
static inline int64_t lcm_st_keep_inner(void* p) { lcm_st_slot = *(void***)p; return 0; }
static inline int64_t lcm_st_keep_second(void* p) { lcm_st_slot = (void**)p + 1; return 0; }
/* Stores its operand there. */
static inline int64_t lcm_st_store(void* p) { *lcm_st_slot = p; return 0; }
/* Holds an object, and stores it there when a later call says so. */
static void* lcm_st_held;
static inline int64_t lcm_st_hold(void* p) { lcm_st_held = p; return 0; }
/* Keeps a slot and an object in one call; and reads the object, storing nothing. */
static inline int64_t lcm_st_keep_both(void* s, void* p) { lcm_st_slot = (void**)s; lcm_st_held = p; return 0; }
static inline int64_t lcm_st_look(void) { return lcm_st_held != 0; }
static inline int64_t lcm_st_tick(void) { if (lcm_st_slot && lcm_st_held) *lcm_st_slot = lcm_st_held; return 0; }
/* Reads its operand, and keeps nothing. */
static inline int64_t lcm_st_use(const void* p) { return *(const int64_t*)p; }
/* A place that holds text. */
static string* lcm_st_text;
static inline int64_t lcm_st_keep_text(string* t) { lcm_st_text = t; return 0; }
static inline int64_t lcm_st_store_text(string s) { *lcm_st_text = s; return 0; }
/* Memory of its own that holds a pointer it was handed, and its address stored in the kept slot. */
static void* lcm_st_own;
static inline int64_t lcm_st_own_set(void* p) { lcm_st_own = p; return 0; }
static inline int64_t lcm_st_store_own(void) { *lcm_st_slot = &lcm_st_own; return 0; }
/* The last two objects it was handed: the first word of the later one goes into the earlier one. */
static void** lcm_st_two[2];
static inline int64_t lcm_st_keep_env(void* p) { lcm_st_two[1] = lcm_st_two[0]; lcm_st_two[0] = (void**)p; return 0; }
static inline int64_t lcm_st_copy_env(void) { *lcm_st_two[1] = *lcm_st_two[0]; return 0; }
/* A box of its own, which it hands out: what the program stores in it C holds. */
typedef struct { void* s; void* n; } lcm_st_boxed;
static lcm_st_boxed lcm_st_box_v;
static inline void* lcm_st_box(void) { return &lcm_st_box_v; }
static inline int64_t lcm_st_box_out(void* pp) { *(void**)pp = &lcm_st_box_v; return 0; }
/* Stores in the slot the box holds: the object it holds, or the object the box holds. */
static inline int64_t lcm_st_box_tick(void) { *(void**)lcm_st_box_v.s = lcm_st_held; return 0; }
static inline int64_t lcm_st_box_copy(void) { *(void**)lcm_st_box_v.s = lcm_st_box_v.n; return 0; }
static inline int64_t lcm_st_box_look(void) { return *(const int64_t*)lcm_st_box_v.n; }
/* An arena it holds. It makes an object there, or in the one it is handed, and stores it in the
 * slot it kept. */
static Arena* lcm_st_ar;
static inline int64_t lcm_st_hold_arena(Arena* a) { lcm_st_ar = a; return 0; }
static inline int64_t lcm_st_make_in(Arena* a) { int64_t* n = arenaAllocTyped(a, 1, int64_t); *n = 7; *lcm_st_slot = n; return 0; }
static inline int64_t lcm_st_make(void) { return lcm_st_make_in(lcm_st_ar); }
/* The same of an object that holds the one it holds. */
static inline int64_t lcm_st_make_around(void) { void** b = arenaAllocTyped(lcm_st_ar, 1, void*); *b = lcm_st_held; *lcm_st_slot = b; return 0; }
/* Keeps both, and writes the object alone. */
static inline int64_t lcm_st_both(void* s, void* n) { lcm_st_slot = (void**)s; lcm_st_held = n; *(int64_t*)n = 8; return 0; }
#endif
