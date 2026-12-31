#ifndef H_c_hd
#define H_c_hd
#include <stdint.h>
#include <string.h>
static inline Hd c_hd(Arena* k, S* s) { Pr* r = arena_alloc(k, sizeof(Pr)); r->a = &s->n + 1; Hd h; h.p = r; return h; }
#endif
