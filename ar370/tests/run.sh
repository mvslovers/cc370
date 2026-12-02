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

# 10. writing a CMS TXTLIB (#977): rc LIB.txtlib DECK...  The oracle files are what TXTLIB GEN and TXTLIB ADD
#     wrote on a VM/370 CE guest from the same decks; the output must be byte for byte the same.
if command -v python3 >/dev/null 2>&1; then
TW=ar370/tests/fixtures/txtlib-write
"$AR" t "$W/GCCLIB.txtlib" | awk '/^members:/{f=1;next} /^directory:/{f=0} f{print $1 ".text"}' > "$W/order"
( cd "$W/xo" && tr '\n' '\0' < ../order | xargs -0 "$AR" rcv "$W/RE.txtlib" > "$W/rcv.out" ) 2>"$W/err"; r=$?
[ $r = 0 ] && cmp -s "$W/RE.txtlib" "$W/GCCLIB.txtlib" && [ "$(wc -l < "$W/rcv.out" | tr -d ' ')" = 26 ] \
    && grep -qx 'a - CMSRUNT@.text' "$W/rcv.out" \
    && ok "the 26 members of GCCLIB, written back in directory order, are the TXTLIB the guest built (2741 records)" \
    || bad "GCCLIB rebuild: rc $r, $(cat "$W/err")"
bad_one=""
for n in com dxd ersd ext lc ldsd ldsd2 multi noent ord unn; do
    "$AR" rc "$W/one.txtlib" "$TW/$n.text" 2>"$W/err" && cmp -s "$W/one.txtlib" "$TW/oracle/$n.txtlib" || bad_one="$bad_one $n"
done
[ -z "$bad_one" ] && ok "11 single-deck libraries equal the guest's GEN (COM, DXD, ER, WX, LD, several SDs, unnamed PC, ...)" \
    || bad "single-deck GEN differs for:$bad_one"
"$AR" rc "$W/one.txtlib" "$TW/dup1.text" "$TW/dup2.text" 2>"$W/err" && cmp -s "$W/one.txtlib" "$TW/oracle/dup1-dup2.txtlib" \
    && "$AR" rc "$W/one.txtlib" "$TW/dup1.text" "$TW/dup2.text" "$TW/dup1.text" 2>"$W/err" \
    && cmp -s "$W/one.txtlib" "$TW/oracle/dup1-dup2-dup1.txtlib" \
    && ok "members of one name stay members, in the order given, none replaced" || bad "duplicate members"
"$AR" rc "$W/one.txtlib" "$TW/dup1.text" "$TW/com.text" "$TW/ldsd.text" "$TW/dup2.text" 2>"$W/err" \
    && cmp -s "$W/one.txtlib" "$TW/oracle/dup1-add-com-ldsd-dup2.txtlib" \
    && ok "GEN of four decks equals the guest's GEN of one plus TXTLIB ADD of three" || bad "GEN vs GEN+ADD"
"$AR" rc "$W/UP.TXTLIB" "$TW/com.text" 2>"$W/err" && cmp -s "$W/UP.TXTLIB" "$TW/oracle/com.txtlib" \
    && cp "$TW/ldsd.text" "$W/Same.Text" && "$AR" rc "$W/UP.TXTLIB" "$W/Same.Text" 2>"$W/err" \
    && cmp -s "$W/UP.TXTLIB" "$TW/oracle/ldsd.txtlib" \
    && ok "the .txtlib suffix is matched without case; an existing library is replaced, not added to" \
    || bad "suffix case / replace"
"$AR" rc "$W/rb.txtlib" "$TW/com.text" "$TW/ldsd.text" "$TW/ext.text" 2>"$W/err"
"$AR" t "$W/rb.txtlib" > "$W/w.t" 2>>"$W/err"; r=$?
[ $r = 0 ] && grep -qx 'directory: 6 entry(ies)' "$W/w.t" && grep -qE '^  LS1B +LS1$' "$W/w.t" \
    && mkdir "$W/wo" \
    && "$AR" x "$W/rb.txtlib" -o "$W/wo" CS1 2>"$W/err" && cmp -s "$W/wo/CS1.text" "$TW/com.text" \
    && ok "t and x read back what rc wrote" || bad "read back: rc $r, $(cat "$W/err")"
# a deck of ESD and END cards only (no TXT): the guest's TXTLIB GEN and TXTLIB ADD took it, RC 0, and wrote a member
"$AR" rc "$W/ee.txtlib" "$TW/esdend.text" 2>"$W/err" && cmp -s "$W/ee.txtlib" "$TW/oracle/esdend.txtlib" \
    && "$AR" rc "$W/ee.txtlib" "$TW/dsonly.text" 2>"$W/err" && cmp -s "$W/ee.txtlib" "$TW/oracle/dsonly.txtlib" \
    && "$AR" rc "$W/ee.txtlib" "$TW/ldsd.text" "$TW/esdend.text" 2>"$W/err" && cmp -s "$W/ee.txtlib" "$TW/oracle/ldsd-add-esdend.txtlib" \
    && ok "decks of ESD and END cards only (an empty CSECT, a CSECT of DS only) equal the guest's GEN and ADD" \
    || bad "ESD+END decks: $(cat "$W/err")"
"$AR" rc "$W/ee.txtlib" "$TW/esdend.text" 2>"$W/err"; mkdir "$W/eex"
"$AR" t "$W/ee.txtlib" > "$W/ee.t" 2>>"$W/err" && "$AR" x "$W/ee.txtlib" -o "$W/eex" 2>>"$W/err" \
    && cmp -s "$W/eex/ESDEND.text" "$TW/esdend.text" && grep -qx 'directory: 1 entry(ies)' "$W/ee.t" \
    && grep -q '^  ESDEND  *160 bytes' "$W/ee.t" \
    && ok "t and x read back a member of ESD and END cards only" || bad "ESD+END read back: $(cat "$W/err")"

