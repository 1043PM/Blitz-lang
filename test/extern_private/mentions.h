/* Names the runtime's own only where a name is no use of it: in this comment
   (blitz_channel_recv_commit, __blitz_chain_open), in a literal, as part of a
   longer name, and behind a public macro (`println` is __blitz_println_auto). */
// blitz_spawn, __blitz_chain_open \
   blitz_channel_new
static inline int64_t mentions(void) {
    const char* t = "__blitz_chain_open \" blitz_spawn";
    const char q = '"'; /* opens no string: blitz_spawn */
    int64_t blitz_spawn_count = (int64_t)strlen(t), a__blitz_b = 0x1F;
    println(q == '"');
    return blitz_spawn_count - blitz_spawn_count + a__blitz_b;
}
