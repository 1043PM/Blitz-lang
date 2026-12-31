/* C that hands back the memory it is handed, as another type. */
static inline void* lcm_retype(void* p) { return p; }
/* C that reads a number in what it is handed, and nothing else. */
static inline int64_t lcm_peek(void* p) { return *(int64_t*)p; }
/* C that hands back what it is handed through memory it writes. */
static inline void lcm_retype_out(void* p, void* out) { *(void**)out = p; }
/* C that hands back a text of its own. */
static inline string lcm_retype_text(void* p) { (void)p; return String_placed((uint8_t*)"by C", 4); }
