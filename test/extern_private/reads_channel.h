/* Reads a channel's first message where the runtime queues it, through the
   arena's public handle and the runtime's struct. */
static inline string first_queued(Arena* a) {
    BlitzChannel* ch = (BlitzChannel*)*(void**)a;
    return *(string*)ch->buffer;
}
