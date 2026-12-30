"""Compare the actual C snapshot compiler with a reference over synthetic loads."""
import ctypes as c
import random, sys
class Row(c.Structure):
    _fields_ = [('number',c.c_int64), ('until',c.c_int64), ('source',c.c_size_t)]
compile_rows = c.CDLL(sys.argv[1]).ec_snapshot
compile_rows.argtypes = [c.POINTER(Row), c.c_size_t, c.c_int64]
compile_rows.restype = c.c_int
rng = random.Random(50)
keys = list(range(16175550100,16175550200))
for i in range(2000):
    now = rng.randrange(101)
    selected = rng.sample(keys, rng.randrange(101))
    if selected and i % 2: selected.append(rng.choice(selected))
    rows = [(k,rng.randrange(101),j) for j,k in enumerate(selected)]
    buf = (Row*len(rows))(*(Row(*r) for r in rows))
    expected = sorted(r for r in rows if r[1] > now)
    count = compile_rows(buf,len(rows),now)
    if len(set(r[0] for r in expected)) < len(expected):
        assert count == -1
    else:
        assert count == len(expected)
        assert [(r.number,r.until,r.source) for r in buf[:count]] == expected
print('PASS 2,000 seeded directory comparisons')
