#ifndef LCM_PART_H
#define LCM_PART_H
#include <stdint.h>
/* C that writes out, or hands back, the address of the word after a number: s is a struct that begins with one. */
static inline void lcm_pt_next_out(void* s, int64_t** o) { *o = (int64_t*)s + 1; }
static inline void lcm_pt_next_in(void* s, void* o) { *(int64_t**)o = (int64_t*)s + 1; }
/* C that hands back what it is handed, or the word after the one it handed back before. */
static inline void* lcm_pt_step(void* h, void* w) { return w ? (void*)((void**)w + 1) : h; }
#endif
