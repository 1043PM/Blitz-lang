#ifndef H_c_boxn
#define H_c_boxn
#include <stdint.h>
#include <string.h>
static inline Pr* c_boxn(Arena* k, S* s) { Pr* r = arena_alloc(k, sizeof(Pr)); r->a = &s->n + 1; return r; }
#endif
