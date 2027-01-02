#!/bin/sh
# #1064: the generated code must not depend on how the host's qsort() orders
# entries that compare equal.  That order differs between C libraries, so a
# cc1 built on glibc and the static musl build gave different code.
#
# Each case is compiled twice with a preloaded qsort() (qsort-ties.c), once
# keeping equal entries as they came and once turned around.  The two -S
# outputs must be the same.  Preloading needs Linux and a dynamically linked
# cc1; elsewhere the script says so and skips.
cd "$(dirname "$0")" || exit 2
ROOT=../..
CC1=${CC1:-$ROOT/build/gcc/cc1}
HOSTCC=${HOSTCC:-cc}
if [ ! -x "$CC1" ]; then
    echo "cc1 not found at $CC1 -- run 'make compiler' first (or set CC1=)" >&2
    exit 2
fi
if [ "$(uname -s)" != Linux ]; then
    echo "qsort-ties: SKIP (preloading a qsort() needs Linux)"
    exit 0
fi
if ! command -v ldd >/dev/null 2>&1; then
    echo "qsort-ties: FAIL (no ldd to tell whether $CC1 is dynamically linked)"
    exit 1
fi
if ! ldd "$CC1" >/dev/null 2>&1; then
    echo "qsort-ties: SKIP ($CC1 is statically linked, nothing can be preloaded)"
    exit 0
fi
WORK=$(mktemp -d "${TMPDIR:-/tmp}/cc370ties.XXXXXX") || exit 2
trap 'rm -rf "$WORK"' 0
fail=0

$HOSTCC -shared -fPIC -O2 -Wall -Wextra -Werror -o "$WORK/ties.so" qsort-ties.c ||
    { echo "qsort-ties: FAIL (cannot build the preload library)"; exit 1; }

# The library itself: two equal keys must come out in either order.  Without
# this the cases below could pass because nothing was turned around.
cat > "$WORK/self.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
struct e { int key; char tag; };
static int cmp(const void *a, const void *b)
{ return ((const struct e *)a)->key - ((const struct e *)b)->key; }
int main(void)
{
    struct e e[] = { {2, 'a'}, {1, 'b'}, {2, 'c'} };
    qsort(e, 3, sizeof *e, cmp);
    printf("%c%c%c\n", e[0].tag, e[1].tag, e[2].tag);
    return 0;
}
EOF
$HOSTCC -o "$WORK/self" "$WORK/self.c" ||
    { echo "qsort-ties: FAIL (cannot build the self check)"; exit 1; }
fwd=$(QSORT_TIES=forward LD_PRELOAD="$WORK/ties.so" "$WORK/self")
rev=$(QSORT_TIES=reverse LD_PRELOAD="$WORK/ties.so" "$WORK/self")
if [ "$fwd $rev" = "bac bca" ]; then
    echo "qsort-ties-preload: OK"
else
    echo "qsort-ties-preload: FAIL (forward '$fwd', reverse '$rev', want 'bac', 'bca')"
    exit 1
fi

# check NAME: compile $WORK/NAME.c both ways and compare.
check () {
    for opt in -O1 -Os; do
        ok=1
        for order in forward reverse; do
            rm -f "$WORK/calls"
            if ! QSORT_TIES=$order QSORT_TIES_LOG="$WORK/calls" \
                 LD_PRELOAD="$WORK/ties.so" "$CC1" -quiet -std=gnu99 $opt \
                 "$WORK/$1.c" -o "$WORK/$order.s" >"$WORK/diag" 2>&1 \
               || [ ! -s "$WORK/$order.s" ]; then
                echo "$1 $opt: FAIL (compile, $order)"; cat "$WORK/diag"; ok=0
            elif [ ! -s "$WORK/calls" ]; then
                echo "$1 $opt: FAIL (cc1 never called the preloaded qsort())"; ok=0
            fi
        done
        if [ $ok = 0 ]; then
            fail=1
        elif cmp -s "$WORK/forward.s" "$WORK/reverse.s"; then
            echo "$1 $opt: OK"
        else
            echo "$1 $opt: FAIL (code depends on the order of equal entries)"
            diff "$WORK/forward.s" "$WORK/reverse.s"
            fail=1
        fi
        rm -f "$WORK/forward.s" "$WORK/reverse.s"
    done
}

# The operands of a sum (simplify_plus_minus, simplify-rtx.c): two terms of
# equal rank.
cat > "$WORK/ties-plus.c" <<'EOF'
struct idx { int pad[4]; int n; };
int f(char *base, struct idx *a, struct idx *b)
{
    return *(int *)(base + a->n * 4 + b->n * 4);
}
EOF
check ties-plus

# A switch done by bit tests (emit_case_bit_tests, stmt.c): two targets with
# the same number of cases.
cat > "$WORK/ties-switch.c" <<'EOF'
extern void a(void), b(void);
void f(int x)
{
    switch (x) {
    case 1: case 7: case 13: a(); break;
    case 3: case 9: case 15: b(); break;
    }
}
EOF
check ties-switch

exit $fail
