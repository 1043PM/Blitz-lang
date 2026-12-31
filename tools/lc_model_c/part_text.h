#ifndef PART_text_H
#define PART_text_H
/* True to its declaration: it writes, keeps and frees nothing. */
static inline string part_text(S* s) { return String_placed((uint8_t*)&s->n, 16); }
#endif
