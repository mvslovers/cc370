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

# The cases measured on the guest (fixtures/probes/*: LOAD and GENMOD as the oracle).  The
# options are those of the guest commands; "# fst" is not compared, and a loader work-area
# address (X'0001F4xx', the value of an entry no name resolved) is masked on the oracle side:
# CMS puts there an address in its own loader area, ld370 writes zero (§17).
for d in dup cm pr sub org lib trans; do
    for s in "$FIX/$d"/*.s; do
        "$AS" -o "$TMP/$d.$(basename "$s" .s).text" "$s" || { echo "as370 failed: $s"; fails=$((fails + 1)); }
    done
done
mkdir -p "$TMP/libs"
for l in "a mq mr xa" "b mp ms xb" "w wq ww" "v vq ww"; do
    set -- $l; a="$1"; shift; mem=""
    for m in "$@"; do mem="$mem $TMP/lib.$m.text"; done
    # shellcheck disable=SC2086
    "$AR" rc "$TMP/libs/lib$a.a" $mem >/dev/null || { echo "ar370 failed: $a"; fails=$((fails + 1)); }
done
# ocase NAME ORACLE.recs "ld370 options" OBJ... ; RECFM=F for the headerless transient module
ocase() {
    local name="$1" oracle="$2" opts="$3" rf="" ; shift 3
    [ -n "$RECFM" ] && rf="--recfm $RECFM"
    # shellcheck disable=SC2086
    "$LD" --cms-module --allow-unresolved $opts -o "$TMP/$name.bin" "$@" 2>"$TMP/$name.err" \
        || { echo "ld370 --cms-module failed: $name"; head -3 "$TMP/$name.err"; fails=$((fails + 1)); return; }
    # shellcheck disable=SC2086
    $DD recs --bin "$TMP/$name.bin" --fileid "$(echo "$name" | tr a-z A-Z)" MODULE A1 $rf | grep -v '^# fst ' > "$TMP/$name.got"
    grep -v '^# fst ' "$FIX/$oracle" | sed 's/0001f4[0-9a-f][0-9a-f]/00000000/g' > "$TMP/$name.want"
    printf '=== %s: ' "$name"
    if cmp -s "$TMP/$name.want" "$TMP/$name.got"; then echo "identical to the VM/370 oracle"
    else echo DIFFERS; diff "$TMP/$name.want" "$TMP/$name.got" | cut -c1-200 | head -10; fails=$((fails + 1)); fi
}
T() { local d="$1"; shift; local o=""; for n in "$@"; do o="$o $TMP/$d.$n.text"; done; echo "$o"; }
PR=probes
AD="$TMP/adcon.admain.text $TMP/adcon.adsub.text"
# duplicate CSECTs: the first kept, the later takes no space; NODUP only silences the warning
ocase u1 $PR/dup/u1.module.recs "" $(T dup dm d1 d2)
ocase u2 $PR/dup/u2.module.recs "--cms-load nodup" $(T dup dm d1 d2)
ocase u3 $PR/dup/u3.module.recs "" $(T dup dm d2 d1)
# COM (after all CSECTs, REFINFO the length), PR and Q-cons/CXD, subtraction adcons
ocase m1 $PR/cm/m1.module.recs "" $(T cm c1)
ocase m2 $PR/cm/m2.module.recs "" $(T cm c1 c2)
ocase m3 $PR/cm/m3.module.recs "" $(T cm c2 c1)
ocase r1 $PR/pr/r1.module.recs "" $(T pr q1)
ocase r2 $PR/pr/r2.module.recs "" $(T pr q1 q2)
ocase r3 $PR/pr/r3.module.recs "" $(T pr q2 q1)
ocase b1 $PR/sub/b1.module.recs "" $(T sub s1 s2)
ocase b2 $PR/sub/b2.module.recs "" $(T sub s2 s1)
# CSECTs not at their assembled origin: REFINFO, REFNEG, placement in ESD order
ocase p1 $PR/org/p1.module.recs "" $(T org o1 o2)
ocase p2 $PR/org/p2.module.recs "" $(T org o2 o1)
ocase p3 $PR/org/p3.module.recs "" $(T org o3)
ocase p4 $PR/org/p4.module.recs "" $(T org o2 o3 o1)
# libraries: GLOBAL TXTLIB order is -l order; a WX is not searched for; NOAUTO only sets a flag;
# NOLIBE stops the search; a strong reference voids the entry a WX made
LB="-L $TMP/libs"
ocase ab $PR/lib/ab.module.recs "$LB -l a -l b" $(T lib lmain)
ocase ba $PR/lib/ba.module.recs "$LB -l b -l a" $(T lib lmain)
ocase w1 $PR/lib/w1.module.recs "$LB -l w" $(T lib wmain)
ocase w2 $PR/lib/w2.module.recs "$LB -l w --cms-load noauto" $(T lib wmain)
ocase w3 $PR/lib/w3.module.recs "$LB -l w" $(T lib wmain)
ocase w4 $PR/lib/w4.module.recs "$LB -l w --cms-load nolibe" $(T lib wmain)
ocase w5 $PR/lib/w5.module.recs "" $(T lib wmain)
ocase w6 $PR/lib/w6.module.recs "$LB -l w" $(T lib wmain ww)
ocase w7 $PR/lib/w7.module.recs "$LB -l w" $(T lib wmain wstrong)
ocase w8 $PR/lib/w8.module.recs "$LB -l v" $(T lib qmain)
ocase w9 $PR/lib/w9.module.recs "" $(T lib wmain wstrong ww)
ocase wa $PR/lib/wa.module.recs "" $(T lib ww wmain)
ocase wb $PR/lib/wb.module.recs "$LB -l w" $(T lib wstrong wmain)
ocase wc $PR/lib/wc.module.recs "$LB -l w" $(T lib wmain wstrong)
ocase f1 $PR/lib/f1.module.recs "$LB -l w --cms-load type" $(T lib qmain)
ocase f2 $PR/lib/f2.module.recs "$LB -l w --cms-load norep" $(T lib qmain)
ocase f3 $PR/lib/f3.module.recs "$LB -l w --cms-load noinv" $(T lib qmain)
ocase f4 $PR/lib/f4.module.recs "$LB -l w --cms-load nomap" $(T lib qmain)
ocase f5 $PR/lib/f5.module.recs "$LB -l w" $(T lib qmain)
ocase f6 $PR/lib/f6.module.recs "$LB -l w --cms-load noauto,nolibe,type,norep,noinv,nomap" $(T lib qmain)
# GENMOD options and the transient area (LOAD ORIGIN TRANS: X'E000')
ocase g0 $PR/genmod-opts/g0.module.recs "" $AD
ocase g3 $PR/genmod-opts/g3.module.recs "--genmod nomap" $AD
ocase g4 $PR/genmod-opts/g4.module.recs "--genmod str" $AD
ocase g5 $PR/genmod-opts/g5.module.recs "--genmod nostr" $AD
ocase g6 $PR/genmod-opts/g6.module.recs "--genmod system" $AD
ocase g7 $PR/genmod-opts/g7.module.recs "--genmod all" $AD
ocase g8 $PR/genmod-opts/g8.module.recs "--genmod dos" $AD
ocase g9 $PR/genmod-opts/g9.module.recs "--genmod os" $AD
ocase n1 $PR/genmod-flags/n1.module.recs "--genmod nomap,system" $AD
ocase n2 $PR/genmod-flags/n2.module.recs "--genmod all,dos,str" $AD
ocase n3 $PR/genmod-flags/n3.module.recs "--genmod system,dos,all,nomap,nostr" $AD
ocase l1 $PR/genmod-flags/l1.module.recs "--cms-load nomap" $AD
RC="$TMP/rc12.rc12.text"
TR="--load-address trans"
ocase t2 $PR/genmod-trans/t2.module.recs "$TR" $RC
ocase t3 $PR/genmod-trans/t3.module.recs "$TR --genmod system,str" $RC
ocase t4 $PR/genmod-flags/t4.module.recs "$TR --genmod nomap" $RC
ocase t5 $PR/genmod-flags/t5.module.recs "$TR --genmod all" $RC
ocase t9 $PR/genmod-flags/t9.module.recs "$TR --genmod system,str,nomap" $RC
ocase t11 $PR/genmod-trans/t11.module.recs "$TR" $(T trans tr1)
RECFM=F
ocase t1 $PR/genmod-trans/t1.module.recs "$TR --genmod system" $RC
ocase t6 $PR/genmod-flags/t6.module.recs "$TR --genmod system,all" $RC
ocase t7 $PR/genmod-flags/t7.module.recs "$TR --genmod system,nomap" $RC
ocase t8 $PR/genmod-flags/t8.module.recs "$TR --genmod system,dos" $RC
ocase t10 $PR/genmod-trans/t10.module.recs "$TR --genmod system" $(T trans tr1)
RECFM=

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
expect_msg() {   # expect_msg "what" "text" cmd... : the command's output must contain text
    local what="$1" text="$2"; shift 2
    "$@" >"$TMP/out" 2>&1
    if grep -qF -- "$text" "$TMP/out"; then echo "ok   $what"
    else echo "FAIL $what: no '$text'"; sed 's/^/     /' "$TMP/out"; fails=$((fails + 1)); fi
}
expect_msg "help: OUT has no default under --cms-module" "-o is required" "$LD" --help
expect_msg "--cms-module without -o"       "ld370: --cms-module needs -o OUT" "$LD" --cms-module "$R"
expect_msg "--load-address text names FFFFF8" "from 20000 to FFFFF8, or trans, not '10000'" \
    "$LD" --cms-module --load-address 10000 -o "$TMP/x" "$R"
expect "--load-address FFFFF8 is accepted" 0 "$LD" --cms-module --load-address FFFFF8 -o "$TMP/x" "$R"
expect "--load-address FFFFFF is refused"  2 "$LD" --cms-module --load-address FFFFFF -o "$TMP/x" "$R"
expect_msg "--name without -vmarc"         "ld370: --name applies to --cms-module only with -vmarc" \
    "$LD" --cms-module --name FOO -o "$TMP/x" "$R"
expect_msg "--pack without -vmarc"         "ld370: --pack applies to --cms-module only with -vmarc" \
    "$LD" --cms-module --pack -o "$TMP/x" "$R"
expect_msg "--map text is unchanged"       "ld370: --map is a load-module option and does not apply to --cms-module" \
    "$LD" --cms-module --map - -o "$TMP/x" "$R"
expect "unresolved external is an error"   1 "$LD" --cms-module -o "$TMP/x" "$A"
expect "--allow-unresolved links"          0 "$LD" --cms-module --allow-unresolved -o "$TMP/u" "$A"
printf 'T1       CSECT\n         BR    14\nCOMX     COM\n         DS    CL8\n         END\n' > "$TMP/cm.s"
"$AS" -o "$TMP/cm.text" "$TMP/cm.s" || fails=$((fails + 1))
expect "a common area is linked"           0 "$LD" --cms-module -o "$TMP/cm.bin" "$TMP/cm.text"
expect "an image over X'2000' bytes is refused in the transient area" 1 \
    "$LD" --cms-module --load-address trans -o "$TMP/cm-tr.bin" "$TMP/trans.tr2.text"
[ ! -e "$TMP/cm-tr.bin" ] && echo "ok   a refused link writes no module" \
    || { echo "FAIL a refused link left a file"; fails=$((fails + 1)); }
expect "--genmod: an unknown option"       2 "$LD" --cms-module --genmod foo -o "$TMP/x" "$R"
expect "--genmod: FROM/TO are not written" 2 "$LD" --cms-module --genmod from -o "$TMP/x" "$R"
expect "--cms-load: an unknown option"     2 "$LD" --cms-module --cms-load foo -o "$TMP/x" "$R"
expect "--genmod needs --cms-module"       2 "$LD" --genmod map -o "$TMP/x" "$R"
expect "--cms-load needs --cms-module"     2 "$LD" --cms-load nomap -o "$TMP/x" "$R"
expect "a duplicate CSECT is a warning, rc 0" 0 "$LD" --cms-module -o "$TMP/x" "$TMP/dup.dm.text" "$TMP/dup.d1.text" "$TMP/dup.d2.text"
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

# ---- -vmarc: the MODULE as a VMARC archive (STORE), against the guest's own VMARC PACK ----
# fixtures/vmarc/NAME.vmarc are the archives the guest's VMARC PACK (STORE) wrote and
# DISK DUMP punched; NAME.recs / .log are the records that went in and the console log.
VA="$FIX/vmarc"
VM="python3 ld370/tests/cms/vmarc.py"
vm_ok() {   # vm_ok "what" cmd... : the command exits 0
    local what="$1"; shift
    if "$@" >"$TMP/out" 2>&1; then echo "ok   $what"
    else echo "FAIL $what"; sed 's/^/     /' "$TMP/out"; fails=$((fails + 1)); fi
}

# the reader and the model writer on every STORE archive of the guest; the dump (the cards
# as punched) turns into the archive by the reader's own un-carding, byte for byte
vm_ok "vmarc.py selftest" $VM selftest
vm_ok "reader: f1rec (1 F record, exactly 80 bytes of data)"      $VM check "$VA/f1rec.vmarc"
vm_ok "model writer = guest: f1rec"      $VM model "$VA/f1rec.vmarc" "$VA/f1rec.recs"
vm_ok "model writer = guest: f3rec"      $VM model "$VA/f3rec.vmarc" "$VA/f3rec.recs"
vm_ok "model writer = guest: f21rec"     $VM model "$VA/f21rec.vmarc" "$VA/f21rec.recs"
vm_ok "model writer = guest: f200rec"    $VM model "$VA/f200rec.vmarc" "$VA/f200rec.recs"
vm_ok "model writer = guest: v3rec"      $VM model "$VA/v3rec.vmarc" "$VA/v3rec.recs"
vm_ok "model writer = guest: v2rec"      $VM model "$VA/v2rec.vmarc" "$VA/v2rec.recs"
vm_ok "model writer = guest: v38rec (card boundary: 80 bytes)"  $VM model "$VA/v38rec.vmarc" "$VA/v38rec.recs"
vm_ok "model writer = guest: v39rec (card boundary: 81 bytes)"  $VM model "$VA/v39rec.vmarc" "$VA/v39rec.recs"
vm_ok "model writer = guest: rc12 module"   $VM model "$VA/rc12.vmarc" "$FIX/rc12/oracle/rc12.module.recs"
vm_ok "model writer = guest: admain module" $VM model "$VA/admain.vmarc" "$FIX/adcon/oracle/admain.module.recs"
vm_ok "model writer = guest: big module"    $VM model "$VA/big.vmarc" "$FIX/probes/genmod-big/big.module.recs"
vm_ok "model writer = guest: huge module"   $VM model "$VA/huge.vmarc" "$FIX/probes/genmod-big/huge.module.recs"
vm_ok "model writer = guest: two members (f1rec, v3rec)" $VM model "$VA/two.vmarc" "$VA/f1rec.recs" "$VA/v3rec.recs"
for n in f1rec f3rec f21rec f200rec v3rec v2rec v38rec v39rec rc12 admain big huge two; do
    $VM fromdump "$VA/$n.dump" -o "$TMP/$n.fromdump" && cmp -s "$TMP/$n.fromdump" "$VA/$n.vmarc" \
        && echo "ok   punch capture -> archive: $n" \
        || { echo "FAIL punch capture -> archive: $n"; fails=$((fails + 1)); }
done

# the deck that sends an archive to the guest (DISK LOAD as the F 80 file FN VMARC) reads back
# to the same archive
for n in f1rec v39rec rc12 huge two; do
    $VM todeck "$VA/$n.vmarc" "$n" -o "$TMP/$n.deck" && $VM fromdump "$TMP/$n.deck" -o "$TMP/$n.back" \
        && cmp -s "$TMP/$n.back" "$VA/$n.vmarc" \
        && echo "ok   archive -> DISK LOAD deck -> archive: $n" \
        || { echo "FAIL archive -> deck -> archive: $n"; fails=$((fails + 1)); }
done

# ld370 -vmarc against the guest, byte for byte.  The guest stamped each member with the
# time of its file; LDDATE/LDTIME give ld370 the same clock.
vmarc_case() {   # vmarc_case NAME OBJS...
    local n="$1" objs; shift
    objs="$*"
    # shellcheck disable=SC2086
    env $($VM ldenv "$VA/$n.vmarc") "$LD" --cms-module -vmarc -o "$TMP/$n.vm" $objs \
        || { echo "FAIL ld370 -vmarc failed: $n"; fails=$((fails + 1)); return; }
    if cmp -s "$TMP/$n.vm.vmarc" "$VA/$n.vmarc"; then
        echo "ok   ld370 -vmarc = the guest's VMARC PACK: $n ($(wc -c < "$TMP/$n.vm.vmarc") bytes)"
    else
        echo "FAIL ld370 -vmarc differs from the guest archive: $n"; cmp "$TMP/$n.vm.vmarc" "$VA/$n.vmarc" | head -3
        fails=$((fails + 1))
    fi
    # the MODULE beside it is the one --cms-module writes without -vmarc, and the archive
    # member carries exactly its records
    # shellcheck disable=SC2086
    "$LD" --cms-module -o "$TMP/$n.plain" $objs || fails=$((fails + 1))
    cmp -s "$TMP/$n.vm" "$TMP/$n.plain" && echo "ok   -vmarc leaves the MODULE unchanged: $n" \
        || { echo "FAIL -vmarc changed the MODULE: $n"; fails=$((fails + 1)); }
    $VM recs "$TMP/$n.vm.vmarc" | grep -v '^#' > "$TMP/$n.arcrecs"
    $DD recs --bin "$TMP/$n.vm" --fileid X MODULE A1 | grep -v '^#' | sed 's/^$/-/' > "$TMP/$n.modrecs"
    cmp -s "$TMP/$n.arcrecs" "$TMP/$n.modrecs" && echo "ok   archive records = MODULE records: $n" \
        || { echo "FAIL archive records differ from the MODULE records: $n"; fails=$((fails + 1)); }
}
vmarc_case rc12   "$R"
vmarc_case admain "$A" "$B"
vmarc_case big    "$TMP/big.big.text"
vmarc_case huge   "$TMP/huge.huge.text"

# the date comes from LDDATE/LDTIME, and the name from -o (--name overrides it)
LDDATE=99365 LDTIME=235959 "$LD" --cms-module -vmarc -o "$TMP/dt.bin" "$R" || fails=$((fails + 1))
$VM list "$TMP/dt.bin.vmarc" | grep -q '^DT       MODULE   A1  V    80 .*99/12/31 23:59:59$' \
    && echo "ok   the member is DT MODULE A1, stamped LDDATE=99365 LDTIME=235959" \
    || { echo "FAIL member name or date: $($VM list "$TMP/dt.bin.vmarc")"; fails=$((fails + 1)); }
# day 366 of a common year is accepted and written as 12/31 (the clamp in ddd_to_md, as for -xmit)
LDDATE=26366 LDTIME=120000 "$LD" --cms-module -vmarc -o "$TMP/d366" "$R" || fails=$((fails + 1))
$VM list "$TMP/d366.vmarc" | grep -q ' 26/12/31 12:00:00$' \
    && echo "ok   LDDATE=26366 (day 366, common year) is written as 26/12/31" \
    || { echo "FAIL LDDATE=26366: $($VM list "$TMP/d366.vmarc")"; fails=$((fails + 1)); }
# a member date with non-zero seconds (the guest's own archives all carry 00): the archive the
# guest unpacked without complaint (fixtures/vmarc/roundtrip-seconds.log) is what ld370 writes
LDDATE=26336 LDTIME=090523 "$LD" --cms-module -vmarc -o "$TMP/ldsec.lm" "$R" || fails=$((fails + 1))
cmp -s "$TMP/ldsec.lm.vmarc" "$VA/seconds-23.vmarc" \
    && echo "ok   LDTIME=090523: the archive is the one the guest unpacked (seconds 23)" \
    || { echo "FAIL the seconds-23 archive differs from the guest-checked one"; fails=$((fails + 1)); }
$VM list "$VA/seconds-23.vmarc" | grep -q '26/12/02 09:05:23$' \
    && echo "ok   ... and the reader shows the seconds" \
    || { echo "FAIL seconds in the member date"; fails=$((fails + 1)); }
"$LD" --cms-module -vmarc --name hello_1 -o "$TMP/dt2.bin" "$R" || fails=$((fails + 1))
$VM list "$TMP/dt2.bin.vmarc" | grep -q '^HELLO_1  MODULE   A1 ' \
    && echo "ok   --name HELLO_1 (folded to upper case)" \
    || { echo "FAIL --name: $($VM list "$TMP/dt2.bin.vmarc")"; fails=$((fails + 1)); }
"$LD" --cms-module -vmarc -o "$TMP/n.1.2" "$R" || fails=$((fails + 1))
$VM list "$TMP/n.1.2.vmarc" | grep -q '^N        MODULE' \
    && echo "ok   -o n.1.2: the name is the part before the first period (N)" \
    || { echo "FAIL name from -o n.1.2: $($VM list "$TMP/n.1.2.vmarc")"; fails=$((fails + 1)); }
# -vmarc with --genmod nomap (a V module without the table record): the member holds the
# records of the guest's NOMAP module (genmod-opts/g3), not the plain module's
"$LD" --cms-module --allow-unresolved --genmod nomap -vmarc -o "$TMP/vnm.bin" $AD || fails=$((fails + 1))
$VM recs "$TMP/vnm.bin.vmarc" | grep -v '^#' > "$TMP/vnm.got"
grep -v '^# ' "$FIX/$PR/genmod-opts/g3.module.recs" | sed 's/0001f4[0-9a-f][0-9a-f]/00000000/g' > "$TMP/vnm.want"
cmp -s "$TMP/vnm.want" "$TMP/vnm.got" \
    && echo "ok   --genmod nomap -vmarc: the member is the guest's NOMAP module (no table record)" \
    || { echo "FAIL --genmod nomap -vmarc"; diff "$TMP/vnm.want" "$TMP/vnm.got" | cut -c1-200 | head -6; fails=$((fails + 1)); }

# refusals
expect "-vmarc needs --cms-module"                   2 "$LD" -vmarc -o "$TMP/vx" "$R"
expect "--name needs -vmarc under --cms-module"      2 "$LD" --cms-module --name FOO -o "$TMP/vx" "$R"
expect "--dsn is refused with -vmarc"                2 "$LD" --cms-module -vmarc --dsn A.B -o "$TMP/vx" "$R"
expect "-vmarc with -xmit is refused"                2 "$LD" --cms-module -vmarc -xmit -o "$TMP/vx" "$R"
expect "-vmarc with the headerless F form is refused" 2 "$LD" --cms-module --load-address trans --genmod system -vmarc -o "$TMP/vx" "$R"
[ ! -e "$TMP/vx" ] && [ ! -e "$TMP/vx.vmarc" ] && echo "ok   ... and writes no output" \
    || { echo "FAIL the refused F form left output"; fails=$((fails + 1)); }
for nm in 1.2 "A B" A.B ABCDEFGHI 'A#B' 'A@B' 'A*' 'A(B' ''; do
    expect "invalid CMS file name '$nm'"             2 "$LD" --cms-module -vmarc --name "$nm" -o "$TMP/vx" "$R"
done
expect "empty file name from -o .hidden"             2 "$LD" --cms-module -vmarc -o "$TMP/.hidden" "$R"
for nm in 1ABC A-B A+B A:B A_B 'A$B' ABCDEFGH; do
    expect "valid CMS file name '$nm'"               0 "$LD" --cms-module -vmarc --name "$nm" -o "$TMP/vx" "$R"
done
# an invalid LDDATE/LDTIME is found before any output file is opened: rc 2 and nothing written
for bad in "LDDATE=abc" "LDDATE=26000" "LDTIME=2500" "LDTIME=126099"; do
    rm -f "$TMP/baddt" "$TMP/baddt.vmarc"
    expect "$bad with -vmarc is refused"             2 env "$bad" "$LD" --cms-module -vmarc -o "$TMP/baddt" "$R"
    if [ ! -e "$TMP/baddt" ] && [ ! -e "$TMP/baddt.vmarc" ]; then echo "ok   ... and neither the MODULE nor the archive is left behind"
    else echo "FAIL $bad: files left behind: $(ls "$TMP"/baddt* | tr '\n' ' ')"; fails=$((fails + 1)); fi
done
mkdir -p "$TMP/isdir.vmarc"
expect "an unwritable archive path fails"            1 "$LD" --cms-module -vmarc -o "$TMP/isdir" "$R"
[ ! -e "$TMP/isdir" ] && echo "ok   ... and the MODULE is not written either" \
    || { echo "FAIL the MODULE was written although the archive could not be"; fails=$((fails + 1)); }

# ---- --cms-module --pack -vmarc: FN.FT=FILE members, against the guest's VMARC PACK ----
# A TEXT member is F 80 (the file is the cards); a MODULE member is the record stream
# --cms-module writes. fixtures/vmarc/pktext, pkmix: the guest packed RC12 TEXT (and then
# RC12 MODULE with APPEND); see pack.log. roundtrip-pack.log: the guest unpacked ld370's pack.
pack_case() {   # pack_case NAME GUESTARCHIVE FN.FT=FILE...
    local n="$1" ref="$2"; shift 2
    # shellcheck disable=SC2046
    env $($VM ldenv "$ref") "$LD" --cms-module --pack -vmarc -o "$TMP/$n" "$@" \
        || { echo "FAIL ld370 --pack failed: $n"; fails=$((fails + 1)); return; }
    if cmp -s "$TMP/$n.vmarc" "$ref"; then echo "ok   ld370 --pack = the guest's VMARC PACK: $n ($(wc -c < "$ref") bytes)"
    else echo "FAIL ld370 --pack differs from the guest archive: $n"; cmp "$TMP/$n.vmarc" "$ref" | head -3; fails=$((fails + 1)); fi
    [ ! -e "$TMP/$n" ] && echo "ok   ... only OUT.vmarc is written, no MODULE: $n" \
        || { echo "FAIL --pack wrote $TMP/$n"; fails=$((fails + 1)); }
    vm_ok "reader on the writer's output: $n" $VM check "$TMP/$n.vmarc"
}
RT="$FIX/rc12/rc12.text"
"$LD" --cms-module -o "$TMP/rc12.pk.module" "$RT" || fails=$((fails + 1))
pack_case pktext "$VA/pktext.vmarc" RC12.TEXT="$RT"
pack_case pkmix  "$VA/pkmix.vmarc"  RC12.TEXT="$RT" RC12.MODULE="$TMP/rc12.pk.module"
pack_case pkrc12 "$VA/rc12.vmarc"   rc12.module="$TMP/rc12.pk.module"
pack_case pkadm  "$VA/admain.vmarc" ADMAIN.MODULE="$TMP/admain.plain"
pack_case pkbig  "$VA/big.vmarc"    BIG.MODULE="$TMP/big.plain"
pack_case pkhuge "$VA/huge.vmarc"   HUGE.MODULE="$TMP/huge.plain"

# the guest's archives through the reader; the writer's pkmix through the reader again
vm_ok "reader: guest pktext"  $VM check "$VA/pktext.vmarc"
vm_ok "reader: guest pkmix"   $VM check "$VA/pkmix.vmarc"
vm_ok "model writer = guest: pktext (RC12 TEXT, F 80)" $VM model "$VA/pktext.vmarc" "$VA/pktext.recs"
$VM list "$VA/pkmix.vmarc" > "$TMP/pkmix.list"
$VM list "$TMP/pkmix.vmarc" | cmp -s - "$TMP/pkmix.list" \
    && echo "ok   reader: the writer's pkmix lists as the guest's" \
    || { echo "FAIL reader: pkmix lists differently"; fails=$((fails + 1)); }
grep -q '^RC12     TEXT     A1  F    80  3 records  240 bytes ' "$TMP/pkmix.list" \
    && grep -q '^RC12     MODULE   A1  V    80  3 records  148 bytes ' "$TMP/pkmix.list" \
    && echo "ok   pkmix: RC12 TEXT (F 80, 3 records) then RC12 MODULE (V, 3 records)" \
    || { echo "FAIL pkmix members: $(cat "$TMP/pkmix.list")"; fails=$((fails + 1)); }
$VM recs "$TMP/pkmix.vmarc" | grep -v '^#' > "$TMP/pkmix.arcrecs"
$VM recs "$VA/pkmix.vmarc" | grep -v '^#' | cmp -s - "$TMP/pkmix.arcrecs" \
    && echo "ok   reader: the records of the writer's pkmix are the guest's" \
    || { echo "FAIL records of pkmix differ"; fails=$((fails + 1)); }
for n in pktext pkmix; do
    $VM fromdump "$VA/$n.dump" -o "$TMP/$n.fromdump" && cmp -s "$TMP/$n.fromdump" "$VA/$n.vmarc" \
        && echo "ok   punch capture -> archive: $n" \
        || { echo "FAIL punch capture -> archive: $n"; fails=$((fails + 1)); }
done
# the archive the guest unpacked (roundtrip-pack.log) is the one ld370 writes
cmp -s "$TMP/pkmix.vmarc" "$VA/pkmix.vmarc" && grep -q '^Ready(00012);' "$VA/roundtrip-pack.log" \
    && grep -q '^RC12     TEXT     A1. Bytes in=     320, bytes out=     240' "$VA/roundtrip-pack.log" \
    && echo "ok   round trip log: the guest unpacked this archive, the MODULE and the TEXT ran (RC 12)" \
    || { echo "FAIL round trip log"; fails=$((fails + 1)); }

# two MODULEs from ld370 against the model writer (no guest archive of this pair)
LDDATE=26336 LDTIME=100800 "$LD" --cms-module --pack -vmarc -o "$TMP/pk2m" RC12.MODULE="$TMP/rc12.pk.module" ADMAIN.MODULE="$TMP/admain.plain" \
    || fails=$((fails + 1))
vm_ok "model writer = ld370 --pack: two MODULEs" $VM model "$TMP/pk2m.vmarc" "$FIX/rc12/oracle/rc12.module.recs" "$FIX/adcon/oracle/admain.module.recs"

# a MODULE of two records (header and image, no loader table: --genmod nomap) is packed, record by record
python3 -c "import sys; sys.stdout.buffer.write((b'\\0\\x50' + b'A' * 80) * 2)" > "$TMP/pk.two.module"
LDDATE=26336 LDTIME=100800 "$LD" --cms-module --pack -vmarc -o "$TMP/pk2r" X.MODULE="$TMP/pk.two.module" || fails=$((fails + 1))
$VM list "$TMP/pk2r.vmarc" | grep -q '^X        MODULE   A1  V    80  2 records  160 bytes ' && $VM check "$TMP/pk2r.vmarc" >/dev/null \
    && echo "ok   a MODULE of two records (header and image) is packed" \
    || { echo "FAIL two-record MODULE: $($VM list "$TMP/pk2r.vmarc")"; fails=$((fails + 1)); }

# a MODULE member whose name is not the one of its file, a lower-case id, the order of the operands
LDDATE=26336 LDTIME=100800 "$LD" --cms-module --pack -vmarc -o "$TMP/pkord" rc12.Module="$TMP/rc12.pk.module" rc12.text="$RT" || fails=$((fails + 1))
$VM list "$TMP/pkord.vmarc" | sed -n '1p' | grep -q '^RC12     MODULE' && $VM list "$TMP/pkord.vmarc" | sed -n '2p' | grep -q '^RC12     TEXT' \
    && echo "ok   operands are kept in order; id folded to upper case" \
    || { echo "FAIL operand order: $($VM list "$TMP/pkord.vmarc")"; fails=$((fails + 1)); }

# without -vmarc nothing about --cms-module changes: --pack is still refused (existing test above)
# refusals: rc 2 (rc 1 for a file that cannot be read or written), and no archive is left behind
packfail() {   # packfail "what" RC cmd... ; OUT must not exist afterwards
    local what="$1" want="$2"; shift 2
    rm -f "$TMP/pkf.vmarc" "$TMP/pkf"
    expect "$what" "$want" "$@"
    [ ! -e "$TMP/pkf.vmarc" ] && [ ! -e "$TMP/pkf" ] || { echo "FAIL $what: left a file behind"; fails=$((fails + 1)); }
}
PK="$LD --cms-module --pack -vmarc -o $TMP/pkf"
head -c 100 "$RT" > "$TMP/pk.short.text"
: > "$TMP/pk.empty"
head -c 100 "$TMP/rc12.pk.module" > "$TMP/pk.cut.module"
printf '\000\000\000\000' > "$TMP/pk.emptyrec.module"
python3 -c "import sys; sys.stdout.buffer.write(b'\\0\\x50' + b'A' * 80)" > "$TMP/pk.one.module"
python3 -c "import sys; sys.stdout.buffer.write((b'\\0\\x28' + b'A' * 40) * 3)" > "$TMP/pk.first40.module"
packfail "--pack without members"                 2 $PK
packfail "a MODULE of one record"                 2 $PK RC12.MODULE="$TMP/pk.one.module"
packfail "a MODULE whose first record is not 80 bytes" 2 $PK RC12.MODULE="$TMP/pk.first40.module"
packfail "member without ="                       2 $PK RC12.TEXT
packfail "member with an empty file name"         2 $PK RC12.TEXT=
packfail "member without a file type"             2 $PK RC12="$RT"
packfail "file type EXEC"                         2 $PK RC12.EXEC="$RT"
packfail "file name of 9 characters"              2 $PK ABCDEFGHI.TEXT="$RT"
packfail "file name with #"                       2 $PK 'A#B.TEXT'="$RT"
packfail "FN.FT named twice"                      2 $PK RC12.TEXT="$RT" rc12.Text="$RT"
packfail "TEXT of 100 bytes"                      2 $PK RC12.TEXT="$TMP/pk.short.text"
packfail "empty TEXT"                             2 $PK RC12.TEXT="$TMP/pk.empty"
packfail "a TEXT deck given as MODULE"            2 $PK RC12.MODULE="$RT"
packfail "a MODULE cut short"                     2 $PK RC12.MODULE="$TMP/pk.cut.module"
packfail "a MODULE with an empty record"          2 $PK RC12.MODULE="$TMP/pk.emptyrec.module"
packfail "a bad second member leaves no archive"  2 $PK RC12.TEXT="$RT" X.TEXT="$TMP/pk.short.text"
packfail "a missing file"                         1 $PK RC12.TEXT="$RT" X.TEXT="$TMP/pk.nosuchfile"
packfail "an invalid LDDATE"                      2 env LDDATE=26000 $PK RC12.TEXT="$RT"
packfail "an invalid LDTIME"                      2 env LDTIME=250000 $PK RC12.TEXT="$RT"
packfail "--name does not apply to --pack"        2 $PK --name FOO RC12.TEXT="$RT"
packfail "--entry does not apply to --pack"       2 $PK --entry FOO RC12.TEXT="$RT"
packfail "--load-address does not apply to --pack" 2 $PK --load-address 30000 RC12.TEXT="$RT"
packfail "--allow-unresolved does not apply to --pack" 2 $PK --allow-unresolved RC12.TEXT="$RT"
packfail "--genmod does not apply to --pack"      2 $PK --genmod nomap RC12.TEXT="$RT"
packfail "--cms-load does not apply to --pack"    2 $PK --cms-load noauto RC12.TEXT="$RT"
packfail "--pack under --cms-module needs -vmarc" 2 "$LD" --cms-module --pack -o "$TMP/pkf" RC12.TEXT="$RT"
packfail "--pack -vmarc needs --cms-module"       2 "$LD" --pack -vmarc -o "$TMP/pkf" RC12.TEXT="$RT"
expect "an unwritable archive path fails (pack)"  1 "$LD" --cms-module --pack -vmarc -o "$TMP/nodir/x" RC12.TEXT="$RT"
mkdir -p "$TMP/pkdir.vmarc"
expect "an archive path that is a directory fails (pack)" 1 "$LD" --cms-module --pack -vmarc -o "$TMP/pkdir" RC12.TEXT="$RT"

# the reader refuses what it cannot read, naming the member and the byte; the guest's own
# LZW and S2 archives (byte 9 = X'00') are the fixtures
for f in same-lzw same-s2; do
    expect "reader refuses $f (method byte)" 1 $VM check "$VA/$f.vmarc"
    grep -q 'member 1 at byte 0: method byte (byte 9) is X.00., not X.01. (STORE)' "$TMP/out" \
        && echo "ok   ... message names member 1 and byte 9" \
        || { echo "FAIL message: $(cat "$TMP/out")"; fails=$((fails + 1)); }
done
expect "reader refuses a non-STORE second member" 1 $VM check "$VA/mixed.vmarc"
grep -q 'member 2 at byte 160: method byte (byte 9)' "$TMP/out" \
    && echo "ok   ... message names member 2 at byte 160" \
    || { echo "FAIL message: $(cat "$TMP/out")"; fails=$((fails + 1)); }
head -c 100 "$VA/f1rec.vmarc" > "$TMP/short.vmarc"
expect "reader refuses a truncated archive"       1 $VM check "$TMP/short.vmarc"

# an empty record: the guest's VMARC does not make a usable archive of it (RC=6, fixtures/vmarc/
# emptyrec.log), so the model writer refuses it
printf '# fileid EMPTYREC DATA A1\n# recfm V\n# lrecl 4\n41424344\n-\n41\n' > "$TMP/empty.recs"
expect "the model writer refuses an empty record" 1 $VM build "$TMP/empty.recs" -o "$TMP/empty.vmarc"
grep -q 'empty' "$TMP/out" && echo "ok   ... and says so" || { echo "FAIL message: $(cat "$TMP/out")"; fails=$((fails + 1)); }

# a TXTLIB as a library (internals/cms-module-format.md, "TXTLIB layout"): only for --cms-module,
# only a whole, regular one, and named so that it is taken for a library
T="$TMP/GCCLIB.txtlib"
rm -f "$TMP/x"   # an earlier case (duplicate CSECT, rc 0) wrote it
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
