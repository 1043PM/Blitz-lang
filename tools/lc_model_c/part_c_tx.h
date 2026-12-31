#ifndef H_c_tx
#define H_c_tx
#include <stdint.h>
#include <string.h>
static inline Tx* c_tx(Arena* k, S* s) { Tx* r = arena_alloc(k, sizeof(Tx)); r->s = String_placed((uint8_t*)&s->n, 16); return r; }
#endif
