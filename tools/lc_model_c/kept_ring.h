#ifndef LCM_KEPT_RING_H
#define LCM_KEPT_RING_H
/* C that keeps an object and a ring, and on a later call makes the ring's member lead to the object: the
 * program reads the object there under the member's type (#1606). */
static void* lcm_kr_obj;
static void** lcm_kr_ring;
static inline int64_t lcm_kr_keep_obj(void* a) { lcm_kr_obj = a; return 0; }
static inline int64_t lcm_kr_keep_ring(void* r) { lcm_kr_ring = (void**)r; return 0; }
static inline int64_t lcm_kr_put(void) { *lcm_kr_ring = lcm_kr_obj; return 0; }
#endif
