#ifndef LCM_CARRIED_H
#define LCM_CARRIED_H
#include <stdint.h>
/* C that is handed a pointer inside a value (#1853) and stores through it: the value is a copy, and what it points to is
 * the caller's. Macros, since the types are each program's own. */
#define lcm_ca_put(s, m) ((void)((s).at->x = (m).at))
#define lcm_ca_put_one(w) ((void)((w).p->x = (w).q))
#define lcm_ca_put_union(s, m) ((void)((*(void***)&(s).payload)[0] = *(void**)&(m).payload))
#define lcm_ca_put_made(s, h) ((void)((s).at->x = arenaAllocTyped((h).a, 1, M)))
#define lcm_ca_put_vec(w, m) ((void)((w).v.data[0] = (m).at))
#define lcm_ca_put_num(s) ((void)(*(s).n = 7))
/* Of two numbers, the words after them. */
#define lcm_ca_copy_next(d) ((void)((d).to[1] = (d).from[1]))
/* The elements of a container, by their pointer and their count; and a pointer for the program to store in one. */
#define lcm_ca_fill(p, n) ((void)((n) > 0 ? ((p)[0] = 7) : 0))
#define lcm_ca_pick(m) ((m).at)
#define lcm_ca_last(s) ((int64_t)((s).at->x == 0))
/* And what an earlier call kept. */
static void* lcm_ca_kept;
#define lcm_ca_keep(s) ((void)(lcm_ca_kept = (s).at))
#define lcm_ca_put_kept(s) ((void)((s).at->x = lcm_ca_kept))
/* A new arena in the place of the one that a value, or what a pointer leads to, holds the address of. */
#define lcm_ca_remake(h) ((void)(*(h).a = Arena_new(1024)))
#define lcm_ca_remake_at(h) ((void)(*(h)->a = Arena_new(1024)))
/* What C does with an arena that a value holds the address of: allocates in it, and resets it. */
#define lcm_ca_alloc(h) ((void)arena_alloc((h).a, 16))
#define lcm_ca_reset(h) Arena_reset((h).a)
#endif
