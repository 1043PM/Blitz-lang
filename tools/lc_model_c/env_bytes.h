#ifndef LCM_ENV_BYTES_H
#define LCM_ENV_BYTES_H
#include <stdint.h>
#include <stdlib.h>
/* The C library's putenv and setenv, handed the bytes of a Blitz text: a `*u8`, which C counts as another type than its
   `char *` (#1957). */
static inline int lcm_putenv(uint8_t* entry) { return putenv((char*)entry); }
static inline int lcm_setenv(const uint8_t* name, const uint8_t* value, int over) { return setenv((const char*)name, (const char*)value, over); }
#endif
