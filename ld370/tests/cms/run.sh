#!/bin/sh
# ld370 --cms-module regression: assemble each fixture with as370, link it with
# ld370 --cms-module, and compare the MODULE record by record with the one the
# VM/370 R6 loader and GENMOD wrote (fixtures/*/oracle/*.module.recs).  The
# "# fst" line is DISK DUMP metadata (where the file sat on the minidisk) and is
# not compared.  Non-zero on any difference.  Skips (exit 0) without a compiler
# or python3.
cd "$(dirname "$0")/../../.." || exit 2          # repo root (cc370)

command -v gcc >/dev/null 2>&1 || { echo "skip: no gcc"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "skip: no python3"; exit 0; }

AS=./as370/as370
LD=./ld370/ld370
DD="python3 ld370/tests/cms/diskdump.py"
FIX=ld370/tests/cms/fixtures
TMP="${TMPDIR:-/tmp}/cmsmod.$$"
mkdir -p "$TMP" || exit 2
trap 'rm -rf "$TMP"' EXIT

COMMON="common/src/mvs370.c common/src/obj370.c"
CF="-O2 -Wall -Wextra -Werror -Icommon/include"
[ -x "$AS" ] || gcc $CF -Ias370/include -o "$AS" as370/src/as370.c $COMMON || exit 2
gcc $CF -o "$LD" ld370/src/ld370.c $COMMON common/src/txtlib.c || exit 2
AR="$TMP/ar370"
gcc $CF -o "$AR" ar370/src/ar370.c $COMMON common/src/txtlib.c || exit 2

fails=0

# run_case NAME FILEID ORACLE.recs SRC.s...   (the first source's CSECT is the entry)
run_case() {
    local name="$1" fn="$2" oracle="$3" objs="" s o; shift 3
    for s in "$@"; do
        o="$TMP/$name.$(basename "$s" .s).text"
        "$AS" -o "$o" "$FIX/$s" || { echo "as370 failed: $s"; fails=$((fails + 1)); return; }
        objs="$objs $o"
    done
    # shellcheck disable=SC2086
    "$LD" --cms-module -o "$TMP/$name.bin" $objs \
        || { echo "ld370 --cms-module failed: $name"; fails=$((fails + 1)); return; }
    $DD recs --bin "$TMP/$name.bin" --fileid "$fn" MODULE A1 | grep -v '^# fst ' > "$TMP/$name.got"
    grep -v '^# fst ' "$FIX/$oracle" > "$TMP/$name.want"
    printf '=== %s: ' "$name"
    if cmp -s "$TMP/$name.want" "$TMP/$name.got"; then
        echo "identical to the VM/370 oracle ($(grep -vc '^#' "$TMP/$name.got") records)"
    else
        echo "DIFFERS"
        diff "$TMP/$name.want" "$TMP/$name.got" | head -20
        fails=$((fails + 1))
    fi
}

run_case rc12  RC12   rc12/oracle/rc12.module.recs     rc12/rc12.s
run_case adcon ADMAIN adcon/oracle/admain.module.recs  adcon/admain.s adcon/adsub.s

# Entry rules against the guest: `load e1 e4 e3` (END E4 -> start 20008, FLAG1 4C) and
# `load e1 e2 e3` (no END address -> first TXT, 20000), each followed by GENMOD.
run_case entry-end  X1 probes/genmod-entry/x1.module.recs entry/e1.s entry/e4.s entry/e3.s
run_case entry-text X2 probes/genmod-entry/x2.module.recs entry/e1.s entry/e2.s entry/e3.s

# ADMAIN alone: ADDAT and ADSUB stay undefined.  CMS loads it with RC 4 and writes the
# same image and header; the two undefined table entries are all zero except a value that
# is a loader work-area address (X'01F488', X'01F490' in the measurement), so those two
# words are masked on the oracle side.  ld370 needs --allow-unresolved to write it at all.
"$LD" --cms-module --allow-unresolved -o "$TMP/admu.bin" "$TMP/adcon.admain.text" 2>/dev/null \
    || { echo "ld370 --cms-module --allow-unresolved failed: admain"; fails=$((fails + 1)); }
