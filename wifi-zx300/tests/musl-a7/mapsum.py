# mapsum.py MAP: sum .text bytes per input file in a GNU ld map (handles wrapped section names)
import re, sys, collections
tot = collections.Counter(); pend = None
for line in open(sys.argv[1]):
    if line.startswith('Linker script and memory map'): started = True
    m = re.match(r'^ (\.text\S*)\s*$', line)
    if m: pend = m.group(1); continue
    m = re.match(r'^ (\.text\S*)?\s+0x([0-9a-f]+)\s+0x([0-9a-f]+)\s+(\S+)\s*$', line)
    if m and (m.group(1) or pend):
        f = m.group(4)
        f = re.sub(r'.*/', '', f) if 'libc.a' not in f else ('NEW libc.a' if f.startswith('/sysroot') else 'stock libc.a')
        if f.startswith('cc') and f.endswith('.o'): f = '(program)'
        tot[f] += int(m.group(3), 16)
    pend = None
for f, n in sorted(tot.items(), key=lambda x: -x[1]): print('  %8d  %s' % (n, f))
