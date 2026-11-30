#!/bin/bash
# compare-elf.sh OLD NEW: exported/imported symbols, NEEDED, SONAME, rodata strings of two ARM .so files
set -u
L=${LLVM:-/opt/homebrew/opt/llvm/bin}
old=$1 new=$2
t=$(mktemp -d)
for w in old new; do
  f=${!w}
  $L/llvm-readelf --dyn-syms $f | awk '$7!="UND" && $5=="GLOBAL"{print $4, $8}' | sort > $t/$w.exp
  $L/llvm-readelf --dyn-syms $f | awk '$7=="UND" && $8!=""{print $8}' | sed 's/@.*//' | sort > $t/$w.imp
  $L/llvm-readelf -d $f | grep -E 'NEEDED|SONAME|RPATH|RUNPATH' | sed 's/^ *0x[0-9a-f]* //' > $t/$w.dyn
  $L/llvm-readelf -p .rodata $f | sed -n 's/^ *\[ *[0-9a-f]*\] //p' | grep -E '^[[:print:]]{4,}$' | sort -u > $t/$w.str
done
echo "== exported (type name): old $(wc -l < $t/old.exp) new $(wc -l < $t/new.exp)"; diff $t/old.exp $t/new.exp && echo "   IDENTICAL"
echo "== imported names: old $(wc -l < $t/old.imp) new $(wc -l < $t/new.imp)"; diff $t/old.imp $t/new.imp && echo "   IDENTICAL"
echo "== NEEDED/SONAME"; diff $t/old.dyn $t/new.dyn && { echo "   IDENTICAL:"; sed 's/^/     /' $t/new.dyn; }
echo "== rodata strings (>=4 printable chars) only in old:"; comm -23 $t/old.str $t/new.str | sed 's/^/   /'
echo "== rodata strings only in new:"; comm -13 $t/old.str $t/new.str | sed 's/^/   /'
rm -rf $t
