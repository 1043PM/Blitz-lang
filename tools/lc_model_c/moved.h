#ifndef LCM_MOVED_H
#define LCM_MOVED_H
#include <string.h>
#include <stdint.h>
/* C that copies n bytes, whatever they are. */
static inline void lcm_mv_copy(void* d, const void* s, int64_t n) { memcpy(d, s, (size_t)n); }
/* C that hands back the address of a number as one of bytes. */
static inline uint8_t* lcm_mv_bytes(int64_t* p) { return (uint8_t*)p; }
/* C that keeps two addresses, and copies through them later. */
static void* lcm_mv_kept_d; static void* lcm_mv_kept_s;
static inline void lcm_mv_keep(int64_t* d, int64_t* s) { lcm_mv_kept_d = d; lcm_mv_kept_s = s; }
static inline void lcm_mv_run(int64_t n) { memcpy(lcm_mv_kept_d, lcm_mv_kept_s, (size_t)n); }
/* C that writes the address it is handed into what it is handed, as one of bytes. */
static inline void lcm_mv_out(int64_t* p, uint8_t** o) { *o = (uint8_t*)p; }
/* C that stores the address it is handed beside the pointer it is handed. */
static inline void lcm_mv_beside(int64_t** p, int64_t* v) { p[1] = v; }
/* C that hands back the pointer after the one it is handed. */
static inline int64_t** lcm_mv_next(int64_t** p) { return p + 1; }
/* The same two, of a pointer to any pointer, and one that writes the next into what it is handed. */
static inline void* lcm_mv_next_of(void* p) { return (void**)p + 1; }
static inline void lcm_mv_beside_of(void* p, void* v) { ((void**)p)[1] = v; }
static inline void lcm_mv_next_out(void* p, void* o) { *(void***)o = (void**)p + 1; }
#endif
