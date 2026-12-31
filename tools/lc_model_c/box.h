/* The same, where the C reads the program's own `Box`, declared alike in each:
 * text: string, ar: *Arena, next: *Box. */
static inline Box* lcm_wrap(Arena* a, string s) {
    Box* b = (Box*)arena_alloc(a, sizeof(Box));
    memset(b, 0, sizeof(Box));
    b->text = s;
    return b;
}
static inline Box lcm_value(string s) { Box b; memset(&b, 0, sizeof b); b.text = s; return b; }
static inline int64_t lcm_set_arena(Box* b, Arena* a) { b->ar = a; return 0; }
static inline int64_t lcm_reset_held(Box* b) { Arena_reset(b->ar); return 0; }
static inline int64_t lcm_skip(Box* b) { b->next = b->next->next; return 0; }
/* A Box the C keeps itself, holding the text it is handed: it writes no parameter. */
static inline Box* lcm_wrap_kept(Arena* a, string s) { (void)a; static Box b; memset(&b, 0, sizeof b); b.text = s; return &b; }
/* A Box the C keeps itself and hands back as it is: what the program stored in it is still there. */
static inline Box* lcm_kept(void) { static Box b; return &b; }
/* A second Box the C keeps itself: it links it under the Box it is handed, and hands it back. */
static Box lcm_own_box;
static inline int64_t lcm_link_own(Box* b) { b->next = &lcm_own_box; return 0; }
static inline Box* lcm_own(void) { return &lcm_own_box; }
/* An arena the C keeps itself, its address stored in the Box it is handed. */
static inline int64_t lcm_lend_arena(Box* b) {
    static Arena own;
    static int made = 0;
    if (!made) { own = Arena_new(1024); made = 1; }
    b->ar = &own;
    return 0;
}
/* Keeps the text it is handed in the Box `lcm_kept` hands back. */
static inline int64_t lcm_keep_in_box(string s) { lcm_kept()->text = s; return 0; }
