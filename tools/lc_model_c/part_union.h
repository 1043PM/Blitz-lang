#ifndef PART_union_H
#define PART_union_H
/* True to its declaration: it writes, keeps and frees nothing. */
static inline Un part_union(S* s) { Un r; r.tag = Un_A; r.payload.A = &s->n; return r; }
#endif
