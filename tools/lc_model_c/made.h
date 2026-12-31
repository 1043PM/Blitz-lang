#ifndef LCM_MADE_H
#define LCM_MADE_H
/* A struct of the C's own, made in the arena it is handed: two numbers and a pointer. It hands the program the
 * address of the numbers, and, handed that, the whole. */
typedef struct { int64_t a, b; void* p; } lcm_made_s;
static inline void* lcm_made_new(Arena* k) { lcm_made_s* s = arenaAllocTyped(k, 1, lcm_made_s); s->a = 1; s->b = 2; s->p = 0; return s; }
static inline void* lcm_made_whole(void* q) { return q; }
#endif
