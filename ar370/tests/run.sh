#!/bin/sh
# ar370 suite (#805).  Each check fails on the 1.2.0 binary: limits that
# dropped objects and symbols silently, member names cut to 16 bytes, the
# operation matched letter by letter, any file stored as a member.
cd "$(dirname "$0")/../.." || exit 2
AR=${AR370:-./ar370/ar370}; AS=./as370/as370; LD=./ld370/ld370
pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); return 0; }
bad() { echo "FAIL: $1"; fail=$((fail+1)); return 0; }
case "$AR" in /*) ;; *) AR="$PWD/$AR" ;; esac
for t in "$AR" "$AS" "$LD"; do [ -x "$t" ] || { echo "ar370 suite: $t not built"; exit 2; }; done
W=$(mktemp -d) || exit 2
trap 'rm -rf "$W"' EXIT INT TERM

# one object deck: a CSECT and eight entries, nine symbols
{
    echo "SYM9     CSECT"
    for e in E1 E2 E3 E4 E5 E6 E7 E8; do echo "         ENTRY $e"; done
    for e in E1 E2 E3 E4 E5 E6 E7 E8; do echo "$e       DC    F'0'" | awk '{printf "%-8s %s    %s\n",$1,$2,$3}'; done
    echo "         END"
} > "$W/sym9.s"
"$AS" "$W/sym9.s" -o "$W/sym9.o" || { echo "cannot assemble the fixture"; exit 2; }

# 1. no limit: 2050 objects, 18450 symbols (the old limits were 2048 / 16384)
mkdir "$W/many"
i=0; while [ $i -lt 2050 ]; do cp "$W/sym9.o" "$W/many/m$i.o"; i=$((i+1)); done
( cd "$W/many" && find . -name 'm*.o' | sort > ../list )
( cd "$W/many" && xargs "$AR" rc ../many.a < ../list ) 2>"$W/err"; r=$?
nm=$("$AR" t "$W/many.a" | awk '/^members:/{f=1;next} /^symbol table/{f=0} f' | wc -l | tr -d ' ')
ns=$("$AR" t "$W/many.a" | sed -n 's/^symbol table: \([0-9]*\) symbol.*/\1/p')
[ $r = 0 ] && [ "$nm" = 2050 ] && [ "$ns" = 18450 ] && ok "2050 objects and 18450 symbols are all stored" \
    || bad "limits: rc $r, $nm members, $ns symbols (want 2050, 18450)"

# 2. a long member name goes to the // table, t shows it whole, ld370 --include finds it
LN=averyveryverylongname
cp "$W/sym9.o" "$W/$LN.o"
"$AR" rc "$W/liblong.a" "$W/$LN.o" "$W/sym9.o" 2>"$W/err"; r=$?
if [ $r = 0 ] && "$AR" t "$W/liblong.a" | grep -qE "^  $LN\.o +[0-9]+ bytes$" && grep -q "//" "$W/liblong.a"; then
    ok "a 25-character member name is stored whole (GNU // table) and listed whole"
else bad "long name: rc $r, $(cat "$W/err")"; fi
"$LD" -o "$W/LNK" --include "$LN" -L "$W" -l long >"$W/ld.out" 2>&1; r=$?
[ $r -le 4 ] && [ -s "$W/LNK" ] && ok "ld370 --include finds the long-named member (rc $r)" \
    || bad "ld370 --include $LN: rc $r, $(head -2 "$W/ld.out")"

[ -x ./file370/file370 ] && { ./file370/file370 -v "$W/liblong.a" | grep -qE "^    member  $LN\.o +[0-9]+ bytes$" \
    && ok "file370 resolves the long name" || bad "file370 shows: $(./file370/file370 -v "$W/liblong.a" | grep member | head -1)"; }

# 3. a name ld370 cannot address is refused, not cut
LL=a123456789b123456789c123456789d123456789e123456789f123456789g1234
cp "$W/sym9.o" "$W/$LL.o"
"$AR" rc "$W/ll.a" "$W/$LL.o" 2>"$W/err"; r=$?
[ $r = 1 ] && grep -q "longer than 63" "$W/err" && [ ! -f "$W/ll.a" ] && ok "a 66-character name is refused, rc 1, no archive" \
    || bad "over-long name: rc $r, $(cat "$W/err")"

