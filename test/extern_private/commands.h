/* The C of test_extern_command.blz: functions bound under their own names. */
#include <stdint.h>
static int64_t cmd_total;
static inline void cmd_clear(void) { cmd_total = 0; }
static inline void cmd_add(int64_t n) { cmd_total += n; }
static inline void cmd_add_at(const int64_t* p) { cmd_total += *p; }
/* It answers with a number, which a command does not read. */
static inline int64_t cmd_double(void) { cmd_total *= 2; return -1; }
static inline int64_t cmd_get(void) { return cmd_total; }
/* A macro of the function's name. */
#define cmd_macro(n) cmd_add((n) + 1)
/* A macro that is a statement, and one that is a block. */
#define cmd_say(n) do { cmd_total += (n); } while (0)
#define cmd_block(n) { cmd_total -= (n); }
