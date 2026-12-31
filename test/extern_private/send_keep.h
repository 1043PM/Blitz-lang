/* Sends through the channel runtime's own two steps and hands back the copy it
   published: text in the slot's slab, which the receive that takes it resets. */
static inline string ch_send_keep(int64_t ch, string s) {
    Arena* slab = NULL;
    if (!blitz_channel_send_begin(ch, &slab).ok) return s;
    int64_t n = BLZ_LEN(s);
    uint8_t* b = arenaAllocTyped(slab, n, uint8_t);
    memcpy(b, s.data, (size_t)n);
    string c = String_placed(b, n);
    if (!blitz_channel_send_commit(ch, &c).ok) return s;
    return c;
}
