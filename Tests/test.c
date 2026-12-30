#include "../Core/Rules.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
int main(void) {
    const int64_t a = 16175550123LL, b = a+1;
    assert(ec_parse("Repair shop · estimate\nTel: (617) 555-0123") == a);
    assert(ec_parse("Booking #1112223333\r\n Phone: +1 617.555.0123\r\n") == a);
    assert(ec_parse("Visit\nMOBILE: 16175550123") == a);
    assert(ec_parse("Callback: 6175550124") == b);
    assert(ec_parse("(617) 555-0123") == a);
    assert(ec_parse(" +1 617.555.0123 ") == a);
    const char *bad[] = {"6175550123\nOther", "Other\n6175550123", "Order: 6175550123", "Tel: 5550123", "Tel: 6175550123 x4",
        "Tel: +44 20 5555 0123", "Tel: +6175550123", "Tel: 6171550123",
        "Tel: 9115550123", "Phone: 6175550123\nMobile: 6175550124",
        "Tel: withheld", "Tel: 6175550123, 6175550124", "Tel: 61755501230"};
    for (size_t i=0; i<sizeof(bad)/sizeof(*bad); i++) assert(!ec_parse(bad[i]));
    char huge[4100]; memset(huge,'0',sizeof huge); huge[4099]=0;
    assert(!ec_parse(huge));
    assert(ec_snapshot(NULL,0,3)==0);
    ECRow rows[]={{b,50,0},{a,30,1},{a,10,2}};
    assert(ec_snapshot(rows,3,10)==2);
    assert(rows[0].number==a && rows[0].source==1 && rows[1].number==b && rows[1].source==0);
    // Retained copy models an already loaded system directory, not CallKit itself.
    ECRow loaded = rows[0];
    assert(ec_snapshot(rows,2,30)==1 && rows[0].number==b);
    assert(loaded.number==a);
    assert(ec_snapshot(rows,1,50)==0);
    ECRow dup[]={{a,90,0},{a,80,1}};
    assert(ec_snapshot(dup,2,0)==-1);
    assert(ec_snapshot(dup,257,0)==-1);
    ECRow invalid={5550123,90,0};
    assert(ec_snapshot(&invalid,1,0)==-1);
    puts("PASS 6 positive + 14 negative text cases, ordering, source mapping, expiry, stale copy, conflicts, invalid key, bounds");
}
