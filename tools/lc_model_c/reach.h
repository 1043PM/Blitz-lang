/* C with one object of its own, which it hands out and reads. */
#ifndef LCM_REACH_H
#define LCM_REACH_H
#include <stdint.h>
typedef struct { int64_t *p; } lcm_reach_row;
static lcm_reach_row lcm_reach_own;
static inline void *lcm_reach_get(void) { return &lcm_reach_own; }
static inline int64_t lcm_reach_read(void) { return *lcm_reach_own.p; }
/* A union as the program declares it, a tag and a pointer: to the object of its own. */
static inline void *lcm_reach_some(void) { static struct { int tag; void *at; } u = { 0, &lcm_reach_own }; return &u; }
/* Reads the pointer in the first word of what it is handed. */
static inline int64_t lcm_reach_through(void *p) { return **(int64_t **)p; }
/* Keeps an address, and reads the pointer there on a later call. */
static void *lcm_reach_held;
static inline int64_t lcm_reach_keep(void *p) { lcm_reach_held = p; return 1; }
static inline int64_t lcm_reach_kept(void) { return **(int64_t **)lcm_reach_held; }
/* The word before what it is handed. */
static inline int64_t **lcm_reach_before(void *p) { return (int64_t **)p - 1; }
#endif
