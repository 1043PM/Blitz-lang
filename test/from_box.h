/* The C of the test_extern_from*.blz programs that names types of the
 * program's own, declared alike in each: Num { v: i64 }, Bx { n: *Num, x: i64 }. */
#include "../tools/lc_model_c/from.h"
static inline Bx from_box(int64_t x) { Bx b; b.n = (Num*)lcm_fr_own_at(x); b.x = x; return b; }
/* Its pointer is the number it was handed. */
static inline Bx from_box_back(int64_t x) { Bx b; b.n = (Num*)x; b.x = 0; return b; }
