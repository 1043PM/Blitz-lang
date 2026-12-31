#ifndef LCM_FROM_H
#define LCM_FROM_H
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
/* The C of #1593: an address made a number, and a number an address. The declarations that bind the first two give the
 * address an integer type, which says that it is a number: they are false, and `*_ptr` binds the same C truly. */
static inline int64_t lcm_fr_addr(void* p) { return (int64_t)p; }
static inline void* lcm_fr_back(int64_t x) { return (void*)x; }
static inline void* lcm_fr_ptr(void* p) { return p; }
static inline int64_t lcm_fr_text_addr(string s) { return (int64_t)s.data; }
static inline string lcm_fr_text_back(int64_t x) { return String_from((const char*)x); }
/* The same beside a pointer it has no use for. */
static inline void* lcm_fr_back_beside(int64_t x, int64_t* p) { (void)p; return (void*)x; }
/* The bytes of a pointer, copied as they are; a number stored where a pointer goes, itself or as a text. */
static inline void lcm_fr_copy(void* d, const void* s) { memcpy(d, s, 8); }
static inline void lcm_fr_put(void* d, int64_t x) { *(void**)d = (void*)x; }
static inline void lcm_fr_put_text(void* d, int64_t x) { *(string*)d = String_from((const char*)x); }
static inline void lcm_fr_put_beside(void* d, int64_t x, void* z) { (void)z; *(void**)d = (void*)x; }
/* What the library gives of its own: numbers it never frees, by index; and what it was handed to keep. */
static int64_t lcm_fr_own[4] = { 5, 6, 7, 8 };
static inline void* lcm_fr_own_at(int64_t i) { return &lcm_fr_own[i & 3]; }
static inline string lcm_fr_own_text(int64_t i) { return String_from(i ? "one" : "none"); }
static void* lcm_fr_kept;
static inline void lcm_fr_keep(void* p) { lcm_fr_kept = p; }
static inline void* lcm_fr_get(void) { return lcm_fr_kept; }
#endif
