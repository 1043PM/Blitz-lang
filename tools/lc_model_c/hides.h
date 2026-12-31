#ifndef LCM_HIDES_H
#define LCM_HIDES_H
#include <stdint.h>
#include <string.h>
/* C that puts the pointer it is handed in memory whose type, in the program, shows none, and C that gives it back or reads
 * through it (#1352). A binding of the first says `@keeps` of that pointer. */
static inline void lcm_hide(void* p, void* n) { *(void**)p = n; }
static inline void lcm_hide_through(void* h, void* n) { *(void**)(*(void**)h) = n; }
static inline void* lcm_hidden(void* p) { return *(void**)p; }
static inline int64_t lcm_hidden_read(void* p) { return **(int64_t**)p; }
/* C that copies a short text there, and C that gives it back as a text: the same declarations, and nothing kept. */
static inline void lcm_text_in(void* p, string s, int64_t n) { if (n > 15) n = 15; memcpy(p, s.data, (size_t)n); ((char*)p)[n] = 0; }
static inline string lcm_text_out(void* p) { return String_from((char*)p); }
#endif
