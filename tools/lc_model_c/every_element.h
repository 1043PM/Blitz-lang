#ifndef LCM_EVERY_ELEMENT_H
#define LCM_EVERY_ELEMENT_H
#include <stdint.h>
/* C that keeps an object it is handed; a later call takes what a member of it leads to then, one after reads that, and one
 * stores it in the object again. */
typedef struct { int64_t id; const int64_t* room; } lcm_ee_man;
static lcm_ee_man* lcm_ee_m;
static const int64_t* lcm_ee_room;
static inline int64_t lcm_ee_keep(const void* m) { lcm_ee_m = (lcm_ee_man*)m; return 1; }
static inline int64_t lcm_ee_take(void) { lcm_ee_room = lcm_ee_m->room; return 2; }
static inline int64_t lcm_ee_read(void) { return *lcm_ee_room; }
static inline int64_t lcm_ee_put(void) { lcm_ee_m->room = lcm_ee_room; return 3; }
#endif
