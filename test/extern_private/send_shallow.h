/* Publishes the text it is handed without cloning it into the slot's slab: the
   queue then points at the caller's bytes. */
static inline int64_t ch_send_shallow(int64_t ch, string s) {
    Arena* slab = NULL;
    if (!blitz_channel_send_begin(ch, &slab).ok) return 0;
    string c = s;
    return blitz_channel_send_commit(ch, &c).ok ? 1 : 0;
}
