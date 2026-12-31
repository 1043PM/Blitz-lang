/* Reads the runtime's own state by one of its internal functions. */
static inline int64_t depth_of(void) {
    return (int64_t)__blitz_chain_open(NULL);
}