# 4. the operation is matched whole; --version anywhere first
( cd "$W" && "$AR" --version x >/dev/null ); r=$?
[ $r = 0 ] && [ ! -e "$W/x" ] && ok "--version x prints the version and creates nothing" || bad "--version x: rc $r, x exists: $([ -e "$W/x" ] && echo yes)"
"$AR" xr "$W/q.a" "$W/sym9.o" 2>"$W/err"; r=$?
[ $r = 2 ] && [ ! -e "$W/q.a" ] && grep -q "unknown operation" "$W/err" && ok "an operation with a stray letter is rc 2" || bad "xr: rc $r"
"$AR" -rc "$W/d.a" "$W/sym9.o"; r=$?
[ $r = 0 ] && [ -s "$W/d.a" ] && ok "-rc is accepted like rc" || bad "-rc: rc $r"
"$AR" --help > "$W/h" 2>&1; r=$?
[ $r = 0 ] && grep -q "replaced, not added" "$W/h" && ok "--help prints the usage, rc 0, and says r replaces" || bad "--help: rc $r"

# 5. only object decks are stored
printf 'int main(void){return 0;}\n' > "$W/hello.c"
"$AR" rc "$W/c.a" "$W/hello.c" 2>"$W/err"; r=$?
[ $r = 1 ] && grep -q "not an object deck" "$W/err" && [ ! -e "$W/c.a" ] && ok "a C source is refused, rc 1" || bad "hello.c: rc $r, $(cat "$W/err")"
"$AR" rc "$W/a2.a" "$W/liblong.a" 2>"$W/err"; r=$?
[ $r = 1 ] && grep -q "is an archive" "$W/err" && ok "an archive as input is refused, rc 1" || bad "archive input: rc $r, $(cat "$W/err")"

# 6. t names the member that defines each symbol, without the trailing /
"$AR" t "$W/liblong.a" > "$W/t"
grep -qE '^  SYM9 +sym9\.o$' "$W/t" && ! grep -q 'sym9.o/' "$W/t" && ok "t pairs each symbol with its member" || bad "t: $(head -8 "$W/t")"

# 7. control: an archive of short names is byte-identical to the 1.2.0 layout
#    (magic, "/", members) -- the long-name table appears only when needed
"$AR" rc "$W/s.a" "$W/sym9.o"
grep -q "//" "$W/s.a" && bad "a short-name archive carries a // member" || ok "no // member when no name needs it"

# 8. #811: a trailing v names each member written, as GNU ar; the archive is
#    the same as without it, and an unknown letter is still refused
"$AR" rcv "$W/v.a" "$W/sym9.o" > "$W/v.out"
"$AR" rc "$W/nv.a" "$W/sym9.o" > "$W/nv.out"
grep -qx 'a - sym9.o' "$W/v.out" && [ ! -s "$W/nv.out" ] && cmp -s "$W/v.a" "$W/nv.a" \
    && ok "rcv names each member; the archive is unchanged" || bad "rcv: $(cat "$W/v.out")"
"$AR" rcx "$W/x.a" "$W/sym9.o" 2>/dev/null; [ $? = 2 ] && ok "rcx is still an unknown operation" || bad "rcx accepted"

# 9. a CMS TXTLIB (the GCCLIB TXTLIB of the VM/370 CE image, 251 directory entries in 26 members):
#    t lists the entries, x writes each member as the TEXT deck txtlib.py split takes from it
if command -v python3 >/dev/null 2>&1; then
FIXD=ld370/tests/cms
python3 $FIXD/diskdump.py raw $FIXD/fixtures/hello/oracle/gcclib.txtlib.dump -o "$W/GCCLIB.txtlib" \
    && python3 $FIXD/txtlib.py split $FIXD/fixtures/hello/oracle/gcclib.txtlib.dump -o "$W/split" \
    || { echo "cannot prepare the TXTLIB fixture"; exit 2; }
