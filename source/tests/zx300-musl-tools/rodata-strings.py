#!/usr/bin/env python3
"""every C string of one .rodata must be in the other"""
import re, sys
o = open(sys.argv[1], 'rb').read(); n = open(sys.argv[2], 'rb').read()
pat = re.compile(rb'[\t\n\r\x20-\x7e]{4,}\x00')
def strs(d): return set(m.group(0) for m in pat.finditer(d))
so, sn = strs(o), strs(n)
miss_new = sorted(s for s in so if s not in n)
miss_old = sorted(s for s in sn if s not in o)
print(f"C strings: old {len(so)}, new {len(sn)}; old ones missing from new: {len(miss_new)}; new ones missing from old: {len(miss_old)}")
for s in miss_new: print("  only old:", s[:-1].decode('latin-1')[:120])
for s in miss_old: print("  only new:", s[:-1].decode('latin-1')[:120])
