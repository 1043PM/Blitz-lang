#ifndef LCM_TWO_TYPES_H
#define LCM_TWO_TYPES_H
#include <stdint.h>
/* C that gives the struct after a number, the memory after a struct of two words, and what it was handed. */
static inline void* lcm_tt_i(void* y) { return (int64_t*)y + 1; }
static inline void* lcm_tt_next(void* x) { return (int64_t*)x + 2; }
static inline void* lcm_tt_id(void* y) { return y; }
#endif
