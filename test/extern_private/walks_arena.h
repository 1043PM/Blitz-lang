/* Walks an arena's channels from its handle. */
static inline int64_t has_channel(Arena* a) { return a->__blitz_channels != NULL; }
