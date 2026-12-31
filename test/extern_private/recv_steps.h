/* The channel runtime's receive in its two steps: `begin` copies the queued
   value out, its pointers leading into the slot's slab, and `commit` resets
   that slab. */
static inline int64_t ch_recv_begin(int64_t ch, void* out) { return blitz_channel_recv_begin(ch, out).ok ? 1 : 0; }
static inline int64_t ch_recv_commit(int64_t ch) { return blitz_channel_recv_commit(ch).ok ? 1 : 0; }
