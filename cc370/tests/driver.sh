#!/bin/sh
# The cc370 driver (#808), run from an installed tree.
#
#   driver.sh PREFIX        PREFIX = an installed cc370 tree with NO libc370
#                           of its own (make test-driver installs one)
#
# A stand-in libc370 (a libc.a holding @@CRT0, as libc370 >= 2.3.0) goes under
# PREFIX/cc370/libc370/ so the link checks run; it is removed afterwards.
#
#   sev4       an as370 warning (rc 4) keeps the object and the driver rc 0
#   sev8       an as370 error still fails the driver and leaves no object
#   multi-o    -c with several sources and -o is refused
#   tgt-help   --target-help prints cc1's target options and succeeds
#   flo-*      -flinker-output= takes xmit or iebcopy, also on a link alone
#   member     an -o that is no member name is refused when a wrapper is made
#   libgcc     -print-libgcc-file-name names the companion library
#   help-url   --help sends bug reports to the cc370 issue tracker
#   cms-*      -mcms (#973): the sysroot's CMS parts are required before as370
#              runs, as370's exit 8 still fails, the CMS headers replace libc370's,
#              and the link is ld370 --cms-module with the CMS runtime and the
#              CMS libc.a (#1017)
set -u
P=$1
CC="$P/bin/cc370"; AS="$P/cc370/bin/as370"; AR="$P/cc370/bin/ar370"
L="$P/cc370/libc370"
[ -x "$CC" ] || { echo "driver: no cc370 under $P"; exit 2; }
[ -e "$P/cc370/lib/crt0.o" ] && { echo "driver: $P has a crt0.o of its own -- the test needs a tree without libc370"; exit 2; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/cc370driver.XXXXXX") || exit 2
CMSI="$P/cc370/cms/include"; CMSM="$P/cc370/maclib370"
{ [ -e "$CMSI" ] || [ -e "$CMSM" ]; } && { echo "driver: $P has cms/include or maclib370 of its own -- the test needs a tree without them"; exit 2; }
CMSL="$P/cc370/cms/lib/libc.a"
[ -e "$CMSL" ] && { echo "driver: $P has a cms/lib/libc.a of its own -- the test needs a tree without libc370"; exit 2; }
trap 'rm -rf "$WORK" "$L" "$CMSI" "$CMSM" "$CMSL"' 0
fail=0
ok()  { echo "driver: OK   $*"; }
bad() { echo "driver: FAIL $*"; fail=1; }

mkdir -p "$L/lib"
printf '@@CRT0   CSECT\n         BR    14\n         END\n' > "$WORK/crt0.s"
printf 'FAKEFN   CSECT\n         BR    14\n         END\n' > "$WORK/fakefn.s"
"$AS" -o "$WORK/crt0.o" "$WORK/crt0.s" && "$AS" -o "$WORK/fakefn.o" "$WORK/fakefn.s" \
    && "$AR" rc "$L/lib/libc.a" "$WORK/crt0.o" "$WORK/fakefn.o" >/dev/null || { echo "driver: cannot build the stand-in"; exit 2; }

printf 'int f(void) { return 1; }\n__asm__("         DC    F%s2147483648%s");\n' "'" "'" > "$WORK/w.c"
"$CC" -c "$WORK/w.c" -o "$WORK/w.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ -s "$WORK/w.o" ] && grep -q IFO203 "$WORK/d"; then
    ok "sev4: IFO203 shown, rc 0, object kept"
else
    bad "sev4: rc $rc, object $( [ -s "$WORK/w.o" ] && echo kept || echo missing): $(head -2 "$WORK/d")"
fi

printf 'int f(void) { return 1; }\n__asm__("         BOGUSOP 1");\n' > "$WORK/e.c"
"$CC" -c "$WORK/e.c" -o "$WORK/e.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -ne 0 ] && [ ! -e "$WORK/e.o" ]; then
    ok "sev8: rc $rc, no object"
else
    bad "sev8: rc $rc, object $( [ -e "$WORK/e.o" ] && echo written || echo missing)"
fi

printf 'int a(void) { return 1; }\n' > "$WORK/a.c"
printf 'int b(void) { return 2; }\n' > "$WORK/b.c"
"$CC" -c "$WORK/a.c" "$WORK/b.c" -o "$WORK/ab.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -ne 0 ] && [ ! -e "$WORK/ab.o" ] && grep -q 'multiple files' "$WORK/d"; then
    ok "multi-o: refused, rc $rc"
else
    bad "multi-o: rc $rc: $(head -2 "$WORK/d")"
fi

"$CC" --target-help >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q 'Target specific options' "$WORK/d" && ! grep -q ld370 "$WORK/d"; then
    ok "tgt-help: rc 0, no link"
else
    bad "tgt-help: rc $rc: $(grep -v '^  ' "$WORK/d" | head -2)"
fi

"$CC" -flinker-output=foo -c "$WORK/a.c" -o "$WORK/a.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -ne 0 ] && grep -q 'takes xmit or iebcopy' "$WORK/d"; then
    ok "flo-compile: rc $rc"
else
    bad "flo-compile: rc $rc: $(head -2 "$WORK/d")"
fi
"$CC" -c "$WORK/a.c" -o "$WORK/a.o" 2>/dev/null
"$CC" -flinker-output=foo "$WORK/a.o" -o "$WORK/flo" >"$WORK/d" 2>&1; rc=$?
if [ $rc -ne 0 ] && grep -q 'takes xmit or iebcopy' "$WORK/d" && [ ! -e "$WORK/flo" ]; then
    ok "flo-link: rc $rc, nothing linked"
else
    bad "flo-link: rc $rc: $(head -2 "$WORK/d")"
fi
"$CC" -flinker-output=xmit "$WORK/a.o" -o "$WORK/flo" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ -s "$WORK/flo" ] && [ -s "$WORK/flo.xmit" ]; then
    ok "flo-xmit: member and wrapper written"
