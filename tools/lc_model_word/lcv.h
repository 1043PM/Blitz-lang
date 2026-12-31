/* The C side of the programs of tools/lc_convergence_gen.py: it keeps one
 * pointer, one string, one arena and the address of one slot, which it fills with what it is handed or with the
 * pointer it kept, hands each back as it is, reads them when it is
 * handed them and when it is handed nothing, and resets an arena, before its read of
 * an operand or after it. */
static const void* lcv_p;
static string lcv_s;
static Arena* lcv_a;
static inline int64_t lcv_keep(const void* p) { lcv_p = p; return 0; }
static inline void* lcv_kept(void) { return (void*)lcv_p; }
static inline int64_t lcv_keep_text(string s) { lcv_s = s; return 0; }
static inline string lcv_kept_text(void) { return lcv_s; }
static inline int64_t lcv_keep_arena(Arena* a) { lcv_a = a; return 0; }
static inline Arena* lcv_kept_arena(void) { return lcv_a; }
static const void** lcv_pp;
static inline int64_t lcv_keep_slot(void* pp) { lcv_pp = (const void**)pp; return 0; }
static inline int64_t lcv_fill(const void* p) { *lcv_pp = p; return 0; }
static inline int64_t lcv_keep_both(void* pp, const void* p) { lcv_pp = (const void**)pp; lcv_p = p; return 0; }
static inline void* lcv_at(void* p) { return *(void**)p; }
static inline int64_t lcv_deep(void* p) { return (int64_t)**(const uint8_t**)p; }
static inline int64_t lcv_restore(void) { *lcv_pp = lcv_p; return 0; }
static inline int64_t lcv_read(const void* p) { return (int64_t)((const uint8_t*)p)[0]; }
static inline int64_t lcv_read_text(string s) { return (int64_t)((const uint8_t*)s.data)[0]; }
static inline int64_t lcv_use_arena(Arena* a) { char* p = (char*)arena_alloc(a, 8); p[0] = 1; return p[0]; }
static inline int64_t lcv_read_held(void) { return lcv_read(lcv_p); }
static inline int64_t lcv_read_held_text(void) { return lcv_read_text(lcv_s); }
static inline int64_t lcv_use_held_arena(void) { return lcv_use_arena(lcv_a); }
static inline int64_t lcv_reset(Arena* a) { Arena_reset(a); return 0; }
static inline int64_t lcv_reset_read(Arena* a, const void* p) { Arena_reset(a); return lcv_read(p); }
static inline int64_t lcv_read_reset(Arena* a, const void* p) { int64_t v = lcv_read(p); Arena_reset(a); return v; }
static inline int64_t lcv_reset_read_held(Arena* a) { Arena_reset(a); return lcv_read_held(); }
static inline int64_t lcv_read_reset_held(Arena* a) { int64_t v = lcv_read_held(); Arena_reset(a); return v; }
static inline int64_t lcv_reset_read_held_text(Arena* a) { Arena_reset(a); return lcv_read_held_text(); }
static inline int64_t lcv_read_reset_held_text(Arena* a) { int64_t v = lcv_read_held_text(); Arena_reset(a); return v; }
static inline int64_t lcv_reset_read_held_arena(Arena* a) { Arena_reset(a); return lcv_use_held_arena(); }
static inline int64_t lcv_read_reset_held_arena(Arena* a) { int64_t v = lcv_use_held_arena(); Arena_reset(a); return v; }
static inline int64_t lcv_reset_read_text(Arena* a, string s) { Arena_reset(a); return lcv_read_text(s); }
static inline int64_t lcv_read_reset_text(Arena* a, string s) { int64_t v = lcv_read_text(s); Arena_reset(a); return v; }
