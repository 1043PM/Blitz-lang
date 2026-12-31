#include <stdint.h>
#include "preamble.h"
/* Zero-filled room for four texts, made in the arena it is handed: the program
 * says by its declaration what is there. */
static inline void* lcm_room(Arena* a) { return arena_alloc(a, 4 * sizeof(string)); }