"$AR" t "$W/GCCLIB.txtlib" > "$W/tl.t" 2>"$W/err"; r=$?
nm=$(awk '/^members:/{f=1;next} /^directory:/{f=0} f' "$W/tl.t" | wc -l | tr -d ' ')
ne=$(awk '/^directory:/{f=1;next} f' "$W/tl.t" | wc -l | tr -d ' ')
[ $r = 0 ] && [ "$nm" = 26 ] && [ "$ne" = 251 ] && grep -qx 'directory: 251 entry(ies)' "$W/tl.t" \
    && ok "t lists the TXTLIB: 26 members, 251 directory entries" || bad "TXTLIB t: rc $r, $nm members, $ne entries, $(cat "$W/err")"
grep -qE '^  @@CSTART +CMSRUNT@$' "$W/tl.t" && grep -qE '^  CMSRUNT@ +4960 bytes$' "$W/tl.t" \
    && ok "t pairs an entry with its member and gives the member's size" || bad "TXTLIB t: no @@CSTART line"
mkdir "$W/xo"
"$AR" x "$W/GCCLIB.txtlib" -o "$W/xo" 2>"$W/err"; r=$?
[ $r = 0 ] && [ "$(ls "$W/xo" | wc -l | tr -d ' ')" = 26 ] && diff -r "$W/xo" "$W/split" >/dev/null \
    && ok "x writes the 26 members, byte for byte as txtlib.py split does" || bad "TXTLIB x: rc $r, $(cat "$W/err")"
