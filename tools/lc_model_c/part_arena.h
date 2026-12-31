#ifndef LCM_PART_ARENA_H
#define LCM_PART_ARENA_H
/* C that is handed the address of an arena, or of a struct that has one or leads to one, and gives the address of the word
 * after the arena: itself, or in an object it makes. */
typedef struct { void* at; } lcm_pa_box;
typedef struct { Arena* p; } lcm_pa_ref;
static inline void* lcm_pa_after(Arena* a) { return a + 1; }
static inline void* lcm_pa_after_box(Arena* a, Arena* k) { lcm_pa_box* b = arenaAllocTyped(k, 1, lcm_pa_box); b->at = a + 1; return b; }
static inline void* lcm_pa_of(void* h) { return (Arena*)h + 1; }
static inline void* lcm_pa_by_ref(void* r) { return ((lcm_pa_ref*)r)->p + 1; }
#endif
