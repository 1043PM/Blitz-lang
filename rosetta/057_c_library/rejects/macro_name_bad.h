// The header of macro_name_bad.blz.
static inline int c_open(int a, int flags) { return a * flags; }
#define FLAGS 3
#define opens(a) c_open(a, FLAGS)
