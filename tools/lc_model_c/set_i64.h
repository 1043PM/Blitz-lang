#include <stdint.h>
// set_i64_c: writes v through p, as its declaration's @writes(p) says.
static inline int64_t set_i64_c(int64_t* p, int64_t v) { *p = v; return v; }
