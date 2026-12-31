#ifndef PART_next_H
#define PART_next_H
/* True to its declaration: it writes, keeps and frees nothing. */
static inline Pr part_next(S* s) { Pr r; r.a = &s->n + 1; return r; }
#endif
