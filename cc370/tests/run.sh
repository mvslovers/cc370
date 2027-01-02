#!/bin/sh
# cc370 host-side codegen regression tests.
#
# Uses the driver-private cc1 built by `make compiler` (build/gcc/cc1); override
# with CC1=/path/to/cc1.  Each case compiles a small C snippet to i370 HLASM and
# checks a property of the emitted assembler (no MVS required).
cd "$(dirname "$0")" || exit 2
ROOT=../..
CC1=${CC1:-$ROOT/build/gcc/cc1}
if [ ! -x "$CC1" ]; then
    echo "cc1 not found at $CC1 -- run 'make compiler' first (or set CC1=)" >&2
    exit 2
fi
WORK=$(mktemp -d "${TMPDIR:-/tmp}/cc370test.XXXXXX") || exit 2
trap 'rm -rf "$WORK"' 0
fail=0

# Compile $2 (a C file) with the extra flags in $3; capture diagnostics to
# $WORK/diag.  Returns the compiler exit status.
compile () { $CC1 -quiet -std=c89 $3 "$2" -o "$WORK/$1.s" >"$WORK/diag" 2>&1; }

# --- issue #17: external symbols collide silently when identifiers share a ---
# long prefix.  MVS/370 externals are limited to 8 characters; distinct C
# identifiers that truncate to the same name used to link to one another with
# no diagnostic.  cc370 must now warn.  An explicit __asm__ name (the issue's
# workaround) is emitted verbatim and must NOT warn.

# (1) two functions whose names truncate to the same 8-char symbol -> warn.
cat > "$WORK/fn.c" <<'EOF'
void codec_stream_encode(int x);
void codec_stream_decode(int x);
void codec_stream_encode(int x) { codec_stream_decode(x); }
void codec_stream_decode(int x) { codec_stream_encode(x); }
EOF
compile fn "$WORK/fn.c"
if grep -q "collides with" "$WORK/diag" && grep -q "CODEC@ST" "$WORK/diag"; then
    echo "collide-fn: OK (warned, both map to CODEC@ST)"
else
    echo "collide-fn: FAIL (no collision warning for codec_stream_encode/decode)"; fail=1
fi

# (2) two common (uninitialized) globals colliding -> warn (the other ESD path).
cat > "$WORK/cm.c" <<'EOF'
int codec_stream_state;
int codec_stream_stats;
EOF
compile cm "$WORK/cm.c"
if grep -q "collides with" "$WORK/diag"; then
    echo "collide-common: OK (warned)"
else
    echo "collide-common: FAIL (no warning for two colliding common globals)"; fail=1
fi

# (3) distinct 8-char prefixes must NOT warn (no false positive).
cat > "$WORK/ok.c" <<'EOF'
void codec_stream_encode(int x);
void codec_block_decode(int x);
void codec_stream_encode(int x) { codec_block_decode(x); }
void codec_block_decode(int x) { codec_stream_encode(x); }
EOF
compile ok "$WORK/ok.c"
if grep -q "collides with" "$WORK/diag"; then
    echo "distinct: FAIL (false positive on CODEC@ST vs CODEC@BL)"; fail=1
else
    echo "distinct: OK (no false positive)"
fi

# (3b) #808: a definition and a mere reference in the same unit collide too.
cat > "$WORK/ref.c" <<'EOF'
void codec_stream_decode(int x);
void codec_stream_encode(int x) { codec_stream_decode(x); }
EOF
compile ref "$WORK/ref.c"
if grep -q "collides with" "$WORK/diag" && grep -q "CODEC@ST" "$WORK/diag"; then
    echo "collide-ref: OK (definition vs reference warned)"
else
    echo "collide-ref: FAIL (no warning for a defined name colliding with a referenced one)"; fail=1
fi

# (3c) two references only, no definition -> warned as well.
cat > "$WORK/ref2.c" <<'EOF'
void codec_stream_decode(int x);
void codec_stream_encode(int x);
void f(void) { codec_stream_decode(1); codec_stream_encode(2); }
EOF
compile ref2 "$WORK/ref2.c"
if grep -q "collides with" "$WORK/diag"; then
    echo "collide-ref2: OK (two references warned)"
else
    echo "collide-ref2: FAIL (no warning for two colliding references)"; fail=1
fi

# (3d) #809: -mcsect writes the CSECT card ahead of COPY PDPTOP and resumes it
# after, so PDPTOP's absolute EQUs open no empty private code (IFOX00 does the
# same for them, MVSTK5-REF JOB00353).  Without -mcsect: unchanged.
cat > "$WORK/mc.c" <<'EOF'
int addup(int a, int b) { return a + b; }
EOF
$CC1 -quiet -mcsect=sumup "$WORK/mc.c" -o "$WORK/mc.s" 2>/dev/null
if [ "$(head -3 "$WORK/mc.s" | awk '{print $1 $2}' | tr '\n' ' ')" = "SUMUPCSECT COPYPDPTOP SUMUPCSECT " ]; then
    echo "mcsect-order: OK (CSECT, COPY PDPTOP, CSECT)"
else
    echo "mcsect-order: FAIL ($(head -3 "$WORK/mc.s" | tr '\n' '|'))"; fail=1
fi
$CC1 -quiet "$WORK/mc.c" -o "$WORK/nmc.s" 2>/dev/null
if [ "$(head -2 "$WORK/nmc.s" | awk '{print $1 $2}' | tr '\n' ' ')" = "COPYPDPTOP CSECT " ]; then
    echo "mcsect-none: OK (no -mcsect: COPY PDPTOP, blank CSECT)"
else
    echo "mcsect-none: FAIL ($(head -2 "$WORK/nmc.s" | tr '\n' '|'))"; fail=1
fi

# (3e) #832: trigraphs under every dialect -- "x??!y" is x|y with and without -std.
cat > "$WORK/tg.c" <<'EOF'
const char *s = "x??!y";
EOF
for std in "" -std=gnu89 -std=gnu99; do
    $CC1 -quiet $std "$WORK/tg.c" -o "$WORK/tg.s" 2>/dev/null
    if grep -q "C'x|y'" "$WORK/tg.s"; then echo "trigraph${std:+ $std}: OK (??! is |)"
    else echo "trigraph${std:+ $std}: FAIL ($(grep -o "C'x[^']*'" "$WORK/tg.s"))"; fail=1; fi
done
# (3f) #830: #pragma map / linkage say they do nothing; #834: -mpickax is gone.
cat > "$WORK/pm.c" <<'EOF'
int longfunctionname(void) { return 1; }
#pragma map(longfunctionname, "LFN")
#pragma linkage(longfunctionname, OS)
EOF
$CC1 -quiet "$WORK/pm.c" -o "$WORK/pm.s" 2>"$WORK/pm.err"
if grep -q '#pragma map is not implemented' "$WORK/pm.err" && grep -q '#pragma linkage has no effect' "$WORK/pm.err"; then
    echo "pragma-map: OK (map and linkage warn)"
else echo "pragma-map: FAIL ($(head -2 "$WORK/pm.err"))"; fail=1; fi
if $CC1 -quiet -mpickax "$WORK/pm.c" -o "$WORK/pk.s" 2>/dev/null; then
    echo "mpickax: FAIL (still accepted)"; fail=1
else echo "mpickax: OK (refused)"; fi

# (3g) weak references: one WXTRN at the end of the assembly (IFOX00 makes it
# a WX after the V-cons too, JOB00354), ESD type WX; an unreferenced weak
# declaration emits nothing; a weak definition stays an ordinary one, says so,
# and is EXPORTED (1.3.0 left it unexported, found by the Book session).
cat > "$WORK/wk.c" <<'EOF'
extern void __premain(void) __attribute__((weak));
extern int unused_weak __attribute__((weak));
void defd(void) __attribute__((weak));
void defd(void) { }
int f(void) { if (__premain) __premain(); return 0; }
EOF
$CC1 -quiet -O1 "$WORK/wk.c" -o "$WORK/wk.s" 2>"$WORK/wk.err"
wx=$(grep -n 'WXTRN @@PREMAI' "$WORK/wk.s" | cut -d: -f1 | head -1)
vc=$(grep -n '=V(@@PREMAI)' "$WORK/wk.s" | cut -d: -f1 | head -1)
if [ -n "$wx" ] && [ -n "$vc" ] && [ "$wx" -gt "$vc" ] && [ "$(grep -c 'WXTRN' "$WORK/wk.s")" = 1 ]; then
    echo "weak-ref: OK (one WXTRN, at the end)"
else echo "weak-ref: FAIL (WXTRN line $wx, V-con line $vc, $(grep -c WXTRN "$WORK/wk.s") WXTRN)"; fail=1; fi
grep -q 'weak definition of .defd. is an ordinary definition' "$WORK/wk.err" \
    && echo "weak-def: OK (warned, ordinary definition)" || { echo "weak-def: FAIL ($(head -2 "$WORK/wk.err"))"; fail=1; }
$CC1 -quiet -O1 -Wno-weak-definition "$WORK/wk.c" -o "$WORK/wk2.s" 2>"$WORK/wk2.err"
[ ! -s "$WORK/wk2.err" ] && echo "weak-def-off: OK (-Wno-weak-definition silences it)" || { echo "weak-def-off: FAIL ($(head -1 "$WORK/wk2.err"))"; fail=1; }
if $ROOT/as370/as370 -I $ROOT/macros/mvs -o "$WORK/wk.o" "$WORK/wk.s" >/dev/null 2>&1 \
   && $ROOT/file370/file370 --csects "$WORK/wk.o" | grep -q '@@PREMAI  WX' \
   && ! $ROOT/file370/file370 --csects "$WORK/wk.o" | grep -q 'UNUSED'; then
    echo "weak-esd: OK (@@PREMAI is WX; the unreferenced one is absent)"
else echo "weak-esd: FAIL ($($ROOT/file370/file370 --csects "$WORK/wk.o" | grep ESD | tr '\n' '|'))"; fail=1; fi
# the weak definition defd is exported (an LD), as an ordinary definition is
$ROOT/file370/file370 --csects "$WORK/wk.o" | grep -q 'DEFD      LD' \
    && echo "weak-def-export: OK (DEFD is an LD)" || { echo "weak-def-export: FAIL (DEFD not exported)"; fail=1; }
