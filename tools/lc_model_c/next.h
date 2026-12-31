/* C that hands back the pointer it is handed, moved by one pointer. */
static inline void* lcm_next(void* p) { return (void*)((void**)p + 1); }
/* C that hands it back moved through memory it writes. */
static inline void lcm_next_out(void* p, void* out) { *(void**)out = (void*)((void**)p + 1); }
