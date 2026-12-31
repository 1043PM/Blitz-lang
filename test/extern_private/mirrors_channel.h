/* Reaches a channel's queue through a copy of the runtime's struct. */
typedef struct BlitzChannel Mirror;
static inline int64_t mirrored(void) { return (int64_t)sizeof(Mirror*); }
