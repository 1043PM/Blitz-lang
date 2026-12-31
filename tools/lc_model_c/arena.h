/* The C that the programs of tools/lc_model_unsafe/, tools/lc_model_safe/ and
 * test/test_lc_model_*rejects.blz bind with `@extern`, where it names no struct. */
static inline string lcm_same_text(Arena* a, string s) { (void)a; return s; }
static inline Arena* lcm_same_arena(Arena* a) { return a; }
static inline Arena lcm_arena_copy(Arena* a) { return *a; }
static inline int64_t lcm_reset(Arena* a) { Arena_reset(a); return 0; }
static inline int64_t lcm_bytes(Arena* a) { return (int64_t)sizeof(*a); }
static inline int64_t lcm_reset_second(Arena* a, Arena* b) { (void)a; Arena_reset(b); return 0; }
static inline int32_t lcm_touch(Arena* a) { (void)a; return 0; }
static inline int64_t lcm_overwrite(Arena* a) { *a = Arena_new(64); return 0; }
static inline int64_t lcm_overwrite_through(Arena** pp) { **pp = Arena_new(64); return 0; }
/* A text the C keeps for a later call, and hands back as it is. */
static string lcm_kept_text_v;
static inline int64_t lcm_keep_text(string s) { lcm_kept_text_v = s; return 0; }
static inline string lcm_kept_text(void) { return lcm_kept_text_v; }
/* A pointer the C keeps, and reads itself on a later call. */
static int64_t* lcm_kept_cell_v;
static inline int64_t lcm_keep_cell(int64_t* p) { lcm_kept_cell_v = p; return 0; }
static inline int64_t lcm_read_cell(void) { return *lcm_kept_cell_v; }
/* Reads the text beside the cell it kept: the cell is the first field of a struct whose second is a string. */
static inline int64_t lcm_read_cell_text(void) { const string* s = (const string*)(lcm_kept_cell_v + 1); return (int64_t)s->data[0]; }
/* An arena the C holds from an earlier call, and resets on a later one: beside the arena
   that call is handed, or while it only allocates in the one it is handed. */
static Arena* lcm_held_arena_v;
static inline int64_t lcm_hold_arena(Arena* a) { lcm_held_arena_v = a; return 0; }
static inline int64_t lcm_reset_both(Arena* b) { Arena_reset(b); Arena_reset(lcm_held_arena_v); return 0; }
static inline int64_t lcm_reset_held_alloc_in(Arena* b) { (void)arena_alloc(b, 8); Arena_reset(lcm_held_arena_v); return 0; }
/* A C that holds a pointer it is handed, reads through it, and hands it back on request. */
static const uint8_t* lcm_watch_p;
static inline int64_t lcm_watch(Arena* a, const uint8_t* p) { (void)a; lcm_watch_p = p; return 0; }
static inline int64_t lcm_watch_first(void) { return (int64_t)lcm_watch_p[0]; }
static inline uint8_t* lcm_watch_get(void) { return (uint8_t*)lcm_watch_p; }
/* It writes the pointer it holds through the pointer it is handed. */
static inline int64_t lcm_watch_put(void* out) { *(uint8_t**)out = (uint8_t*)lcm_watch_p; return 0; }
/* Writes through an untyped pointer it is handed. */
static inline int64_t lcm_put_seven(void* out) { *(int64_t*)out = 7; return 0; }
/* Reads nothing through the untyped pointer it is handed. */
static inline int64_t lcm_peek_ptr(void* p) { (void)p; return 0; }
/* A C that holds a struct it is handed until an arena ends, and reads the integer its first member points to. */
static void* lcm_link_v;
static inline int64_t lcm_hold_link(Arena* a, void* h) { (void)a; lcm_link_v = h; return 0; }
static inline int64_t lcm_read_link(void) { return **(int64_t**)lcm_link_v; }
/* Reads the integer the first member of a struct points to, and one that stores a pointer there. */
static inline int64_t lcm_peek_link(void* h) { return **(int64_t**)h; }
static inline int64_t lcm_put_link(void* h, void* n) { *(void**)h = n; return 0; }
/* Resets the arena the first member of a struct points to. */
static inline int64_t lcm_reset_first(void* h) { Arena_reset(*(Arena**)h); return 0; }
/* The address after the integer it is handed: it writes nothing, keeps nothing and frees nothing. */
static inline int64_t* lcm_next_i64(int64_t* p) { return p + 1; }