else
    bad "flo-xmit: rc $rc: $(head -2 "$WORK/d")"
fi

"$CC" -flinker-output=xmit "$WORK/a.o" -o "$WORK/my_prog" >"$WORK/d" 2>&1; rc=$?
if [ $rc -ne 0 ] && grep -qi 'member name' "$WORK/d" && [ ! -e "$WORK/my_prog.xmit" ]; then
    ok "member: my_prog refused, rc $rc"
else
    bad "member: rc $rc: $(head -2 "$WORK/d")"
fi

case $("$CC" -print-libgcc-file-name) in
    */libcc370rt.a) ok "libgcc: libcc370rt.a" ;;
    *) bad "libgcc: $("$CC" -print-libgcc-file-name)" ;;
esac

if "$CC" --help 2>&1 | grep -q 'github.com/mvslovers/cc370/issues' \
   && ! "$CC" --help 2>&1 | grep -q 'gcc.gnu.org'; then
    ok "help-url: cc370 issue tracker"
else
    bad "help-url: $("$CC" --help 2>&1 | grep -i -A1 'bug' | tail -1)"
fi
# -V and -h as everywhere (#811); --version is one line, no GCC banner; -b and
# -VVERSION are refused instead of running `ogus-gcc-...' (#833)
v=$("$CC" --version 2>&1)
if [ "$("$CC" -V 2>&1)" = "$v" ] && [ "$(printf '%s\n' "$v" | wc -l | tr -d ' ')" = 1 ] \
   && printf '%s' "$v" | grep -q '^cc370 .* based on GCC 3\.4\.6$'; then
    ok "version: -V = --version, one line"
else
    bad "version: $(printf '%s' "$v" | head -3)"
fi
"$CC" -h 2>&1 | grep -q '^Usage: cc370' && ok "-h shows the usage" || bad "-h: $("$CC" -h 2>&1 | head -1)"
for a in -bogus -V3.4; do
    "$CC" $a -c "$WORK/a.c" -o "$WORK/b.o" >"$WORK/d" 2>&1; rc=$?
    if [ $rc -ne 0 ] && grep -q 'cc370 has one of each' "$WORK/d" && ! grep -q "couldn't run" "$WORK/d"; then
        ok "$a refused, rc $rc"
    else
        bad "$a: rc $rc: $(head -1 "$WORK/d")"
    fi