$DD recs --bin "$TMP/admu.bin" --fileid ADMU MODULE A1 | grep -v '^# fst ' > "$TMP/admu.got"
grep -v '^# fst ' "$FIX/adcon/oracle/admain-unres.module.recs" | sed 's/0001f488/00000000/; s/0001f490/00000000/' > "$TMP/admu.want"
printf '=== admain-unres: '
if cmp -s "$TMP/admu.want" "$TMP/admu.got"; then
    echo "identical to the VM/370 oracle (loader work-area addresses masked)"
else
    echo "DIFFERS"; diff "$TMP/admu.want" "$TMP/admu.got" | head -20; fails=$((fails + 1))
fi

# BIG (4008-byte image) and HUGE (70008 bytes: the image record is split at 65535)
run_case big   BIG  probes/genmod-big/big.module.recs  big/big.s
run_case huge  HUGE probes/genmod-big/huge.module.recs big/huge.s

# compare NAME WANT GOT : record by record, the "# fst" line aside
compare() {
    local name="$1" want="$2" got="$3"
    grep -v '^# fst ' "$want" > "$TMP/$name.want"; grep -v '^# fst ' "$got" > "$TMP/$name.got"
    printf '=== %s: ' "$name"
    if cmp -s "$TMP/$name.want" "$TMP/$name.got"; then
        echo "identical to the VM/370 oracle ($(grep -vc '^#' "$TMP/$name.got") records)"
    else
        echo "DIFFERS"; diff "$TMP/$name.want" "$TMP/$name.got" | cut -c1-200 | head -20; fails=$((fails + 1))
    fi
}

# hello: hello.c (cc370 -mcms) and 21 GCCLIB members.  The members are in the guest's LOAD
# MAP; the archive is made from them with ar370 and ld370 pulls them with -l, in the order
# the CMS library phase did (internals/cms-module-format.md, "Library phase").
H=$FIX/hello
mkdir -p "$TMP/lib"
MEMBERS=$(awk '$2 == "SD" && $1 !~ /^\./ { print $1 }' "$H/oracle/load.map")
LISTED=""
for m in $MEMBERS; do LISTED="$LISTED $H/members/$m.text"; done
# shellcheck disable=SC2086
"$AR" rc "$TMP/lib/libgcclib.a" $LISTED >/dev/null || { echo "ar370 failed"; fails=$((fails + 1)); }
"$LD" --cms-module -o "$TMP/hello.bin" "$H/hello.text" -L "$TMP/lib" -l gcclib \
    || { echo "ld370 --cms-module failed: hello"; fails=$((fails + 1)); }
$DD recs --bin "$TMP/hello.bin" --fileid HELLO MODULE A1 > "$TMP/hello.recs"
compare hello "$H/oracle/hello.module.recs" "$TMP/hello.recs"

# The TXTLIB itself as the library: the GCCLIB TXTLIB of the guest (its DISK DUMP, raw records),
# named on the command line, resolves hello to the same MODULE, REFLBT included -- the
# autocall order is the library-phase rule, whatever the member order in the library.
$DD raw "$H/oracle/gcclib.txtlib.dump" -o "$TMP/GCCLIB.txtlib" || { echo "diskdump raw failed"; fails=$((fails + 1)); }
python3 - "$TMP/GCCLIB.txtlib" "$H/oracle/gcclib.txtlib.sha256" <<'PY' || { echo "FAIL the decoded TXTLIB is not the one the checksum names"; fails=$((fails + 1)); }
import hashlib, sys
sys.exit(0 if hashlib.sha256(open(sys.argv[1], 'rb').read()).hexdigest() == open(sys.argv[2]).read().split()[0] else 1)
PY
"$LD" --cms-module -o "$TMP/hello-t.bin" "$H/hello.text" "$TMP/GCCLIB.txtlib" \
    || { echo "ld370 --cms-module failed: hello, TXTLIB"; fails=$((fails + 1)); }
$DD recs --bin "$TMP/hello-t.bin" --fileid HELLO MODULE A1 > "$TMP/hello-t.recs"
compare "hello (TXTLIB)" "$H/oracle/hello.module.recs" "$TMP/hello-t.recs"
cmp -s "$TMP/hello-t.bin" "$TMP/hello.bin" && echo "ok   the TXTLIB link is byte for byte the link against the extracted members" \
    || { echo "FAIL the TXTLIB link differs from the link against the extracted members"; fails=$((fails + 1)); }