# what TXTLIB GEN refuses, or what the oracle did not measure, is refused with a reason; no library is written
refuse() {                                      # NAME PATTERN DECK...
    rn=$1; rp=$2; shift 2
    printf 'old' > "$W/keep.txtlib"
    "$AR" rc "$W/keep.txtlib" "$@" 2>"$W/err"; r=$?
    [ $r = 1 ] && grep -q -- "$rp" "$W/err" && [ "$(cat "$W/keep.txtlib")" = old ] \
        && ok "$rn is refused, rc 1, the library is untouched" || bad "$rn: rc $r, $(cat "$W/err")"
}
refuse "a deck with no SD or LD name (DSECT only)" "no SD or LD name" "$TW/dsect.text"
refuse "a deck with no SD or LD name (unnamed PC only)" "no SD or LD name" "$TW/pcnone.text"
refuse "a file of two decks" "cards follow it" "$TW/two.text"
refuse "an object deck in a bad second argument after a good one" "not a whole number" "$TW/com.text" "$W/short.txtlib"
refuse "an ar archive" "not a whole number" "$W/many.a"
refuse "a TXTLIB" "does not begin X'02'" "$W/GCCLIB.txtlib"
refuse "a file that is not there" "NOSUCH" "$TW/com.text" "$W/NOSUCH.text"
python3 - "$TW" "$W" <<'PY'
import sys
tw, w = sys.argv[1:3]
d = open(tw + "/ldsd.text", "rb").read()
cards = [d[i:i + 80] for i in range(0, len(d), 80)]            # ESD, TXT, END
def put(name, cs): open(w + "/" + name, "wb").write(b"".join(cs))
rep = b"\x02\xd9\xc5\xd7".ljust(80, b"\x40")                   # a REP card: a control card, not measured
put("ctl.text", [cards[0], rep, cards[1], cards[2]])
put("noend.text", cards[:2])
put("endfirst.text", [cards[2], cards[0], cards[1]])
put("empty.text", [])
put("odd.text", [d + b"\x40"][0:1])
esd = bytearray(cards[0]); esd[10:12] = b"\x00\x11"           # 17 data bytes: not whole items
put("badesd.text", [bytes(esd), cards[1], cards[2]])
sd = bytearray(cards[0]); sd[16:24] = b"\x40" * 8              # an SD item with a blank name
put("blank.text", [bytes(sd), cards[1], cards[2]])
txt = cards[1]
big = [cards[0]] + [txt] * 65530 + [cards[2]]                  # 65532 cards + LDT + 61FFFF61 + header: one too many
put("big.text", big)
ok_big = [cards[0]] + [txt] * 65529 + [cards[2]]               # the last first-directory-record number a halfword holds
put("fit.text", ok_big)
item = cards[0][16:32]
def esd(n): c = bytearray(cards[0]); c[10:12] = b"\x00\x30"; c[16:64] = b"".join(bytes(item[:7]) + bytes([0x40 + k]) + item[8:] for k in range(3)); return bytes(c)
names = lambda cnt: [esd(0)] * (cnt // 3) + [cards[1], cards[2]]
put("n255.text", names(255))
put("n258.text", names(258))
PY
refuse "a control card" "not measured" "$W/ctl.text"
refuse "a deck without an END card" "no END card" "$W/noend.text"
refuse "an END card first" "cards follow it" "$W/endfirst.text"
refuse "an empty file" "not a whole number" "$W/empty.text"
refuse "an ESD card with a data length that is not whole items" "data length" "$W/badesd.text"
refuse "an SD item with a blank name" "blank name" "$W/blank.text"
refuse "members that take more records than a halfword addresses" "halfword" "$W/big.text"
refuse "65535 records before the directory: the text names 65534 as the limit and 65535 as the count" \
    "take 65535 records.*(at most 65534)" "$W/big.text"
"$AR" rc "$W/keep.txtlib" 2>"$W/err"; r=$?
[ $r = 2 ] && grep -q "no TEXT deck given" "$W/err" && [ "$(cat "$W/keep.txtlib")" = old ] \
    && ok "no deck at all is refused, rc 2, the library is untouched" || bad "no deck: rc $r, $(cat "$W/err")"
refuse "a deck with 258 names" "at most 255" "$W/n258.text"
"$AR" rc "$W/n.txtlib" "$W/n255.text" 2>"$W/err" && "$AR" t "$W/n.txtlib" | grep -qx 'directory: 255 entry(ies)' \
    && ok "a deck with 255 names is written" || bad "255 names: $(cat "$W/err")"
refuse "1001 decks" "at most 1000" $(yes "$TW/com.text" | head -1001)
"$AR" rc "$W/m.txtlib" $(yes "$TW/com.text" | head -1000) 2>"$W/err" && [ "$("$AR" t "$W/m.txtlib" | grep -c ' 320 bytes')" = 1000 ] \
    && ok "1000 decks are written" || bad "1000 decks: $(cat "$W/err")"
"$AR" rc "$W/fit.txtlib" "$W/fit.text" 2>"$W/err"; r=$?
[ $r = 0 ] && [ "$(wc -c < "$W/fit.txtlib" | tr -d ' ')" = $(( (65534 + 1) * 80 )) ] && "$AR" t "$W/fit.txtlib" >/dev/null 2>&1 \
    && ok "the largest library the directory addresses is written, and the reader takes it" || bad "largest library: rc $r, $(cat "$W/err")"
else echo "skip: no python3 (TXTLIB writer cases)"; fi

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
