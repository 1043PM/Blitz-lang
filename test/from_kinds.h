/* The C of test_extern_from.blz that names its own types:
 * Pt { x: i64, y: i64 }, enum Hue, union Got { Text(string), None }. */
#include "../tools/lc_model_c/from.h"
static inline Pt from_pt(int64_t x) { Pt p; p.x = x; p.y = x + 1; return p; }
static inline Hue from_hue(int64_t x) { return (x & 1) ? Hue_Blue : Hue_Red; }
static inline Got from_got(int64_t x) { return Got_Text(lcm_fr_own_text(x)); }