# The member order must come from the library-phase rule, not from the archive being built
# in LOAD MAP order: the same members archived in reverse and in name order give the same MODULE.
mkdir -p "$TMP/librev" "$TMP/libsrt"
REV=""; for m in $MEMBERS; do REV="$H/members/$m.text $REV"; done
SRT=""; for m in $(printf '%s\n' $MEMBERS | sort); do SRT="$SRT $H/members/$m.text"; done
# shellcheck disable=SC2086
"$AR" rc "$TMP/librev/libgcclib.a" $REV >/dev/null && "$AR" rc "$TMP/libsrt/libgcclib.a" $SRT >/dev/null \
    || { echo "ar370 failed"; fails=$((fails + 1)); }
for v in rev srt; do
    "$LD" --cms-module -o "$TMP/hello-$v.bin" "$H/hello.text" -L "$TMP/lib$v" -l gcclib \
        || { echo "ld370 --cms-module failed: hello, archive $v"; fails=$((fails + 1)); }
    $DD recs --bin "$TMP/hello-$v.bin" --fileid HELLO MODULE A1 > "$TMP/hello-$v.recs"
    compare "hello (archive $v)" "$H/oracle/hello.module.recs" "$TMP/hello-$v.recs"
done

# The same members named on the command line in LOAD MAP order: image, header and table
# order are the same; only REFLG2 X'04' (REFLBT, "found by the library search") is missing
# on the 21 entries whose name made the loader fetch a member (§15.2).
# shellcheck disable=SC2086
"$LD" --cms-module -o "$TMP/hello-x.bin" "$H/hello.text" $LISTED \
    || { echo "ld370 --cms-module failed: hello, members listed"; fails=$((fails + 1)); }
$DD recs --bin "$TMP/hello-x.bin" --fileid HELLO MODULE A1 > "$TMP/hello-x.recs"
python3 - "$TMP/hello.recs" "$TMP/hello-x.recs" <<'PY' || fails=$((fails + 1))
import sys
def recs(p):
    return [bytes.fromhex(l) for l in open(p).read().split('\n') if l and l[0] != '#']
a, b = recs(sys.argv[1]), recs(sys.argv[2])
bad = len(a) != len(b) or a[:-1] != b[:-1] or len(a[-1]) != len(b[-1])
n = 0
if not bad:
    for i in range(0, len(a[-1]), 20):
        x, y = a[-1][i:i + 20], b[-1][i:i + 20]
        if x == y: continue
        if x[:16] == y[:16] and x[16] == (y[16] | 4) and x[17:] == y[17:]: n += 1
        else: bad = True
print('=== hello, members on the command line: ' + ('DIFFERS' if bad else
      'same as -l but for REFLBT on %d table entries' % n))
sys.exit(1 if bad or n != 21 else 0)
PY

# PC: a blank-name CSECT gets a generated table name ".000003" on a fresh system, and the
# header symbol state moves with it.  The probes ran after hello in one guest session, whose
# symbol counter had already advanced, so the oracle is shifted back by that many names.
pc_case() {   # pc_case NAME SHIFT ORACLE OBJ...
    local name="$1" shift_by="$2" oracle="$3"; shift 3
    "$LD" --cms-module -o "$TMP/$name.bin" "$@" || { echo "ld370 failed: $name"; fails=$((fails + 1)); return; }
    $DD recs --bin "$TMP/$name.bin" --fileid "$(echo "$name" | tr a-z A-Z)" MODULE A1 > "$TMP/$name.recs"
    python3 - "$FIX/$oracle" "$shift_by" > "$TMP/$name.shifted" <<'PY'
import sys
want, k = sys.argv[1], int(sys.argv[2])
lines = [l.rstrip('\n') for l in open(want)]
data = [i for i, l in enumerate(lines) if l and l[0] != '#']
for i, l in enumerate(lines):
    if i not in (data[0], data[-1]):
        print(l); continue
    b = bytearray.fromhex(l)
    if i == data[0]:                       # header: DSYM, JSYM, NXTSYM
        n = (int.from_bytes(b[52:56], 'big') >> 8) - k
        b[52:56] = (n * 256 + 0x0C).to_bytes(4, 'big')
        b[56:60] = (n * 10).to_bytes(4, 'big')
        b[60:68] = ('Z%06d' % n).encode('cp037').ljust(8, b'\x40')
    else:                                  # loader table: generated names
        for e in range(0, len(b), 20):
            if b[e:e + 1] == '.'.encode('cp037'):
                n = int(b[e + 1:e + 7].decode('cp037')) - k
                b[e:e + 8] = ('.%06d' % n).encode('cp037').ljust(8, b'\x40')
    print(b.hex())
PY
    grep -v '^# fst ' "$TMP/$name.recs" > "$TMP/$name.got"
    grep -v '^# fst ' "$TMP/$name.shifted" > "$TMP/$name.want"
    printf '=== %s: ' "$name"
    if cmp -s "$TMP/$name.want" "$TMP/$name.got"; then echo "identical to the VM/370 oracle (symbol counter shifted by $shift_by)"
    else echo DIFFERS; diff "$TMP/$name.want" "$TMP/$name.got" | cut -c1-200 | head; fails=$((fails + 1)); fi
}
for f in pca pcb pcc mid; do "$AS" -o "$TMP/$f.text" "$FIX/probes/pc/$f.s" || fails=$((fails + 1)); done
pc_case pcm1 1 probes/pc/pcm1.module.recs "$TMP/pca.text" "$TMP/pcb.text"
pc_case pcm2 3 probes/pc/pcm2.module.recs "$TMP/pca.text" "$TMP/mid.text" "$TMP/pcb.text" "$TMP/pcc.text"

