/* A header of the program's own that calls only libc. */
#include <ctype.h>
#include <string.h>
static inline int64_t count_upper(const uint8_t* p, int64_t n) {
    int64_t k = 0;
    for (int64_t i = 0; i < n; i++) if (isupper(p[i])) k++;
    return k;
}
#define half_of(n) ((int64_t)((n) / 2))
