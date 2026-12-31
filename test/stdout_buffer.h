#include <stdint.h>
#include <stdio.h>
/* A buffer for stdout, which the C library writes when the process ends. */
static inline void stdout_buffer(uint8_t* b, int64_t n) { setvbuf(stdout, (char*)b, _IOFBF, (size_t)n); }
