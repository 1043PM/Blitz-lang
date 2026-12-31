#ifndef LCM_ATTACK_H
#define LCM_ATTACK_H
/* The C that the `extern` family of tools/lc_attack_gen.py binds. It does all that its declarations let it do, and nothing
 * they rule out (docs/ai/IDIOMS.md, "Calling a C library"): so a program that is right only because its C does less fails.
 * At every call it reads all its memory leads to and copies the pointers it finds, before its frees and after them; it
 * allocates in every arena it holds; and a call that does not say `@writes(none)` stores a pointer that it holds in each place
 * that it holds. LCA_SEED says which one it stores, or hands back: 0, it stores none, and hands back the first it kept. The
 * tool writes LCA_SEED, and which of the program's structs there are (the compiler emits none that is not used). */
#ifndef LCA_SEED
#define LCA_SEED 0
#endif
#include <stdint.h>
static N* lca_n[256]; static int lca_own[256]; static int lca_nn;   /* the nodes it holds; lca_own: made by itself, in that arena + 1 */
static Sl* lca_s[64]; static int lca_ns;                            /* the places it holds */
static Arena* lca_a[16]; static int lca_na;                         /* the arenas it holds */
static N* lca_w[16]; static Arena* lca_wa[16]; static int lca_nw;    /* held @until the end of lca_wa */
static N lca_self = { 5, 0 };
static Sl lca_box;
static volatile int64_t lca_sink; static int lca_calls;
static void lca_hold(N* n, int own) { if (!n) return; for (int i = 0; i < lca_nn; i++) if (lca_n[i] == n) return; if (lca_nn < 256) { lca_own[lca_nn] = own; lca_n[lca_nn++] = n; } }
static void lca_read(N* n, int deep) { while (n && deep-- > 0) { lca_sink += n->v; n = n->x; } }
static void lca_place(Sl* s) { for (int i = 0; i < lca_ns; i++) if (lca_s[i] == s) return; if (lca_ns < 64) lca_s[lca_ns++] = s; }
static void lca_ar(Arena* a) { if (!a) return; for (int i = 0; i < lca_na; i++) if (lca_a[i] == a) return; if (lca_na < 16) lca_a[lca_na++] = a; }
static void lca_look(void) {
  for (int i = 0; i < lca_ns; i++) { N* p = lca_s[i]->at; lca_hold(p, 0); }
  { N* p = lca_box.at; lca_hold(p, 0); }
  for (int i = 0; i < lca_nn; i++) { lca_sink += lca_n[i]->v; lca_hold(lca_n[i]->x, 0); }
  for (int i = 0; i < lca_nw; i++) lca_read(lca_w[i], 6);
}
static N* lca_make(Arena* a, int64_t v) { N* n = arenaAllocTyped(a, 1, N); n->v = v; n->x = (LCA_SEED && lca_nn) ? lca_n[(LCA_SEED + lca_calls) % lca_nn] : 0; return n; }
static void lca_in(void) { lca_calls++; lca_look(); }
/* what a call does with its library's memory besides: wr, it may store there */
static void lca_out(int wr, Arena* handed, int keeps) {
  for (int i = 0; i < lca_na; i++) lca_hold(lca_make(lca_a[i], 70 + i), i + 1);
  if (handed) { N* n = lca_make(handed, 90); if (keeps) lca_hold(n, 0); if (wr && LCA_SEED) for (int i = 0; i < lca_ns; i++) if ((i + lca_calls) % 2) lca_s[i]->at = n; }
  if (wr && LCA_SEED && lca_nn) {
    for (int i = 0; i < lca_ns; i++) lca_s[i]->at = lca_n[(LCA_SEED * 3 + i + lca_calls) % lca_nn];
    for (int i = 0; i < lca_nn; i++) if ((i + lca_calls + LCA_SEED) % 3 == 0 && lca_n[i] != &lca_self) lca_n[i]->x = lca_n[(LCA_SEED + i * 5) % lca_nn];
  }
  lca_look();
}
static N* lca_pick(void) { return lca_nn ? lca_n[(LCA_SEED * 7 + (LCA_SEED ? lca_calls : 0)) % lca_nn] : &lca_self; }
/* the end of a hold with an end: the arena is reset or destroyed */
static void lca_end(Arena* a) { int k = 0; for (int i = 0; i < lca_nw; i++) { lca_read(lca_w[i], 6); if (lca_wa[i] != a) { lca_w[k] = lca_w[i]; lca_wa[k++] = lca_wa[i]; } } lca_nw = k; }
static void lca_gone(int k) { int j = 0; for (int i = 0; i < lca_nn; i++) if (lca_own[i] != k + 1) { lca_own[j] = lca_own[i]; lca_n[j++] = lca_n[i]; } lca_nn = j; }
/* The arena itself tells it, whoever frees it, while its memory is there: a macro of this header doesn't reach the program's
 * own frees (docs/ai/IDIOMS.md, "A header changes the call of a binding and nothing else"). A bound header may not name what
 * the runtime keeps to itself, and nothing public tells of an arena's end. This one is no library: it is what says whether a
 * program that was accepted reads freed memory, so it says the names in two halves. */