done
# -pipe is accepted and changes nothing: as370 reads a file (#831)
"$CC" -pipe -c "$WORK/a.c" -o "$WORK/pp.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && cmp -s "$WORK/pp.o" "$WORK/a.o"; then ok "-pipe: same object, rc 0"
else bad "-pipe: rc $rc: $(head -1 "$WORK/d")"; fi
# weak references end to end: __CC370_WEAK__ is predefined; an unresolved weak
# reference links rc 0 as 0 and autocall does not pull its definer from libc.a
"$CC" -E -dM - </dev/null 2>/dev/null | grep -q '^#define __CC370_WEAK__ 1$' && ok "__CC370_WEAK__ predefined" || bad "__CC370_WEAK__ missing"
printf 'extern void __premain(void) __attribute__((weak));
int main(void) { if (__premain) __premain(); return 0; }
' > "$WORK/wk.c"
printf '@@PREMAI CSECT\n         BR    14\n         END\n' > "$WORK/pm.s"
"$AS" -o "$WORK/pm.o" "$WORK/pm.s" && "$AR" rc "$L/lib/libc.a" "$WORK/crt0.o" "$WORK/fakefn.o" "$WORK/pm.o" >/dev/null
"$CC" -O1 "$WORK/wk.c" -o "$WORK/wk" -Wl,--map,"$WORK/wk.map" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q '@@PREMAI  WX' "$WORK/wk.map" && ! grep -q 'pm.o' "$WORK/wk.map"; then
    ok "weak reference: rc 0, left unresolved, not autocalled from libc.a"
else bad "weak link: rc $rc: $(head -2 "$WORK/d")"; fi
# --- -mcms (#973) ---------------------------------------------------------
# The CMS system macros are maclib370's cms/ directory; as370 -mcms has no MVS
# fallback, so the driver reports an absent one before as370 runs.
rm -f "$WORK/a.o"
"$CC" -mcms -c "$WORK/a.c" -o "$WORK/a.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -ne 0 ] && grep -q 'cc370: -mcms needs maclib370/cms/macros, and the sysroot has none' "$WORK/d" \
   && [ ! -e "$WORK/a.o" ] && ! grep -q 'as370' "$WORK/d"; then
    ok "cms-nomaclib: refused before as370, rc $rc, no object"
else bad "cms-nomaclib: rc $rc: $(head -2 "$WORK/d")"; fi
"$CC" -mcms -S "$WORK/a.c" -o "$WORK/a-cms.s" >"$WORK/d" 2>&1 && [ -s "$WORK/a-cms.s" ] \
    && ok "cms-S: -S needs no assembler, so no maclib" || bad "cms-S: $(head -1 "$WORK/d")"
mkdir -p "$CMSM/cms/macros"
"$CC" -mcms -c "$WORK/a.c" -o "$WORK/a.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ -s "$WORK/a.o" ]; then ok "cms-compile: object written, rc 0"
else bad "cms-compile: rc $rc: $(head -2 "$WORK/d")"; fi
"$CC" -mcms -v -c "$WORK/a.c" -o "$WORK/a.o" 2>&1 | grep -q '/as -mcms ' \
    && ok "cms-as-flag: as370 gets -mcms" || bad "cms-as-flag: as370 was not given -mcms"
# an as370 error (rc 8) fails the driver under -mcms as well
"$CC" -mcms -c "$WORK/e.c" -o "$WORK/e.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -ne 0 ] && [ ! -e "$WORK/e.o" ]; then ok "cms-sev8: rc $rc, no object"
else bad "cms-sev8: rc $rc, object $( [ -e "$WORK/e.o" ] && echo written || echo missing)"; fi
"$CC" -mcms -c "$WORK/w.c" -o "$WORK/w.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ -s "$WORK/w.o" ] && grep -q IFO203 "$WORK/d"; then ok "cms-sev4: warning shown, rc 0, object kept"
else bad "cms-sev4: rc $rc: $(head -2 "$WORK/d")"; fi
# without -mcms nothing of this applies: the MVS object does not need the CMS parts
rm -rf "$CMSM"
"$CC" -c "$WORK/a.c" -o "$WORK/a-mvs.o" >"$WORK/d" 2>&1 && [ -s "$WORK/a-mvs.o" ] \
    && ok "cms-mvs-unaffected: no -mcms, no CMS directory needed" || bad "cms-mvs-unaffected: $(head -1 "$WORK/d")"
