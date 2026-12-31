#ifndef LCM_FOREVER_H
#define LCM_FOREVER_H
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
/* C whose operand is read when the process ends, as the C library reads the buffer that setvbuf was handed. The
   read is made here and not by libc, whose own reads AddressSanitizer doesn't see. */
static void* lcm_fv_p;
static int lcm_fv_text;
static void lcm_fv_read(void) {
    const char* p = lcm_fv_text ? (const char*)((string*)lcm_fv_p)->data : (const char*)lcm_fv_p;
    if (p != NULL) { volatile char c = *p; (void)c; }
}
static inline void lcm_fv_keep(void* p) { lcm_fv_p = p; atexit(lcm_fv_read); }
/* The same, of a struct that begins with a text: its bytes are read. */
static inline void lcm_fv_keep_tab(void* p) { lcm_fv_text = 1; lcm_fv_keep(p); }
/* It copies what it is handed. */
static inline void lcm_fv_copy(uint8_t* p, int64_t n) { char* q = malloc((size_t)n + 1); memcpy(q, p, (size_t)n); q[n] = 0; lcm_fv_keep(q); }
static inline void* lcm_fv_new(uint64_t n) { return calloc(1, n); }
#endif
