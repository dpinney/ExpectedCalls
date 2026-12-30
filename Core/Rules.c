#include "Rules.h"
#include <stdlib.h>
#include <string.h>
#include <strings.h>

static int valid(int64_t n) {
    return n >= 12000000000LL && n <= 19999999999LL &&
           n / 10000 % 1000 >= 200 &&
           n / 10000000 % 100 != 11 && n / 10000 % 100 != 11;
}

int64_t ec_parse(const char *text) {
    if (!text || strlen(text) > 4096) return 0;
    int64_t answer = 0;
    const char *tags[] = {"tel:", "phone:", "callback:", "mobile:"};
    for (const char *p = text; *p;) {
        const char *end = p + strcspn(p, "\r\n");
        const char *s = p + strspn(p, " \t");
        p = end + (*end != 0);
        size_t tag = 0;
        for (size_t i = 0; i < sizeof(tags)/sizeof(*tags); ++i)
            if (!strncasecmp(s, tags[i], strlen(tags[i]))) tag = strlen(tags[i]);
        // Only accept an untagged phone number when it is the entire field.
        if (!tag && (p != end || s != text + strspn(text, " \t"))) continue;
        if (answer) return 0;
        s += tag;
        s += strspn(s, " \t");
        int plus = s < end && *s == '+';
        if (plus) ++s;
        int digits = 0;
        int64_t n = 0;
        for (; s < end; ++s) {
            if (*s >= '0' && *s <= '9') {
                if (++digits > 11) return 0;
                n = n*10 + *s-'0';
            } else if (!strchr(" .()-\t", *s)) return 0;
        }
        if (digits == 10 && !plus) n += 10000000000LL;
        else if (digits != 11) return 0;
        if (!valid(n)) return 0;
        answer = n;
    }
    return answer;
}

static int compare(const void *a, const void *b) {
    int64_t x = ((const ECRow *)a)->number, y = ((const ECRow *)b)->number;
    return (x > y) - (x < y);
}

int ec_snapshot(ECRow *rows, size_t count, int64_t now) {
    if (count > 256 || (count && !rows)) return -1;
    int used = 0;
    for (size_t i = 0; i < count; ++i) {
        if (rows[i].until <= now) continue;
        if (!valid(rows[i].number)) return -1;
        rows[used++] = rows[i];
    }
    if (used > 1) qsort(rows, (size_t)used, sizeof(*rows), compare);
    for (int i = 1; i < used; ++i)
        if (rows[i-1].number == rows[i].number) return -1;
    return used;
}
