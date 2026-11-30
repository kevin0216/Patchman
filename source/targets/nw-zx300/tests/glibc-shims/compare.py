# compare.py OUTDIR YEARSDIR: old vs new outputs of the harnesses.
import pathlib, sys, struct, filecmp
out = pathlib.Path(sys.argv[1]); years = pathlib.Path(sys.argv[2])
old, new = out / 'old', out / 'new'
FS = {2: (2, 32768), 6: (4, 8388608), 32: (3, 8388608), 10: (4, 2147483648), 14: (4, 1.0)}
def samples(b, fmt):
    sb = FS[fmt][0]
    if fmt == 2: return struct.unpack(f'<{len(b)//2}h', b)
    if fmt == 10: return struct.unpack(f'<{len(b)//4}i', b)
    if fmt == 14: return struct.unpack(f'<{len(b)//4}f', b)
    v = [int.from_bytes(b[i:i+3], 'little', signed=True) for i in range(0, len(b), sb)]
    return v
def streams(idx):
    for line in idx.read_text().split('\n'):
        if not line: continue
        kv = dict(p.split('=') for p in line.split() if '=' in p)
        yield line, kv
ok = True
print(f"{'scenario':10} {'bytes':>10}  result")
for raw in sorted(old.glob('*.raw')):
    s = raw.stem; nr = new / raw.name
    a, b = raw.read_bytes(), nr.read_bytes()
    same = a == b
    extra = ''
    if (old / f'{s}.in').exists():
        ia, ib = (old / f'{s}.in').read_bytes(), (new / f'{s}.in').read_bytes()
        extra = f"; input==output: old {ia == a}, new {ib == b}; inputs identical {ia == ib}"
        ok &= ia == a and ib == b
    elif s not in ('fc', 'bt') and (old / 'pass.in').exists():
        pin = (old / 'pass.in').read_bytes()
        if len(pin) == len(a):
            ch = sum(1 for i in range(0, len(a), 4096) if a[i:i+4096] != pin[i:i+4096])
            extra = f"; effect applied: {ch}/{(len(a)+4095)//4096} 4 KiB blocks differ from the input"
    print(f"{s:10} {len(a):>10}  {'BIT-EXACT' if same else 'DIFFERENT'} (old {len(a)} new {len(b)} bytes){extra}")
    if not same:
        ok = False
        off = 0
        for line, kv in streams(old / f'{s}.idx'):
            if 'fmt' not in kv: continue
            n = int(kv['bytes']); fmt = int(kv['fmt'])
            sa, sbb = samples(a[off:off+n], fmt), samples(b[off:off+n], fmt)
            d = [abs(x - y) for x, y in zip(sa, sbb)]
            m = max(d) if d else 0
            print(f"   {line}: max |diff| {m} LSB ({m / FS[fmt][1]:.3e} of full scale), {sum(1 for x in d if x)} of {len(d)} samples differ")
            off += n
if (old / 'bt.sent').exists():
    for v in (old, new):
        a, snt = (v / 'bt.raw').read_bytes(), (v / 'bt.sent').read_bytes()
        off = 0; parts = []
        for line, kv in streams(v / 'bt.idx'):
            n = int(kv['bytes']); x, y = a[off:off+n], snt[off:off+n]
            parts.append(f"{kv['rate']} Hz: {sum(1 for i in range(0, n, 2) if x[i:i+2] != y[i:i+2])}/{n//2} 16-bit words changed")
            off += n
        last_same = a[off - n:off] == snt[off - n:off]
        ok &= last_same
        print(f"bt {v.name}: " + '; '.join(parts) + f"; the last connection (everything off, settled) passes bit for bit: {last_same}")
print('logs: cinder_mono.log', 'IDENTICAL' if filecmp.cmp(old / 'cinder_mono.log', new / 'cinder_mono.log', shallow=False) else 'DIFFER',
      f"({len((old / 'cinder_mono.log').read_text().splitlines())} lines)")
print('logs: album-native-years.log', 'IDENTICAL' if filecmp.cmp(old / 'album-native-years.log', new / 'album-native-years.log', shallow=False) else 'DIFFER',
      f"({len((old / 'album-native-years.log').read_text().splitlines())} lines)")
for m in ('newest', 'oldest', 'az', 'za'):
    fo, fn, fe = old / f'years-bulk-{m}.txt', new / f'years-bulk-{m}.txt', years / f'expected-{m}.txt'
    r = (fo.read_text() == fn.read_text(), fo.read_text() == fe.read_text())
    ok &= all(r)
    print(f"years bulk {m:6}: old==new {r[0]}, old==reference {r[1]}")
print('OVERALL', 'PASS' if ok else 'SEE DIFFERENCES')
sys.exit(0 if ok else 1)
