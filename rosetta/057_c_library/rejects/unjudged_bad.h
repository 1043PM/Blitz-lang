static inline int scaled(int n, int by) { return n * by; }
#define scaled(n) (scaled)(n, 10)
