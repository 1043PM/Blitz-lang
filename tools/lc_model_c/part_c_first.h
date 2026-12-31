#ifndef H_c_first
#define H_c_first
#include <stdint.h>
#include <string.h>
static inline A** c_first(H* h) { return &h->a; }
#endif
