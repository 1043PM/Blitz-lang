#ifndef LCM_PART_KEPT_H
#define LCM_PART_KEPT_H
#include <stdint.h>
/* C that keeps an address, and gives in a later call the word after it; and C that gives numbers of its own. */
static void* lcm_pk_p;
static int64_t lcm_pk_own[2] = {41, 42};
static inline void lcm_pk_keep(void* s) { lcm_pk_p = s; }
static inline int64_t* lcm_pk_next(void) { return (int64_t*)lcm_pk_p + 1; }
static inline int64_t* lcm_pk_next_of(void* q) { (void)q; return (int64_t*)lcm_pk_p + 1; }
static inline int64_t* lcm_pk_mine(void) { return lcm_pk_own; }
static inline int64_t* lcm_pk_mine_of(void* q) { (void)q; return lcm_pk_own; }
/* The same address, of the value it is handed; and the number that is there. */
static inline int64_t* lcm_pk_of(void* s) { return (int64_t*)s + 1; }
static inline int64_t lcm_pk_at(void* s) { return ((int64_t*)s)[1]; }
/* C that is handed an arena, itself or in a value, and steps to what lies before the handle. */
struct lcm_pk_holder { Arena* ar; };
static inline int64_t** lcm_pk_before(void* a) { return (int64_t**)((char*)a - 8); }
static inline int64_t** lcm_pk_before_in(void* h) { return (int64_t**)((char*)((struct lcm_pk_holder*)h)->ar - 8); }
#define lcm_pk_before_by(h) ((int64_t**)((char*)((h).ar) - 8))
static inline void lcm_pk_before_out(void* a, void* o) { *(int64_t***)o = (int64_t**)((char*)a - 8); }
static inline void lcm_pk_put_before(void* a, void* p) { *(void**)((char*)a - 8) = p; }
static inline int64_t** lcm_pk_before_kept(void) { return (int64_t**)((char*)lcm_pk_p - 8); }
/* It makes an object in the arena. */
static inline void* lcm_pk_new(Arena* a) { int64_t* n = (int64_t*)arena_alloc(a, 8); *n = 5; return n; }
#endif
