#ifndef H_c_bon
#define H_c_bon
#include <stdint.h>
#include <string.h>
static inline void c_bon(Arena* k, S* s, Pr** o) { Pr* r = arena_alloc(k, sizeof(Pr)); r->a = &s->n + 1; *o = r; }
#endif
