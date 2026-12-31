#include <stdint.h>
static string door_held;
static int door_has;
static void door_keep(string s) {
    door_held = s;
    door_has = 1;
}
static int64_t door_first(void) { return door_has ? (int64_t)door_held.data[0] : 0; }
