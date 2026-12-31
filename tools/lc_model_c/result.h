/* A holder of two Results, declared alike in the program: copies the second over
 * the first, n bytes (the size of the program's Result, which it hands). */
typedef struct { void* dst; void* src; } LcmPair;
static inline int64_t lcm_pair_copy(void* p, int64_t n) { LcmPair* q = (LcmPair*)p; memcpy(q->dst, q->src, (size_t)n); return 0; }
