#ifndef H_c_ppf
#define H_c_ppf
#include <stdint.h>
#include <string.h>
static inline int64_t** c_ppf(Arena* k, S* s) { int64_t** r = arena_alloc(k, 8); *r = &s->n + 1; return r; }
#endif