mkdir -p "$CMSM/cms/macros"

# headers: <sysroot>/cms/include instead of libc370's
mkdir -p "$CMSI" "$L/include"
printf '#define WHICH 1\n' > "$CMSI/whichh.h"
printf '#define WHICH 2\n' > "$L/include/whichh.h"
printf '#include <whichh.h>\nint which = WHICH;\n' > "$WORK/wh.c"
"$CC" -mcms -E "$WORK/wh.c" 2>"$WORK/d" | grep -q 'int which = 1;' \
    && ok "cms-include: <whichh.h> is the CMS one under -mcms" || bad "cms-include: $(head -1 "$WORK/d")"
"$CC" -E "$WORK/wh.c" 2>"$WORK/d" | grep -q 'int which = 2;' \
    && ok "cms-include-mvs: <whichh.h> is libc370's without -mcms" || bad "cms-include-mvs: $(head -1 "$WORK/d")"
"$CC" -mcms -E -v "$WORK/wh.c" 2>&1 >/dev/null | grep -q 'libc370/include' \
    && bad "cms-include-path: libc370/include is on the -mcms path" || ok "cms-include-path: no libc370/include under -mcms"

# link: ld370 --cms-module, the CMS runtime and libc.a by path, no @@CRT0 entry, no -lc.
# The stand-in libc.a has the start-up @@CRT0 and one function, as the MVS one above.
"$AS" -mcms -o "$WORK/crt0c.o" "$WORK/crt0.s" && "$AS" -mcms -o "$WORK/fakefnc.o" "$WORK/fakefn.s" \
    && "$AR" rc "$CMSL" "$WORK/crt0c.o" "$WORK/fakefnc.o" >/dev/null || { echo "driver: cannot build the CMS stand-in"; exit 2; }
printf 'extern int fakefn(void);\nint g(void) { return fakefn(); }\n' > "$WORK/g.c"
printf 'extern int nosuch(void);\nint h(void) { return nosuch(); }\n' > "$WORK/h.c"
"$CC" -mcms -c "$WORK/g.c" -o "$WORK/g.o" && "$CC" -mcms -c "$WORK/h.c" -o "$WORK/h.o" || { echo "driver: cannot compile the CMS test programs"; exit 2; }
"$CC" -mcms -v "$WORK/g.o" -o "$WORK/cms.mod" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ -s "$WORK/cms.mod" ] && grep -q '/ld --cms-module ' "$WORK/d" \
   && ! grep -q -- '--entry' "$WORK/d" && ! grep -q -- ' -lc' "$WORK/d" \
   && grep -q '/cms/lib/libc.a' "$WORK/d" && grep -q '/cms/lib/libcc370rt.a' "$WORK/d" \
   && ! grep -q -- '-lcc370rt' "$WORK/d"; then
    ok "cms-link: ld370 --cms-module, cms/lib/libc.a and libcc370rt.a by path, no --entry, no -lc"
else bad "cms-link: rc $rc: $(grep -- '/ld ' "$WORK/d" | head -1)"; fi
# the order of the MVS link: runtime, libc, runtime
if grep -- '/ld ' "$WORK/d" | grep -q 'libcc370rt.a .*libc.a .*libcc370rt.a'; then
    ok "cms-link-order: runtime, libc.a, runtime"
else bad "cms-link-order: $(grep -- '/ld ' "$WORK/d" | head -1)"; fi
rm -f "$WORK/cms2.mod"
"$CC" -mcms "$WORK/h.o" -o "$WORK/cms2.mod" >"$WORK/d" 2>&1; rc=$?
if [ $rc -ne 0 ] && [ ! -e "$WORK/cms2.mod" ] && grep -q 'unresolved' "$WORK/d" && grep -q 'NOSUCH' "$WORK/d"; then
    ok "cms-link-unresolved: what libc.a does not define fails the link, rc $rc"
