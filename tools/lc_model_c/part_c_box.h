#ifndef H_c_box
#define H_c_box
#include <stdint.h>
#include <string.h>
static inline Pr* c_box(Arena* k, S* s) { Pr* r = arena_alloc(k, sizeof(Pr)); r->a = &s->n; return r; }
#endif
