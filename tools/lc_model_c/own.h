#include <string.h>
/* A C library with an arena of its own: it hands out text made there, and clears the arena. */
static Arena lcm_po_arena; static int lcm_po_made;
static inline Arena* lcm_po(void) { if (!lcm_po_made) { lcm_po_arena = Arena_new(256); lcm_po_made = 1; } return &lcm_po_arena; }
static inline string lcm_po_text(void) { uint8_t* b = arenaAllocTyped(lcm_po(), 8, uint8_t); memcpy(b, "by C own", 8); return String_placed(b, 8); }
typedef struct { string text; } lcm_po_note;
static inline int64_t lcm_po_fill(void* out) { ((lcm_po_note*)out)->text = lcm_po_text(); return 1; }
static inline int64_t lcm_po_clear(void) { Arena_reset(lcm_po()); return 0; }
/* The pool shape: C keeps a pointer into its own arena, clears the arena, then reads it. */
static string* lcm_po_kept;
static inline string* lcm_po_alloc(void) { string* p = arenaAllocTyped(lcm_po(), 1, string); *p = lcm_po_text(); return p; }
static inline int64_t lcm_po_keep(string* p) { lcm_po_kept = p; return 0; }
static inline int64_t lcm_po_read(void) { return (int64_t)lcm_po_kept->data[0]; }