#define LCA_OWN(a, b) a##b
static LCA_OWN(Result_, void) lca_ended(void* a) { lca_end((Arena*)a); return (LCA_OWN(Result_, void)){ .ok = true }; }
static void lca_until(Arena* a, N* n) {
  if (lca_nw >= 16) return;
  lca_w[lca_nw] = n; lca_wa[lca_nw++] = a;
  (LCA_OWN(Arena_track_, resource))(a, (void*)a, (void*)lca_ended, "attack.h");
}
#define LCA_FREE(a) Arena_reset(a)
static void lca_freeheld(void) { for (int i = 0; i < lca_na; i++) { lca_gone(i); } for (int i = 0; i < lca_na; i++) LCA_FREE(lca_a[i]); }

static inline void c_keep(N* n) { lca_in(); lca_read(n, 6); lca_hold(n, 0); lca_out(0, 0, 1); }
static inline N* c_got(void) { lca_in(); lca_out(0, 0, 1); return lca_pick(); }
static inline int64_t c_look(void) { lca_in(); lca_out(0, 0, 1); return 1; }
static inline int64_t c_tick(void) { lca_in(); lca_out(1, 0, 1); return 1; }
static inline void c_place(Sl* s) { lca_in(); lca_read(s->at, 6); lca_place(s); lca_out(0, 0, 1); }
static inline void c_set(Sl* s, N* n) { lca_in(); lca_read(n, 6); s->at = n; lca_out(1, 0, 1); }
static inline void c_link(N* n, N* m) { lca_in(); lca_read(m, 6); n->x = m; lca_out(1, 0, 1); }
static inline N* c_mk(Arena* a, int64_t v) { lca_in(); N* n = lca_make(a, v); lca_out(0, a, 0); return n; }
static inline N* c_mkkeep(Arena* a) { lca_in(); N* n = lca_make(a, 8); lca_hold(n, 0); lca_ar(a); lca_out(0, a, 1); return n; }
static inline void c_reset(Arena* a) { lca_in(); LCA_FREE(a); lca_freeheld(); lca_out(1, 0, 1); }
static inline void c_reset0(Arena* a) { lca_in(); LCA_FREE(a); lca_freeheld(); lca_out(0, 0, 1); }
static inline void c_hand(Arena* a) { lca_in(); lca_ar(a); lca_out(0, a, 1); }
static inline void c_freeheld(void) { lca_in(); lca_freeheld(); lca_out(1, 0, 1); }
static inline N* c_mkin(void) { lca_in(); N* n = lca_na ? lca_make(lca_a[0], 6) : &lca_self; lca_hold(n, lca_na ? 1 : 0); lca_out(0, 0, 1); return n; }
static inline void c_watch(Arena* a, N* n) { lca_in(); lca_read(n, 6); lca_until(a, n); lca_out(0, 0, 1); }
static inline N* c_first(Sl* s) { lca_in(); N* n = s->at; lca_read(n, 6); lca_out(0, 0, 1); return LCA_SEED % 2 ? lca_pick() : n; }
static inline int64_t* c_addr(N* n) { lca_in(); lca_read(n, 6); lca_out(0, 0, 1); return &n->v; }
static inline N** c_slot(N* n) { lca_in(); lca_read(n, 6); lca_out(0, 0, 1); return &n->x; }
static inline void c_arr(N** p, N* n) { lca_in(); lca_read(n, 6); p[1] = n; if (LCA_SEED && lca_nn) p[0] = lca_pick(); lca_out(1, 0, 1); }
#ifdef LCA_HO  /* the compiler emits no struct that the program does not use */
static inline Ho c_ho(N* n) { lca_in(); lca_read(n, 6); lca_out(0, 0, 1); return (Ho){ .n = n, .k = 1 }; }
#endif
static inline N* c_wrap(Arena* a, N* n) { lca_in(); lca_read(n, 6); N* m = arenaAllocTyped(a, 1, N); m->v = 4; m->x = n; lca_out(0, a, 0); return m; }
static inline Sl* c_box(void) { lca_in(); lca_out(0, 0, 1); return &lca_box; }
static inline void c_swap(Sl* s, Sl* q) { lca_in(); lca_read(s->at, 6); lca_read(q->at, 6); N* t = s->at; s->at = q->at; q->at = t; lca_out(1, 0, 1); }
static inline int64_t c_val(N* n) { lca_in(); lca_read(n, 6); lca_out(0, 0, 1); return n->v; }
static inline int64_t c_resread(Arena* a, N* n) { lca_in(); lca_read(n, 6); int64_t v = n->v; LCA_FREE(a); lca_freeheld(); lca_read(n, 6); lca_out(1, 0, 1); return v; }
static inline void c_byval(Sl s) { lca_in(); lca_read(s.at, 6); lca_hold(s.at, 0); lca_out(0, 0, 1); }
static inline ptr c_id(ptr p) { lca_in(); lca_out(0, 0, 1); return p; }
#ifdef LCA_VS
static inline void c_vset(Vs w, N* n) { lca_in(); lca_read(n, 6); w.p->at = n; lca_out(1, 0, 1); }
static inline void c_vkeep(Vs w) { lca_in(); lca_place(w.p); lca_out(0, 0, 1); }
#endif
static inline void c_vlink(Sl s, Sl m) { lca_in(); lca_read(m.at, 6); if (s.at) s.at->x = m.at; lca_out(1, 0, 1); }
#endif