# --- the writer's own rules (internals/cms-module-format.md, "Writer rules") ---
expect() {   # expect "what" RC cmd... : the command must exit with RC
    local what="$1" want="$2" got; shift 2
    "$@" >"$TMP/out" 2>&1; got=$?
    if [ "$got" -eq "$want" ]; then echo "ok   $what"
    else echo "FAIL $what: rc $got, wanted $want"; sed 's/^/     /' "$TMP/out"; fails=$((fails + 1)); fi
}
hex() { od -An -tx1 -v -j"$2" -N"$3" "$1" | tr -d ' \n'; }

R="$TMP/rc12.rc12.text"
A="$TMP/adcon.admain.text"; B="$TMP/adcon.adsub.text"
expect "--load-address needs --cms-module" 2 "$LD" --load-address 30000 -o "$TMP/x" "$R"
expect "--cms-module refuses --map"        2 "$LD" --cms-module --map - -o "$TMP/x" "$R"
expect "--cms-module refuses -xmit"        2 "$LD" --cms-module -xmit -o "$TMP/x" "$R"
expect "--cms-module refuses --pack"       2 "$LD" --cms-module --pack -o "$TMP/x" "$R"
expect "--load-address below X'20000'"     2 "$LD" --cms-module --load-address 10000 -o "$TMP/x" "$R"
expect "--load-address not a doubleword"   2 "$LD" --cms-module --load-address 20004 -o "$TMP/x" "$R"
expect "--load-address garbage"            2 "$LD" --cms-module --load-address 20x00 -o "$TMP/x" "$R"
expect "--load-address 0x prefix"          2 "$LD" --cms-module --load-address 0x20000 -o "$TMP/x" "$R"
expect "--load-address leading blank"      2 "$LD" --cms-module --load-address " 20000" -o "$TMP/x" "$R"
expect "--load-address sign"               2 "$LD" --cms-module --load-address +20000 -o "$TMP/x" "$R"
expect "unresolved external is an error"   1 "$LD" --cms-module -o "$TMP/x" "$A"
expect "--allow-unresolved links"          0 "$LD" --cms-module --allow-unresolved -o "$TMP/u" "$A"
printf 'T1       CSECT\n         BR    14\nCOMX     COM\n         DS    CL8\n         END\n' > "$TMP/cm.s"
"$AS" -o "$TMP/cm.text" "$TMP/cm.s" || fails=$((fails + 1))
expect "a common area is refused"          1 "$LD" --cms-module -o "$TMP/cm.bin" "$TMP/cm.text"
[ ! -e "$TMP/cm.bin" ] && echo "ok   a refused link writes no module" \
    || { echo "FAIL a refused link left a file"; fails=$((fails + 1)); }
expect "--entry of an unknown symbol"      1 "$LD" --cms-module --entry NOSUCH -o "$TMP/x" "$R"

