#ifndef LCM_KEPT_H
#define LCM_KEPT_H
/* The C that the cases of what a C function reads and uses bind. Where two functions differ in
 * what they do and take one declaration, their cases are twins: one in tools/lc_model_unsafe/,
 * one in tools/lc_model_safe/, or, where the compiler refuses the program, a block of
 * test/test_lc_model_c_reads_rejects.blz or of test/test_lc_model_safe_rejects.blz. */
typedef struct { int64_t v; string s; } lcm_kn;
/* An object it keeps, and reads on a later call. */
static const lcm_kn* lcm_kn_p;
static inline int64_t lcm_kn_keep(const void* p) { lcm_kn_p = (const lcm_kn*)p; return 1; }
/* Reads the object it kept, and not what the object points to. */
static inline int64_t lcm_kn_read(void) { return lcm_kn_p->v; }
/* Reads the text the object it kept points to. */
static inline int64_t lcm_kn_read_text(void) { return (int64_t)lcm_kn_p->s.data[0]; }
/* Keeps the last two objects it is handed, and reads both: lcm_kn_keep keeps the last one alone. */
static const lcm_kn* lcm_kn_q[2];
static inline int64_t lcm_kn_keep_two(const void* p) { lcm_kn_q[1] = lcm_kn_q[0]; lcm_kn_q[0] = (const lcm_kn*)p; return 1; }
static inline int64_t lcm_kn_read_two(void) { return lcm_kn_q[0]->v + (lcm_kn_q[1] ? lcm_kn_q[1]->v : 0); }
/* A reset of the arena it is handed and a read, in the two orders: of an operand, and of what it kept. */
static inline int64_t lcm_reset_read(Arena* a, string p) { Arena_reset(a); return (int64_t)p.data[0]; }
static inline int64_t lcm_read_reset(Arena* a, string p) { int64_t v = (int64_t)p.data[0]; Arena_reset(a); return v; }
static inline int64_t lcm_kn_reset_read(Arena* a) { Arena_reset(a); return lcm_kn_p->v; }
/* Reads the first word of its operand after the reset: the operand, and not what it points to. */
static inline int64_t lcm_reset_read_first(Arena* a, const void* p) { Arena_reset(a); return *(const void* const*)p != 0; }
/* Reads the first word of its operand and frees nothing: the reset is the program's, after the call. */
static inline int64_t lcm_read_first(const void* p) { return *(const void* const*)p != 0; }
/* Reads through its operand, into the node it points to, and frees nothing. */
static inline int64_t lcm_read_deep(const void* p) { const int64_t* at = *(const int64_t* const*)p; return at[0]; }
/* Allocates in the arena it is handed. */
static inline int64_t lcm_alloc_in(Arena* a) { uint8_t* p = arenaAllocTyped(a, 8, uint8_t); p[0] = 1; return p[0]; }
/* An arena it holds: one function allocates in it, one leaves it alone. */
static Arena* lcm_kn_ar;
static inline int64_t lcm_kn_hold(Arena* a, Arena* b) { (void)a; lcm_kn_ar = b; return 1; }
static inline int64_t lcm_kn_alloc(void) { uint8_t* p = arenaAllocTyped(lcm_kn_ar, 8, uint8_t); p[0] = 1; return p[0]; }
static inline int64_t lcm_kn_none(void) { return 1; }
/* Holds the arena it is handed. */
static inline int64_t lcm_kn_hold1(Arena* a) { lcm_kn_ar = a; return 1; }
#endif