mkdir "$W/xs"
"$AR" xv "$W/GCCLIB.txtlib" -o "$W/xs" CMSRUNT@ STRING@@ > "$W/xv.out" 2>"$W/err"; r=$?
[ $r = 0 ] && [ "$(ls "$W/xs")" = "CMSRUNT@.text
STRING@@.text" ] && cmp -s "$W/xs/STRING@@.text" "$W/split/STRING@@.text" \
    && grep -qx 'x - CMSRUNT@' "$W/xv.out" && grep -qx 'x - STRING@@' "$W/xv.out" \
    && ok "x with member names writes only those; xv names each" || bad "TXTLIB x MEMBER: rc $r, $(cat "$W/err")"
"$AR" x "$W/GCCLIB.txtlib" -o "$W/xo" NOSUCH 2>"$W/err"; r=$?
[ $r = 1 ] && grep -q "no member NOSUCH" "$W/err" && ok "x of an unknown member is rc 1" || bad "x NOSUCH: rc $r, $(cat "$W/err")"
"$AR" x "$W/liblong.a" -o "$W/xo" 2>"$W/err"; r=$?
[ $r = 1 ] && grep -q "no DMSLIB header" "$W/err" && ok "x of an ar archive is refused, rc 1" || bad "x of an archive: rc $r, $(cat "$W/err")"

# what does not fit the layout is refused with a reason, never read in part.  mut NAME PY-STATEMENTS
# edits the records (d = bytearray of the file) and says how ar370 t and x must answer.
mut() {   # mut NAME WANT-TEXT PY
    python3 - "$W/GCCLIB.txtlib" "$W/mut.txtlib" "$3" <<'PY' || { bad "$1: cannot mutate"; return; }
import sys
d = bytearray(open(sys.argv[1], 'rb').read())
first = int.from_bytes(d[6:8], 'big')          # first directory record, 1-based
dirat = (first - 1) * 80                       # its offset
exec(sys.argv[3])
open(sys.argv[2], 'wb').write(d)
PY
    mkdir -p "$W/mx"; rm -f "$W/mx"/*
    "$AR" t "$W/mut.txtlib" >"$W/mt.out" 2>"$W/mt.err"; rt=$?
    "$AR" x "$W/mut.txtlib" -o "$W/mx" >/dev/null 2>"$W/mx.err"; rx=$?
    if [ $rt = 1 ] && [ $rx = 1 ] && grep -q "$2" "$W/mt.err" && [ ! -s "$W/mt.out" ] && [ -z "$(ls "$W/mx")" ]; then
        ok "$1: refused, rc 1 (t and x), nothing listed or written"
    else bad "$1: t rc $rt, x rc $rx, $(cat "$W/mt.err")"; fi
}
mut "a truncated TXTLIB" "truncated" 'del d[-80:]'
mut "a directory entry with flag X'0000'" "flag X'0000'" 'd[dirat + 10:dirat + 12] = b"\0\0"'
mut "a member whose trailer record is wrong" "X'61FFFF61'" 'i = d.find(b"\x61\xff\xff\x61"); d[i + 1] = 0'
mut "a member's END card replaced" "no END card\|not a card" 'i = d.find(b"\x02\xc5\xd5\xc4"); d[i] = 0'
mut "a directory entry past the members" "outside the members" 'd[dirat + 8:dirat + 10] = (first + 5).to_bytes(2, "big")'
mut "a header with the wrong directory count" "directory records" 'd[12:16] = (5).to_bytes(4, "big")'
mut "a header with the wrong byte count" "directory bytes" 'd[8:12] = (12 * 250).to_bytes(4, "big")'
python3 - "$W/GCCLIB.txtlib" "$W/path.txtlib" <<'PY'
import sys
d = bytearray(open(sys.argv[1], 'rb').read())
d[(int.from_bytes(d[6:8], 'big') - 1) * 80] = 0x61            # first member's name starts with '/'
open(sys.argv[2], 'wb').write(d)
PY
mkdir -p "$W/px"
"$AR" x "$W/path.txtlib" -o "$W/px" 2>"$W/err"; r=$?
[ $r = 1 ] && grep -q "not usable as a file name" "$W/err" && [ -z "$(ls "$W/px")" ] \
    && ok "a member name that is a path is refused by x, nothing written" || bad "path name: rc $r, $(cat "$W/err")"
head -c 79 "$W/GCCLIB.txtlib" > "$W/short.txtlib"
"$AR" t "$W/short.txtlib" 2>"$W/err"; r=$?
[ $r = 1 ] && grep -q "whole number of 80-byte records" "$W/err" && ok "a file that is not whole records is refused" || bad "79 bytes: rc $r, $(cat "$W/err")"
LONGDIR=$(printf 'd%.0s' $(seq 1 1100))
"$AR" x "$W/GCCLIB.txtlib" -o "$W/$LONGDIR" 2>"$W/err"; r=$?
[ $r = 1 ] && grep -q "too long" "$W/err" && ok "an output path that does not fit is refused, no truncated file" \
    || bad "long -o: rc $r, $(cat "$W/err")"
else echo "skip: no python3 (TXTLIB cases)"; fi

# ld370 refuses an archive whose symbol table does not fit in the file
{ head -c 68 "$W/liblong.a"; printf '\377\377\377\377'; tail -c +73 "$W/liblong.a"; } > "$W/libbigcnt.a"
"$LD" -o "$W/LNK2" -L "$W" -l bigcnt >"$W/ld.out" 2>&1; r=$?
[ $r != 0 ] && grep -q "symbol table is larger than the archive" "$W/ld.out" \
    && ok "ld370 refuses a symbol table count larger than the archive (rc $r)" || bad "big count: rc $r, $(head -2 "$W/ld.out")"
head -c 100 "$W/liblong.a" > "$W/libcut.a"
"$LD" -o "$W/LNK2" -L "$W" -l cut >"$W/ld.out" 2>&1; r=$?
[ $r != 0 ] && grep -q "symbol table" "$W/ld.out" && ok "ld370 refuses a symbol table cut off by the end of the archive (rc $r)" \
    || bad "cut table: rc $r, $(head -2 "$W/ld.out")"
head -c 20 "$W/liblong.a" > "$W/libtiny.a"
"$LD" -o "$W/LNK2" -L "$W" -l tiny >"$W/ld.out" 2>&1; r=$?
[ $r != 0 ] && ok "ld370 survives a 20-byte archive (rc $r)" || bad "tiny archive: rc $r"

echo "ar370: $pass passed, $fail failed"
[ $fail = 0 ]
