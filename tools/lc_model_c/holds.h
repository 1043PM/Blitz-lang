#ifndef LCM_HOLDS_H
#define LCM_HOLDS_H
/* The C that the cases of an arena C holds bind (#1519, #1660): one the program stored in memory C
 * handed out, or that a call kept, and an object C made there for itself. The declarations that
 * bind them are true: one that keeps such an object does not say `@keeps(none)`. */
/* A box of its own, which it hands out, itself or by way of another. */
typedef struct { int64_t v; Arena* ar; } lcm_h_boxed;
static lcm_h_boxed lcm_h_box_v;
static lcm_h_boxed* lcm_h_box_p = &lcm_h_box_v;
static inline void* lcm_h_box(void) { return &lcm_h_box_v; }
static inline void* lcm_h_box2(void) { return &lcm_h_box_p; }
/* The slot it keeps. It makes an object in the arena its box holds, and stores it in the slot, or hands it back. */
static int64_t** lcm_h_slot;
static inline int64_t lcm_h_keep(void* s) { lcm_h_slot = (int64_t**)s; return 0; }
static inline int64_t* lcm_h_node(Arena* a) { int64_t* n = arenaAllocTyped(a, 1, int64_t); *n = 7; return n; }
static inline int64_t lcm_h_make(void) { *lcm_h_slot = lcm_h_node(lcm_h_box_v.ar); return 0; }
static inline void* lcm_h_new(void) { return lcm_h_node(lcm_h_box_v.ar); }
/* Frees, or allocates in, the arena its box holds; and does neither. */
static inline int64_t lcm_h_reset(void) { Arena_reset(lcm_h_box_v.ar); return 0; }
static inline int64_t lcm_h_use(void) { return *lcm_h_node(lcm_h_box_v.ar); }
static inline int64_t lcm_h_look(void) { return 1; }
/* An object it makes for itself in an arena it is handed, or its box holds. It hands it back, or reads it. */
static int64_t* lcm_h_last_v;
static inline int64_t lcm_h_hold(Arena* a) { lcm_h_last_v = lcm_h_node(a); return 0; }
static inline int64_t lcm_h_hold_beside(Arena* a, void* p) { (void)p; return lcm_h_hold(a); }
static inline int64_t lcm_h_hold_in_box(void) { return lcm_h_hold(lcm_h_box_v.ar); }
static inline void* lcm_h_last(void) { return lcm_h_last_v; }
static inline int64_t lcm_h_read(void) { return *lcm_h_last_v; }
/* Makes an object in the arena it is handed, keeping nothing. */
static inline int64_t lcm_h_scratch(Arena* a) { return *lcm_h_node(a); }
/* The place it watches. It copies out of it the pointer that is there, and reads that, or stores it in the slot it kept. */
static int64_t** lcm_h_place;
static int64_t* lcm_h_seen;
static inline int64_t lcm_h_watch(void* p) { lcm_h_place = (int64_t**)p; return 0; }
static inline int64_t lcm_h_note(void) { lcm_h_seen = *lcm_h_place; return 0; }
static inline int64_t lcm_h_read_seen(void) { return *lcm_h_seen; }
static inline int64_t lcm_h_put_seen(void) { *lcm_h_slot = lcm_h_seen; return 0; }
/* Frees the arena it is handed, and reads the object it made for itself. */
static inline int64_t lcm_h_reset_read(Arena* b) { Arena_reset(b); return *lcm_h_last_v; }
/* An arena it keeps, and frees at each call. */
static Arena* lcm_h_frame_v;
static inline int64_t lcm_h_keep_frame(Arena* a) { lcm_h_frame_v = a; return 0; }
static inline int64_t lcm_h_frame(void) { Arena_reset(lcm_h_frame_v); return 0; }
#endif
