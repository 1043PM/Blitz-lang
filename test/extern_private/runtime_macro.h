/* Tests a macro of the runtime's. */
#ifdef __BLITZ_CH_CANCELLED
#define cancels 1
#else
#define cancels 0
#endif
static inline int64_t knows(void) { return cancels; }
