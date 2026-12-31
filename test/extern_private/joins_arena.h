/* Frees an arena's channels by the runtime's own call for it. */
static inline int64_t end_channels(Arena* a) {
    (_blitz_arena_cancel_and_join)(a, "here");
    return 1;
}