# used before its definition in the same unit: no WXTRN for it, no IFO196
cat > "$WORK/wl.c" <<'EOF'
extern int late(void) __attribute__((weak));
int use(void) { return late ? late() : 0; }
int late(void) { return 7; }
int weak_var __attribute__((weak)) = 5;
EOF
$CC1 -quiet -O1 -Wno-weak-definition "$WORK/wl.c" -o "$WORK/wl.s" 2>/dev/null
if $ROOT/as370/as370 -I $ROOT/macros/mvs -o "$WORK/wl.o" "$WORK/wl.s" >/dev/null 2>&1 \
   && ! grep -q 'WXTRN' "$WORK/wl.s" \
   && $ROOT/file370/file370 --csects "$WORK/wl.o" | grep -q 'LATE      LD' \
   && $ROOT/file370/file370 --csects "$WORK/wl.o" | grep -q 'WEAK@VAR  LD'; then
    echo "weak-late-def: OK (used, then defined: rc 0, exported, no WXTRN)"
else echo "weak-late-def: FAIL"; fail=1; fi

# (4) the __asm__ workaround: two 8-char linkage names that differ are distinct
# object-deck symbols -> must NOT warn (no false positive on the workaround).
cat > "$WORK/asm.c" <<'EOF'
extern int cfg_p __asm__("FTPCFGDP");
extern int cfg_f __asm__("FTPCFGDF");
int cfg_p = 1;
int cfg_f = 2;
EOF
compile asm "$WORK/asm.c"
if grep -q "collides with" "$WORK/diag"; then
    echo "asm-name: FAIL (false positive on distinct 8-char __asm__ names)"; fail=1
else
    echo "asm-name: OK (distinct 8-char asm names)"
fi

# (5) __asm__ names LONGER than 8 chars that share their first 8: as370
# truncates the external symbol to 8 silently (diverging from Assembler XF,
# which diagnoses an over-length symbol), so PREFIXAB1 and PREFIXAB2 both
# become PREFIXAB. cc370 models as370 and must warn -- the workaround does not
# save a name that is itself too long.
cat > "$WORK/asmlong.c" <<'EOF'
extern int p __asm__("PREFIXAB1");
extern int f __asm__("PREFIXAB2");
int p = 1;
int f = 2;
EOF
compile asmlong "$WORK/asmlong.c"
if grep -q "collides with" "$WORK/diag" && grep -q "PREFIXAB" "$WORK/diag"; then
    echo "asm-long: OK (warned, both truncate to PREFIXAB)"
else
    echo "asm-long: FAIL (>8-char asm names truncating to PREFIXAB not caught)"; fail=1
fi

# (6) -Werror must promote the collision to a hard error (nonzero exit).
compile fnw "$WORK/fn.c" -Werror
if [ $? -ne 0 ]; then
    echo "werror: OK (collision is an error under -Werror)"
else
    echo "werror: FAIL (collision did not fail the build under -Werror)"; fail=1
fi

# --- issue #40: a 64-bit load through a dying pointer used to clobber its ---
# own base register: `L 2,0(2)` / `L 3,4+0(2)` -- the second load indexes off
# the loaded VALUE, a wild address on a 24-bit machine (S0C4 on MVS).  The
# fix loads the word the address still needs last.

# Scanner for the broken pair: `L d,disp(b)` with d==b immediately followed
# by `L d+1,4+disp(b)`.  (A lone self-clobbering L is ordinary pointer
# chasing and correct; only the pair is the defect.)
scan_pair () {
    awk '
    /^\* Function .* code/ { fn=$3 }
    { if (match($0, /^ +L +[0-9]+,[0-9]+\([0-9]+\)$/)) {
        split($0,a,/[ ,()]+/); d1=a[3];p1=a[4];b1=a[5]; prev=1; next }
      if (prev && match($0, /^ +L +[0-9]+,4\+[0-9]+\([0-9]+\)$/)) {
        split($0,c,/[ ,()+]+/); d2=c[3];p2=c[5];b2=c[6]
        if (d1==b1 && d2==d1+1 && b2==b1 && p2==p1) print fn }
      prev=0 }' "$1"
}

# (1) positive control: the scanner must flag a canned bad sequence --
# otherwise "no hits" below would also be the output of a broken scanner.
cat > "$WORK/canned.s" <<'EOF'
* Function bad code
         L     2,0(11)
         L     2,0(2)
         L     3,4+0(2)
EOF
if [ -n "$(scan_pair "$WORK/canned.s")" ]; then
    echo "pair-scanner: OK (flags the known-bad sequence)"
else
    echo "pair-scanner: FAIL (scanner does not detect the defect pattern)"; fail=1
fi

# (2) the issue's reproducer plus the correct-by-contrast variants: none may
# contain the broken pair.
cat > "$WORK/di.c" <<'EOF'
struct s { char pad[16]; unsigned long long v; int tail; };
unsigned f(const unsigned long long *p) { return (unsigned)(*p >> 32); }
unsigned a_dead(const struct s *p) { return (unsigned)(p->v >> 32); }
unsigned b_live(const struct s *p) { return (unsigned)(p->v >> 32)
                                          + (unsigned)p->tail; }
unsigned e_low (const struct s *p) { return (unsigned)p->v; }
int      d_cmp (const struct s *p, unsigned long long t) { return p->v < t; }
EOF
compile di "$WORK/di.c" "-std=gnu99 -O1"
bad=$(scan_pair "$WORK/di.s")
if [ -z "$bad" ]; then
    echo "di-load: OK (no self-clobbering load pair)"
else
    echo "di-load: FAIL (base-clobbering pair in: $bad)"; fail=1
fi

