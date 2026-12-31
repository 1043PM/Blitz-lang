#include <stdint.h>
// A pointer to anything, as one to bytes.
static inline uint8_t* lc_as_bytes(void* p) { return (uint8_t*)p; }
