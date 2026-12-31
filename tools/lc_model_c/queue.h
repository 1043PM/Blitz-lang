#include <stdint.h>
#include <string.h>
/* A one-slot queue of the C's own: `put` copies a value's bytes into it and
   `take` copies them back out. A pointer inside the value is kept by the copy. */
static char lcm_q_slot[64];
static inline void lcm_q_put(void* value, int64_t bytes) { memcpy(lcm_q_slot, value, (size_t)bytes); }
static inline void lcm_q_take(void* out, int64_t bytes) { memcpy(out, lcm_q_slot, (size_t)bytes); }
/* The address of an arena's handle, kept by the C and read through on a later call. */
static Arena* lcm_q_home;
static inline void lcm_q_join(Arena* a) { lcm_q_home = a; }
static inline int64_t lcm_q_home_bytes(void) { return (int64_t)lcm_q_home->offset; }
