#!/usr/bin/env bash
# build-tests.sh: runs in patchman-zx300-wifi-build:1 with the musl.cc toolchain read-only at /tc,
# the Cortex-A7 sysroot read-only at /sysroot and this folder at /t. Builds hello and libctest as
#   old    stock musl.cc flags (ARMv5TE, ARM state)      + musl.cc libc.a/crt
#   mix    Cortex-A7 flags                               + musl.cc libc.a/crt   (isolates the libc)
#   new    Cortex-A7 flags                               + /sysroot libc.a/crt  (--sysroot + -B)
#   sronly Cortex-A7 flags, --sysroot only (no -B)       -> shows it still links musl.cc's libc
set -euo pipefail
TC=/tc/userland/arm-linux-musleabihf-cross; export PATH="$TC/bin:$PATH"; T=arm-linux-musleabihf
SYS=/sysroot; O=/t/out; rm -rf "$O"; mkdir -p "$O"
A7="-mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb"
NEW="--sysroot=$SYS -B$SYS/lib/"
{
echo "== default target of the stock compiler"; $T-gcc -Q --help=target | grep -E '^\s+-m(arch|cpu|fpu|float-abi)=|^\s+-mthumb ' || true
for mode in "stock:" "sysroot-only:--sysroot=$SYS" "sysroot+B:$NEW"; do
    name=${mode%%:*}; flags=${mode#*:}
    echo "== $name ($flags)"
    for f in crt1.o crti.o crtn.o libc.a crtbegin.o libgcc.a; do printf '   %-10s %s\n' "$f" "$($T-gcc $flags -print-file-name=$f)"; done
done
echo "== header search with $NEW"; echo | $T-gcc $NEW -v -x c -E - 2>&1 | sed -n '/search starts here:/,/End of search/p'
} >"$O/search.txt" 2>&1
cat "$O/search.txt"

for p in hello libctest; do
    $T-gcc -O2 -static -o "$O/$p-old" /t/$p.c -lm -Wl,-Map="$O/$p-old.map" -Wl,--trace >"$O/$p-old.trace"
    $T-gcc -O2 $A7 -static -o "$O/$p-mix" /t/$p.c -lm -Wl,-Map="$O/$p-mix.map"
    $T-gcc -O2 $A7 $NEW -static -o "$O/$p-new" /t/$p.c -lm -Wl,-Map="$O/$p-new.map" -Wl,--trace >"$O/$p-new.trace"
    $T-gcc -O2 $A7 --sysroot=$SYS -static -o "$O/$p-sronly" /t/$p.c -lm -Wl,-Map="$O/$p-sronly.map"
    for v in old mix new sronly; do $T-strip -o "$O/$p-$v.stripped" "$O/$p-$v"; done
done
echo "== which crt/libc each link used (from --trace and the map files)"
for f in "$O"/libctest-old.trace "$O"/libctest-new.trace; do echo "-- $f"; grep -E 'crt1\.o|crti\.o|crtn\.o|libc\.a' "$f" | sort -u; done
for v in old new sronly; do
    echo "-- libctest-$v.map: libc.a members pulled in from:"
    grep -oE '^ ?[^ ]*libc\.a\([^)]*\)' "$O/libctest-$v.map" | sed 's/(.*//; s/^ //' | sort | uniq -c
    grep -oE '[^ ]*crt1\.o' "$O/libctest-$v.map" | sort -u | sed 's/^/   crt: /'
done
cd "$O"; sha256sum *-old *-mix *-new *-sronly *.stripped >SHA256SUMS
