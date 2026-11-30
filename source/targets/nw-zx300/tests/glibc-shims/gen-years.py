# gen-years.py DIR: the year cache (tests/sort-fixture.py's 12 records + a 1000-album artist),
# an invalid cache, the bulk list the stub returns (ids, then initials, uint32 LE), and the
# expected orders for the four modes, computed here from the same rules as native-years.c.
import pathlib, struct, sys, random
root = pathlib.Path(sys.argv[1]); root.mkdir(parents=True, exist_ok=True)
records = [(0x84000019,0x81000001,1979),(0x84000019,0x81000002,2016),(0x84000019,0x81000003,0),
           (0x8400001a,0x81000001,2020),(0x8400001a,0x81000002,1979),(0x8400001a,0x81000003,0),
           (0x8400001b,0x81000001,1979),(0x8400001b,0x81000002,1979),(0x8400001b,0x81000003,0),
           (0x8400001c,0x81000001,0),(0x8400001c,0x81000002,0),(0x8400001c,0x81000003,0)]
rng = random.Random(20261130)
ART = 0x84000030
albums = sorted(rng.sample(range(1, 0xffffff), 1000))
years = {}
for a in albums:
    r = rng.random()
    years[a] = 0 if r < 0.12 else rng.choice([1965, 1977, 1991, 2003, 2016]) if r < 0.35 else rng.randint(1950, 2025)
recs = records + [(ART, 0x81000000 | a, years[a]) for a in albums if years[a]]   # unknown years: no record
recs.sort(key=lambda r: (r[0], r[1]))
data = b''.join(struct.pack('<III', *r) for r in recs)
cs = 2166136261
for n in data: cs = ((cs ^ n) * 16777619) & 0xffffffff
(root / 'album-years.bin').write_bytes(struct.pack('<IIII', 0x52594d50, 1, len(recs), cs) + data)
(root / 'bad.bin').write_bytes(b'bad')
order = albums[:]; rng.shuffle(order)                      # "Sony's native (alphabetic) order"
ids = [0x81000000 | a for a in order]
ini = [0x41 + (i * 7) % 26 for i in range(1000)]
(root / 'bulk-list.bin').write_bytes(struct.pack('<1000I', *ids) + struct.pack('<1000I', *ini))
items = [(ids[i], ini[i], years[order[i]], i) for i in range(1000)]
exp = {
  'newest': sorted(items, key=lambda t: (-t[2], t[3])),
  'oldest': sorted(items, key=lambda t: (t[2] == 0, t[2], t[3])),
  'az': items,
  'za': items[::-1],
}
for m, v in exp.items():
    (root / f'expected-{m}.txt').write_text(''.join(f'{t[0]:08x} {t[1]}\n' for t in v))
print(len(recs), 'records')