# (3) the fix path must actually have fired: when the pair overlaps the base,
# the low word is loaded first -- `L x,4+disp(b)` immediately followed by
# `L b,disp(b)`.  Guards against the allocator merely happening to avoid the
# overlap (which would leave the emit path untested).
rev=$(awk '
    { if (match($0, /^ +L +[0-9]+,4\+[0-9]+\([0-9]+\)$/)) {
        split($0,a,/[ ,()+]+/); d1=a[3];p1=a[5];b1=a[6]; prev=1; next }
      if (prev && match($0, /^ +L +[0-9]+,[0-9]+\([0-9]+\)$/)) {
        split($0,c,/[ ,()]+/); d2=c[3];p2=c[4];b2=c[5]
        if (d2==b1 && b2==b1 && p2==p1) print "rev" }
      prev=0 }' "$WORK/di.s")
if [ -n "$rev" ]; then
    echo "di-reversed: OK (overlapping pair loads the low word first)"
else
    echo "di-reversed: FAIL (no reversed pair found -- fix path never fired)"; fail=1
fi

# --- issue #468: a 64-bit shift left was emitted as SLDA, the ARITHMETIC ---
# double shift, which keeps bit 0 of the even register and shifts only the
# 63-bit magnitude -- so (unsigned long long)0xFFFFFFFF << 32 came back as
# 7FFFFFFF00000000.  A C left shift is logical on the bit pattern: SLDL.

# (1) the issue's three functions plus a variable shift count: no SLDA, and
# one SLDL each -- the count guards against the shift being lowered to
# something else entirely, which would also have no SLDA.
cat > "$WORK/shl.c" <<'EOF'
unsigned long long shl32u(unsigned long h) { return (unsigned long long)h << 32; }
long long          shl32s(long h)          { return (long long)h << 32; }
unsigned long long join(unsigned long h, unsigned long l) { return ((unsigned long long)h << 32) | l; }
unsigned long long shlv(unsigned long long x, int n) { return x << n; }
EOF
compile shl "$WORK/shl.c" "-std=gnu99 -O1"
slda=$(grep -c '^ *SLDA ' "$WORK/shl.s")
sldl=$(grep -c '^ *SLDL ' "$WORK/shl.s")
if [ "$slda" = 0 ] && [ "$sldl" -ge 4 ]; then
    echo "di-shl: OK (no SLDA, $sldl SLDL)"
else
    echo "di-shl: FAIL ($slda SLDA, $sldl SLDL; want 0 and >= 4)"; fail=1
fi

# (2) control: a signed 64-bit shift RIGHT is arithmetic and must stay SRDA.
cat > "$WORK/sra.c" <<'EOF'
long long sra3(long long x) { return x >> 3; }
EOF
compile sra "$WORK/sra.c" "-std=gnu99 -O1"
if grep -q '^ *SRDA ' "$WORK/sra.s"; then
    echo "di-sra: OK (signed shift right is still SRDA)"
else
    echo "di-sra: FAIL (no SRDA for a signed 64-bit shift right)"; fail=1
fi

# --- issue #470: a libcall's name is the libgcc name cut to 8 characters, ---
# and four pairs cut to the same one: __fixunssfdi/__fixunsdfdi -> @@FIXUNS,
# __floatdisf/__floatdidf -> @@FLOATD, __popcountsi2/__popcountdi2 ->
# @@POPCOU, __paritysi2/__paritydi2 -> @@PARITY.  One library member cannot
# serve two signatures.  Each call must now name its own helper.

# (1) each function below calls exactly one helper, and each a different one.
cat > "$WORK/lf.c" <<'EOF'
unsigned long long fxunsf(float f)  { return (unsigned long long)f; }
unsigned long long fxundf(double d) { return (unsigned long long)d; }
float              fltdsf(long long x) { return (float)x; }
double             fltddf(long long x) { return (double)x; }
int popcsi(unsigned x)           { return __builtin_popcount(x); }
int popcdi(unsigned long long x) { return __builtin_popcountll(x); }
int partsi(unsigned x)           { return __builtin_parity(x); }
int partdi(unsigned long long x) { return __builtin_parityll(x); }
EOF
compile lf "$WORK/lf.c" "-std=gnu99 -O1"
got=$(awk '/^\* X-func/{f=$3} /V\(@@/{match($0,/V\([^)]*\)/); print f "=" substr($0,RSTART+2,RLENGTH-3)}' "$WORK/lf.s" | tr '\n' ' ')
want="fxunsf=@@FXUNSF fxundf=@@FXUNDF fltdsf=@@FLTDSF fltddf=@@FLTDDF popcsi=@@POPCSI popcdi=@@POPCDI partsi=@@PARTSI partdi=@@PARTDI "
if [ "$got" = "$want" ]; then
    echo "libcall-names: OK (eight helpers, eight names)"
else
    echo "libcall-names: FAIL"; echo "   got:  $got"; echo "   want: $want"; fail=1
fi

# (2) control: the helpers whose names did not collide keep them -- libc370
# defines the first six, so moving one would break every consumer's link.
cat > "$WORK/lk.c" <<'EOF'
long long          mul(long long a, long long b) { return a * b; }
long long          dv(long long a, long long b)  { return a / b; }
long long          md(long long a, long long b)  { return a % b; }
unsigned long long ud(unsigned long long a, unsigned long long b) { return a / b; }
unsigned long long um(unsigned long long a, unsigned long long b) { return a % b; }
long long          ng(long long a) { return -a; }
long long          fxdf(double d) { return (long long)d; }
long long          fxsf(float f)  { return (long long)f; }
EOF
compile lk "$WORK/lk.c" "-std=gnu99 -O1"
got=$(grep -o 'V(@@[A-Z0-9@]*)' "$WORK/lk.s" | tr '\n' ' ')
want="V(@@MULDI3) V(@@DIVDI3) V(@@MODDI3) V(@@UDIVDI) V(@@UMODDI) V(@@NEGDI2) V(@@FIXDFD) V(@@FIXSFD) "
if [ "$got" = "$want" ]; then
    echo "libcall-keep: OK (the non-colliding names are unchanged)"
else
    echo "libcall-keep: FAIL"; echo "   got:  $got"; echo "   want: $want"; fail=1
fi

# --- issue #484: a wide character constant must carry the same EBCDIC value ---
# as a narrow one and as the element of a wide string literal.  The string
# element is emitted byte by byte through MAP_OUTCHAR, so the constant is
# mapped the same way, and a numeric escape is pre-imaged on the wide path as
# it is on the narrow one, so that it stays the literal value in both.
# Printable bytes leave as C'..' and become EBCDIC in the assembler: C'a' is
# X'81'.
cat > "$WORK/wc.c" <<'EOF'
int wa = L'a';
int na = 'a';
int wn = L'\n';
int nn = '\n';
int wx = L'\x81';
int nx = '\x81';
int wy = L'\x141';
const int sa[] = L"a";
const int sn[] = L"\n";
const int sx[] = L"\x81";
const int sy[] = L"\x141";
EOF
compile wc "$WORK/wc.c"
# One line per symbol: its DC operands, up to the terminating element.
got=$(awk '/ EQU /{if (s) print s; s=$1 ":"; next}
           /^[[:space:]]+DC[[:space:]]/{s=s " " $2}
           END{print s}' "$WORK/wc.s" | sed "s/ X'0' X'0' X'0' X'0'\$//")
want="WA: F'129'
NA: F'129'
WN: F'21'
NN: F'21'
WX: F'129'
NX: F'129'
WY: F'321'
SA: X'0' X'0' X'0' C'a'
SN: X'0' X'0' X'0' X'15'
SX: X'0' X'0' X'0' C'a'
SY: X'0' X'0' X'1' X'41'"
if [ "$got" = "$want" ]; then
    echo "wide-charconst: OK (L'x' == 'x' == L\"x\"[0], escapes literal)"
else
    echo "wide-charconst: FAIL"; echo "   got:"; echo "$got" | sed 's/^/      /'
    echo "   want:"; echo "$want" | sed 's/^/      /'; fail=1
fi

# --- issue #477: builtin folds must use the target (EBCDIC) value ---
# A string literal stays in the host charset until output, so a fold that
# turns a string byte into a value (putchar/fputc of a one-character string)
# or into an ordering (strcmp/strncmp/memcmp of two literals) must map it
# first.  One line per function: every operand that carries the folded value.
# The comparisons are chosen so that ASCII and EBCDIC disagree in both
# directions: 'a' < 'B' in EBCDIC (X'81' < X'C2'), '1' > 'a' (X'F1' > X'81').
cat > "$WORK/bf.c" <<'EOF'
typedef struct FILE FILE;
int printf(const char *, ...);
int fprintf(FILE *, const char *, ...);
int fputs(const char *, FILE *);
int strcmp(const char *, const char *);
int strncmp(const char *, const char *, __SIZE_TYPE__);
int memcmp(const void *, const void *, __SIZE_TYPE__);
void pa(void)        { printf("A"); }
void pn(void)        { printf("\n"); }
void px(void)        { printf("\x81"); }
void fa(FILE *f)     { fputs("A", f); }
void fp(FILE *f)     { fprintf(f, "A"); }
int  c1(void)        { return strcmp("a", "B"); }
int  c2(void)        { return strcmp("1", "a"); }
int  c3(void)        { return strncmp("a", "B", 1); }
int  c4(void)        { return memcmp("a", "B", 1); }
int  c5(void)        { return strcmp("ab", "ab"); }
int  c6(void)        { return strncmp("ab", "ac", 1); }
EOF
compile bf "$WORK/bf.c" "-O1"
got=$(awk '/^\* X-func/{if (f) print s; f=$3; s=f ":"; next}
           /=F.-?[0-9]+.|LA +15,|SLR +15,15|L +15,=V\(/{sub(/^[ \t]+/, ""); gsub(/[ \t]+/, " "); s=s " [" $0 "]"}
           END{print s}' "$WORK/bf.s")
want="pa: [MVC 88(4,13),=F'193'] [L 15,=V(PUTCHAR)]
pn: [MVC 88(4,13),=F'21'] [L 15,=V(PUTCHAR)]
px: [MVC 88(4,13),=F'129'] [L 15,=V(PUTCHAR)]
fa: [MVC 88(4,13),=F'193'] [L 15,=V(FPUTC)]
fp: [MVC 88(4,13),=F'193'] [L 15,=V(FPUTC)]
c1: [L 15,=F'-1']
c2: [LA 15,1(0,0)]
c3: [L 15,=F'-1']
c4: [L 15,=F'-1']
c5: [SLR 15,15]
c6: [SLR 15,15]"
if [ "$got" = "$want" ]; then
    echo "builtin-fold-ebcdic: OK (putchar/fputc get EBCDIC, literal compares in EBCDIC order)"
else
    echo "builtin-fold-ebcdic: FAIL"; echo "   got:"; echo "$got" | sed 's/^/      /'
    echo "   want:"; echo "$want" | sed 's/^/      /'; fail=1
fi

# --- issue #487: a string byte read as a value must be the EBCDIC byte ---
# At -O1 a read of a known string byte folds to a constant (expr.c), and a
# designator into a string-initialised array splits the string into numbers
# (c-typeck.c).  Both took the host byte; the program reads the mapped one.
# char is unsigned on i370, so "a"[0] is 129.  "\x81" and "\xFF" check that
# the escape pre-image maps back to the literal value.
cat > "$WORK/sb.c" <<'EOF'
static const char tbl[] = "ABC";
const char gtbl[] = "ABC";
int s_idx(void)  { return "a"[0]; }
int s_ind(void)  { return *"a"; }
int s_ind1(void) { return *("ab" + 1); }
int s_stbl(void) { return tbl[0]; }
int s_gtbl(void) { return gtbl[2]; }
int s_nl(void)   { return "\n"[0]; }
int s_esc(void)  { return "\x81"[0]; }
int s_ff(void)   { return "\xFF"[0]; }
struct ds { char s[6]; } dsg = { .s = "abcd", .s[1] = (char)0xF0 };
EOF
compile sb "$WORK/sb.c" "-std=gnu99 -O1"
got=$(awk '/^\* X-func/{f=$3} /^[ \t]+LA +15,[0-9]+\(0,0\)/{print f ": " $2}
           /^DSG /{d=1; s="dsg:"; next} d && /^[ \t]+DC /{s=s " " $2} d && /^[ \t]+DS /{print s; d=0}' "$WORK/sb.s")
want="s_idx: 15,129(0,0)
s_ind: 15,129(0,0)
s_ind1: 15,130(0,0)
s_stbl: 15,193(0,0)
s_gtbl: 15,195(0,0)
s_nl: 15,21(0,0)
s_esc: 15,129(0,0)
s_ff: 15,255(0,0)
dsg: X'81' X'F0' X'83' X'84' X'00'"
if [ "$got" = "$want" ]; then
    echo "string-byte-fold: OK (folded string bytes and split initialisers are EBCDIC)"
else
    echo "string-byte-fold: FAIL"; echo "   got:"; echo "$got" | sed 's/^/      /'
    echo "   want:"; echo "$want" | sed 's/^/      /'; fail=1
fi

# --- issue #916: strstr/strpbrk with a one-character needle fold to strchr ---
# The fold passes the needle's byte as strchr's character argument, so it
# is a string byte read as a value (#487) and must be the EBCDIC byte:
# "}" is X'D0' (208), not the ASCII 125 -- which is X'7D', a quote in CP037.
# The strchr line is the control: a character constant was always right.
cat > "$WORK/ss.c" <<'EOF'
char *strstr(const char *, const char *);
char *strpbrk(const char *, const char *);
char *strchr(const char *, int);
char *t_ss(char *s)  { return strstr(s, "}"); }
char *t_sa(char *s)  { return strstr(s, "a"); }
char *t_snl(char *s) { return strstr(s, "\n"); }
char *t_pb(char *s)  { return strpbrk(s, "}"); }
char *t_pff(char *s) { return strpbrk(s, "\xFF"); }
char *t_ch(char *s)  { return strchr(s, '}'); }
EOF
compile ss "$WORK/ss.c" "-std=gnu99 -O1"
got=$(awk '/^\* X-func/{if (f) print s; f=$3; s=f ":"; next}
           /=F.-?[0-9]+.|L +15,=V\(/{sub(/^[ \t]+/, ""); gsub(/[ \t]+/, " "); s=s " [" $0 "]"}
           END{print s}' "$WORK/ss.s")
want="t_ss: [MVC 92(4,13),=F'208'] [L 15,=V(STRCHR)]
t_sa: [MVC 92(4,13),=F'129'] [L 15,=V(STRCHR)]
t_snl: [MVC 92(4,13),=F'21'] [L 15,=V(STRCHR)]
t_pb: [MVC 92(4,13),=F'208'] [L 15,=V(STRCHR)]
t_pff: [MVC 92(4,13),=F'255'] [L 15,=V(STRCHR)]
t_ch: [MVC 92(4,13),=F'208'] [L 15,=V(STRCHR)]"
if [ "$got" = "$want" ]; then
    echo "strstr-strpbrk-fold: OK (a one-character needle reaches strchr as EBCDIC)"
else
    echo "strstr-strpbrk-fold: FAIL"; echo "   got:"; echo "$got" | sed 's/^/      /'
    echo "   want:"; echo "$want" | sed 's/^/      /'; fail=1
fi

# --- issue #485 (1): a wide character above 0xFF keeps its code point ---
# Output maps every byte of a wide element, so a character above 0xFF that
# comes from source text or a UCN must be pre-imaged, as a numeric escape
# is (#484): L"Ł"[0] and L'Ł' are 0x141, not 0x1C1.  Up to 0xFF
# the byte mapping is wanted: U+00E4 is Latin-1 'a-umlaut', CP037 X'43'.
printf '%s\n' \
  'const int su[] = L"Ł";' \
  'const int s8[] = L"'"$(printf '\305\201')"'";' \
  'const int sl[] = L"'"$(printf '\303\244')"'";' \
  "int cu = L'\\u0141';" \
  "int c8 = L'$(printf '\305\201')';" \
  "int cl = L'$(printf '\303\244')';" > "$WORK/wh.c"
compile wh "$WORK/wh.c" "-std=gnu99"
got=$(awk '/ EQU /{if (s) print s; s=$1 ":"; next}
           /^[[:space:]]+DC[[:space:]]/{s=s " " $2}
           END{print s}' "$WORK/wh.s" | sed "s/ X'0' X'0' X'0' X'0'\$//")
want="SU: X'0' X'0' X'1' X'41'
S8: X'0' X'0' X'1' X'41'
SL: X'0' X'0' X'0' X'43'
CU: F'321'
C8: F'321'
CL: F'67'"
if [ "$got" = "$want" ]; then
    echo "wide-high: OK (U+0141 stays 0x141 from UCN and UTF-8, U+00E4 is CP037 X'43')"
else
    echo "wide-high: FAIL"; echo "   got:"; echo "$got" | sed 's/^/      /'
    echo "   want:"; echo "$want" | sed 's/^/      /'; fail=1
fi

# --- issue #485 (2): #if sees the same character value as the code ---
# cpp evaluates a character constant in #if itself; it must get the EBCDIC
# value lex_charconst gives the code, or '#if 'A' == 65' picks the ASCII
# branch on an EBCDIC target.
cat > "$WORK/pi.c" <<'EOF'
#if 'A' == 193
int ok_a;
#endif
#if 'A' == 65
int bad_a;
#endif
#if '\n' == 0x15
int ok_nl;
#endif
#if '\x81' == 0x81
int ok_esc;
#endif
#if L'a' == 129
int ok_wide;
#endif
#if 'ab' == ((129 << 8) | 130)
int ok_multi;
#endif
EOF
compile pi "$WORK/pi.c"
got=$(grep -o '^\* X-var [a-z_]*' "$WORK/pi.s" | sed 's/^\* X-var //' | tr '\n' ' ')
want="ok_a ok_nl ok_esc ok_wide ok_multi "
if [ "$got" = "$want" ]; then
    echo "if-charset: OK (#if evaluates character constants in EBCDIC)"
else
    echo "if-charset: FAIL"; echo "   got:  $got"; echo "   want: $want"; fail=1
fi

# --- issue #467: long long / % * by a constant must stay a libcall ---
# The DR/D and MR/M helper insns used to read as (div:DI ...), (mod:DI ...)
# and (mult:DI ...), so delete_trivially_dead_insns (dead_libcall_p, cse.c)
# replaced the __divdi3/__moddi3/__muldi3 libcall with its REG_EQUAL note --
# a single 32-bit DR or M on the 64-bit value, at -O0 as well as -O1.
# The pre-fix cc1 emits DR, DR and M for the three DI functions.  The SI
# functions are the control: they must keep the inline DR/MR.
cat > "$WORK/dq.c" <<'EOF'
long long d_div(long long a) { return a / 10; }
long long d_mod(long long a) { return a % 10; }
long long d_mul(long long a) { return a * 123456789; }
int s_div(int a) { return a / 10; }
int s_mod(int a) { return a % 10; }
unsigned u_div(unsigned a) { return a / 10; }
int s_mul(int a) { return a * 123456789; }
EOF
compile dq "$WORK/dq.c" "-O1"
got=$(awk '/^\* X-func/{f=$3} /=V\(@@|^[ \t]+(DR|D|MR|M)[ \t]/{print f ": " $1 " " $2}' "$WORK/dq.s")
want="d_div: L 15,=V(@@DIVDI3)
d_mod: L 15,=V(@@MODDI3)
d_mul: L 15,=V(@@MULDI3)
s_div: DR 2,4
s_mod: DR 2,4
u_div: DR 2,4
s_mul: MR 2,4"
if [ "$got" = "$want" ]; then
    echo "di-const: OK (long long / % * by a constant call the helpers, int keeps DR/MR)"
else
    echo "di-const: FAIL"; echo "   got:"; echo "$got" | sed 's/^/      /'
    echo "   want:"; echo "$want" | sed 's/^/      /'; fail=1
fi

# --- issue #511: a UTF-8 source is one byte per CHARACTER in a string -------
# The output pass maps each string byte Latin-1 -> CP037, and a UTF-8 source
# reached it unconverted: "a¬b" was X'62' X'5F' with sizeof 5, '¬' a two-byte
# multi-character constant (25183), and "\u00ac" two bytes as well.  The narrow
# execution set is now ISO-8859-1 and the input set is decided per file.
#   pre-fix cc1: sizeof 5/3, '¬' 25183, #if false, the >U+00FF literal assembles
#   (three junk bytes), a BOM is "stray '\357' in program".
# Controls: the same source in Latin-1 must compile identically (the ecosystem
# has Latin-1 files, and cc370 always read them right); a \x escape is a byte
# value and keeps its two bytes; a character above U+00FF is an error.
python3 - "$WORK" <<'EOF'
import sys
w = sys.argv[1]
src = ('#if \'\u00ac\' == 95\nint ifok = 1;\n#else\nint ifok = 0;\n#endif\n'
       'const char s[] = "a\u00acb";\nint n = sizeof s;\nint c = \'\u00ac\';\n'
       'const char e[] = "\\xC2\\xAC";\nint en = sizeof e;\n')
open(w + '/u8.c', 'w', encoding='utf-8').write(src)
open(w + '/l1.c', 'w', encoding='latin-1').write(src)
open(w + '/ucn.c', 'w').write('const char u[] = "\\u00ac";\nint un = sizeof u;\n')
open(w + '/bom.c', 'w', encoding='utf-8').write('\ufeffint bom = 1;\n')
open(w + '/wide.c', 'w', encoding='utf-8').write('const char w[] = "x\u2014y";\n')
open(w + '/widec.c', 'w', encoding='utf-8').write('int wc = \'\u2014\';\n')
EOF
dcs () { grep -E "^[ \t]+DC[ \t]" "$WORK/$1.s" | tr -s ' \t' ' ' | tr '\n' ';'; }
want=" DC F'1'; DC C'a'; DC X'5F'; DC C'b'; DC X'0'; DC F'4'; DC F'95'; DC C'B'; DC X'AC'; DC X'0'; DC F'3';"
u8fail=0
compile u8 "$WORK/u8.c";   [ "$(dcs u8)" = "$want" ] || { echo "utf8-src: FAIL -- UTF-8 source: $(dcs u8)"; cat "$WORK/diag"; u8fail=1; }
compile l1 "$WORK/l1.c";   [ "$(dcs l1)" = "$want" ] || { echo "utf8-src: FAIL -- Latin-1 control changed: $(dcs l1)"; u8fail=1; }
compile ucn "$WORK/ucn.c" "-std=c99"
[ "$(dcs ucn)" = " DC X'5F'; DC X'0'; DC F'2';" ] || { echo "utf8-src: FAIL -- \\u00ac: $(dcs ucn)"; u8fail=1; }
if ! compile bom "$WORK/bom.c" || grep -q stray "$WORK/diag"; then echo "utf8-src: FAIL -- a byte order mark is not dropped"; cat "$WORK/diag"; u8fail=1; fi
for f in wide widec; do
    if compile $f "$WORK/$f.c" || ! grep -q "U+2014 has no equivalent" "$WORK/diag"; then
        echo "utf8-src: FAIL -- U+2014 in $f.c was not refused"; cat "$WORK/diag"; u8fail=1
    fi
done
if [ $u8fail = 0 ]; then
    echo "utf8-src: OK (UTF-8 and Latin-1 sources give one byte per character; \\x keeps its bytes; above U+00FF is an error)"
else
    fail=1
fi

# --- issue #575: an unconditional B is judged against the page it lands on --
# The jump and indirect_jump patterns chose the short form (B label) when the
# target was on the current page, and only then let mvs_check_page start a new
# one -- so a backward B at the very end of a page was emitted behind the
# DROP/USING of the next page, and as370 (like IFOX00) answered IFO209. The
# conditional branches always asked mvs_check_page first. Seen at -Os in
# rexx370 irx#pars.c; it is a matter of page geometry, not of -Os: the sweep
# below hits the window at -O1. N filler stores push a small loop whose
# back-edge is a plain B across the first page end. Before the fix 6 of these
# variants (N+X = 284, N 279..284) put the B on page 2 with its label on
# page 1; after it, none does, and the same variants take L 14,=A()/BR 14 as
# the first instruction of the new page. Either form there means the sweep
# reached the window; with none, the geometry has moved and the test says so.
pgfail=0; pghit=0; pgn=0
N=260
while [ $N -le 300 ]; do
    X=0
    while [ $X -le 5 ]; do
        { echo 'extern int g(int); extern volatile int v[1000]; extern volatile int w;'
          echo 'void t(void) {'
          i=0; while [ $i -lt $N ]; do echo "  v[$i] = $i;"; i=$((i+1)); done
          echo '  for (;;) {'
          echo '    if (g(1)) { w = 5;'
          j=0; while [ $j -lt $X ]; do echo "      w = $j;"; j=$((j+1)); done
          echo '      continue; }'
          echo '    if (g(0)) return;'
          echo '    w = 7;'
          echo '  }'
          echo '}'; } > "$WORK/pg.c"
        if ! compile pg "$WORK/pg.c" -O1; then echo "page-jump: FAIL -- N=$N X=$X does not compile"; cat "$WORK/diag"; pgfail=1; fi
        pgn=$((pgn + 1))
        # a plain B to a local label must sit on the label's page (pages split at DROP 12)
        bad=$(awk '/DROP[ \t]+12/ { p++ }
                   /^@@L[0-9]+[ \t]+EQU/ { lp[$1] = p }
                   $1 == "B" && $2 ~ /^@@L[0-9]+$/ { n++; bt[n] = $2; bp[n] = p }
                   END { for (i = 1; i <= n; i++) if ((bt[i] in lp) && lp[bt[i]] != bp[i]) print bt[i] }' "$WORK/pg.s")
        if [ -n "$bad" ]; then echo "page-jump: FAIL -- N=$N X=$X: B $bad crosses a page boundary"; pgfail=1; fi
        # the window: an unconditional back-edge is the first instruction of a
        # new page -- B (the defect) or L 14,=A() + BR 14 (the fix); counted on
        # both binaries alike (6 of 246), so it says the sweep still reaches it
        awk '/^@@L[0-9]+[ \t]+EQU/ { seen[$1] = 1 }
             first && $1 == "B" && ($2 in seen) { f = 1 }
             first && $1 == "L" && $2 ~ /^14,=A\(@@L[0-9]+\)$/ { t = $2; sub(/^14,=A\(/, "", t); sub(/\)$/, "", t); if (t in seen) want = 1 }
             want && !first && $1 == "BR" && $2 == "14" { f = 1 }
             { if (!first) want = 0; first = ($0 ~ /^@@PG[0-9]+[ \t]+EQU/) }
             END { exit !f }' "$WORK/pg.s" && pghit=$((pghit + 1))
        X=$((X + 1))
    done
    N=$((N + 1))
done
if [ $pgfail = 0 ] && [ $pghit -gt 0 ]; then
    echo "page-jump: OK ($pgn variants, no B across a page; $pghit put the back-edge first on a new page)"
elif [ $pgfail = 0 ]; then
    echo "page-jump: FAIL -- no variant reached the page end; the sweep no longer tests #575"; fail=1
else
    fail=1
fi
# --- issue #590: unit-at-a-time is off by default at -O2/-Os ----------------
# GCC 3.4 turns it on for optimize >= 2, and on this target the callgraph
# (a) drops a static table whose only use is a global pointer's initializer
#     -- libc370 @@tolow.c became DC A(@V1+2) with no @V1, rc 8 -- and
# (b) writes top-level asm ahead of every function, so a DCB placed after the
#     code that addresses it lands outside that code's USING (IFO209).
# Both assemble at -O1. The default is now off; -funit-at-a-time still wins.
cat > "$WORK/uat.c" <<'EOF'
static short tabR[3] = { -1, 7, 9 };
short *tab = tabR + 1;
void f(void *p) { __asm__("MVC 0(PROTOLEN,%0),PROTODCB" : : "r"(p)); }
__asm__("\n" "PROTODCB DC CL8'X'\n" "PROTOLEN EQU *-PROTODCB");
EOF
uatfail=0
for o in -O2 -Os; do
    if ! compile uat "$WORK/uat.c" "$o"; then echo "unit-at-a-time: FAIL -- $o does not compile"; cat "$WORK/diag"; uatfail=1; continue; fi
    # (a) the table is emitted and tab points into it
    lbl=$(awk '$1 == "DC" && $2 ~ /^A\(@[A-Z0-9]+\+2\)$/ { s = $2; sub(/^A\(/, "", s); sub(/\+2\)$/, "", s); print s }' "$WORK/uat.s")
    if [ -z "$lbl" ] || ! grep -q "^$lbl " "$WORK/uat.s"; then echo "unit-at-a-time: FAIL -- $o: tab's table '$lbl' is not emitted"; uatfail=1; fi
    # (b) the top-level asm stays behind the function
    fl=$(grep -n 'PDPPRLG' "$WORK/uat.s" | head -1 | cut -d: -f1); dl=$(grep -n '^PROTODCB' "$WORK/uat.s" | head -1 | cut -d: -f1)
    if [ -z "$fl" ] || [ -z "$dl" ] || [ "$dl" -lt "$fl" ]; then echo "unit-at-a-time: FAIL -- $o: PROTODCB (line $dl) ahead of the function (line $fl)"; uatfail=1; fi
done
# -funit-at-a-time is still honoured: the asm moves ahead again
if compile uat "$WORK/uat.c" "-Os -funit-at-a-time"; then
    fl=$(grep -n 'PDPPRLG' "$WORK/uat.s" | head -1 | cut -d: -f1); dl=$(grep -n '^PROTODCB' "$WORK/uat.s" | head -1 | cut -d: -f1)
    [ -n "$dl" ] && [ -n "$fl" ] && [ "$dl" -lt "$fl" ] || { echo "unit-at-a-time: FAIL -- an explicit -funit-at-a-time is no longer honoured"; uatfail=1; }
else echo "unit-at-a-time: FAIL -- -Os -funit-at-a-time does not compile"; uatfail=1; fi
if [ $uatfail = 0 ]; then echo "unit-at-a-time: OK (off at -O2/-Os: the table stays, top-level asm stays behind the code; -funit-at-a-time still works)"; else fail=1; fi

# --- issue #592: strict aliasing is off by default at -O2/-Os ---------------
# Under -fstrict-aliasing the store through a float * cannot touch an int,
# so the function returns the constant 1 without reloading *i (LA 15,1).
# MVS code casts between control-block layouts constantly; over the ecosystem
# the rule moved code in 71 files for 0.1 % of size. The default must reload
# (L 15,0(r)); -fstrict-aliasing still gives the constant.
cat > "$WORK/sa.c" <<'EOF'
int f(int *i, float *fl) { *i = 1; *fl = 2.0f; return *i; }
EOF
safail=0
for o in -O2 -Os; do
    compile sa "$WORK/sa.c" "$o" && grep -qE '^ +L +15,0\(' "$WORK/sa.s" ||
        { echo "strict-aliasing: FAIL -- $o assumes no aliasing (no reload of *i)"; safail=1; }
done
compile sa "$WORK/sa.c" "-Os -fstrict-aliasing" && grep -qE '^ +LA +15,1\(' "$WORK/sa.s" ||
    { echo "strict-aliasing: FAIL -- an explicit -fstrict-aliasing is no longer honoured"; safail=1; }
if [ $safail = 0 ]; then echo "strict-aliasing: OK (off at -O2/-Os: *i is reloaded; -fstrict-aliasing still works)"; else fail=1; fi

# --- issue #686: nested functions -- the static chain and the trampoline ----
# Three defects, one feature.  (1) The static chain arrived in R10, which every
# prologue reloads with the page table (`L 10,=A(@@PTn)') before the body
# copies it out: a nested function read its parent's variables through the
# wrong address, silently -- the chain is now R0.  (2) The trampoline label
# was `@@LTRAMP0', nine characters; it is @@LTR0.  (3) Its template was
# copied with BCOPY, which libc370 lacks (TARGET_MEM_FUNCTIONS never reached
# MVS) -- now MEMCPY.  And the template began with BALR 14,0, clobbering the
# caller's return address; it is now based on R15 (5800 F00C ...).
AS370=$ROOT/as370/as370
cat > "$WORK/nd.c" <<'EOF'
volatile int r;
int outer(int x) { int inner(int y) { return x + y; } return inner(1); }
EOF
cat > "$WORK/nt.c" <<'EOF'
volatile int r;
int nested(int x) { int inner(int y) { return x + y; } int (*fp)(int) = inner; return fp(1); }
EOF
ndfail=0
if compile nd "$WORK/nd.c" "-O1 -std=gnu99"; then
    grep -qE '^ +LA +0,' "$WORK/nd.s" || { echo "nested: FAIL -- the caller does not pass the chain in R0"; ndfail=1; }
    awk '/^@@F1 /,/PDPEPIL/' "$WORK/nd.s" | grep -qE '^ +(ST +0,|LR +[0-9]+,0$)' ||
        { echo "nested: FAIL -- the nested function does not read the chain from R0"; ndfail=1; }
else echo "nested: FAIL -- the direct case does not compile"; ndfail=1; fi
if compile nt "$WORK/nt.c" "-O1 -std=gnu99"; then
    grep -q '^@@LTR0 ' "$WORK/nt.s" || { echo "nested: FAIL -- no @@LTR0 trampoline label"; ndfail=1; }
    if grep -q 'LTRAMP\|=V(BCOPY)' "$WORK/nt.s"; then echo "nested: FAIL -- @@LTRAMP0 or BCOPY is back"; ndfail=1; fi
    grep -q '=V(MEMCPY)' "$WORK/nt.s" || { echo "nested: FAIL -- the template is not copied with MEMCPY"; ndfail=1; }
    awk '/^@@LTR0 /{f=1;next} f&&n<2{print;n++}' "$WORK/nt.s" | tr -d ' \n' | grep -q "DCX'5800'DCX'F00C'" ||
        { echo "nested: FAIL -- the template does not start L 0,12(15)"; ndfail=1; }
    if [ -x "$AS370" ]; then "$AS370" "$WORK/nt.s" -o "$WORK/nt.o" >"$WORK/nt.as" 2>&1 ||
        { echo "nested: FAIL -- the trampoline case does not assemble: $(head -2 "$WORK/nt.as")"; ndfail=1; }; fi
else echo "nested: FAIL -- the trampoline case does not compile"; ndfail=1; fi
if [ $ndfail = 0 ]; then echo "nested: OK (chain in R0; trampoline @@LTR0, R15-based, copied with MEMCPY, assembles)"; else fail=1; fi

# --- issue #776: a fullword constant is emitted signed ------------------------
# assemble_real hands a floating constant's words over through GEN_INT, so on a
# 64-bit host a word with bit 31 set reached the backend positive and came out
# as DC F'3558193243' (the low word of 1e32) -- IFOX00 flags that IFO203, rc 4.
# The bits are right either way; every DC F must lie in the signed range.
cat > "$WORK/fw.c" <<'EOF'
const double a = 1e32;
const double b = 1e64;
const double c = -2.5;
unsigned int u = 3558193243u;
EOF
fwfail=0
if compile fw "$WORK/fw.c" "-O1"; then
    big=$(grep -oE "DC +F'-?[0-9]+'" "$WORK/fw.s" | grep -oE -- "-?[0-9]+" |
          awk '$1 > 2147483647 || $1 < -2147483648' | head -1)
    [ -z "$big" ] || { echo "fullword: FAIL -- DC F'$big' is outside the signed range"; fwfail=1; }
    grep -q "DC    F'-736774053'" "$WORK/fw.s" || { echo "fullword: FAIL -- the low word of 1e32 is not F'-736774053'"; fwfail=1; }
    [ "$(grep -c "DC    F'-736774053'" "$WORK/fw.s")" = 2 ] || { echo "fullword: FAIL -- 1e32's low word and the unsigned int differ"; fwfail=1; }
else echo "fullword: FAIL -- does not compile"; fwfail=1; fi
if [ $fwfail = 0 ]; then echo "fullword: OK (a double's words are emitted signed, like an unsigned int)"; else fail=1; fi

# --- issue #813: the eyecatcher in front of @@MAIN is cc370's, with its version -
# GCCMVS's C'GCCMVS!!' became C'CC370' and the version in three binary bytes,
# from VERSION (a pre-release suffix dropped), keeping the 8 bytes and @@MAIN
# at offset 8.
vparts=$(sed 's/-.*//' "$ROOT/VERSION" | tr -d ' \t\r\n' | tr '.' ',')
cat > "$WORK/ey.c" <<'EOF'
int main(void) { return 7; }
EOF
eyfail=0
if compile ey "$WORK/ey.c" "-O1"; then
    grep -q "GCCMVS" "$WORK/ey.s" && { echo "eyecatcher: FAIL -- GCCMVS is back"; eyfail=1; }
    grep -qE "^ +DC +C'CC370',AL1\($vparts\)$" "$WORK/ey.s" || { echo "eyecatcher: FAIL -- no DC C'CC370',AL1($vparts)"; eyfail=1; }
    hx=$(printf '%02X%02X%02X' $(echo "$vparts" | tr ',' ' '))
    if [ -x "$AS370" ]; then
        "$AS370" "$WORK/ey.s" -a -o "$WORK/ey.o" > "$WORK/ey.lst" 2>&1
        grep -qE "^000000 C3C3F3F7F0$hx " "$WORK/ey.lst" || { echo "eyecatcher: FAIL -- not C3C3F3F7F0$hx at offset 0"; eyfail=1; }
    fi
else echo "eyecatcher: FAIL -- does not compile"; eyfail=1; fi
if [ $eyfail = 0 ]; then echo "eyecatcher: OK (C'CC370',AL1($vparts) in front of @@MAIN)"; else fail=1; fi

# --- #885: -mrent arms -Wwritable-data.  A reentrant module is one copy for
# every task that LINKs it; every definition that is not const is shared
# writable state.  const volatile counts as writable; __stklen is exempt
# (the startup reads it through WXTRN @@STKLEN).  The option changes no code.
cat > "$WORK/wd.c" <<'EOF'
int g_init = 5;
int g_bss;
static int s_file;
const int c_ok = 3;
const char *pc = "x";
char *const cp = 0;
const char tab[] = "abc";
const volatile int cv = 1;
int __stklen = 65536;
extern int ext;
int f(void) { static int cnt; static const int k = 2; return ++cnt + k + ext + s_file; }
EOF
$CC1 -quiet -O1 -mrent "$WORK/wd.c" -o "$WORK/wd.s" 2>"$WORK/wd.err"
got=$(sed -n "s/.*'\([^']*\)' is writable data in a reentrant module \[-Wwritable-data\]/\1/p" "$WORK/wd.err" | sort | tr '\n' ' ')
want="cnt cv g_bss g_init pc s_file "
[ "$got" = "$want" ] && echo "writable-data: OK (6 writable, const/extern/__stklen not reported)" \
    || { echo "writable-data: FAIL (got '$got', want '$want')"; fail=1; }
$CC1 -quiet -O1 "$WORK/wd.c" -o "$WORK/wd2.s" 2>"$WORK/wd2.err"
[ ! -s "$WORK/wd2.err" ] && echo "writable-data-norent: OK (silent without -mrent)" \
    || { echo "writable-data-norent: FAIL ($(head -1 "$WORK/wd2.err"))"; fail=1; }
cmp -s "$WORK/wd.s" "$WORK/wd2.s" && echo "writable-data-code: OK (-mrent changes no code)" \
    || { echo "writable-data-code: FAIL (-mrent changed the output)"; fail=1; }
$CC1 -quiet -O1 -mrent -Wno-writable-data "$WORK/wd.c" -o "$WORK/wd3.s" 2>"$WORK/wd3.err"
[ ! -s "$WORK/wd3.err" ] && echo "writable-data-off: OK (-Wno-writable-data silences it)" \
    || { echo "writable-data-off: FAIL ($(head -1 "$WORK/wd3.err"))"; fail=1; }
if $CC1 -quiet -O1 -mrent -Werror "$WORK/wd.c" -o "$WORK/wd4.s" 2>/dev/null; then
    echo "writable-data-werror: FAIL (rc 0 under -Werror)"; fail=1
else echo "writable-data-werror: OK (an error under -Werror)"; fi
$CC1 -quiet -O1 -mrent -mno-rent "$WORK/wd.c" -o "$WORK/wd5.s" 2>"$WORK/wd5.err"
[ ! -s "$WORK/wd5.err" ] && echo "writable-data-mno-rent: OK (-mno-rent after -mrent disarms it)" \
    || { echo "writable-data-mno-rent: FAIL ($(head -1 "$WORK/wd5.err"))"; fail=1; }

$CC1 -quiet -O1 -mrent -fwritable-strings "$WORK/wd.c" -o "$WORK/wd6.s" 2>"$WORK/wd6.err"
grep -q 'fwritable-strings puts writable string literals into a reentrant module' "$WORK/wd6.err" \
    && echo "writable-data-strings: OK (-fwritable-strings under -mrent warned)" \
    || { echo "writable-data-strings: FAIL (no warning)"; fail=1; }

# --- #890: a file-scope compound literal is a deferred static (DECL_COMDAT)
# that wrapup emits only when its assembler name was marked referenced.  The
# back end renamed it to @Vn without moving the assembler name, so a
# reference marked @Vn and the literal was dropped: DC A(@V2), no @V2.
cat > "$WORK/cl.c" <<'EOF'
static int *cl = (int[]){1, 2};
int *gl = (int[]){3, 4};
static const int *ccl = (const int[]){5, 6};
int *get(void) { return cl; }
const int *getc(void) { return ccl; }
EOF
clfail=0
for o in -O0 -O1; do
    $CC1 -quiet $o "$WORK/cl.c" -o "$WORK/cl$o.s" 2>/dev/null
    for v in $(sed -n 's/.*DC    A(\(@V[0-9]*\)).*/\1/p' "$WORK/cl$o.s"); do
        grep -q "^$v  *EQU" "$WORK/cl$o.s" || { echo "compound-literal: FAIL ($o: $v referenced, never defined)"; clfail=1; }
    done
    $ROOT/as370/as370 -I $ROOT/macros/mvs -o "$WORK/cl.o" "$WORK/cl$o.s" >/dev/null 2>&1 \
        || { echo "compound-literal: FAIL ($o: as370 rc $?)"; clfail=1; }
done
[ $clfail = 0 ] && echo "compound-literal: OK (every DC A(@Vn) defined, assembles at -O0 and -O1)" || fail=1
$CC1 -quiet -O1 -mrent "$WORK/cl.c" -o "$WORK/cl2.s" 2>"$WORK/cl2.err"
n=$(grep -c 'a compound literal is writable data' "$WORK/cl2.err")
if [ "$n" = 2 ] && ! grep -q "'__[0-9]" "$WORK/cl2.err"; then
    echo "compound-literal-rent: OK (two writable literals named as such, the const one not reported)"
else echo "compound-literal-rent: FAIL ($n literal warnings: $(tr '\n' '|' < "$WORK/cl2.err"))"; fail=1; fi

# --- issue #951: the CC of an integer add/subtract never replaces a test -----
# A, S, LCR and LPR set CC 3 on fixed-point overflow, and CC 3 says nothing
# about the wrapped result's sign or zero.  At -O1 final dropped the LTR and
# branched on the arithmetic's own CC, so ((a - b) & 0x80000000u) != 0 came
# out 0 for a - b = 0x80000000 (S 2,...  BNL).  Unsigned arithmetic wraps by
# definition, and RTL cannot tell it from signed, so every one of these needs
# its test.  The pre-fix cc1 has no LTR in any of the five.
cat > "$WORK/arcc.c" <<'EOF'
int topbit(unsigned int a, unsigned int b)  { return ((a - b) & 0x80000000u) != 0; }
int addbit(unsigned int a, unsigned int b)  { return ((a + b) & 0x80000000u) != 0; }
int castneg(unsigned int a, unsigned int b) { return (int)(a - b) < 0; }
int ueq(unsigned int a, unsigned int b)     { return a + b == 0; }
int neglt(unsigned int a)                   { return (int)(0u - a) < 0; }
EOF
compile arcc "$WORK/arcc.c" "-O1"
# a conditional branch straight after the arithmetic is the defect
bad=$(awk '/^ +(AR?|SR?|LCR|LPR) /{a=1; next}
           a && /^ +B(N?[LHEMOPZ]) /{n++}
           {a=0} END{print n+0}' "$WORK/arcc.s")
ltr=$(grep -c '^ *LTR ' "$WORK/arcc.s")
if [ "$bad" = 0 ] && [ "$ltr" = 5 ]; then
    echo "arith-cc: OK (a test between every add/subtract/negate and its branch, 5 LTR)"
else
    echo "arith-cc: FAIL ($bad branches on an arithmetic CC, $ltr LTR; want 0 and 5)"; fail=1
fi

# --- issue #960: a short result is kept sign-extended -------------------------
# The backend keeps a HImode value in its 32-bit register sign-extended:
# extendhisi2 emits nothing for the same register and cmphi compares the whole
# register with CH.  AH, SH, LCR, LPR and BCTR left the 32-bit result, so
# (short)(a + b) < 0 for a = b = 20000 (40000, as a short -25536) said no, at
# -O0 as well (AH then CH) as at -O1 (AH then SRL 15,31).  Every one of them
# must now be followed by SLL r,16 / SRA r,16 on its own register.  The
# pre-fix cc1 re-extends none of them.
cat > "$WORK/hi.c" <<'EOF'
int hlt(short a, short b)  { short s = a + b; return s < 0; }
int hlt2(short a, short b) { return (short)(a + b) < 0; }
int hsub(short a, short b) { return (short)(a - b) < 0; }
int hdec(short a)          { short s = a; s--; return s > 0; }
int hneg(short a)          { short s = -a; return s < 0; }
int habs(short a)          { short s = a < 0 ? -a : a; return s < 0; }
int hinc(short a)          { short s = a; s += 7; return s < 0; }
EOF
hifail=0
for o in -O0 -O1; do
    compile hi$o "$WORK/hi.c" "$o"
    r=$(awk '/^ +(AH|SH|LCR|LPR|BCTR) /{ split($2, f, ","); reg = f[1]; want = 2; next }
             want == 2 { if ($1 == "SLL" && $2 == reg ",16") { want = 1; next } bad++; want = 0 }
             want == 1 { if ($1 == "SRA" && $2 == reg ",16") { ok++ } else bad++; want = 0 }
             END { print ok + 0, bad + 0 }' "$WORK/hi$o.s")
    set -- $r
    if [ "$2" != 0 ] || [ "$1" -lt 7 ]; then
        echo "himode-extend: FAIL ($o: $1 producers re-extended, $2 not; want >= 7 and 0)"; hifail=1
    fi
done
[ $hifail = 0 ] && echo "himode-extend: OK (every short add/subtract/negate/abs/decrement re-extends, -O0 and -O1)" || fail=1

# --- #973: -mcms.  Same code generation as MVS; the preprocessor identity ---
# is the CMS one, and the compiler's own wchar_t stays (int under -mcms too,
# no per-target override).
: > "$WORK/empty.c"
$CC1 -quiet -dM -E "$WORK/empty.c" > "$WORK/mvs.def" 2>&1
$CC1 -quiet -mcms -dM -E "$WORK/empty.c" > "$WORK/cms.def" 2>&1
if grep -q '^#define __CMS__ 1$' "$WORK/cms.def" && ! grep -q '__MVS__' "$WORK/cms.def" \
   && grep -q '^#define __MVS__ 1$' "$WORK/mvs.def" && ! grep -q '__CMS__' "$WORK/mvs.def"; then
    echo "mcms-builtins: OK (__CMS__ replaces __MVS__ under -mcms, MVS unchanged)"
else
    echo "mcms-builtins: FAIL"; fail=1
fi
if diff "$WORK/mvs.def" "$WORK/cms.def" | grep '^[<>]' | grep -v '__MVS__\|__CMS__' | grep -q .; then
    echo "mcms-builtins-only: FAIL (-mcms changes more than __CMS__/__MVS__)"; fail=1
else
    echo "mcms-builtins-only: OK (the predefined macros differ in the OS identity only)"
fi
cat > "$WORK/as.c" <<'EOF'
#if #system(cms)
int is_cms;
#elif #system(mvs)
int is_mvs;
#endif
EOF
$CC1 -quiet -mcms -E "$WORK/as.c" 2>&1 | grep -q is_cms \
    && $CC1 -quiet -E "$WORK/as.c" 2>&1 | grep -q is_mvs \
    && echo "mcms-assert: OK (#system(cms) under -mcms, #system(mvs) otherwise)" \
    || { echo "mcms-assert: FAIL"; fail=1; }
grep -q '^#define __WCHAR_TYPE__ int$' "$WORK/cms.def" \
    && grep -q '^#define __WCHAR_TYPE__ int$' "$WORK/mvs.def" \
    && echo "mcms-wchar-type: OK (__WCHAR_TYPE__ is int under -mcms, as under MVS)" \
    || { echo "mcms-wchar-type: FAIL ($(grep __WCHAR_TYPE__ "$WORK/cms.def"))"; fail=1; }
cat > "$WORK/wc.c" <<'EOF'
char wsize_ok[sizeof (L"a"[0]) == 4 ? 1 : -1];
char wtype_ok[__builtin_types_compatible_p (__typeof__ (L"a"[0]), int) ? 1 : -1];
EOF
compile wc "$WORK/wc.c" -mcms
[ ! -s "$WORK/diag" ] && echo "mcms-wchar-size: OK (sizeof (L\"a\"[0]) == 4, an int)" \
    || { echo "mcms-wchar-size: FAIL ($(head -1 "$WORK/diag"))"; fail=1; }
cat > "$WORK/same.c" <<'EOF'
long long mul(long long a, long long b) { return a * b; }
int main(void) { return (int) mul(3, 4); }
EOF
compile same_mvs "$WORK/same.c"
compile same_cms "$WORK/same.c" -mcms
cmp -s "$WORK/same_mvs.s" "$WORK/same_cms.s" \
    && echo "mcms-code: OK (-mcms generates the same assembler text)" \
    || { echo "mcms-code: FAIL"; fail=1; }
compile fn_cms "$WORK/fn.c" -mcms
if grep -q 'the CMS name `CODEC@ST' "$WORK/diag" && ! grep -q 'MVS name' "$WORK/diag"; then
    echo "mcms-collide: OK (says CMS name under -mcms)"
else
    echo "mcms-collide: FAIL ($(head -1 "$WORK/diag"))"; fail=1
fi
compile fn_mvs "$WORK/fn.c"
grep -q 'the MVS name `CODEC@ST' "$WORK/diag" && echo "mcms-collide-mvs: OK (still MVS name by default)" \
    || { echo "mcms-collide-mvs: FAIL ($(head -1 "$WORK/diag"))"; fail=1; }

# --- page labels: a name of eight characters past 999 pages ---------------
# The page number counts across the whole file and names each page's labels.
# @@PGE, @@PGT and @@FEN were five characters, so a file of more than 999
# pages or functions made @@PGE1000, nine, which as370 and IFOX00 refuse
# (a real compiler's 987 functions came to 1,022 pages).  Every prefix is now
# four characters: 1,100 functions must give no name past eight, and assemble.
i=0
: > "$WORK/pages.c"
while [ $i -lt 1100 ]; do echo "int pg$i(int x) { return x + $i; }" >> "$WORK/pages.c"; i=$((i + 1)); done
compile pages "$WORK/pages.c"
long=$(grep -o '@@[A-Z]*[0-9][0-9]*' "$WORK/pages.s" | awk 'length > 8' | sort -u | head -3 | tr '\n' ' ')
if [ -n "$long" ]; then
    echo "page-labels: FAIL (names past eight characters: $long)"; fail=1
elif ! $ROOT/as370/as370 -I $ROOT/macros/mvs -o "$WORK/pages.o" "$WORK/pages.s" >"$WORK/pages.lst" 2>&1; then
    echo "page-labels: FAIL (1,100 functions do not assemble)"; fail=1
else
    echo "page-labels: OK (1,100 functions, every page label eight characters or fewer, assembled)"
fi

# --- issue #1019: a signed byte compare must leave its operands alone ------
# cmpqi's signed path sign-extended both registers in place (SLL/SRA 24) and
# then compared them.  Neither register is the compare's to write: in
#   for (i = 0; i < n; i++) if (b[i] != (unsigned char)i) ...
# the second operand is the loop counter, which never got past 127, so the
# loop did not end for n > 128; and (signed char)x < 5 with x used afterwards
# went on with the sign-extended x.  -O0 is affected as well (the constant
# form), so every level is checked.  The compare now goes through the scratch
# area -- STC/XI/CLI against a constant, STC/STC/XC/CLC for two registers --
# and both registers keep their value.
cat > "$WORK/cmpqi.c" <<'EOF'
int loopu(unsigned char *b, int n)
{ int i, bad = 0; for (i = 0; i < n; i++) if (b[i] != (unsigned char)i) bad++; return bad; }
int loopv(unsigned char *b, int n)
{ int i, bad = 0; for (i = 0; i < n; i++) { unsigned char c = (unsigned char)i; if (b[i] != c) bad++; } return bad; }
int loops(signed char *b, int n)
{ int i, bad = 0; for (i = 0; i < n; i++) if (b[i] != (signed char)i) bad++; return bad; }
int looplt(signed char *b, int n)
{ int i, bad = 0; for (i = 0; i < n; i++) if (b[i] < (signed char)i) bad++; return bad; }
int loopgt(signed char *b, int n)
{ int i, bad = 0; for (i = 0; i < n; i++) if (b[i] > (signed char)i) bad++; return bad; }
int constlt(int x)        { int r = 0; if ((signed char)x < 5) r = 1; return r + x; }
int constneg(int x)       { int r = 0; if ((signed char)x < -100) r = 1; return r + x; }
int reglt(int x, int y)   { int r = 0; if ((signed char)x < (signed char)y) r = 1; return r + x + y; }
int regeq(int x, int y)   { int r = 0; if ((signed char)x == (signed char)y) r = 1; return r + x + y; }
int loophi(short *b, int n)
{ int i, bad = 0; for (i = 0; i < n; i++) if (b[i] != (short)i) bad++; return bad; }
int loophu(unsigned short *b, int n)
{ int i, bad = 0; for (i = 0; i < n; i++) if (b[i] < (unsigned short)i) bad++; return bad; }
EOF
# The defect's signature: a register sign-extended in place and compared at
# once -- SLL r,24 / SRA r,24 straight before a CR or C that reads r.
inplace () {
    awk '{ op2 = op1; a2 = a1; op1 = op; a1 = a; op = $1; a = $2
           if ((op == "CR" || op == "C") && op2 == "SLL" && op1 == "SRA" && a2 == a1) {
               split(a2, x, ",")
               if (x[2] == "24" && (index(a, x[1] ",") == 1 || index(a, "," x[1]) > 0)) n++ } }
         END { print n + 0 }' "$1"
}
# (1) positive control: the scanner must see the pre-fix sequence.
printf '         IC    2,0(3,5)\n         SLL   2,24\n         SRA   2,24\n         SLL   3,24\n         SRA   3,24\n         CR    2,3\n' > "$WORK/cmpqi-bad.s"
if [ "$(inplace "$WORK/cmpqi-bad.s")" = 1 ]; then
    echo "cmpqi-inplace-control: OK (the scanner flags the pre-fix sequence)"
else
    echo "cmpqi-inplace-control: FAIL (scanner misses the canned bad sequence)"; fail=1
fi
# (2) at every level: no in-place extension before a compare, the two scratch-
# area forms present (so the signed path was exercised, not avoided), and the
# result assembles.
for opt in -O0 -O1 -Os; do
    compile cmpqi "$WORK/cmpqi.c" "$opt"
    bad=$(inplace "$WORK/cmpqi.s")
    xc=$(grep -c "XC    80(2,13),=X'8080'" "$WORK/cmpqi.s")
    xi=$(grep -c "XI    80(13),X'80'" "$WORK/cmpqi.s")
    if [ "$bad" != 0 ] || [ "$xc" = 0 ] || [ "$xi" = 0 ]; then
        echo "cmpqi-inplace $opt: FAIL ($bad in-place extensions before a compare, $xc XC, $xi XI)"; fail=1
    elif ! $ROOT/as370/as370 -I $ROOT/macros/mvs -o "$WORK/cmpqi.o" "$WORK/cmpqi.s" >"$WORK/cmpqi.lst" 2>&1; then
        echo "cmpqi-inplace $opt: FAIL (does not assemble: $(head -1 "$WORK/cmpqi.lst"))"; fail=1
    else
        echo "cmpqi-inplace $opt: OK (no operand sign-extended in place, $xc XC and $xi XI through the scratch area, assembled)"
    fi
done

# --- issue #1031: a high word tested against zero must not branch on its sign -
# tstsi printed LTR r,r whatever jump followed.  LTR sets the CC by the sign, so
# the unsigned branches that follow a 64-bit compare split into words -- BH for
# "above", BNH, BL, BNL -- saw a high word with its top bit set as "low":
#   x <= 0xFFFFFFFF   was true for every x >= 2^63,
#   c >= INT32_MIN && c <= INT32_MAX   (-O1 folds it into one unsigned compare)
# accepted every c below -2^31.  A test ahead of an unsigned order branch is
# now a logical compare with zero (CL r,=F'0'); a test ahead of BE/BNE, or of a
# signed branch, stays LTR.  The low word of a signed 64-bit compare is such an
# unsigned compare as well: (long long) 0x80000000 > 0 was false.
cat > "$WORK/tst-u.c" <<'EOF'
int leu(unsigned long long x)    { return x <= 0xFFFFFFFFull; }
int ltpow(unsigned long long x)  { return x < (1ULL << 32); }
int gtz(unsigned long long x)    { return x > 0; }
int lez(unsigned long long x)    { return x <= 0; }
int geu(unsigned long long x)    { return x >= 0x100000000ull; }
int gtu(unsigned long long x)    { return x > 0xFFFFFFFFull; }
int leb(unsigned long long x)    { return x <= 0x7FFFFFFFull; }
int bigu(unsigned long long x, unsigned long long y) { return x < y; }
EOF
cat > "$WORK/tst-r.c" <<'EOF'
int inrange(long long c) { return c >= (-2147483647-1) && c <= 2147483647; }
EOF
cat > "$WORK/tst-s.c" <<'EOF'
int gtzs(long long x) { return x > 0; }
int lezs(long long x) { return x <= 0; }
int ltzs(long long x) { return x < 0; }
int gezs(long long x) { return x >= 0; }
int gts(long long x)  { return x > 0x7FFFFFFFll; }
EOF
# The defect's signature: a CC set by the sign (LTR r,r or SRDA r,0) read by an
# unsigned order branch (BH, BNH, BL, BNL) with nothing that sets the CC between.
# Instructions that leave the CC alone, labels and EQUs do not break the chain.
signtest () {
    awk '{ op = ($0 ~ /^[ \t]/) ? $1 : $2
           if (op == "LTR" || op == "SRDA") { st = 1; next }
           if (op == "BH" || op == "BNH" || op == "BL" || op == "BNL") { if (st) n++; next }
           if (op ~ /^B/ || op == "EQU" || op == "L" || op == "LR" || op == "LA" ||
               op == "ST" || op == "STC" || op == "STH" || op == "IC" || op == "LH" ||
               op == "LM" || op == "STM" || op == "") next
           st = 0 }
         END { print n + 0 }' "$1"
}
# (1) positive control: the scanner must see the pre-fix sequences.
printf '         LTR   2,2\n         BH    @@L6\n         BNE   @@L7\n' > "$WORK/tst-bad.s"
printf '         SRDA  2,0\n         BNH   @@L6\n' > "$WORK/tst-bad2.s"
printf '         LTR   2,2\n         BE    @@L6\n         BNE   @@L7\n' > "$WORK/tst-ok.s"
if [ "$(signtest "$WORK/tst-bad.s")" = 1 ] && [ "$(signtest "$WORK/tst-bad2.s")" = 1 ] \
   && [ "$(signtest "$WORK/tst-ok.s")" = 0 ]; then
    echo "tst-unsigned-control: OK (the scanner flags the pre-fix sequences, not a sign test ahead of BE/BNE)"
else
    echo "tst-unsigned-control: FAIL (scanner: $(signtest "$WORK/tst-bad.s") $(signtest "$WORK/tst-bad2.s") $(signtest "$WORK/tst-ok.s"), want 1 1 0)"; fail=1
fi
# (2) every level: no sign test ahead of an unsigned branch, a logical compare
# with zero present (so the case was exercised, not avoided), and it assembles.
# -O0 does not fold inrange into one unsigned compare, so it is a -O1/-Os case.
for opt in -O0 -O1 -Os; do
    cp "$WORK/tst-u.c" "$WORK/tst-all.c"
    if [ "$opt" != -O0 ]; then cat "$WORK/tst-r.c" >> "$WORK/tst-all.c"; fi
    src="$WORK/tst-all.c"
    compile tstu "$src" "$opt"
    bad=$(signtest "$WORK/tstu.s")
    cl=$(grep -c "CL    [0-9]*,=F'0'" "$WORK/tstu.s")
    if [ "$bad" != 0 ] || [ "$cl" = 0 ]; then
        echo "tst-unsigned $opt: FAIL ($bad sign tests ahead of an unsigned branch, $cl CL against zero)"; fail=1
    elif ! $ROOT/as370/as370 -I $ROOT/macros -o "$WORK/tstu.o" "$WORK/tstu.s" >"$WORK/tstu.lst" 2>&1; then
        echo "tst-unsigned $opt: FAIL (does not assemble: $(head -1 "$WORK/tstu.lst"))"; fail=1
    else
        echo "tst-unsigned $opt: OK (no sign test ahead of an unsigned branch, $cl CL against zero, assembled)"
    fi
done
# (3) the signed compare against zero as the other way round.  The high word
# is a signed value: its LTR stays, and BH after it is right.  The low word of
# the same compare is an unsigned value whatever the type is (x > 0 with a high
# word of zero is lo > 0 unsigned), and before the fix it went through LTR as
# well: (long long) 0x80000000 > 0 came out false.  So: LTR ahead of a BH-class
# branch present (not turned into a logical test), and a CL against zero too.
for opt in -O0 -O1 -Os; do
    compile tsts "$WORK/tst-s.c" "$opt"
    lt=$(signtest "$WORK/tsts.s")
    cl=$(grep -c "CL    [0-9]*,=F'0'" "$WORK/tsts.s")
    if [ "$lt" = 0 ] || [ "$cl" = 0 ]; then
        echo "tst-signed $opt: FAIL ($lt LTR ahead of a signed branch, $cl CL against zero; want both)"; fail=1
    else
        echo "tst-signed $opt: OK ($lt high-word LTR kept ahead of a signed branch, $cl low-word CL against zero)"
    fi
done

# (4) a test ahead of BE/BNE only stays LTR (2 bytes), also when an unsigned
# compare of something else follows later: that BH belongs to its own CLR.
cat > "$WORK/tst-e.c" <<'EOF'
int keep(unsigned n, unsigned a, unsigned b)
{ int r = 0; if (n) r = 1; if (a > b) r += 2; return r; }
int keep2(unsigned n, unsigned a, unsigned b)
{ int r = 0; if (n == 0) r = 1; else r = 4; if (a <= b) r += 2; return r; }
EOF
for opt in -O0 -O1 -Os; do
    compile tste "$WORK/tst-e.c" "$opt"
    lt=$(grep -c "LTR   [0-9]*,[0-9]*" "$WORK/tste.s")
    cl=$(grep -c "CL    [0-9]*,=F'0'" "$WORK/tste.s")
    if [ "$lt" = 0 ] || [ "$cl" != 0 ]; then
        echo "tst-equal $opt: FAIL ($lt LTR, $cl CL against zero; a test read by BE/BNE only must stay LTR)"; fail=1
    else
        echo "tst-equal $opt: OK ($lt LTR, no CL against zero)"
    fi
done

# --- issue #1062: a note that is true behind a branch moves ahead of it -----
# cse turns "ret = 0" on the arm where "flags & 0x10" is zero into "ret = reg"
# with REG_EQUAL 0.  The if-conversion pass after combine moved that insn ahead
# of the branch and kept the note, and the register allocator then put 0 in for
# the register: load and AND gone, SLR r,r / LTR r,r, the branch always taken.
# Seen at -Os and -O2, in the second of two inlined copies (is_kw inline) and
# in a single out-of-line one (is_kw not inline).
cat > "$WORK/eq.c" <<'EOF'
typedef unsigned int size_t;
size_t strlen(const char *); int memcmp(const void *, const void *, size_t);
struct tok { unsigned char type, flags; short col; int line; const char *text;
             unsigned short len; const char *upper; };
struct prs { struct tok *toks; int count; int pos; };
extern int end_after(struct prs *, int);
extern void adv(struct prs *), clause_end(struct prs *);
static inline const struct tok *cur(struct prs *p)
{ if (p->pos < 0 || p->pos >= p->count) return 0; return &p->toks[p->pos]; }
static inline int sym(const struct tok *t, const char *name)
{
    size_t n = strlen(name), i;
    if (t == 0 || t->type != 1) return 0;
    if (!(t->flags & 0x10)) return 0;
    if ((size_t)t->len != n) return 0;
    if (t->upper != 0) return memcmp(t->upper, name, n) == 0;
    for (i = 0; i < n; i++) if (t->text[i] != name[i]) return 0;
    return 1;
}
static inline int op(const struct tok *t, int type, char c)
{ return t != 0 && t->type == type && t->len == 1 && t->text[0] == c; }
static KW_INLINE int is_kw(struct prs *p, int pos, const char *kw)
{
    const struct tok *t, *a, *b;
    if (pos < 0 || pos >= p->count) return 0;
    t = &p->toks[pos];
    if (!sym(t, kw)) return 0;
    a = pos + 1 < p->count ? &p->toks[pos + 1] : 0;
    b = pos + 2 < p->count ? &p->toks[pos + 2] : 0;
    if (op(a, 7, '=') && !op(b, 7, '=')) return 0;
    return 1;
}
int skip(struct prs *p)
{
    const struct tok *t;
    while (cur(p) != 0 && cur(p)->type == 0x90) adv(p);
    t = cur(p);
    if (t == 0 || t->type == 0x11) return 0;
    if (is_kw(p, p->pos, "DO") || is_kw(p, p->pos, "SELECT"))
    {
        int e = end_after(p, p->pos + 1);
        if (e < 0) return 20;
        p->pos = e;
        return 0;
    }
    clause_end(p);
    return 0;
}
EOF
# The defect's signature: a register cleared and tested at once.
zerotest () {
    awk '$1 == "LTR" && prev == "SLR" { split($2, f, ","); if (f[1] == reg && f[2] == reg) n++ }
         { prev = $1; reg = ""; if ($1 == "SLR") { split($2, g, ","); if (g[1] == g[2]) reg = g[1] } }
         END { print n + 0 }' "$1"
}
# (1) positive control: the scanner must see the pre-fix sequence.
printf '         SLR   2,2\n         LTR   2,2\n         BE    @@L81\n' > "$WORK/eq-bad.s"
if [ "$(zerotest "$WORK/eq-bad.s")" = 1 ]; then
    echo "note-hoist-control: OK (the scanner flags the pre-fix sequence)"
else
    echo "note-hoist-control: FAIL (scanner misses the canned bad sequence)"; fail=1
fi
# (2) two inlined copies need two flag tests, the out-of-line copy needs one.
for opt in -Os -O2; do
    for form in "inline 2" " 1"; do
        kw=${form% *}; want=${form#* }
        compile eq "$WORK/eq.c" "-std=gnu99 $opt -DKW_INLINE=$kw"
        bad=$(zerotest "$WORK/eq.s")
        n=$(grep -c "N     [0-9]*,=F'16'" "$WORK/eq.s")
        if [ "$bad" != 0 ] || [ "$n" -lt "$want" ]; then
            echo "note-hoist $opt ${kw:-no-inline}: FAIL ($n flag tests, want $want; $bad tests of a cleared register)"; fail=1
        else
            echo "note-hoist $opt ${kw:-no-inline}: OK ($n flag tests, no test of a cleared register)"
        fi
    done
done

[ $fail = 0 ] && echo "ALL CC370 TESTS PASSED" || echo "FAILURES"
exit $fail