else bad "cms-link-unresolved: rc $rc: $(head -1 "$WORK/d")"; fi
case $("$CC" -mcms -print-libgcc-file-name) in
    */cms/lib/libcc370rt.a) ok "cms-libgcc: -print-libgcc-file-name names the CMS runtime" ;;
    *) bad "cms-libgcc: $("$CC" -mcms -print-libgcc-file-name)" ;;
esac
mv "$P/cc370/cms/lib/libcc370rt.a" "$WORK/rt.a"
"$CC" -mcms "$WORK/g.o" -o "$WORK/cms3.mod" >"$WORK/d" 2>&1; rc=$?
mv "$WORK/rt.a" "$P/cc370/cms/lib/libcc370rt.a"
if [ $rc -ne 0 ] && grep -q 'cc370: -mcms needs cms/lib/libcc370rt.a, and the sysroot has none' "$WORK/d" && [ ! -e "$WORK/cms3.mod" ]; then
    ok "cms-link-norunt: a missing CMS runtime is named, rc $rc"
else bad "cms-link-norunt: rc $rc: $(head -1 "$WORK/d")"; fi
mv "$CMSL" "$WORK/libc.a"
"$CC" -mcms "$WORK/g.o" -o "$WORK/cms4.mod" >"$WORK/d" 2>&1; rc=$?
mv "$WORK/libc.a" "$CMSL"
if [ $rc -ne 0 ] && grep -q 'cc370: -mcms needs cms/lib/libc.a, and the sysroot has none' "$WORK/d" && [ ! -e "$WORK/cms4.mod" ]; then
    ok "cms-link-nolibc: a missing CMS libc.a is named before ld370 runs, rc $rc"
else bad "cms-link-nolibc: rc $rc: $(head -1 "$WORK/d")"; fi

# -flinker-output=xmit|iebcopy has no meaning under -mcms: refused before any
# tool runs, naming both options and -Wl,-vmarc, instead of dropped silently
for t in xmit iebcopy; do
    rm -f "$WORK/cx" "$WORK/cx.$t"
    "$CC" -mcms -v -flinker-output=$t "$WORK/a.c" -o "$WORK/cx" >"$WORK/d" 2>&1; rc=$?
    if [ $rc -eq 1 ] && grep -q -- 'cc370: -mcms does not support -flinker-output=xmit or -flinker-output=iebcopy, use -Wl,-vmarc' "$WORK/d" \
       && ! grep -q -e '/cc1 ' -e '/as ' -e '/ld ' "$WORK/d" && [ ! -e "$WORK/cx" ] && [ ! -e "$WORK/cx.$t" ]; then
        ok "cms-flo-$t: refused before any tool, rc $rc, no file"
    else bad "cms-flo-$t: rc $rc: $(grep -v '^Using\|^Target\|^Configured\|^Thread\|^gcc version\|^Reading' "$WORK/d" | head -2)"; fi
done
"$CC" -mcms -flinker-output=xmit "$WORK/a.o" -o "$WORK/cx" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 1 ] && grep -q -- '-Wl,-vmarc' "$WORK/d" && [ ! -e "$WORK/cx" ]; then
    ok "cms-flo-link: refused on a link of objects alone, rc $rc"
else bad "cms-flo-link: rc $rc: $(head -1 "$WORK/d")"; fi
"$CC" -mcms -flinker-output=xmit -c "$WORK/a.c" -o "$WORK/cx.o" >"$WORK/d" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ -s "$WORK/cx.o" ]; then ok "cms-flo-c: -c writes no module, so nothing to refuse"
else bad "cms-flo-c: rc $rc: $(head -1 "$WORK/d")"; fi
for m in -M -MM; do
    "$CC" -mcms -flinker-output=xmit $m "$WORK/a.c" >"$WORK/d" 2>&1; rc=$?
    if [ $rc -eq 0 ] && ! grep -q 'does not support' "$WORK/d"; then ok "cms-flo$m: $m does not link, so nothing to refuse"
    else bad "cms-flo$m: rc $rc: $(head -1 "$WORK/d")"; fi
done

exit $fail
