#ifndef EC_RULES_H
#define EC_RULES_H
#include <stdint.h>
#include <stddef.h>
typedef struct { int64_t number, until; size_t source; } ECRow;
// A standalone number or one tagged line. Zero means no unambiguous candidate.
int64_t ec_parse(const char *text);
// Return active prefix in numeric order. -1 for invalid key or conflict.
int ec_snapshot(ECRow *rows, size_t count, int64_t now);
#endif
