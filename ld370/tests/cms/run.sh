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
gcc $CF -o "$LD" ld370/src/ld370.c $COMMON || exit 2

fails=0

# run_case NAME FILEID ORACLE.recs SRC.s...   (the first source's CSECT is the entry)
run_case() {
    name=$1; fn=$2; oracle=$3; shift 3
    objs=""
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

# hello needs GCCLIB objects (no fixtures yet): fixtures/hello/README.md
[ -f "$FIX/hello/oracle/hello.module.recs" ] || echo "=== hello: skipped (no oracle fixture yet)"

# --- the writer's own rules (internals/cms-module-format.md, "Writer rules") ---
expect() {   # expect "what" RC cmd... : the command must exit with RC
    what=$1; want=$2; shift 2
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

echo
[ "$fails" -eq 0 ] && echo "cms-module: all passed" || echo "cms-module: $fails FAILED"
[ "$fails" -eq 0 ]