# header of the unresolved link: UNRES (byte 42) = X'80'
[ "$(hex "$TMP/u" 44 1)" = 80 ] && echo "ok   UNRES set under --allow-unresolved" \
    || { echo "FAIL UNRES not set"; fails=$((fails + 1)); }

# another load address: bytes 0..15 and every adcon move, FLAG2 (byte 33) is 00
"$LD" --cms-module --load-address 30000 -o "$TMP/m3" "$A" "$B" || fails=$((fails + 1))
[ "$(hex "$TMP/m3" 2 16)" = 00030000000300000003003800030038 ] \
    && echo "ok   --load-address 30000: header addresses" \
    || { echo "FAIL --load-address header: $(hex "$TMP/m3" 2 16)"; fails=$((fails + 1)); }
[ "$(hex "$TMP/m3" 35 1)" = 00 ] && echo "ok   --load-address 30000: FLAG2 clear" \
    || { echo "FAIL FLAG2 with a non-default load address"; fails=$((fails + 1)); }

# entry rules (§8): the first END address wins (`load e1 e4 e3` -> 20008, measured);
# with none, the first TXT address; --entry beats both
for n in e1 e3 e4; do "$AS" -o "$TMP/$n.text" "$FIX/entry/$n.s" || fails=$((fails + 1)); done
"$LD" --cms-module -o "$TMP/e143" "$TMP/e1.text" "$TMP/e4.text" "$TMP/e3.text" || fails=$((fails + 1))
[ "$(hex "$TMP/e143" 2 4)" = 00020008 ] && echo "ok   entry: first END address (e1 e4 e3 -> 20008)" \
    || { echo "FAIL entry e1 e4 e3: $(hex "$TMP/e143" 2 4)"; fails=$((fails + 1)); }
"$LD" --cms-module -o "$TMP/e13" "$TMP/e1.text" "$TMP/e3.text" || fails=$((fails + 1))
[ "$(hex "$TMP/e13" 2 4)" = 00020000 ] && echo "ok   entry: first TXT address (e1 e3 -> 20000)" \
    || { echo "FAIL entry e1 e3: $(hex "$TMP/e13" 2 4)"; fails=$((fails + 1)); }
"$LD" --cms-module --entry E3 -o "$TMP/e13e" "$TMP/e1.text" "$TMP/e4.text" "$TMP/e3.text" || fails=$((fails + 1))
[ "$(hex "$TMP/e13e" 2 4)" = 00020010 ] && echo "ok   entry: --entry E3 (-> 20010)" \
    || { echo "FAIL --entry E3: $(hex "$TMP/e13e" 2 4)"; fails=$((fails + 1)); }

# a TXTLIB as a library (internals/cms-module-format.md, "TXTLIB layout"): only for --cms-module,
# only a whole, regular one, and named so that it is taken for a library
T="$TMP/GCCLIB.txtlib"
expect "a TXTLIB library needs --cms-module"       2 "$LD" -o "$TMP/x" "$H/hello.text" "$T"
cp "$T" "$TMP/lib.dat"
expect "a TXTLIB not named .txtlib is not an object deck" 1 "$LD" --cms-module -o "$TMP/x" "$H/hello.text" "$TMP/lib.dat"
grep -q "CMS TXTLIB, not an object deck" "$TMP/out" || { echo "FAIL no hint for a TXTLIB given as an object"; fails=$((fails + 1)); }
head -c 79920 "$T" > "$TMP/cut.txtlib"
expect "a truncated TXTLIB is refused"              1 "$LD" --cms-module -o "$TMP/x" "$H/hello.text" "$TMP/cut.txtlib"
grep -q "does not take" "$TMP/out" || { echo "FAIL no reason for a refused TXTLIB"; fails=$((fails + 1)); }
cp "$H/hello.text" "$TMP/plain.txtlib"
expect "a .txtlib that is no TXTLIB is refused"     1 "$LD" --cms-module -o "$TMP/x" "$H/hello.text" "$TMP/plain.txtlib"
[ ! -e "$TMP/x" ] && echo "ok   a refused TXTLIB writes no module" || { echo "FAIL a module after a refused TXTLIB"; fails=$((fails + 1)); }

echo
[ "$fails" -eq 0 ] && echo "cms-module: all passed" || echo "cms-module: $fails FAILED"
[ "$fails" -eq 0 ]
