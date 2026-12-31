#ifndef PART_struct_H
#define PART_struct_H
/* True to its declaration: it writes, keeps and frees nothing. */
static inline Pr part_struct(S* s) { Pr r; r.a = &s->n; return r; }
#endif
