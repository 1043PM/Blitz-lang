#ifndef LCM_PART_LIST_H
#define LCM_PART_LIST_H
#include <stdint.h>
/* C that gives the next object of a list: a struct of a number and the pointer to the next. */
typedef struct { int64_t n; void* next; } lcm_pl_link;
static inline void* lcm_pl_next(void* l) { return ((lcm_pl_link*)l)->next; }
#endif
