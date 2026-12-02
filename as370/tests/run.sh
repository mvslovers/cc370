#!/bin/sh
# Assemble each sample and verify the object deck (all cards before the END
# card, which legitimately differs only in the IDR) is byte-identical to the
# IFOX00 reference in tests/ref/.
#
# BEFORE ADDING A TEST HERE, CHECK THAT IT FAILS WITHOUT THE FIX.
# A fixture that passes on both binaries is not a weak test, it is a NON-test,
# and it is indistinguishable from a passing one ever after. Two were caught
# only by running them against the old binary on purpose:
#   - rldlen.s (#186) first used an A-con in the DSECT. The clobbering call site
#     is the V-con path, so it passed both ways and proved nothing.
#   - attrapos.s (#149) needed a THIRD case: the obvious fix passes the macro
#     parameter and literal-identity cases and fails only on the closing quote
#     of a string ending in an attribute letter -- the case that cost 96 decks.
# So: build the fixture, run the PRE-fix binary against it, and record in the
# comment what that binary scores. If you cannot make it score differently, the
# fixture is not testing the change.
#
# TWO SHARPER FORMS OF THE SAME RULE, both learned the expensive way:
#
#   Make it fail for exactly ONE of the hypotheses you are choosing between.
#   cmprule.s (#153) began as the macro loop alone: as370 one entry, IFOX eleven.
#   That proves as370 wrong and leaves BOTH candidate rules standing, because on
#   decimals "arithmetic" and "length-first" agree. Only the letter cases
#   ('B' LE 'AB') separate them. A fixture that fails correctly and cannot tell
#   the candidates apart is still a coin toss with a passing test either way.
#
#   Carry a CONTROL that can fail and constrains the fix in a direction the
#   target case does not. absusing.s (#190) keeps a relocatable `USING *,15' in
#   force over the whole CSECT, measured never to be used for the absolute
#   operand -- before and after the absolute USING is dropped. The target case
#   says what must resolve; the control says what must NOT, and only the control
#   would catch a fix that resolves absolute operands through any USING at all.
#
# And do not trust this suite alone for an as370 change. 743 corpus modules and
# every reference deck here stayed green through a version of #149 that cost 96
# identities on the 5,528-module tree, because not one of them contains a string
# ending in an attribute letter. The mvs38src tree-wide gate is the instrument,
# and its LOST line is the one that matters.
cd "$(dirname "$0")/.." || exit 2
# Macro libraries: maclib (the PDP macros -- PDPTOP/PDPPRLG/PDPEPIL) and sysmac
# (host-only mirror of the SYS1.MACLIB members the build needs: SAVE/RETURN/
# IHBERMAC, SVC macros). These live in libc370; the default used to point at
# crent370, the frozen v1.x libc, which no longer needs to be checked out -- so
# the suite failed with "Undefined operation code ... PDPPRLG" wherever it was
# absent. Override the checkout with LIBC370=/path (same name the Makefile and
# tests/corpus/check.sh already use).
LIBC370=${LIBC370:-../../libc370}
# libc370 2.8 moved its vendored SYS1.MACLIB copies out of sysmac/ into
# maclib370 (libc370#494, mvslovers/mbt#234), so the path follows the one an
# installed as370 searches: libc370's own macros (maclib/, hasp/, and sysmac/
# where an older checkout still has it), then maclib370's SYS1.MACLIB and
# SYS1.AMODGEN. MACLIB370 is a sibling checkout like LIBC370.
MACLIB370=${MACLIB370:-../../maclib370}
# maclib370 2.x keeps a system's libraries under <system>/ (mvs/maclib,
# mvs/amodgen); a 1.x checkout has them at the top.
MACMVS=$MACLIB370
[ -d "$MACLIB370/mvs/maclib" ] && MACMVS=$MACLIB370/mvs
LIBCMAC="-I $LIBC370/maclib"
for d in "$LIBC370/hasp" "$LIBC370/sysmac"; do
    [ -d "$d" ] && LIBCMAC="$LIBCMAC -I $d"
done
MACLIB=$LIBCMAC
for d in "$MACMVS/maclib" "$MACMVS/amodgen"; do
    [ -d "$d" ] && MACLIB="$MACLIB -I $d"
done
# sample8 (tinitvl, WTO) and sample9 (irxtmpw, XCTL->IHBINNRB) are real rexx370
# modules that exercise the hardest macro paths — they guard against regressing
# the byte-exact REXX corpus when changing the assembler for other projects.
# sample10 is the multiple-distinct-CSECT case (two text-producing sections in
# one assembly): origins stack, each section keeps its own ESD length, and each
# section's TXT card carries its own ESDID.
fail=0
# ssb1 is the #203 oracle: the first subscript of an SS operand 1 is the LENGTH,
# so the base is never sub[0] there -- nor for operand 2 of a two-length SS. But
# sub[0] is OVERLOADED and `ns' is what distinguishes: with no list written,
# resolve() leaves the USING-chosen base in sub[0], so case 3 is the control that
# fails on a fix which suppresses the fallback outright.
#   main 4907207   D501208E D501508E D501C000 F922C004 F922308E
#   IFOX00, this   D501008E D501508E D501C000 F922C004 F922008E
# ssomit is the #201 oracle: an SS operand's IMPLIED length, by two routes. An
# omitted length is not a length of zero -- `CLC DA-D(,5)' writes the subscript
# list for its base and leaves the length field empty -- and an ABSOLUTE prefix
# still has a length attribute, which is the form with no parentheses at all.
# The last case is the control: a purely numeric prefix has no length attribute
# and must stay 1, so a fix that hands out L' indiscriminately fails here.
#   main 021db88   D503 D500 D500 D503 D500
#   IFOX00, this   D503 D503 D503 D503 D500
# entsd is the other #199 oracle: an ENTRY naming a CONTROL SECTION gets no LD --
# the SD already is that entry point. LAB is the control: an ENTRY on an ordinary
# label keeps its LD, so a fix that drops LD entries generally fails there.
#   main d398f1e   T LD, LAB LD, T SD
#   IFOX00, this   LAB LD, T SD
# esdself is the #199 oracle: an ESDID belongs to the ESD ENTRY, not the symbol.
# One name can hold two entries -- a CSECT that V-cons its own name has an SD and
# an ER -- and IFOX00 numbers them separately. The R field is the control: it must
# still take the ER (2) and not the SD (1), because a V-con names an external even
# when that name is also defined here. P must take the SD.
#   main 789eb19   SD=2 ER=3 EXTA=4   P=0002
#   IFOX00, this   SD=1 ER=2 EXTA=3   P=0001, R=0002
# equlen is the #194 oracle: L' of an EQU is the length attribute of the LEFTMOST
# TERM, and only when that term is a symbol. `1+A' is what fixes the rule -- it
# is the leftmost TERM, not the first symbol in the expression, so an expression
# opening with a number gets 1 though a symbol follows. Without that case
# "leftmost term" and "first symbol" cannot be told apart. The trailing CLC is
# the consequence and it must name an EQU symbol, not a DS label: SS instructions
# read L' as their IMPLIED LENGTH, and a DS label has the right L' either way.
#   main 4b8785f   04 02 01 01 01 01 04 01 01 01   CLC D500
#   IFOX00, this   04 02 04 04 01 01 04 02 02 01   CLC D503
# --- issue #173: a subscripted SET array is one table row ---------------------
# 20,000 distinct subscripts, deliberately far above any bound: the case tells a
# STRUCTURAL change from a raised one. At 600 a MAXLSET of 1,024 would pass it.
# No deck to compare -- the assertion is that it assembles at all.
#   main e5e4430   local SET-symbol table full (512)
if ./as370 tests/setarray.s -o /dev/null >/dev/null 2>&1; then
    echo "setarray: OK (20,000 subscripts, one row)"
else echo "setarray: FAIL (SET table filled)"; fail=1; fi

# --- issue #39: MNOTE is the macro's own diagnostic --------------------------
# Its own module because as370 now returns 12, so the generic deck loop (which
# requires rc < 8) would report ASSEMBLE FAILED on a correct binary. The deck is
# a single `DC C'X'' and proves nothing; the claim is entirely about what was
# SAID and what the return code became.
#
# The two lower forms are the controls: `MNOTE *,'..'' and `MNOTE '..'' are
# printed and cost nothing -- neither the flagged count nor the RC may move for
# them. A fix that counts every MNOTE gets 6 flagged instead of 4 and fails here.
#   main 80c3ba2   rc 0, nothing printed at all
#   IFOX00, this   rc 12, 4 statements flagged
./as370 tests/mnote.s -o /dev/null > /tmp/_mn.$$ 2>&1; mnrc=$?
mnok=1
[ "$mnrc" = 12 ] || mnok=0
grep -q "4 Statements Flagged" /tmp/_mn.$$ || mnok=0
grep -q "ERROR: MNOTE .* - EIGHT FROM A MACRO" /tmp/_mn.$$ || mnok=0
grep -q "WARNING: MNOTE .* - FOUR FROM A MACRO" /tmp/_mn.$$ || mnok=0
grep -q "NOTE: MNOTE .* - COMMENT FORM" /tmp/_mn.$$ || mnok=0
grep -q "NOTE: MNOTE .* - NO SEVERITY GIVEN" /tmp/_mn.$$ || mnok=0
grep -q "ERROR: MNOTE .* - TWELVE WITH A 'QUOTE' INSIDE" /tmp/_mn.$$ || mnok=0
grep -q "WARNING: MNOTE .* - FOUR IN OPEN CODE" /tmp/_mn.$$ || mnok=0
if [ $mnok = 1 ]; then
    echo "mnote: OK (rc 12, 4 flagged; the * and bare forms cost nothing)"
else echo "mnote: MISMATCH (rc $mnrc, see /tmp/_mn.$$)"; fail=1; fi
rm -f /tmp/_mn.$$

# --- issue #190: an undefined symbol is not an absolute domain ---------------
# Its own module because IFOX00 flags the undefined symbol (rc 12) and writes no
# deck, so the check is on the listing. An undefined symbol evaluates to 0 and
# non-relocatable exactly like an absolute one; taking that for an absolute USING
# gives every absolute operand in the module a base, and cost 52 identities.
#   over-broad   58605010      IFOX00 and this   58600010
./as370 tests/absundef.s -a -o /dev/null > /tmp/_au.$$ 2>&1
if grep -qE "^0000[0-9A-F]{2} 5860 0010" /tmp/_au.$$; then
    echo "absundef: OK (== IFOX00 -- undefined symbol gets no base)"
else echo "absundef: MISMATCH (see /tmp/_au.$$)"; fail=1; fi
rm -f /tmp/_au.$$

# absusing is the #190 oracle: an ABSOLUTE operand is addressed through an
# ABSOLUTE using, and only through one. The `USING *,15' over the whole CSECT is
# the control that matters -- IFOX00 never uses R15 for the absolute operand,
# before or after the absolute USING is dropped, so the two kinds do not mix.
#   main 6e578f4   4110 0100   5830 0100   4140 0100
#   IFOX00, this   4110 2100   5830 2100   4140 0100
# absssub is the #342 oracle: the same absolute operand WITH a length subscript.
# A sole length leaves the base implied, so the absolute USING supplies it --
# operand 1, and operand 2 of a two-length SS. Where the subscript is a BASE
# (operand 2 of MVC, an SI operand) it stays the base: that is what a too-broad
# first attempt broke, in IGG019UN, IKJEFLI and IEAVEAT0.
#   main 6fbf24a   D700 0100 2100   FA10 0100 012C   D203 0100 3008
#   IFOX00, this   D700 2100 2100   FA10 2100 212C   D203 2100 3008
# absrx is the #547 oracle: an RX S(X) with an absolute displacement. The sole
# subscript is the INDEX, so the base is implied and the absolute USING gives
# it -- for a symbol and for a plain number alike (JOB00295).
#   main 5448afb   4113 0100   5845 0008   4160 2100   4173 0100
#   IFOX00, this   4113 2100   5845 2008   4160 2100   4173 0100
# cmprule is the #153 oracle: a character comparison orders by LENGTH first, so a
# shorter string is less than a longer one whatever the characters are. Six cases
# separate that from strcmp AND from "arithmetic when both are numbers" -- the
# letter cases D and F do the separating, because on numbers alone arithmetic and
# length-first agree. G and H are equal-length controls where content decides and
# nothing should move. Scores:
#   main 3b5b3ff   AN BN CJ DN EJ FJ GJ HN
#   IFOX00, this   AJ BJ CN DJ EJ FN GJ HN
# contattr is the #184 oracle: join_cont() decides where the FIRST card's operand
# ends, so an attribute apostrophe there folds the remark into the joined
# statement. Three cases and the third is the one that earns its place -- it
# fails only on a fix that uses attr_apos() WITHOUT the `q ||' guard, which is
# the omission that cost 96 decks in #182. Scores against the two wrong binaries,
# recorded so the next reader does not have to rebuild them:
#   main 3eb1a48        DC C''    DC C'DD'  DC C'EE'
#   attr_apos, no guard DC C'CC'  DC C'DD'  DC C''
#   IFOX00 and this     DC C'CC'  DC C'DD'  DC C'EE'
# rldlen is the #186 oracle: the length in an RLD flag byte belongs to ITS entry.
# add_reloc() bails on in_dsect, but the call site wrote the width afterwards
# into rels[nrel-1] -- the PREVIOUS, real entry. An address constant in a DSECT
# is ordinary (IEAVELCR: 24 real calls, 138 from dummy sections), so the last
# real entry kept the width of the last DSECT constant. One bit of one flag byte
# in an otherwise byte-identical deck, on 173 modules.
# attrapos is the #149 oracle and carries three cases, because the obvious fix
# fails the third: an attribute apostrophe (L'A) is not a quote, so parse() must
# not toggle on it -- but INSIDE a string an apostrophe can only close it, and
# attr_apos() is a purely lexical test that does not know that. Without the
# `q ||' guard the closing quote of 'S' reads as an attribute (S is an attribute
# letter), the string never closes, and 96 decks lost their identity.
# contparen is #154's third-cause oracle, and it carries BOTH halves of the rule
# because each half alone breaks the other: a macro call ends its operand at the
# first blank outside quotes even inside an open paren (so the remark is dropped),
# while AIF/SETB operands are expressions whose operators are blank-separated and
# must be joined across the continuation. Honouring parens everywhere swallowed
# the remark; honouring them nowhere broke AIF and took the #63 DCB with it.
# equsect is the #154 oracle: a relocatable EQU belongs to the section of its
# VALUE, not to the section its card sits in. The fixture equates two symbols to
# the SAME label -- one card in the CSECT, one under a DSECT -- so IFOX00's deck
# pins them to the same instruction (both 47F0 C00C). as370 used to take the
# DSECT's base register for the second and say nothing.
# ccwstar is the #210 oracle: a CCW's data address is relocatable when it is
# written as the location counter `*', exactly as when it names a label. K1 and
# K2 are the same construct twice, so the fixture is self-proving before IFOX00
# is asked; K4 is the control in the other direction -- a CCW whose target is in
# a DSECT gets NO entry, so a fix that drops the DSECT guard fails there.
#   main d81edda   RLD at 09, 19
#   IFOX00, this   RLD at 09, 11, 19
# IFOX00 returns 8 because it diagnoses K4 (IFO158, name in a DSECT used in a
# relocatable address constant); since #211 as370 does too, so ccwstar has its
# own check below the extrn_csect one -- this loop requires rc < 8.
# xsectrel is the #209 oracle: a difference of symbols in DIFFERENT control
# sections is not absolute -- it takes a SIGNED PAIR of relocation entries, and
# as370 emitted none because expr_val_full reports NET relocatability and the two
# sections cancel. C4 is what fixes the rule at one entry per UNIT of the tally
# rather than one per section; C2, C5 and C6 are the controls, two same-section
# differences that must produce nothing and a cancelling term that must leave
# exactly one.
#   main ea6163a   RLD 3 entries
#   IFOX00, this   RLD 6 entries, one of them flag 0F (negative)
# dcattr is the #218 oracle: dc_split took every apostrophe for a string quote,
# so an odd number of L'/K'/N'/T' attributes left it "inside a string" and the
# next top-level comma stopped separating -- `DC AL1(L'FLD),X'FF'' lost the
# X'FF' silently, at rc 0. G3 is the case that is right WITHOUT the fix (a
# leading X'FF' restores the parity), so a fixture built only from it proves
# nothing. G6 is the sharp control: a genuine string ending in L, which a fix
# that tests the CLOSING quote turns into an attribute and loses everything
# after.
#   main c4a0f19   07 | 0700 | FF07 | 07 | C1FF | D3FF
#   IFOX00, this   07FF | 0707 | FF07 | 07 | C1FF | D3FF
# equparen is the #221 oracle: a grouping parenthesis does not hide the leftmost
# term, so L' of `EQU (A+4)' is L'A. Three controls must stay 1 and each rules
# out a different wrong rule: `(4+S1)' (leftmost TERM, not first symbol),
# `(X'04'+S1)' (a self-defining term is not a symbol), and `( S1+4)' -- only the
# parenthesis is skipped, not the blank behind it. IFOX00 answers IFO234 for
# that last one and as370 says nothing, a message gap left alone here; the bytes
# agree, which is what this loop compares.
#   main 4373df2   01 01 01 01 01 01 01
#   IFOX00, this   07 01 07 07 03 01 01
# attre is the #223 oracle: attr_apos carried an E that IFOX00's own set (T L I
# S N K, ifnx1a.asm:4862) does not. E is a constant TYPE, so `DC E'1.0'' opened
# no string, the closing quote toggled the state on, and the remark joined the
# operand -- a comma in it then made a second constant and the statement was
# rejected. Note where this one fails without the fix: at the RC gate above, not
# at the byte compare, because as370 returned 8 where IFOX00 returns 0 with the
# same bytes. N2/N3/N4 are the controls, the same remark on an F and a C type
# and the same E constant with no comma; all three were accepted either way.
#   main 1e4fa80   rc 8, "Invalid type declared on DC/DS/DXD constant"
#   IFOX00, this   rc 0, no diagnostics
# cnop is the #231 oracle: CNOP aligns to a HALFWORD first, and the label
# addresses that point -- before the no-ops. The A-cons prove where: N1 must be
# 2, where 1 is before the halfword pad and 4 is after the no-ops, so both wrong
# rules fail here. N2 and N6 are the controls whose residue already matches and
# must produce NO no-op. Without the fix the label is undefined and the section
# is destroyed from the first CNOP on an odd counter: 64 no-ops, 128 bytes, rc 0.
#   main 6c3d966   N1/N2 undefined, next statement at x'81' (IFOX00: x'04')
#   IFOX00, this   labels at 2 / 0A / 12 / 1E / 2A / 30, deck identical
# aifcond is the #236 oracle: an AIF condition was cut at 126 characters while
# both call sites passed a 512-byte buffer, so a long one branched on a fragment
# ending mid-term. G6 is the case -- six terms, 137 characters joined. G4 is the
# control BELOW the threshold: four terms, 91 characters, correct on both
# binaries, so a fixture built only from it proves nothing. G2 is the control in
# the other direction, a condition that is TRUE and must stay true, which a fix
# that passes more text through but shifts the evaluation would break.
#   main 6dbb4bc   G4 G2 B6
#   IFOX00, this   G4 G2 G6
# eququote is the #238 oracle: a doubled apostrophe inside a C'..' self-defining
# term is ONE apostrophe, and three separate readers of that term collapsed `&&'
# while none collapsed the quote -- so `EQU C''''' was zero. Q3 is the control
# that was always right (`DC C''''), which is why the defect survived: the path
# people look at first works. Q4 protects the `&&' rule, Q5 the X branch, and Q6
# proves two pairs make two bytes rather than one.
#   main 6215f9f   00 C1 7D 50 7D 0000
#   IFOX00, this   7D C1 7D 50 7D 7D7D
# bitlen is the #240 oracle: a length modifier may be given in BITS, and as370's
# parse ended at the '.' with a length of zero -- the constant reserved nothing
# and every symbol after it was early, which is the mechanism behind #205. B1-BA
# pin the rules (packing, right padding, the duplication factor, and a non-bit
# operand flushing the run mid-statement); C1-C5 are the controls WITHOUT a bit
# modifier, which must come out byte for byte unchanged. The second half is what
# the 4831 identical modules depend on, and a fix that touched the ordinary
# length path would fail there rather than in the tree.
#   main 7bb7796   B1-BA emit nothing at all; C1-C5 correct
#   IFOX00, this   0012 8743 0010 F0 E9 A0 1110 00100003 10C120 (2 reserved) FF
# relop is the #243 oracle: blanks around a comparison operator are OPTIONAL and
# IBM's macros omit them -- AMODGEN(SYSEVENT) maps its whole mnemonic table with
# `AIF ('&EVENT'EQ'USERRDY').EOK'. The tokenizer did not end the operator token
# at the OPENING quote of its right operand, so EQ'USERRDY' became one token,
# no comparison was made and the AIF fell through. Q2 is the control that was
# always right (the same condition WITH blanks), so a fixture built from it
# passes on both binaries; Q5 is the control in the other direction -- L'FLD must
# not be split, the apostrophe there belongs to the attribute.
#   main f0e2a41   NOEQ OKSP NONE NOOR OKAT
#   IFOX00, this   OKEQ OKSP OKNE OKOR OKAT
# rxparen is the #247 oracle: a leading parenthesis in a machine operand is a
# GROUP, not the index pair. as370 read it as the subscript list and lost the
# displacement with it -- `L 15,(FIELD-BASE)(9)' came out 58F0 0000, at rc 0 and
# silent on both sides; `LA 1,(4-1)' took the 3 for a BASE REGISTER. Two changes
# were needed and the fixture proves both: the positional rule, and then the
# displacement evaluation (after the first alone the registers were right and
# every displacement was zero). R3/R6/R9 are the unparenthesised controls, and
# RA is the sharp one -- after the location counter `(9)' IS the index, so the
# positional rule must still tell the two apart.
#   main 89fb177   58F0 0000 | 58F0 0000 | 58F9 0010 | 4102 0000 | 4113 0000
#   IFOX00, this   58F9 0010 | 58F0 9010 | 58F9 0010 | 4110 0002 | 4110 0003
# lenattr is the #244 oracle: L' asks for the LENGTH ATTRIBUTE of the symbol and
# K' for the number of characters in the value; as370 answered both with strlen.
# SYS1.AMACLIB(ENQ) computes `&LEN SETA L'&P(&RN)' and writes it straight into
# the object one line later, so twelve modules differed in nothing else. L6 is
# the control that K' must NOT move, and L4/L5 pin the default of 1 for a symbol
# whose length is not resolvable -- an EQU to an absolute, and an unknown name.
# L7 is the same question without a variable, which needs its own read.
#   main 9ac48ad   N4 N2 N7 Y1 Y1 YK NLIT
#   IFOX00, this   Y4 Y2 Y7 Y1 Y1 YK YLIT
# contrem is the #250 oracle: a continuation card continues only what is not
# yet finished. Once the operand has ENDED, the next card continues the REMARK
# and belongs to no statement -- IFOX00 consumes it and discards its text.
# as370 truncated at the operand end and appended the card anyway: harmless on a
# literal, destructive on a VARIABLE, because the continuation extended the NAME
# (`&TYPNAM' + `GE' = `&TYPNAMGE', undefined, substituted to nothing).
# C2 rules out the obvious reading -- 'SHORT' leaves the card far short of the
# margin and is lost just the same, so it is the continuation and not the width.
# The comma control is not here: dcb, contattr, contparen, dc_types and
# sample8/9 ARE that case, and all five failed the first, over-broad attempt.
#   main 8ced9c4   0008 0012 40  (twice; the parameter gone, length still 18)
#   IFOX00, this   0008 0012 C'PROBLEM NUMBER' / C'SHORT'
# spmrr is the #252 oracle: split_fields fills only as many fields as the
# operand has, into a stack array the next statement reuses -- so an unwritten
# slot holds the PREVIOUS statement's text. SPM has one operand and the RR
# emitter reads two, so it took R2 from whatever RR came before it. SPM ALONE
# encodes correctly, which is why nothing found it: it needs a preceding RR, and
# `SR GRx,GRx' before `SPM GRx' is the standard way to clear the program mask.
# The two-operand RR instructions at the end are the controls that must not move.
#   main 48a07c0   048E 0488 0487 048E
#   IFOX00, this   0480 0480 0480 0480
# dcvlist is the #253 oracle: one operand may carry a LIST of values and each is
# a constant of its own, so `DC H'6,0,17,6,0'' is five halfwords. The fixed-point
# arm read the body with a single strtol and emitted the duplication factor's
# worth of the FIRST value. V3 and V4 are the controls that separate the two
# levels: 3H'7' multiplies the LIST, and X'1234',X'5678' is two OPERANDS -- a fix
# that split at the top level rather than inside the body fails there.
#   main 7c32f60   0006 | 0007 | 000700070007 | 12345678 | one fullword
#   IFOX00, this   0006000000110006 0000 | ... | 00000001 00000002 00000003
# scale is the #217 oracle: a scale modifier multiplies the nominal value by two
# to the power of the scale, so `DC FS3'1.25'' is 10. as370 read the value with
# strtol, which stops at the decimal point and knows nothing of the modifier.
# The corpus case is `DC FS28'6.2832'' -- two pi in the FORTRAN-syntax scientific
# routines -- x'6487FCB9' against x'00000006'. K3 is the control that separates
# rounding from truncation: 1.2 x 4 is 4.8 and IFOX00 writes 5, where 1.3 x 4
# would agree either way. K5/K6 have no modifier and must not move at all -- the
# scale path is entered only when one is present, which is what the tree gate
# then shows.
#   main daf53cc   00000006 0000000A 00000001 00000001
#   IFOX00, this   6487FCB9 0000000A 00000005 00000005
# setctype is the #257 oracle: T' is a term of a SETC expression as much as of a
# comparison, and only the comparison path had it -- `&T SETC T'&P'' assigned the
# four literal characters. The machinery was all there (the open-code look-ahead,
# is_selfdef, the letter table); the character path never reached it. The last
# three cases are the controls: an EQU and an unknown symbol both give U, and a
# self-defining number gives N, so reading only the type table fails on the
# number and testing only for digits fails on the EQU.
#   main b1d4af6   E3 nine times -- the letter T itself
#   IFOX00, this   F H C D X U A U N
# sublist is the #260 oracle: T' of a SUBLIST answers with the type attribute of
# its FIRST ELEMENT and does not descend further -- a first element that is
# itself a sublist gives U. as370 answered U for every sublist, so
# APVTMACS(HEXCNVT)'s `AIF (T'&OUT NE 'N').ERROR4' took the error path on a call
# as ordinary as `HEXCNVT (3),(2),4'. U3-U5 are the controls against "a sublist
# is always N", U6 against "take the first non-empty", and U9 is the one that
# fixes the rule: without it descent and non-descent are equally consistent,
# because (1,2) descended would also give N.
#   main 91ab753   U U C U N O N U U
#   IFOX00, this   N N C C N O N U U
# logop is the #262 oracle: a closing parenthesis ends a term as a closing quote
# does, so an operator abutting it is its own token. PVTMAC(GOIF1) writes
# `AIF (NOT(&B(1) AND &B(2) AND &B(3))OR '&ELSE' EQ '').C5' and without the rule
# the OR glued onto the group. The mirror of #243, which needed the same thing on
# the other side of the operator.
# The TRUTH VALUES are the trick: all three &B are 1 so NOT(...) is FALSE, and
# &ELSE is empty so the second operand is TRUE -- only then does the OR decide
# anything. With &B = 0 both operands are true and any parse answers true, which
# is how the first version of this fixture passed while the defect stood.
#   main f6f142c   NO1 OK2 OK3
#   IFOX00, this   OK1 OK2 OK3
# collate is the #264 oracle: a character comparison orders by the EBCDIC
# sequence, not the host's. The two disagree in exactly one place assembler
# source reaches -- LETTERS SORT BEFORE DIGITS in EBCDIC and after them in ASCII
# -- so letter-against-letter and digit-against-digit agree and C3/C4 were always
# right. That is why five instruments walked past it for two days. AMACLIB(DOM)
# tests a register with `AIF ('&MSG(1)' LE '12')' and `DOM MSG=(R1)' makes that
# 'R1' LE '12': true in EBCDIC, false here. C6/C7 hold the LENGTH rule from #189,
# which applies before content and must not move.
#   main d208259   N1 N2 Y3 Y4 N5 Y6 Y7
#   IFOX00, this   Y1 Y2 Y3 Y4 Y5 Y6 Y7
# usingmul is the #154 oracle: ONE USING may name up to 16 base registers, and
# they are assigned BY POSITION -- `USING D,11,12,10' gives 11 to D, 12 to
# D+4096, 10 to D+8192. as370 read the first register and dropped the rest, so a
# control block wider than 4096 bytes lost every field past the first range:
# IFO209 and a zeroed instruction, on 40 of the residual modules. BLSUPUT is the
# shape -- `USING BLSUPRAB,RB,RC', fields at x'E38' and x'28A' right through RB
# and the one at x'1144' gone.
# The registers here DESCEND, so an assignment sorted by register number gives
# HIGH the 11 and fails; and EDGE at D+4092 takes the 11 only because the ranges
# ASCEND -- were all three based at D, the #138 tie-break would hand it the 12.
# The last two cases are the counter-check on #177: keying by base register has
# to hold across a multi-register USING, for DROP and for replacement alike.
#   main acb4ebe   B01C  ....  ....  BFFC  9000  C01C   rc 8, two IFO209
#   IFOX00, this   B01C  C000  A000  BFFC  9000  C01C   rc 0
# stmtlen is the #153 oracle: FOUR bounds on the length of one statement, all
# silent. join_cont builds a joined statement into acc[8192] and everything
# downstream capped at about 1024 -- sysvar_sub cut every source line at 1022,
# parse() the operand at 1023, and &SYSLIST is materialised as ONE synthetic
# sublist whose buffer (and the subscript walker's copy of it) bounded the whole
# list rather than an element. Plus MAXSYSLIST at 64, a limit IFOX00 does not
# have. JTEXT's `DBV' call carries 86 positional operands and got 61: the tail
# simply was not there, K' of it was 0, and the macro generated nothing for it
# without a word. The call here is deliberately over 1022 characters so it tests
# all four at once -- &SYSLIST(70) is past the count bound, &SYSLIST(86) past the
# buffer -- and T2 is the short control that was always right.
#   main 9606b53   AL1(,)      rc 8, More than 64
#   IFOX00, this   X'4D58'     rc 0
# macbuf is the second #153 oracle: the fixed-size buffers of the macro path.
# A parameter value lived in 96 bytes, a prototype default in 40, a &SYSLIST
# element in 128 and a SETC in 96 -- four different numbers, none of them
# IFOX00's, and every one of them cut the value and reported the CUT length
# through K' without a word. IFOX00's limit is 255 and it says so past it:
# measured on the guest at 255 (clean), 256, 300 and 400 (IFO042 PARAMETER IN
# MACRO PROTOTYPE OR MACRO INSTRUCTION EXCEEDS 255 CHARACTERS, severity 8).
# C1's third value is the probe that the ELEMENT bound was separate from the
# parameter bound -- 95 against 127, two buffers, one construct.
# C3 is 150 and not 200 because a SETC is an assembler operation and gets TWO
# continuations (IFO069), where the macro calls in C1/C2 stand on four and are
# not bounded at all. That asymmetry is #78's, measured here by accident.
#   main 380a7c4   95,39,95   1,95,1    95
#   IFOX00, this   200,60,200 1,200,1   150
# dcvals is the #270 oracle: a DC address-constant operand held 32 nominal
# values and each value in 80 bytes, both silently. Past the 32nd the value was
# dropped, the location counter carried on early, and every later address in the
# section was wrong at rc 0.
# The bound is reachable in VALID source, which is the whole point: a DC is an
# assembler operation and gets two continuations, so its operand runs to about
# 168 characters -- room for some 55 short values. C1 puts 48 on three cards.
# C2 is one value of 89 characters, ten eight-character symbols; it is ten terms
# and not fifty because IFOX00 rejects an expression outside conditional assembly
# past 20 terms (IFO168), which the first version of this fixture found the hard
# way. L1 and L2 hold the generated LENGTH, so the check covers the counter and
# not only the bytes.
#   main f1334fc   L1=x'80'  D2=x'24' + Undefined symbol
#   IFOX00, this   L1=x'C0'  D2=x'37'
# substrcat is the #273 oracle: a SUBSTRING ends its term, so a term following
# it is concatenated with no period between them. The period separates two terms
# that would otherwise run together; after a closing parenthesis there is nothing
# to run together. as370 required it and dropped everything after the substring.
# IBM's USS macros pad a counter into a generated name exactly this way, and the
# counter is the part that was dropped -- so every generated block got the SAME
# name and every A(...) pointing at one resolved to the same place or to zero.
# C4's counter is four digits so the LENGTH of the second part varies: a fix that
# appends one character passes C1..C3 and fails here. C5 is the control, the same
# concatenation written WITH the period.
# Found through a third witness rather than through the oracle: IBM's shipped
# DLIB object and IFOX00 agree and as370 differs, which is the only way to settle
# a divergence where neither assembler says anything.
#   main 0e097a8   0000000 0000000 000000 0000   0009
#   IFOX00, this   00000000 00000007 00000042 00001234   0009
# usingexpr is the #275 oracle: a USING operand that BEGINS with `*' is an
# expression. `*' alone is the location counter; `*+8' is an expression that
# starts with it, and as370 tested only the first character, took the bare
# counter and threw the rest away. `USING *+8,R15' is the ordinary way to
# establish addressability past a BALR and its save area, so the base sat 8 bytes
# low and every displacement through that register came out 8 too high -- at rc 0
# with no diagnostic, in either assembler. IGG019GC and IGG019GD carry it and
# both become byte-identical.
# C3 goes the other way (*-24) so a fix that only handles `+' fails; C4 is the
# bare `*' and C5 a symbol expression, both of which were always right.
#   main 0e097a8   F008 F00C 0000(IFO209) D000 C000
#   IFOX00, this   F000 F004 E00C         D000 C000
# orglen is the #279 oracle: the counter an ORG SETS extends the section, not
# only the one it left behind. `ORG *+200' as a maintenance area at the end of a
# CSECT reserves the space and emits no TXT at all, and as370 tracked the section
# high-water mark from DS/DC alone -- so the section stayed 200 bytes short and
# the NEXT section moved forward by the same 200. Two wrong ESD entries and every
# reference into the second section wrong with them, at rc 0. IEHINITT carries it.
# T3 is a BACKWARD ORG, which must not shrink anything; T4 is the bare ORG, which
# already returned to the high-water mark and must stay where it was.
#   main 2a1505c   T1 len 000001  T2 at 000008
#   IFOX00, this   T1 len 0000C9  T2 at 0000D0
# sectlen is the #281 oracle: the section high-water mark has to be raised in
# PASS 1 too. It was raised by DS/DC and by put(), and put() runs only in pass 2,
# so a control section ending in MACHINE INSTRUCTIONS measured only to its last
# DS/DC when assign_origins() chained the next one -- and the two sections
# OVERLAPPED. Its own ESD length was right the whole time, because that comes
# from pass 2; only the next section's origin was wrong, which is why nothing
# reading one section's bytes could see it. AMASPZAP's AMASZDMP ends 332 bytes
# past its last DS and AMASZCON sat 332 bytes inside it. Its IMAGE goes from
# 7,577 differing bytes to none here; its deck still differs because the text is
# filed under the wrong ESD entry, which is a second defect in the same module.
# T3 ends on a CCW -- the same gap on a different path. T5 ends on a DC and is
# the control.
#   main 2a1505c   T1 len 000008  T2 at 000008
#   IFOX00, this   T1 len 00000C  T2 at 000010
# esdvsect is the #281 oracle: a CSECT whose name already has an ER from V().
# s->esdid feeds cur_sect_esdid and so the ESDID on the TXT card, and the
# assignment took the FIRST entry, resting on "a section's SD is registered
# before any ER for the same name". That stops being true the moment the name is
# REFERENCED first: `DC V(B)' ahead of `B CSECT' registers B's ER first, and B's
# whole TXT was filed under it. The ESD itself was right the whole time -- both
# entries present, right types, lengths and origin -- so only the TXT card named
# the wrong section, and no comparison of one section's bytes could see it.
# C is the control in the usual order, CSECT first and V() after; EXT is a real
# external that never becomes a section and whose ER must not move.
#   main 69f65dd   B's TXT under the ER's id
#   IFOX00, this   under the SD's
# ldentry is the #285 oracle: a DEFINITION outranks a lingering ER type. The
# sibling of #281 one level down -- there the ER won the section's ESDID, here it
# wins the symbol's TYPE. Every S_ER assignment is guarded by `if (!s->defined)',
# so the type is only ever set while the symbol is undefined, and it is never
# taken back when the definition arrives; assign_origins skipped such symbols, so
# the LD entry carried the section-relative value with no origin added.
# B sits in a LATER section -- only then do offset and origin separate at all --
# and the two numbers are deliberately different (24 against 16), so the result
# says WHICH of them is missing. D is an ENTRY with no V() ahead of it.
#   main 2c01e89   LD B 000018
#   IFOX00, this   LD B 000028
# endstop is the #288 oracle: END ends the assembly. Cards after the first END
# are not read, not listed and not assembled, and as370 read straight on.
# Not a technicality -- the MVSBLD tree has modules with a SECOND module's source
# appended behind the first END, and as370 assembled both into one object:
# ISTINCU7 came out with three control sections and 2,269 bytes where IFOX00 has
# one and 210, because IKJEGAPL is defined 1,100 cards past the END.
# B's section must be ABSENT from the ESD, not merely empty, which is why this
# one compares the whole deck rather than particular bytes.
#   main 87cdac3   two sections, 4 cards
#   IFOX00, this   one section, 3 cards
# emptyopnd is the #295 oracle: an operand that substitutes to NOTHING stays
# empty. as370 substituted the whole card and re-parsed it, and parse() cannot
# tell `INNER          REMARK HERE' -- an operand that vanished -- from a card
# written that way, so it read the remark's first word as the operand.
# BLSCAMMM calls `BLSCAMM1 &DYRB(2)         COUNT FLAGS1 ENTRIES' with a &DYRB
# that is not a sublist, so &DYRB(2) is null and the counting macro was handed the
# string COUNT: one element instead of none, a loop that must not run, and an
# MNOTE from a macro complaining about input we invented.
# The fixture reports K' rather than the text, so the DECK carries the answer.
#   main 500cefe   06 06 02   (K'REMARK, K'SECOND, K'AL)
#   IFOX00, this   00 00 02
# brmnem is the #298 oracle: the BR forms of BNP and BNM. Their BC forms were in
# the table and their BR counterparts were not -- the same masks, 13 and 11.
# IGG0203A and IGC0009D use them and as370 said `Undefined operation code' where
# IFOX00 is clean. The other ten BR forms stand beside them as the control: a mask
# transposed while adding these two shows up here rather than in the tree.
#   main b13ffa5   Undefined operation code - BNPR, BNMR
#   IFOX00, this   07DE 07BE
# subattr is the #300 oracle: an attribute apostrophe inside a SUBLIST. The
# sublist readers are the fourth pair of eyes on this syntax -- parse() got it in
# #182, split_card() in #183, dc_split() in #218 -- and never had it.
# `ENQ (SYSZPSWD,,E,L'JFCBDSNM,SYSTEM),MF=L' counted FOUR elements where IFOX00
# counts five, and element 4 came back as the single character `L' with the rest
# of the list swallowed, so the macro emitted SYSTEM as a symbol rather than as a
# scope. Measured through K'/N' and not the text: a value that itself contains an
# apostrophe takes apart the MNOTE you substitute it into, which is what the first
# version of this probe demonstrated instead of the defect.
#   main 621a8db   04 01 01 00
#   IFOX00, this   05 01 03 06
# genblank is the #302 oracle and the mirror of #295: a BLANK in a generated
# statement does not end the operand field. IFOX00 fixes the field boundaries on
# the MODEL card and substitutes into them, so a variable whose value is a blank
# stays inside the operand; as370 re-parsed the substituted text and stopped
# there. IFDCOM generates `IFDPF1 &V,&X,&Z,&S' with &Z a single blank, and as370
# lost BOTH remaining operands -- &S empty, an AIF on it took the wrong branch,
# and PARTITEM was never defined, reported 400 cards later as an undefined symbol.
# Same root as #295: the boundaries belong to the model card, not to the result.
#   main 30654d5   K'&C = 0, &D empty
#   IFOX00, this   K'&C = 1, &D = MVM22
# align is the #323 oracle: IFO220 ALIGNMENT ERROR, a warning IFOX00 issues and
# as370 did not. It is about the ADDRESS, not the encoding -- the instruction
# assembles unchanged -- which is why all fourteen modules carrying it had a
# byte-identical deck and disagreed only on the return code.
# The fixture is half negatives, and they are the half that matters:
#   4  L 4,7(,9)   explicit base -- the runtime address is not known here and
#                  IFOX00 does not check it, however odd the displacement.
#   5  IC 5,ODDF   an instruction with no alignment requirement at all.
#   6  BXLE 6,8,LOOP  a BRANCH TARGET rather than a data reference. This one is
#                  in the fixture because the first version of the rule got it
#                  wrong and the gate said so: BXH and BXLE in the table cost 95
#                  modules and 188 diagnostics, and every one of the 95 was one
#                  of those two mnemonics and nothing else.
# IGC017 in the corpus is exactly the pair -- one symbol operand, one explicit
# base, both odd, and only the symbol flagged. Without it the rule "the address
# is odd" over-predicts and still looks right on the other thirteen modules.
#   7ef4000        silent, rc 0
#   IFOX00, this   statements 13 and 17 flagged, rc 4, deck unchanged
# pool is the NEGATIVE control for #317, and it is in the corpus because it
# reproduced nothing. Sixteen modules had a literal pool N bytes short with every
# later displacement exactly N lower, and the obvious reading was alignment
# padding inside the pool -- IFOX00 aligning =A/=F on a fullword and =H on a
# halfword where as370 packed them. This fixture was built to show that: mixed
# widths =A =C =D =F =H =X, referenced in a deliberately awkward order so a pool
# that merely follows first-reference order cannot match one that groups by size.
# Both assemblers produced the SAME pool, byte for byte.
# That negative is what said the segmenting was already right and sent the search
# to the literal LENGTHS instead, where #317 was. It is kept so the next person
# reading #317 can see that the padding hypothesis was tested and not merely
# skipped -- and it still guards the segmenting it happened to prove correct.
# litlist is the #331 oracle: a LIST of nominal values in a literal. `=F'-8,4''
# is eight bytes, two fullwords, and as370 sized it at four and emitted only the
# -8 -- so the 4 was simply absent from the pool and every literal behind it
# moved. IFNX4M and IFNX4T came out four bytes short from that.
# The A/V/Y arm has always split its list and P/Z gained one with #329; F and H
# were the two arms left, which is the pattern worth noticing: the same missing
# capability, found three times in three separate arms of one dispatch.
# The three F shapes here are the ones the macro libraries actually use --
# =F'-8,4', =F'252,-4', =F'128,4,128'. Measured across MVSBLD and the macro
# libraries: no float literal carries a list anywhere, so E/D/L is left alone on
# evidence rather than on symmetry.
#   fb621ad        =F'-8,4' four bytes, the 4 missing
#   IFOX00, this   every literal equals its DC twin
# emptydc is the #338 oracle: a DC whose nominal value is EMPTY -- the quotes
# are written and nothing is between them. IEDHJN takes a substring of an empty
# &SYSPARM, and MODID's &LABELC substitutes to nothing, so both generate cards
# like `DC CL8'''' and `DC X''''. IFOX00 calls that a syntax error and reserves
# NOTHING; as370 took it in silence and reserved the type's default length, so
# every symbol behind it moved. IECVOID was +8 bytes from one such card.
# One card per type, because the message is not uniform and guessing which half
# gets which would have been wrong for three of them:
#   X C B P Z -> IFO178      F H E -> IFO255      A() -> IFO234
# and every one of them reserves nothing -- MARK sits at 0 in IFOX00's listing
# with nine rejected constants in front of it.
# The A() case is in the fixture because the first version of the fix handled
# only the quoted forms, and the fixture's own deck comparison caught the four
# bytes it still emitted.
#   b67af3d        no diagnostic at all, 14 bytes reserved
#   IFOX00, this   9 flagged, deck byte-identical
# actr is the #336 oracle. ACTR bounds the conditional-assembly LOOPS and as370
# had none at all -- it skipped the statement and used a flat 100,000-STATEMENT
# guard instead, which is a different thing and silently cut a macro in half.
# IFCSXXXF's ITEMSORT sets `ACTR 200000' to heapsort a 624-entry table. It hit
# the guard three times, left the table part-sorted, and never reached the tail
# where &ITEMITR and &ITEMMDX are assigned -- so ITEMFIND's binary search failed
# on names that ARE in the table, and the module came out rc 20 against 0.
# Three loops pin the whole rule in one assembly:
#   UNDER  4000 branches, no ACTR    completes
#   OVER   4200 branches, no ACTR    IFO118, so the default is between the two
#   RAISED 5000 branches, ACTR 20000 completes
# The middle one is why the default is a measurement here and not a citation:
# 4096 was the number I believed, and the fixture is what makes it checkable.
# The message number is measured too -- IFO118, not the IFO063 the first version
# of the diagnostic claimed.
#   8ad1ca6        no IFO118 at all, all three loops run to completion
#   IFOX00, this   one statement flagged, deck byte-identical
# litpz is the #329 oracle: a packed or zoned LITERAL. lit_classify() had no arm
# for P or Z at all, so `=P'0'' fell into the default and reserved FOUR bytes
# where it is one, X'0C'. That is not only three bytes too many: the pool is
# segmented by the alignment the length implies, so a 4-byte P sorts into the
# fullword group and every literal behind it moves. BNGTLOCL and BNGTRMOT each
# carry two, and came out nine bytes long with 4,568 and 7,628 bytes differing.
# The emission needed the same care: emit_decimal() rejects any character that
# is not a digit or a point, the closing quote included, so handing it `q + 1'
# sized every packed literal at 1 byte and emitted nothing -- right for P'0' by
# accident and wrong for anything longer. It gets the bare value now, the way
# the DC path hands it one.
# Every literal here is paired with its own DC twin in the same assembly, which
# is what makes the fixture readable years later: the DC form was already right,
# so a difference between the two cannot be the pool, the alignment or the
# ordering. PL3 and ZL2 are in it because an explicit length takes a different
# route through emit_decimal than a natural one.
#   ff783f6        =P'0' four bytes, no value written
#   IFOX00, this   every literal equals its DC twin
# adcon is the #343 oracle: an address constant written in extra parentheses.
# `DC A((SYM))' always had the right VALUE -- expr_val_full evaluates it -- and
# no RLD entry at all, because both scanners that find the relocation target,
# reloc_sym() and expr_sect_terms(), skipped a parenthesised group whole.
# The rule is #247's and was already right in resolve(): a leading '(' is a
# GROUP whose terms belong to the expression, one that FOLLOWS a complete term
# is a subscript and does not. These two skipped either way.
# IGC0E05A's PDR macro writes two such constants and its deck was exactly two
# RLD entries short with the TXT byte-identical, which is why it presented as an
# RLD defect of its own.
# Half the fixture is the half that must NOT change:
#   4  A((ABS))      grouped but ABSOLUTE -- no relocation is correct, and 38
#                    MVSBLD modules write exactly this shape and are identical
#   5  A((TGT-TGT))  a difference, likewise absolute
#   6  L 1,TGT(2)    a SUBSCRIPT, not a group -- the half that keeps skipping
#   8250810        RLD 8 bytes, one entry for three A-constants
#   IFOX00, this   RLD 16 bytes, three entries, deck byte-identical
# litscale is the #327 oracle: a scale modifier on a LITERAL. lit_classify()
# never parsed one, so `=FS3'65535'' assembled as 65535 where the identical DC
# constant gave 65535 x 2**3 = X'0007FFF8'.
# The fixture carries each literal's own DC twin in the same assembly, and that
# pairing is the whole design: the DC form was already right, so a difference
# between the two cannot be the pool, the alignment or the ordering, and the
# reader does not have to take the issue's word for where the defect was.
#   bfd6c3a        =FS3'65535' -> 0000FFFF, DC FS3'65535' -> 0007FFF8
#   IFOX00, this   both 0007FFF8
# litdup is the #317 oracle: a duplication factor in a LITERAL. `=8X'0F'' is
# eight bytes, and as370 skipped the factor entirely -- one byte. That is not
# merely a short literal: the pool is segmented by lenalgn(size), so a literal of
# the wrong length also lands in the wrong SEGMENT and everything behind it
# moves. It is why sixteen modules came out N bytes short with every later
# displacement exactly N lower, and seven more had the right total length with
# the wrong order inside it.
# The fixture puts the factor on four types (X, C, F twice over) among plain
# literals, so both halves are visible: =8X'0F' has to be eight bytes AND has to
# sort into the 8-byte segment ahead of the =F' that was written before it.
#   main 2f90d47   deck differs, same total size
#   IFOX00, this   byte-identical
# litdupexpr is the #527 oracle: the same factor written as an EXPRESSION in
# parentheses, `=(2*2)F'7''. Only digits were read, so `(' became the type and
# the literal fell into the default arm: one fullword of zeros, which also sorted
# behind =2F'9' and moved that literal's displacement. The second literal is the
# control that makes the order visible, not only the size.
#   main 452bf49   5810F010 5820F008, pool 9 9 0
#   IFOX00, this   5810F008 5820F018, pool 7x4 9x2 (JOB00283)
# repro is the #314 oracle. REPRO punches the card AFTER it into the object deck
# exactly as it stands, and does not assemble it; as370 had no such operation at
# all, so ICAPRTBL's three cards of IPL text drew `undefined operation code' and
# the module came out three cards short.
# The fixture asks the question the manual does not settle -- WHERE the card
# lands -- with one REPRO ahead of the CSECT and two among the DCs. IFOX00's
# answer: before the ESD block if it precedes the first control section, else
# between TXT cards, ENDING the one that is open. Three DCs that would share a
# single TXT card come out as three cards with a punched card between each pair,
# and the punched cards carry no sequence number nor advance the deck's.
#   f6b5123        3 x undefined operation code, cards missing
#   IFOX00, this   deck byte-identical, 8 cards in that order
# ovlattr is the #312 oracle, and the FOURTH place an attribute apostrophe has
# opened a quoted body: parse() (#149), join_cont() (#184), the sublist scanners
# (#300) and now has_overlong_term(). `L'' is an attribute and what follows it is
# a symbol; `X'' opens a body. Toggling on both desynchronises the state, and the
# next literal is what it reaches: in `CLC FLD-D(L'FLD,3),=X'FF00000000000000''
# the hex digits ended up outside any quote, sixteen alphanumerics read as one
# symbol, and IFO236 zeroed an instruction IFOX00 assembles (IGC0001I).
# Case 4 is the control that keeps the fix honest: X' must still quote, so
# `=X'FF00'' stays a body and not a symbol. A version that simply stopped
# toggling would pass cases 1 to 3 and fail this one.
#   f6b5123        IFO236, instruction zeroed
#   IFOX00, this   deck byte-identical
# selfdup is the #310 oracle: a DC's name field is defined BEFORE its operand is
# evaluated, so the duplication factor may name the statement's own label -- the
# pad-to-N idiom, `PATCH DC (4096-(PATCH-ERP1))X'00''. as370 evaluated the factor
# first, so the symbol was not yet defined: IFO231, then IFO217 for good measure,
# and no storage reserved. IGE0000I and IGE0002A write exactly that and IFOX00
# assembles both at rc 0.
# The fixture pads TWICE behind different run-ups, so a wrong answer cannot be a
# constant that happens to fit the first one, and it ends with DC AL1 of the two
# lengths and the total -- values, not just an rc.
#   main f1a3d30   IFO231 + IFO217, nothing reserved
#   IFOX00, this   PATCH x'0A', PATCH2 x'54', AL1 bytes 0A 14 30
# csect_resume{,2,3} are the #136 oracles: a resumed control section keeps its
# OWN counter, origins are chained from the FINAL lengths, and the END
# literal pool counts toward the first section's length before the later
# ones are placed behind it. Nothing else in this corpus resumes a section.
# usingparen / usingparenpc are the #364 oracles: a USING whose base operand
# is PARENTHESISED. Both halves of the statement read it wrongly -- the value
# through expr_val's leading-'(' subscript guard, the SECTION through a name
# scan that stops on the same '(' and then looks up "" (the unnamed private
# code). Each module writes the SAME expression twice, parenthesised and not,
# so the two instructions must assemble alike whatever the addresses are; the
# second module carries private code before the first CSECT, because without
# it sym_find("") answers nothing and the section half is invisible.
#   main 4ca0353     5810 2050 / 5810 2040, and 0000 0000 at rc 8
#   IFOX00, this     both forms alike, silent, rc 0 (JOB00304, JOB00305)
# rldorg is the #366 oracle: RLD entries are ordered by ADDRESS inside their
# (R,P) group, not by the order the assembler met them. The ORGs fill the two
# tables out of address order the way IFFAHA16's 256-word branch table does;
# the second table is V-cons, because the V path shares the same sort and a fix
# that reached only A-cons would pass the first table and fail the second. The
# two groups must also stay in the order they already have -- that is the
# control against sorting globally by address, which would merge them.
#   main e53f404      A-cons 00C 004 008 000, V-cons 014 010 (emission order)
#   IFOX00, this      000 004 008 00C then 010 014, groups unmoved
for s in sample1 sample2 sample3 sample4 sample5 sample6 sample7 sample8 sample9 sample10 \
         csect_resume csect_resume2 csect_resume3 \
         basereg basereg2 tattr_selfdef amp_subst subst_cont \
         amp_fold amp_selfdef len_attr equsect contparen attrapos rldlen \
         contattr cmprule absusing equlen esdself ssomit ssb1 entsd \
         xsectrel dcattr equparen attre cnop aifcond eququote bitlen relop \
         rxparen lenattr contrem spmrr dcvlist scale setctype \
         sublist logop collate usingmul stmtlen macbuf setc_len95 dcvals \
         substrcat usingexpr orglen sectlen esdvsect ldentry \
         endstop emptyopnd brmnem subattr genblank selfdup ovlattr repro \
         litdup pool contsev align blankcont litscale litpz litlist reproc72 \
         adcon aliasext attrdup regexpr sconabs fpopc droplist \
         tattr_expr endpool dsectpool blank_csect usingparen usingparenpc \
         rldorg attrundef equtype equtypegen equtypegen2 absssub absrx litdupexpr \
         titlepage titlegen titlelong printgen spacelist spacelines gencont; do
    ./as370 "tests/$s.s" $MACLIB -o "/tmp/$s.obj" >/dev/null 2>&1
    # "Assembled" is RC < 8, the way JCL's COND=(8,LT) let a warned assembly go
    # on to the linkage editor. It matters since #72: sample8/9 expand GETMAIN,
    # and libc370's vendored sysmac/getmain.macro carries a card whose UTF-8
    # transcription of `||` (two bytes per character) pushes it past column 72,
    # so the continuation rule warns at severity 4 on a card that is 80 bytes --
    # and blank in column 72 -- in the EBCDIC member it was copied from.
    [ $? -lt 8 ] || { echo "$s: ASSEMBLE FAILED"; fail=1; continue; }
    ref="tests/ref/$s.obj"
    mysz=$(wc -c < "/tmp/$s.obj"); refsz=$(wc -c < "$ref")
    # both decks end in a single END card (differs only in the optional IDR);
    # require equal deck size so a spurious/missing trailing card is caught, then
    # compare every card before END byte-for-byte.
    if [ "$mysz" != "$refsz" ]; then echo "$s: MISMATCH (deck $mysz vs $refsz bytes)"; fail=1; continue; fi
    nbe=$(( (refsz / 80 - 1) * 80 ))
    head -c "$nbe" "/tmp/$s.obj" > /tmp/_a.$$; head -c "$nbe" "$ref" > /tmp/_b.$$
    if cmp -s /tmp/_a.$$ /tmp/_b.$$; then echo "$s: OK (== IFOX00)"; else echo "$s: MISMATCH"; fail=1; fi
done
rm -f /tmp/_a.$$ /tmp/_b.$$

# --- issue #144: T' of a symbol, answered by the open-code look-ahead --------
# The reference is a LISTING, not a deck: the fixture's macro emits OK per case
# and the IFOX listing shows 17 expansions, all OK. A deck comparison would not
# show which case failed, only that the bytes differ.
./as370 tests/tattr_symbol.s -a -o /dev/null 2>/dev/null \
    | grep -E "^[0-9A-F]{6} .*[0-9]+\+" | grep -oE "C'(OK |BAD)'" > /tmp/_tsym.$$
nok=$(grep -c "OK " /tmp/_tsym.$$ || true); nbad=$(grep -c "BAD" /tmp/_tsym.$$ || true)
if [ "$nok" = "17" ] && [ "$nbad" = "0" ]; then echo "tattr_symbol: OK (17/17 == IFOX00)"
else echo "tattr_symbol: MISMATCH ($nok ok, $nbad bad; IFOX00 has 17 ok, 0 bad)"; fail=1; fi
rm -f /tmp/_tsym.$$

# tattr_literal: the same attribute written OUT rather than reached through a
# macro parameter -- tattr_symbol only ever exercises T'&CC, and the evaluation
# took a different branch for a literal T'SF. Five cases, open code and macro
# body, IFOX00 rc=0.
./as370 tests/tattr_literal.s -a -o /dev/null 2>/dev/null \
    | grep -E "^[0-9A-F]{6} " | grep -oE "C'(OK |BAD)'" > /tmp/_tlit.$$
nok=$(grep -c "OK " /tmp/_tlit.$$ || true); nbad=$(grep -c "BAD" /tmp/_tlit.$$ || true)
if [ "$nok" = "5" ] && [ "$nbad" = "0" ]; then echo "tattr_literal: OK (5/5 == IFOX00)"
else echo "tattr_literal: MISMATCH ($nok ok, $nbad bad; IFOX00 has 5 ok, 0 bad)"; fail=1; fi
rm -f /tmp/_tlit.$$

# --- issue #149, second half: split_card() needs the same guard -------------
# The deck cannot see this one -- it is identical either way, which is why the
# check is on the LISTING. split_card() feeds the field-aware substitution, and
# the remarks field is left verbatim (#141). Without `inq ||' the closing quote
# of a string ending in an attribute letter reads as an attribute apostrophe, the
# operand field swallows the remark, and &X in the remark gets SUBSTITUTED --
# as370 then emits a generated statement where IFOX00 emits none.
# 'N' is an attribute letter, 'M' is not, so the second card is the control.
# Reference: tests/listref/ifox-listing-attrapos_remark.txt (IFOX00, rc 0,
# both remarks verbatim, no generated statement).
./as370 tests/attrapos_remark.s -a -o /dev/null > /tmp/_ar.$$ 2>&1
arbad=0
[ "$(grep -c "BEMERKUNG &X ENDE" /tmp/_ar.$$)" = "2" ] || arbad=1   # both remarks verbatim
grep -q "BEMERKUNG WERT ENDE" /tmp/_ar.$$ && arbad=1               # neither substituted
grep -qE "^[0-9A-F]{6} .*[0-9]+\+" /tmp/_ar.$$ && arbad=1          # no generated statement
if [ "$arbad" = "0" ]; then echo "attrapos_remark: OK (== IFOX00 -- remarks not substituted)"
else echo "attrapos_remark: MISMATCH (see /tmp/_ar.$$)"; fail=1; fi
rm -f /tmp/_ar.$$

# --- issue #177: USING is keyed by base register ----------------------------
# A second USING on a register REPLACES the first. The fixture places the
# replacement ABOVE the referenced symbol, so "replace" and "append" disagree:
# IFOX00 cannot resolve A and gives IFO209 + 0000 0000 at rc 8, where appending
# resolves it against the dead entry and assembles 5810 C000 in silence.
# The other two loads are the counter-check -- a replacement that reaches too
# far breaks them: L 2,HIGH must use the NEW domain, and L 3,A must work again
# after DROP + re-USING. Reference: tests/listref/ifox-listing-usingkey.txt.
./as370 tests/usingkey.s -a -o /dev/null > /tmp/_uk.$$ 2>&1
ukbad=0
grep -qE "^000004 0000 0000" /tmp/_uk.$$ || ukbad=1      # replaced: A unaddressable
grep -qE "^000008 5820 C000" /tmp/_uk.$$ || ukbad=1      # the new domain resolves
grep -qE "^00000C 5830 C000" /tmp/_uk.$$ || ukbad=1      # DROP + re-USING resolves
grep -q "Addressability error" /tmp/_uk.$$ || ukbad=1    # and it is diagnosed
if [ "$ukbad" = "0" ]; then echo "usingkey: OK (== IFOX00 -- USING replaces per register)"
else echo "usingkey: MISMATCH (see /tmp/_uk.$$)"; fail=1; fi
rm -f /tmp/_uk.$$

# --- issue #12: RS/SI/S empty-index operand rejection -----------------------
# D2(,B2) (or D2(X2,B2)) on an RS/SI/S storage operand has no index field;
# IFOX00 rejects it (ERR216, severity 12). as370 must reject it too rather than
# silently emit base 0. The correct D(B) form -- and the RX D(,B) form, which
# DOES have an index field -- must still assemble.
if ./as370 tests/rs_badidx.s -o /tmp/_rsbad.obj >/tmp/_rsbad.out 2>&1; then
    echo "rs_badidx: NOT REJECTED (expected RC 12)"; fail=1
elif ! grep -q "Illegal operand format" /tmp/_rsbad.out; then
    echo "rs_badidx: rejected but no diagnostic emitted"; fail=1
else
    echo "rs_badidx: OK (rejected -- RS D(,B) flagged)"
fi
if ./as370 tests/rs_goodidx.s -o /tmp/_rsgood.obj >/dev/null 2>&1 &&
   od -An -tx1 /tmp/_rsgood.obj | tr -d ' \n' | grep -q '980cd014' &&
   od -An -tx1 /tmp/_rsgood.obj | tr -d ' \n' | grep -q '58e0d00c'; then
    echo "rs_goodidx: OK (RS D(B)=980CD014, RX D(,B)=58E0D00C)"
else
    echo "rs_goodidx: FAIL (valid RS/RX operands must assemble)"; fail=1
fi
rm -f /tmp/_rsbad.obj /tmp/_rsbad.out /tmp/_rsgood.obj

# --- issue #18: relocatable displacement with an explicit base --------------
# SYM(Rn) where SYM is relocatable (a DSECT/section symbol) and Rn is explicit
# is an addressability error: IFOX00 rejects it (IFO228, severity 8) and
# assembles the whole instruction as zero. Only the implicit form SYM(len) --
# where the assembler picks the base from a USING -- may be relocatable.
# as370 used to emit SYM - <active USING base>, a silently wrong displacement.
# reloc_disp.s exercises the shape in all five operand formats that carry a
# storage operand (RX/RS/SI/SS and the 2-byte-opcode S format STCK/SPKA); its
# expected bytes were pinned against real IFOX00 on MVS 3.8j (IFOXTST/JOB00229).
# as370 must reject (RC 8) and zero each flagged instruction, while the four
# legal forms stay byte-identical:
#   LA  1,LAB(2)            implicit D(X), base from USING   -> 4112 C02E
#   STCK LAB               implicit S, base from USING       -> B205 C02E
#   MVC LAB(8),0(3)         implicit length, base from USING -> D207 C02E 3000
#   MVC FLD-MYDS(8,2),0(3)  absolute difference              -> D207 2028 3000
# The object deck concatenates the six flagged instructions zeroed (RX/RS/SI 4B,
# SS 6B, STCK/SPKA 4B), then the four legal instructions above.
if ./as370 tests/reloc_disp.s -o /tmp/_reld.obj >/tmp/_reld.out 2>&1; then
    echo "reloc_disp: NOT REJECTED (expected RC 8)"; fail=1
elif [ $? -ne 8 ]; then
    echo "reloc_disp: rejected but RC != 8"; fail=1
elif [ "$(grep -c 'Relocatable displacement in machine instruction' /tmp/_reld.out)" != 6 ]; then
    echo "reloc_disp: expected 6 IFO228 diagnostics (RX/RS/SI/SS/STCK/SPKA), got $(grep -c 'Relocatable displacement' /tmp/_reld.out)"; fail=1
else
    txt=$(od -An -tx1 /tmp/_reld.obj | tr -d ' \n')
    # the six flagged instructions zeroed (RX/RS/SI 4B + SS 6B + STCK/SPKA 4B =
    # 26 bytes = 52 hex zeros), in order, followed by the four legal forms
    want="$(printf '%052d' 0)4112c02eb205c02ed207c02e3000d20720283000"
    if echo "$txt" | grep -q "$want"; then
        echo "reloc_disp: OK (RX/RS/SI/SS/S IFO228 zeroed; legal LA/STCK/MVC forms byte-identical to IFOX00)"
    else
        echo "reloc_disp: FAIL (object deck not byte-identical to IFOX00)"
        echo "  want ...$want"; echo "  got  $txt"; fail=1
    fi
fi
rm -f /tmp/_reld.obj /tmp/_reld.out

# --- issue #21: relocatable implicit-base operand with no covering USING ------
# A relocatable operand addressed implicitly (base chosen from a USING) resolves
# iff its own section has a USING in range, else IFO209 (severity 8, instruction
# zeroed, ADDR 0). as370 used to resolve it through a cross-section USING (:361)
# or emit base 0 (:363). reloc_addr.s pins this against real IFOX00 (JOB00233):
#   reject -> IFO209 zeroed: 1 LABX(:363) 2 =F'7'(literal) 5 FLDX(:361) 6 FLDX+8-8
#   resolve (unchanged):     3 LABX+4-4  4 =F'9'  7 FLDX+8-8 via r13  8 FLDX via r13
# Instructions in source order (RX, 4 bytes): zeroed,zeroed,5810C020,5810C02C,
# zeroed,zeroed,5810D028,5810D028.
RA_CODE=00000000000000005810c0205810c02c00000000000000005810d0285810d028
if ./as370 tests/reloc_addr.s -o /tmp/_ra.obj >/tmp/_ra.out 2>&1; then
    echo "reloc_addr: NOT REJECTED (expected RC 8)"; fail=1
elif [ $? -ne 8 ]; then
    echo "reloc_addr: rejected but RC != 8"; fail=1
elif [ "$(grep -c 'Addressability error' /tmp/_ra.out)" != 4 ]; then
    echo "reloc_addr: expected 4 IFO209 diagnostics, got $(grep -c 'Addressability error' /tmp/_ra.out)"; fail=1
elif ! od -An -tx1 /tmp/_ra.obj | tr -d ' \n' | grep -q "$RA_CODE"; then
    echo "reloc_addr: FAIL object deck differs from IFOX00"; fail=1
else
    echo "reloc_addr: OK (IFO209 rejected + zeroed; resolves byte-identical to IFOX00)"
fi
# case-(b) tripwire, shown explicitly: stmt 7 (FLDX+8-8 via r13) is the SAME
# operand as stmt 6 but addressable only because r13->MYDS is active. It must
# RESOLVE to 5810 D028; a flip to IFO209 means expr_sect and the USING section
# disagree on a same-section compound -- the fix is wrong, not the test.
if od -An -tx1 /tmp/_ra.obj 2>/dev/null | tr -d ' \n' | grep -q '5810d028'; then
    echo "reloc_addr: OK stmt7 case-(b) tripwire  FLDX+8-8 via r13 = 5810 D028  RESOLVES"
else
    echo "reloc_addr: FAIL stmt7 case-(b) tripwire flipped -- same-section compound rejected"; fail=1
fi
rm -f /tmp/_ra.obj /tmp/_ra.out

# --- issue #20: over-length symbol diagnosed, not silently truncated ---------
# A symbol longer than 8 characters exceeds the MVS object-deck (ESD) name
# limit. as370 used to store it truncated on insert while comparing the full
# name on lookup, so two distinct names sharing their first 8 characters
# (PREFIXAB1/PREFIXAB2 -> PREFIXAB) both landed on one ESD entry with no
# diagnostic (rc=0) -- a silent mislinkage. IFOX00 rejects an over-length symbol
# (ERR187, severity 8); as370 must too. overlong_sym.s is the issue reproducer
# (two ENTRY names colliding on their first 8 chars); expect RC 8 and one ERR187
# per distinct over-length ENTRY operand (2). NB: the two DC labels (PREFIXAB1/
# PREFIXAB2) are ALSO over-length name fields and are separately flagged by the
# #32 name-field diagnostic, so match ERR187's own message, not the shared
# "Symbol longer than 8 characters" prefix.
if ./as370 tests/overlong_sym.s -o /tmp/_ovl.obj >/tmp/_ovl.out 2>&1; then
    echo "overlong_sym: NOT REJECTED (expected RC 8)"; fail=1
elif [ $? -ne 8 ]; then
    echo "overlong_sym: rejected but RC != 8"; fail=1
elif [ "$(grep -c 'MVS external names are limited to 8' /tmp/_ovl.out)" != 2 ]; then
    echo "overlong_sym: expected 2 ERR187 (external) diagnostics, got $(grep -c 'MVS external names are limited to 8' /tmp/_ovl.out)"; fail=1
else
    echo "overlong_sym: OK (over-length ENTRY names flagged ERR187, not silently truncated)"
fi
rm -f /tmp/_ovl.obj /tmp/_ovl.out
# boundary control: an exactly-8-char external name must still assemble clean.
printf 'OK8TEST  CSECT\n         ENTRY PREFIXAB\nPREFIXAB DC     F%s1%s\n         END\n' "'" "'" > /tmp/_ok8.s
if ./as370 /tmp/_ok8.s -o /tmp/_ok8.obj >/dev/null 2>&1; then
    echo "overlong_sym: OK (8-char name PREFIXAB assembles clean -- no over-rejection)"
else
    echo "overlong_sym: FAIL (8-char name wrongly rejected)"; fail=1
fi
rm -f /tmp/_ok8.s /tmp/_ok8.obj

# --- issue #32: over-length ORDINARY symbol (local label / EQU name) ----------
# An ordinary symbol >8 chars is REJECTED by IFOX00, not truncated -- and via a
# different path than the ENTRY/EXTRN external (#20, ERR187): the NAME FIELD is
# illegal (IFO016, sev 8; symbol NOT entered, but storage still reserved) and an
# over-length symbol TERM in an operand is illegal (IFO236, sev 8; the whole
# instruction is zeroed -- IFOX does NOT truncate a reference to resolve it).
# Pinned against real IFOX00 (JOB00256, RC=8). PRE-FIX as370 assembled this RC=0
# and emitted a valid opcode over base/displacement 0 (L 1,LONGLABEL9 -> 5810
# 0000, a silent load from address 0); POST-FIX it must reject (RC 8) with 3
# name-field + 4 operand diagnostics, zeroing each flagged instruction, while
# the 8-char control L 2,EIGHTCHR stays 5820 F000.
if ./as370 tests/overlong_ordinary.s -o /tmp/_o32.obj >/tmp/_o32.out 2>&1; then
    echo "overlong_ordinary: NOT REJECTED (expected RC 8)"; fail=1
elif [ $? -ne 8 ]; then
    echo "overlong_ordinary: rejected but RC != 8"; fail=1
elif [ "$(grep -c 'in name field' /tmp/_o32.out)" != 3 ]; then
    echo "overlong_ordinary: expected 3 name-field (IFO016) diagnostics, got $(grep -c 'in name field' /tmp/_o32.out)"; fail=1
elif [ "$(grep -c 'in operand expression' /tmp/_o32.out)" != 4 ]; then
    echo "overlong_ordinary: expected 4 operand (IFO236) diagnostics, got $(grep -c 'in operand expression' /tmp/_o32.out)"; fail=1
else
    hex=$(od -An -tx1 /tmp/_o32.obj | tr -d ' \n')
    # the five instructions at offset 0x0C, in order: L 1,LONGLABEL9 (zeroed),
    # L 2,EIGHTCHR (resolves 5820F000), L 3,NINECHAR9 (zeroed), LA 4,BIGEQUNAME
    # (zeroed), L 5,EIGHTCHRX (zeroed).
    want=000000005820f000000000000000000000000000
    if echo "$hex" | grep -q "$want"; then
        echo "overlong_ordinary: OK (IFO016 name-field abandoned + IFO236 operand zeroed; 8-char control resolves, byte-pinned to IFOX00)"
    else
        echo "overlong_ordinary: FAIL (object bytes not as pinned to IFOX00)"; echo "  want ...$want"; echo "  got  $hex"; fail=1
    fi
fi
rm -f /tmp/_o32.obj /tmp/_o32.out

# --- issue #50: ENTRY with a comma-separated symbol list ---------------------
# IFOX00 accepts `ENTRY ALPHA,BETA` and emits one LD per symbol; as370 took the
# whole operand as a single name, so the list tripped the >8-character external
# check and the module did not assemble. There is no IFOX reference deck for the
# list form, so the assertion is an EQUIVALENCE: the list must produce exactly
# the deck the one-ENTRY-per-line spelling produces -- and that spelling is
# pinned to IFOX00 by sample2/3/7 above.
if ! ./as370 tests/entry_list.s -o /tmp/_e50a.obj >/dev/null 2>&1; then
    echo "entry_list: ASSEMBLE FAILED (ENTRY list rejected)"; fail=1
elif ! ./as370 tests/entry_list_1pl.s -o /tmp/_e50b.obj >/dev/null 2>&1; then
    echo "entry_list: ASSEMBLE FAILED (one-per-line control)"; fail=1
elif ! cmp -s /tmp/_e50a.obj /tmp/_e50b.obj; then
    echo "entry_list: MISMATCH (list form != one-ENTRY-per-line form)"; fail=1
else
    echo "entry_list: OK (4-symbol ENTRY == one-ENTRY-per-line deck)"
fi
# The one-per-line control is no longer pinned only through sample2/3/7: once the
# fixture's comment block was trimmed off column 72 (#72 -- IFOX00 read the
# over-long comment as continued and ate the CSECT card behind it), it assembles
# on the guest, and tests/ref/entry_list_1pl.obj is IFOX00's own deck for it.
eref=tests/ref/entry_list_1pl.obj
mysz=$(wc -c < /tmp/_e50b.obj); refsz=$(wc -c < "$eref")
if [ "$mysz" != "$refsz" ]; then
    echo "entry_list: MISMATCH against IFOX00 (deck $mysz vs $refsz bytes)"; fail=1
else
    nbe=$(( (refsz / 80 - 1) * 80 ))
    head -c "$nbe" /tmp/_e50b.obj > /tmp/_ea.$$; head -c "$nbe" "$eref" > /tmp/_eb.$$
    cmp -s /tmp/_ea.$$ /tmp/_eb.$$ \
        && echo "entry_list: OK (one-ENTRY-per-line deck == IFOX00)" \
        || { echo "entry_list: MISMATCH against IFOX00"; fail=1; }
    rm -f /tmp/_ea.$$ /tmp/_eb.$$
fi
rm -f /tmp/_e50a.obj /tmp/_e50b.obj
# EXTRN/WXTRN split the same way but were capped at 8 fields, and the splitter
# drops everything past its maximum without a diagnostic -- so the 9th and later
# symbols of a long EXTRN went missing silently (no ER, no message, RC 0). Ten
# symbols, no V-cons: a V-con would re-register the name by itself and mask it.
printf 'T        CSECT\n         EXTRN E1,E2,E3,E4,E5,E6,E7,E8,E9,E10\n         BR    14\n         END\n' > /tmp/_e50c.s
if ! ./as370 /tmp/_e50c.s -o /tmp/_e50c.obj >/dev/null 2>&1; then
    echo "entry_list: EXTRN 10-symbol ASSEMBLE FAILED"; fail=1
else
    # E9 (C5F9) and E10 (C5F1F0) in EBCDIC -- absent from the deck before the fix
    hex=$(od -An -tx1 /tmp/_e50c.obj | tr -d ' \n')
    if echo "$hex" | grep -q c5f9 && echo "$hex" | grep -q c5f1f0; then
        echo "entry_list: OK (EXTRN 9th/10th symbol reach the ESD -- no silent drop)"
    else
        echo "entry_list: FAIL (EXTRN past the 8th symbol still dropped)"; fail=1
    fi
fi
rm -f /tmp/_e50c.s /tmp/_e50c.obj
# A degenerate empty field (ENTRY A,,B) must not reach sym_get("") -- that name
# is the unnamed private-code section, so it would fabricate a phantom PC ESD
# entry. Same equivalence assertion: the deck must equal the one without the
# stray comma.
printf 'T        CSECT\n         ENTRY A,,B\nA        BR    14\nB        BR    14\n         END\n' > /tmp/_e50d.s
printf 'T        CSECT\n         ENTRY A,B\nA        BR    14\nB        BR    14\n         END\n' > /tmp/_e50e.s
if ! ./as370 /tmp/_e50d.s -o /tmp/_e50d.obj >/dev/null 2>&1 || ! ./as370 /tmp/_e50e.s -o /tmp/_e50e.obj >/dev/null 2>&1; then
    echo "entry_list: empty-field ASSEMBLE FAILED"; fail=1
elif ! cmp -s /tmp/_e50d.obj /tmp/_e50e.obj; then
    echo "entry_list: FAIL (empty ENTRY field changed the deck -- phantom private-code section?)"; fail=1
else
    echo "entry_list: OK (empty ENTRY field skipped, no phantom private-code section)"
fi
rm -f /tmp/_e50d.s /tmp/_e50d.obj /tmp/_e50e.s /tmp/_e50e.obj

# --- issue #51: S/370 instructions missing from the opcode table -------------
# as370's table was built from what the corpus happened to use; against IFOX00's
# own machine-op table (ifox-src/all/genop.asm) 30 S/370 opcodes were absent.
# MP (X'FC') is the one the reporter hit assembling COBOL output. There is no
# IFOX00 reference deck for these, so the assertion is the encoding itself,
# byte-pinned: every operand in the fixture carries an explicit base and
# displacement, and DP -- already in the table and pinned to IFOX00 by the
# corpus -- sits beside MP as the control, so a divergence between FC... and
# FD... would be a table error rather than an encoder error.
# 124 bytes over three TXT cards (56/56/12), so match them card by card.
if ! ./as370 tests/opcodes_370.s -o /tmp/_o51.obj >/dev/null 2>&1; then
    echo "opcodes_370: ASSEMBLE FAILED"; fail=1
else
    hex=$(od -An -tx1 /tmp/_o51.obj | tr -d ' \n')
    c1=fc7310002000fd73100020000812093484051000850610008000100082001000930010009c0010009c0110009d0010009d0110009e001000
    c2=9e0110009f0010009f011000b2001000b2011000b2021000b2031000b2041000b2061000b2071000b2081000b2091000b20d0000b2101000
    c3=b2111000b2121000b2131000
    if echo "$hex" | grep -q "$c1" && echo "$hex" | grep -q "$c2" && echo "$hex" | grep -q "$c3"; then
        echo "opcodes_370: OK (MP == DP shape; RR/SI/S additions byte-pinned)"
    else
        echo "opcodes_370: FAIL (encoding not as pinned)"; fail=1
    fi
fi
rm -f /tmp/_o51.obj
# TPROT and IPTE, in the format IFOX00 gives them (#56; MVSTK5-REF JOB00321,
# tests/ref/tprotipte.obj is IFOX00's deck): TPROT is SSE D1(B1),D2(B2), six
# bytes; IPTE is plain S-format D2(B2); the RRE spelling `IPTE R1,R2' is
# IFO211 TOO MANY OPERANDS at severity 12 and zeroed -- the same rule that now
# catches `STCK 1,2', which as370 encoded as B205 0001.  Until #56 both
# mnemonics were undefined operation codes here.
./as370 tests/tprotipte.s -o /tmp/_tp56.obj >/tmp/_tp56.out 2>&1; r=$?
n211=$(grep -c 'ERROR: too many operands (IFOX00 IFO211)' /tmp/_tp56.out)
tpref=tests/ref/tprotipte.obj; tpn=$(( ($(wc -c < "$tpref") / 80 - 1) * 80 ))
head -c "$tpn" /tmp/_tp56.obj > /tmp/_tp56a; head -c "$tpn" "$tpref" > /tmp/_tp56b
if [ "$r" = 12 ] && [ "$n211" = 2 ] && [ "$(wc -c < /tmp/_tp56.obj)" = "$(wc -c < "$tpref")" ] \
   && cmp -s /tmp/_tp56a /tmp/_tp56b; then
    echo "opcodes_370: OK (TPROT SSE, IPTE S, IPTE R1,R2 = IFO211 -- deck == IFOX00)"
else
    echo "opcodes_370: FAIL (TPROT/IPTE: rc $r, IFO211 x$n211, deck vs tests/ref/tprotipte.obj)"; fail=1
fi
rm -f /tmp/_tp56.obj /tmp/_tp56.out /tmp/_tp56a /tmp/_tp56b
# MVCK, MVCP and MVCS carry two REGISTERS in byte 1, R1 high and R3 low, and
# neither is a length. They took the one-length SS path, which wrote R1-1
# across the byte and never read R3: `MVCK 0(4,2),0(5),3' came out D903 where
# the machine needs D943, and a missing R3 assembled at rc 0 (cc370#947).
# IFOX00 does not know the three, so the bytes are pinned to the POPS format.
if ! ./as370 tests/mvckregs.s -o /tmp/_mk947.obj >/dev/null 2>&1; then
    echo "mvck_regs: ASSEMBLE FAILED"; fail=1
else
    hex=$(od -An -tx1 /tmp/_mk947.obj | tr -d ' \n')
    if echo "$hex" | grep -q d94320005000d947a010b020da4320005000db4320005000d943c026c02edbf020005000; then
        echo "mvck_regs: OK (R1 and R3 as two nibbles, MVCK/MVCP/MVCS)"
    else
        echo "mvck_regs: FAIL (encoding not as pinned)"; fail=1
    fi
fi
rm -f /tmp/_mk947.obj
# The negative controls: a missing R3 is severity 12, an R1 or R3 outside 0-15
# and an omitted R1 are severity 8 -- never a register filled in for the writer.
for c in '0(4,2),0(5):12' '0(4,2),0(5),16:8' '0(16,2),0(5),3:8' 'A,B,3:8'; do
    printf '%s\n' 'T        CSECT' '         USING T,12' "         MVCK  ${c%:*}" 'A        DS    CL8' 'B        DS    CL8' '         END' > /tmp/_mk947n.s
    ./as370 /tmp/_mk947n.s -o /tmp/_mk947n.obj >/dev/null 2>&1; r=$?
    if [ "$r" = "${c##*:}" ]; then echo "mvck_regs: OK (MVCK ${c%:*} -> rc $r)"
    else echo "mvck_regs: FAIL (MVCK ${c%:*} -> rc $r, want ${c##*:})"; fail=1; fi
done
rm -f /tmp/_mk947n.s /tmp/_mk947n.obj
# BRXH and BRXLE are ESA/390 and IFOX00 does not know them (genop.asm has
# WRD/RDD at X'84'/X'85', no BRX*).  as370 took them as F_SI -- R1 dropped,
# the target written as a base and displacement, rc 0 -- until #56 dropped the
# rows.  They are undefined operation codes, as under IFOX00.
for m in BRXH BRXLE; do
    printf 'T        CSECT\n         %s 2,4,T\n         END\n' "$m" > /tmp/_x51.s
    ./as370 /tmp/_x51.s -o /tmp/_x51.obj >/tmp/_x51.out 2>&1
    if [ $? -ne 8 ] || ! grep -q "Undefined operation code" /tmp/_x51.out; then
        echo "opcodes_370: FAIL ($m is ESA/390, IFOX00 rejects it -- as370 must too, RC 8)"; fail=1
    else
        echo "opcodes_370: OK ($m rejected RC 8, as IFOX00 does)"
    fi
done
rm -f /tmp/_x51.s /tmp/_x51.obj /tmp/_x51.out

# --- issue #52: a symbol's owning control section, in the ESD and the RLD -----
# as370 looked up the module's FIRST section instead of the section a symbol is
# defined in. Two symptoms, one root cause:
#   ESD -- the LD entry for an ENTRY in a second or later CSECT named ESDID 1.
#          Cosmetic (IEWL resolves by name), but it is what the reporter saw.
#   RLD -- an ordinary label carries no ESDID of its own, so a relocation whose
#          target lived in a sibling CSECT fell back to the CURRENT section.
#          That is a wrong relocation ESDID, not a naming detail -- and it varied
#          with where the adcon SAT: PLABEL in FIRST got 1, PENT in THIRD got 3.
#   END  -- the entry-point card, same pattern. The loader adds the named
#          section's origin to the address, so this one moves the entry point.
# multi_csect.s carries both, plus three controls that must NOT move: a
# same-section target (R = own section), a target that is itself a CSECT name
# (its own ESDID, always right), and a DSECT target (no RLD entry at all).
# No IFOX00 reference deck exists for this shape -- the corpus has 14 multi-CSECT
# modules and not one of them has an ENTRY or a cross-section adcon to an
# ordinary label -- so the bytes below are pinned from the corrected reading of
# the OS/360 object format, and the corpus proves only that nothing regressed.
# The fixture also carries the #72 case: PDSECT DC A(DSFLD) is IFO158 on IFOX00
# (severity 8), so the RC is 8 and the deck is produced anyway -- exactly what
# the captured reference listing says (tests/listref/ifox-listing-multi-csect.txt:
# "29  IFO158", "NUMBER OF STATEMENTS FLAGGED ... 1", "HIGHEST SEVERITY WAS 8").
./as370 tests/multi_csect.s -o /tmp/_o52.obj >/tmp/_o52.out 2>&1; rc52=$?
if [ $rc52 != 8 ]; then
    echo "multi_csect: expected RC 8 (IFO158 on PDSECT), got $rc52"; fail=1
elif [ "$(grep -c 'IFOX00 IFO158' /tmp/_o52.out)" != 1 ]; then
    echo "multi_csect: expected 1 IFO158 diagnostic, got $(grep -c 'IFOX00 IFO158' /tmp/_o52.out)"; fail=1
else
    hex=$(od -An -tx1 /tmp/_o52.obj | tr -d ' \n')
    # ESD card 1: FIRST (SD, len 10) + SECOND (SD, len 4) + ENT2 (LD, addr 12,
    # owning ESDID 0002 -- was 0001)
    esd=c6c9d9e2e34040400000000040000010e2c5c3d6d5c440400000001040000004c5d5e3f2404040400100001240000002
    # ESD card 2: THIRD. SECOND's contents end at 20, so THIRD's origin is
    # rounded up to 24 (#61) -- this fixture guards that rule too.
    esd2=e3c8c9d9c44040400000001840000004
    # RLD: PSELF R=1 P=1 @8 | PCSNAME R=2 P=1 @0 (+1 = next reuses R/P) |
    #      PLABEL @4 (was R=1) | PENT R=2 P=3 @14 (was R=3). Four items for five
    #      adcons: the DSECT target generates none.
    rld=000100010c000008000200010d0000000c000004000200030c000018
    # END card: entry ENT2 at 000012 in section 0002 (was 0001, an offset into
    # CSECT 2 charged against CSECT 1). Cols 1-16 of the card.
    end=02c5d5c4400000124040404040400002
    if ! echo "$hex" | grep -q "$esd"; then
        echo "multi_csect: FAIL (ESD LD does not name its own section)"; fail=1
    elif ! echo "$hex" | grep -q "$esd2"; then
        echo "multi_csect: FAIL (THIRD's origin is not rounded up to a doubleword)"; fail=1
    elif ! echo "$hex" | grep -q "$rld"; then
        echo "multi_csect: FAIL (RLD relocation ESDIDs not as pinned)"; fail=1
    elif ! echo "$hex" | grep -q "$end"; then
        echo "multi_csect: FAIL (END card entry point does not name its own section)"; fail=1
    else
        echo "multi_csect: OK (ESD/RLD/END name the owning section; THIRD's origin rounded; controls unmoved)"
        echo "multi_csect: OK (the DSECT adcon is IFO158 at RC 8, as on IFOX00 -- and still generates no RLD)"
    fi
fi
rm -f /tmp/_o52.obj /tmp/_o52.out

# --- issue #72: a DSECT symbol in a relocatable address constant = IFO158 -----
# IFOX00 rejects it (severity 8, jermsgcd.asm SEV158) because a dummy section has
# no ESDID to relocate against; as370 emitted the same zero constant and the same
# empty RLD, and said nothing. multi_csect.s above is the DC A(...) oracle. These
# are the cases it does not carry: the same rule reached through a LITERAL, and
# the shapes that must stay clean.
#
# The literal has no IFOX00 oracle of its own -- the rule belongs to the
# constant, not to the statement, so =A(DSFLD) is the same error -- and it is
# charged to the statement that WROTE the literal, not to the LTORG/END that
# assembles the pool (struct lit's defln).
#
# Two statements reference the SAME literal here, deliberately: a literal is one
# pooled constant, assembled once, so it is diagnosed once -- against the first
# reference (line 3), not once per use and not against the END that flushes the
# pool. Pinned because it is a choice, not a law: IFOX00 has no oracle for it.
{ printf 'LITDS    CSECT\n         USING LITDS,15\n'
  printf '         L     2,=A(DSFLD)\n         L     3,=A(DSFLD)\n         BR    14\n'
  printf 'MYDS     DSECT\nDSFLD    DS    F\n         END\n'; } > /tmp/_o72a.s
./as370 /tmp/_o72a.s -o /tmp/_o72a.obj >/tmp/_o72a.out 2>&1; rc72=$?
if [ $rc72 != 8 ]; then
    echo "dsect_adcon: literal =A(DSFLD) not flagged (RC $rc72, expected 8)"; fail=1
elif [ "$(grep -c 'IFOX00 IFO158' /tmp/_o72a.out)" != 1 ]; then
    echo "dsect_adcon: expected 1 IFO158 for the pooled literal, got $(grep -c 'IFOX00 IFO158' /tmp/_o72a.out)"; fail=1
elif ! grep -q 'IFO158.*in line 3' /tmp/_o72a.out; then
    echo "dsect_adcon: literal IFO158 not charged to the first referencing statement (line 3)"; fail=1
else
    echo "dsect_adcon: OK (=A(DSFLD) flagged once, against the statement that wrote the literal)"
fi

# Control 1: two DSECT symbols PAIRED are absolute -- a length, not an address --
# and IFOX00 does not flag that. Control 2: a DC inside a DSECT generates no
# constant at all (sysmac/cvt.macro's own CVTMFRTR DC A(CVTBRET) is this shape,
# and it is why the check tests in_dsect: without that test 23 libc370 modules
# would be flagged for a constant that is never assembled). Control 3: an
# ordinary adcon keeps its RLD entry and its RC 0.
{ printf 'CTLDS    CSECT\n'
  printf 'PDIFF    DC    A(DSFLD-MYDS)\n'
  printf 'PREAL    DC    A(TARGET)\nTARGET   DS    F\n'
  printf 'MYDS     DSECT\nDSFLD    DS    F\n'
  printf 'PINDS    DC    A(DSFLD)\n         END\n'; } > /tmp/_o72b.s
if ./as370 /tmp/_o72b.s -o /tmp/_o72b.obj >/tmp/_o72b.out 2>&1; then
    hex=$(od -An -tx1 /tmp/_o72b.obj | tr -d ' \n')
    # one RLD item only: PREAL at offset 4 (R=P=1); PDIFF is absolute and PINDS
    # sits in the DSECT, which is never assembled
    if echo "$hex" | grep -q "000100010c000004"; then
        echo "dsect_adcon: OK (paired DSECT terms, and a DC inside a DSECT, stay clean at RC 0)"
    else
        echo "dsect_adcon: FAIL (controls assemble clean but the RLD is not the single PREAL item)"; fail=1
    fi
else
    echo "dsect_adcon: FAIL (controls rejected -- over-diagnosis)"; cat /tmp/_o72b.out; fail=1
fi
rm -f /tmp/_o72a.s /tmp/_o72a.obj /tmp/_o72a.out /tmp/_o72b.s /tmp/_o72b.obj /tmp/_o72b.out

# --- issue #72: comment cards take part in the column-72 continuation rule ----
# IFOX00 reads a comment statement with RALLCNT (ifnx1a.asm:606), so a comment
# card reaching column 72 continues -- and the card it consumes is GONE, whether
# it is another comment or a statement. as370 exempted comments outright and
# quietly assembled what the guest had eaten, which made this a byte difference
# and not only a missing diagnostic.
#
# tests/cont72.s is the measurement, tests/listref/ifox-listing-cont72.txt is
# what IFOX00 did with it (JOB02846): RC 4, three statements flagged, five
# IFO026 and one IFO069 -- and CONT72 is EIGHT bytes, because SWALLOW (case A,
# eaten by the comment above it) and CTLC (case C, eaten by the bypass after
# IFO069) never assemble. as370 emitted sixteen.
# The BYTES are IFOX00's; the RETURN CODE deliberately is not. IFOX00 puts a
# discarded statement and a harmless comment-eats-comment at the same severity 4,
# which on MVS passed COND=(8,LT) -- survivable in JCL, not in a host build,
# where a tolerated RC 4 lets silent corruption through CI (mvslovers/nsf370: a
# comment card ate a DCBD, two EQUs and an instruction, and the modules kept
# building). Section length, TXT and message texts stay the oracle's.
#
# The SEVERITY of a discarded statement was as370's own choice: IFOX00 gives the
# harmless case and the statement-losing one the same 4, and as370 returned 8 for
# the second. Under `as370 == IFOX00' meaning the deck AND the return code that
# cost eight modules whose decks are byte-identical, so as of 2026-09-09 the
# default is IFOX00's 4 and the guard is `--strict-cont'. Both are checked here,
# because a fixture that pins only the default cannot tell the flag from a no-op.
./as370 --strict-cont tests/cont72.s -o /dev/null >/dev/null 2>&1
if [ $? != 8 ]; then echo "cont72: --strict-cont must still return 8"; fail=1; fi
./as370 tests/cont72.s -o /tmp/_c72.obj >/tmp/_c72.out 2>&1; rc72=$?
n26=$(grep -c 'IFO026' /tmp/_c72.out); n69=$(grep -c 'IFO069' /tmp/_c72.out)
nlost=$(grep -c '^ ERROR: This card was consumed' /tmp/_c72.out)
hex=$(od -An -tx1 /tmp/_c72.obj | tr -d ' \n')
if [ $rc72 != 4 ]; then
    echo "cont72: expected RC 4 (IFOX00's severity for a discarded statement), got $rc72"; fail=1
elif [ "$nlost" != 2 ]; then
    echo "cont72: expected 2 discarded statements (SWALLOW, CTLC), got $nlost"; fail=1
elif [ "$n26" != 5 ] || [ "$n69" != 1 ]; then
    echo "cont72: IFOX00's five IFO026 and one IFO069 must all still be cited, got $n26 + $n69"; fail=1
elif ! grep -q '3 Statements Flagged' /tmp/_c72.out; then
    echo "cont72: IFOX00 counts STATEMENTS flagged (3), not messages"; fail=1
elif ! echo "$hex" | grep -q "c3d6d5e3f7f240400000000040000008"; then
    echo "cont72: CONT72 is not 8 bytes -- a swallowed statement was assembled"; fail=1
elif ! echo "$hex" | grep -q "0000000200000003"; then
    echo "cont72: the surviving constants are not CTLA=2 and CTLB=3"; fail=1
else
    echo "cont72: OK (8 bytes and IFOX00's messages; rc 4 by default, 8 under --strict-cont)"
fi
rm -f /tmp/_c72.obj /tmp/_c72.out
# Control: a comment card that stops before column 72 continues nothing, and a
# continuation card blank in columns 1-15 is not IFO026 -- the rule must not
# fire on the ordinary shape, or every macro operand in the corpus would warn.
{ printf 'CLEAN    CSECT\n* a comment that ends well before column 72\n'
  printf 'KEEP     DC    F%s7%s\n         END\n' "'" "'"; } > /tmp/_c72c.s
if ./as370 /tmp/_c72c.s -o /tmp/_c72c.obj >/tmp/_c72c.out 2>&1 &&
   od -An -tx1 /tmp/_c72c.obj | tr -d ' \n' | grep -q "00000007"; then
    echo "cont72: OK (a comment stopping before column 72 keeps the card after it)"
else
    echo "cont72: FAIL (over-broad -- an ordinary comment ate the next statement)"; cat /tmp/_c72c.out; fail=1
fi
rm -f /tmp/_c72c.s /tmp/_c72c.obj /tmp/_c72c.out

# --- the diagnostic list is bounded; the counts are not ----------------------
# nsf370's nsfvsvc.asm found this the hard way: 130 continuation diagnostics, and
# the two that mattered were the LAST two. At a silent cap of 128 they fell off
# the end, so a module that discarded FOUR statements reported two -- the exact
# failure this diagnostic exists to prevent, reintroduced by its own bookkeeping.
#
# 600 over-long comment cards in one chain, then the statement it eats. The
# printed list stops at MAXCONTD; the count, the overflow line and the return
# code must not.
{ printf 'CAPPED   CSECT\n'
  i=0; while [ $i -lt 600 ]; do printf '%-71sX\n' "* filler card $i reaching column 72"; i=$((i + 1)); done
  printf 'EATEN    DC    F\0477\047\n'
  printf 'KEPT     DC    F\0478\047\n         END\n'; } > /tmp/_cap.s
# --strict-cont: this case is about the discarded statement still being COUNTED
# past the print cap, not about its severity. The severity default followed
# IFOX00 to 4 on 2026-09-09; the flag keeps this assertion testing what it was
# written to test rather than re-testing the new default.
./as370 --strict-cont /tmp/_cap.s -o /tmp/_cap.obj >/tmp/_cap.out 2>&1; rccap=$?
hexcap=$(od -An -tx1 /tmp/_cap.obj | tr -d ' \n')
if [ $rccap != 8 ]; then
    echo "diag_cap: expected RC 8 -- the discarded statement is past the print limit (got $rccap)"; fail=1
elif ! grep -q 'further continuation diagnostic' /tmp/_cap.out; then
    echo "diag_cap: the overflow is silent again -- no 'further continuation diagnostics' line"; fail=1
elif ! grep -q '1 of them a discarded statement' /tmp/_cap.out; then
    echo "diag_cap: the overflow line does not say a statement was discarded"; fail=1
elif ! echo "$hexcap" | grep -q "00000008"; then
    echo "diag_cap: KEPT did not assemble"; fail=1
elif echo "$hexcap" | grep -q "00000007"; then
    echo "diag_cap: EATEN assembled -- the chain should have consumed it"; fail=1
else
    echo "diag_cap: OK (600 diagnostics: the list is capped, the count, the RC and the loss are not)"
fi
rm -f /tmp/_cap.s /tmp/_cap.obj /tmp/_cap.out
# --- issue #82: an undefined symbol is IFO188, and the instruction is zeroed --
# Checked against tests/listref/ifox-listing-undefsym.txt, IFOX00's listing for
# this fixture (JOB02870). Both halves matter:
#
#     000000 0000 0000            8          BE    NOWHERE
#     000004 0000 0000            9          LH    3,NOSUCH(,7)
#     000008 0000 0000 0000      10          MVC   FIELD-BASE(8,2),0(3)
#
# The MESSAGE (IFO188, severity 8, erms.asm:193 / jermsgcd.asm SEV188) and the
# BYTES. as370 used to keep the opcode and zero only the operands, which is the
# worse half: IFOX00's all-zero instruction is an invalid opcode and S0C1s the
# moment it is reached, while ours RAN -- a branch to address 0, a load from
# base+0, an MVC into offset 0 of whatever the base register held. That silence
# is how nsf370's two modules lost a DCBD, two EQUs and a whole instruction to
# #72's continuation rule without one diagnostic between them.
#
# The literal is the case that must NOT be zeroed: IFOX assembles `L 4,=A(NOVAL)`
# as 5840 F018 -- the literal resolves to its pool address, which is defined --
# and flags NOVAL against the pool statement instead. So the deck's 14 zero bytes
# are followed immediately by an intact L, which is what the first grep asserts.
#
# tests/undefsym.s is an ORACLE INPUT: IFOX00's listing prints its five comment
# cards verbatim and numbers every statement from them, so the fixture and the
# listing move together or not at all -- editing one alone shifts every statement
# number asserted below. Re-capture with tests/oracle/capture.py, never edit in
# place. And keep every card inside column 71: a sixth card was tried while
# writing this, reached column 72, and under #72's continuation rule ate
# `UNDEFSYM CSECT` outright -- in the fixture for the diagnostic about symbols
# lost to exactly that rule.
#
# Two deliberate divergences from the oracle, both benign:
#  - IFOX flags NOVAL at stmt 14 (the generated pool statement); as370 flags it
#    at stmt 11, the statement that WROTE the literal, the way IFO158 already
#    does (dsect_adcon above). as370's listing renders the pool line but has no
#    lines[] entry for it to hang a diagnostic on.
#  - (was: IFOX says NUMBER OF STATEMENTS FLAGGED = 4 where as370 said 5, because
#    stmt 10 raises two messages and as370's counter counted messages. Fixed in
#    #88 -- both say 4 now, which is what the assertion below pins.)
./as370 tests/undefsym.s -o /tmp/_u82.obj >/tmp/_u82.out 2>&1; rc82=$?
hex=$(od -An -tx1 /tmp/_u82.obj | tr -d ' \n')
n188=$(grep -c 'Undefined symbol in line' /tmp/_u82.out)
if [ $rc82 != 8 ]; then
    echo "undefsym: expected RC 8 (IFO188 is severity 8), got $rc82"; fail=1
elif [ "$n188" != 5 ]; then
    echo "undefsym: expected 5 IFO188 messages, got $n188"; fail=1
elif ! grep -q 'line 8 - NOWHERE'  /tmp/_u82.out ||
     ! grep -q 'line 9 - NOSUCH'   /tmp/_u82.out ||
     ! grep -q 'line 10 - FIELD'   /tmp/_u82.out ||
     ! grep -q 'line 10 - BASE'    /tmp/_u82.out ||
     ! grep -q 'line 11 - NOVAL'   /tmp/_u82.out; then
    echo "undefsym: the five messages do not name NOWHERE/NOSUCH/FIELD/BASE/NOVAL at their statements"; fail=1
elif ! grep -q '4 Statements Flagged' /tmp/_u82.out; then
    echo "undefsym: expected the oracle's 4 flagged statements (stmt 10 raises two of the five messages)"; fail=1
elif ! echo "$hex" | grep -q "00000000000000000000000000005840f018"; then
    echo "undefsym: BE/LH/MVC are not all-zero, or the literal reference was zeroed with them"; fail=1
elif echo "$hex" | grep -q "47800000" || echo "$hex" | grep -q "48307000" ||
     echo "$hex" | grep -q "d20720003000"; then
    echo "undefsym: an opcode survived -- the instruction runs instead of program-checking"; fail=1
elif ! echo "$hex" | grep -q "000100010c000014"; then
    echo "undefsym: the RLD is not the single DEFHERE entry -- an undefined term invented a relocation"; fail=1
else
    echo "undefsym: OK (IFO188 x5 at RC 8; BE/LH/MVC zeroed, the literal reference intact, one RLD entry)"
fi
rm -f /tmp/_u82.obj /tmp/_u82.out
# The other side of #82: everything an operand may hold that LOOKS like a symbol
# and is not. The scanner that decides "zero this instruction" is lexical, so a
# self-defining term or an attribute prefix left unhandled would read as an
# undefined symbol named X, C, B or L and zero a perfectly good instruction --
# `MVI FLAG,X'40'` is the shape that would break first. The literal skip is here
# too, and every symbol is a FORWARD reference, which is what proves the
# diagnostic stays silent in pass 1 where a not-yet-defined symbol is legal.
{ printf 'UNDEFOK  CSECT\n         USING UNDEFOK,15\n'
  printf '         MVI   FLAG,X\04740\047\n'
  printf '         CLI   FLAG,C\047A\047\n'
  printf '         BC    B\0471111\047,SKIP\n'
  printf '         MVC   FIELD(L\047FIELD),FIELD\n'
  printf '         L     1,=A(FIELD)\n'
  printf 'SKIP     BR    14\nFLAG     DS    X\nFIELD    DS    CL8\n         END\n'; } > /tmp/_uok.s
./as370 /tmp/_uok.s -o /tmp/_uok.obj >/tmp/_uok.out 2>&1; rcok=$?
hexok=$(od -An -tx1 /tmp/_uok.obj | tr -d ' \n')
if [ $rcok != 0 ]; then
    echo "undefsym: the self-defining-term control does not assemble clean (RC $rcok)"
    sed 's/^/          /' /tmp/_uok.out; fail=1
elif ! echo "$hexok" | grep -q "9240f01895c1f01847f0f016d207f019f0195810f02807fe"; then
    echo "undefsym: the control's bytes moved -- X'40'/C'A'/B'1111'/L'FIELD'/=A() no longer assemble as they did"; fail=1
else
    echo "undefsym: OK (X'..'/C'..'/B'..'/L'..'/=A() and forward references stay clean at RC 0)"
fi
rm -f /tmp/_uok.s /tmp/_uok.obj /tmp/_uok.out
# --- issue #465: the symbol after an attribute prefix is a term ----------------
# scan_undef_terms() toggled its string state on the ' of L'SYM, so SYM and the
# rest of the operand were never looked up -- and a literal after it had its TEXT
# scanned as symbols (attrundef, in the loop above). The other half is here:
# IFOX00 flags `MVC F+L'NOSUCH(5),F' IFO188 at rc 8 and zeroes the instruction
# (MVSTK5-REF JOB00271). The pre-fix as370 scored rc 0 and assembled
# MVC 7(5,15),6(15), so both the rc and the deck are asserted.
./as370 tests/attrnosu.s -o /tmp/_an.obj >/tmp/_an.out 2>&1; rcan=$?
anref=tests/ref/attrnosu.obj
ansz=$(wc -c < /tmp/_an.obj); anrsz=$(wc -c < "$anref")
annbe=$(( (anrsz / 80 - 1) * 80 ))
head -c "$annbe" /tmp/_an.obj > /tmp/_an_a.$$; head -c "$annbe" "$anref" > /tmp/_an_b.$$
if [ $rcan != 8 ]; then
    echo "attrnosu: expected RC 8 (IFO188 on L'NOSUCH), got $rcan"; fail=1
elif [ "$ansz" != "$anrsz" ] || ! cmp -s /tmp/_an_a.$$ /tmp/_an_b.$$; then
    echo "attrnosu: MISMATCH (deck is not IFOX00's zeroed MVC)"; fail=1
else
    echo "attrnosu: OK (== IFOX00 -- L'NOSUCH is IFO188, the MVC zeroed)"
fi
rm -f /tmp/_an.obj /tmp/_an.out /tmp/_an_a.$$ /tmp/_an_b.$$
# --- issue #473: a forward symbol after L' in a duplication factor ---------
# undefined_term() toggled its string state on the ' of L'G, so X in (L'G+X) was
# never looked up: rc 0, and H reserved 10 bytes where IFOX00 reserves none.
# IFOX00 (MVSTK5-REF JOB00272, listing only): IFO231 + IFO206, rc 8, no IFO217,
# SD length 000009 with Y's one byte at 000008. rc, the absent IFO217 and the
# section length are asserted; the pre-fix binary gives rc 0 and length 000013.
./as370 tests/dupattr.s -o /tmp/_da.obj >/tmp/_da.out 2>&1; rcda=$?
dalen=$(od -An -tx1 -j29 -N3 /tmp/_da.obj | tr -d ' \n')    # ESD card, first item's length
if [ $rcda != 8 ]; then
    echo "dupattr: expected RC 8 (IFO231 + IFO206 on X), got $rcda"; fail=1
elif ! grep -q IFO231 /tmp/_da.out || ! grep -q IFO206 /tmp/_da.out || grep -q IFO217 /tmp/_da.out; then
    echo "dupattr: MISMATCH (want IFO231 + IFO206 and no IFO217)"; fail=1
elif [ "$dalen" != 000009 ]; then
    echo "dupattr: MISMATCH (section length $dalen, IFOX00 has 000009 -- H must reserve nothing)"; fail=1
else
    echo "dupattr: OK (== IFOX00 -- IFO231 + IFO206 at rc 8, H reserves nothing)"
fi
rm -f /tmp/_da.obj /tmp/_da.out
# --- issue #184: an attribute inside a literal does not open a string ---------
# scan_undef_terms()'s literal loop toggled on the ' of L'G in =A(L'G), so the
# rest of the operand was skipped: CLC =A(L'G),NOSUCH drew IFO188 from x_factor
# but was assembled, where IFOX00 zeroes it (MVSTK5-REF JOB00275). Both CLCs are
# the first 12 bytes of the text card; the reference deck has them all zero.
./as370 tests/litattr.s -o /tmp/_la.obj >/dev/null 2>&1; rcla=$?
la=$(od -An -tx1 -j96 -N12 /tmp/_la.obj | tr -d ' \n')
laref=$(od -An -tx1 -j96 -N12 tests/ref/litattr.obj | tr -d ' \n')
if [ $rcla != 8 ]; then
    echo "litattr: expected RC 8 (IFO188 on NOSUCH), got $rcla"; fail=1
elif [ "$la" != "$laref" ]; then
    echo "litattr: MISMATCH (CLCs $la, IFOX00 $laref -- both must be zeroed)"; fail=1
else
    echo "litattr: OK (== IFOX00 -- CLC =A(L'G),NOSUCH is zeroed)"
fi
rm -f /tmp/_la.obj
# --- issue #497: an attribute in a parenthesised length modifier -------------
# The balanced scan for L(...) and L.(...) toggled on the ' of L'F, never found
# the ')' and ran on through the nominal value: DC BL.(L'F)'1' assembled 00 and
# DC CL(L'FWD)'Z' 4040404040. IFOX00: 80 / ABC0 (MVSTK5-REF JOB00278, the whole
# deck here, END card excepted) and E940404040 (JOB00277; attrfwd's full deck
# also needs #494, so only Z's value is asserted from it).
./as370 tests/bitattr.s -o /tmp/_ba.obj >/dev/null 2>&1; rcba=$?
basz=$(wc -c < /tmp/_ba.obj); barsz=$(wc -c < tests/ref/bitattr.obj)
banbe=$(( (barsz / 80 - 1) * 80 ))
head -c "$banbe" /tmp/_ba.obj > /tmp/_ba_a.$$; head -c "$banbe" tests/ref/bitattr.obj > /tmp/_ba_b.$$
./as370 tests/attrfwd.s -o /tmp/_ba_l.obj >/dev/null 2>&1
if [ $rcba != 0 ]; then
    echo "bitattr: expected RC 0, got $rcba"; fail=1
elif [ "$basz" != "$barsz" ] || ! cmp -s /tmp/_ba_a.$$ /tmp/_ba_b.$$; then
    echo "bitattr: MISMATCH (not IFOX00's deck -- BL.(L'F)'1' must be 80)"; fail=1
elif ! od -An -tx1 /tmp/_ba_l.obj | tr -d ' \n' | grep -q e940404040; then
    echo "attrfwd: MISMATCH (DC CL(L'FWD)'Z' lost its Z; IFOX00 has E940404040)"; fail=1
else
    echo "bitattr: OK (== IFOX00 -- a length modifier with L' keeps its value)"
fi
rm -f /tmp/_ba.obj /tmp/_ba_l.obj /tmp/_ba_a.$$ /tmp/_ba_b.$$
# --- issue #494: a length modifier needs its symbols previously defined -------
# IFOX00 rejects DS CL(L'NOSUCH), DS CL(L'FWD) and DC CL(L'FWD)'W' with IFO179 and
# assembles nothing, although FWD is defined later (MVSTK5-REF JOB00276/JOB00277).
# as370 reserved 1 / 5 / 5 bytes; every symbol after them moved. Both decks are
# compared, END card excepted, except the one byte of C DC AL1(LEN), which is
# the EQU (L'X is 0 there, not yet in as370).
# Since #474 the EQU is 0 as well, so the exception is gone (x = 0) and the EQU's
# own diagnostic is asserted below.
for lf in lenundef:0:2 attrfwd:0:1; do
    ln=${lf%%:*}; lr=${lf#*:}; lx=${lr%%:*}; lc=${lr#*:}
    ./as370 tests/$ln.s -o /tmp/_lu.obj >/tmp/_lu.out 2>&1; rclu=$?
    lusz=$(wc -c < /tmp/_lu.obj); lursz=$(wc -c < tests/ref/$ln.obj)
    lunbe=$(( (lursz / 80 - 1) * 80 ))
    ludiff=$(cmp -l /tmp/_lu.obj tests/ref/$ln.obj | awk -v n=$lunbe -v x=$lx '$1 <= n && $1 != x' | wc -l | tr -d ' ')
    lu179=$(grep -c IFO179 /tmp/_lu.out)
    if [ $rclu != 8 ]; then
        echo "$ln: expected RC 8, got $rclu"; fail=1
    elif [ "$lusz" != "$lursz" ] || [ "$ludiff" != 0 ]; then
        echo "$ln: MISMATCH ($ludiff bytes differ from IFOX00 -- a rejected length modifier must reserve nothing)"; fail=1
    elif [ "$lu179" != "$lc" ]; then
        echo "$ln: expected $lc x IFO179, got $lu179"; fail=1
    else
        echo "$ln: OK (== IFOX00 -- a length modifier with an undefined or forward symbol assembles nothing)"
    fi
done
rm -f /tmp/_lu.obj /tmp/_lu.out
# --- issue #474: L' of a symbol not defined (yet) is 0 -----------------------
# x_factor gave it the length 1 and said nothing. IFOX00: DC AL2(L'NOSUCH) is
# IFO188 and 0000 (JOB00275, litattr: the whole deck now, END card excepted, and
# IFO188 x3); LEN EQU L'NOSUCH is IFO188 and 0 (JOB00276, lenundef); LEN EQU
# L'FWD is IFO231 and 0 (JOB00277, attrfwd). The decks are asserted above.
./as370 tests/litattr.s -o /tmp/_lb.obj >/tmp/_lb.out 2>&1
lbsz=$(wc -c < /tmp/_lb.obj); lbrsz=$(wc -c < tests/ref/litattr.obj)
lbnbe=$(( (lbrsz / 80 - 1) * 80 ))
head -c "$lbnbe" /tmp/_lb.obj > /tmp/_lb_a.$$; head -c "$lbnbe" tests/ref/litattr.obj > /tmp/_lb_b.$$
lbn=$(grep -c 'Undefined symbol' /tmp/_lb.out)
./as370 tests/lenundef.s -o /tmp/_lb2.obj >/tmp/_lb2.out 2>&1
./as370 tests/attrfwd.s -o /tmp/_lb3.obj >/tmp/_lb3.out 2>&1
if [ "$lbsz" != "$lbrsz" ] || ! cmp -s /tmp/_lb_a.$$ /tmp/_lb_b.$$; then
    echo "litattr deck: MISMATCH (not IFOX00's -- LEN must be 0000)"; fail=1
elif [ "$lbn" != 3 ]; then
    echo "litattr deck: expected 3 undefined-symbol diagnostics (IFOX00 IFO188 x3), got $lbn"; fail=1
elif ! grep -q "Undefined symbol in line 15 - NOSUCH" /tmp/_lb2.out; then
    echo "lenundef: LEN EQU L'NOSUCH must be IFO188"; fail=1
elif ! grep -q "IFO231) - FWD in line 14" /tmp/_lb3.out; then
    echo "attrfwd: LEN EQU L'FWD must be IFO231"; fail=1
else
    echo "litattr deck: OK (== IFOX00 -- L' of an undefined symbol is 0, IFO188/IFO231 in DC and EQU)"
fi
rm -f /tmp/_lb.obj /tmp/_lb.out /tmp/_lb2.obj /tmp/_lb2.out /tmp/_lb3.obj /tmp/_lb3.out /tmp/_lb_a.$$ /tmp/_lb_b.$$
# --- issue #494: a never-defined symbol in a duplication factor is IFO188 ---
# IFOX00 names the two cases apart: IFO231 for a symbol defined further down
# (dupattr, JOB00272), IFO188 for one never defined -- D1 (NOSUCH)C, D2 (L'NOSUCH)C
# and D3 (NOSUCH+2)C all draw IFO188 + IFO206 and no IFO231 (JOB00279, dupundef).
./as370 tests/dupundef.s -o /tmp/_du.obj >/tmp/_du.out 2>&1
./as370 tests/dupattr.s -o /tmp/_du2.obj >/tmp/_du2.out 2>&1
du188=0; for l in 13 15 17; do grep -q "Undefined symbol in line $l - NOSUCH" /tmp/_du.out && du188=$((du188 + 1)); done
du231=$(grep -c 'Duplication factor uses a symbol not previously defined' /tmp/_du.out)
du206=$(grep -c 'IFO206' /tmp/_du.out)
if [ $du188 != 3 ] || [ $du231 != 0 ] || [ $du206 != 3 ]; then
    echo "dupundef: MISMATCH (IFO188 on $du188/3, IFO231 x$du231 want 0, IFO206 x$du206 want 3)"; fail=1
elif ! grep -q 'IFO231) - X' /tmp/_du2.out; then
    echo "dupundef: the forward X of dupattr must still be IFO231"; fail=1
else
    echo "dupundef: OK (== IFOX00 -- IFO188 for a never-defined symbol, IFO231 for a forward one)"
fi
rm -f /tmp/_du.obj /tmp/_du.out /tmp/_du2.obj /tmp/_du2.out
# --- issue #494: a bit length needs its symbols previously defined too ------
# DC BL.(L'NOSUCH)'1' is IFO188 + IFO179 and DC BL.(L'FWD)'1' IFO231 + IFO179, and
# neither assembles anything (JOB00279, dupundef). as370 assembled 80 and 08.
# M1..M5 are then the first five text bytes, F1..F5 at 000000-000004, as in the
# IFOX00 deck; the ORG after them is #500, so the rest of the deck waits.
./as370 tests/dupundef.s -o /tmp/_bl.obj >/tmp/_bl.out 2>&1
bl=$(od -An -tx1 -j96 -N5 /tmp/_bl.obj | tr -d ' \n'); blref=$(od -An -tx1 -j96 -N5 tests/ref/dupundef.obj | tr -d ' \n')
if [ "$bl" != "$blref" ]; then
    echo "dupundef bits: MISMATCH (text $bl, IFOX00 $blref -- B1/B2 must assemble nothing)"; fail=1
elif ! grep -q "IFO179) in line 19" /tmp/_bl.out || ! grep -q "Undefined symbol in line 19 - NOSUCH" /tmp/_bl.out \
     || ! grep -q "IFO179) in line 21" /tmp/_bl.out || ! grep -q "IFO231) - FWD in line 21" /tmp/_bl.out; then
    echo "dupundef bits: MISMATCH (want IFO188 + IFO179 on B1, IFO231 + IFO179 on B2)"; fail=1
else
    echo "dupundef bits: OK (== IFOX00 -- a bit length with an undefined or forward symbol assembles nothing)"
fi
rm -f /tmp/_bl.obj /tmp/_bl.out
# --- issue #500: ORG *+L'FWD does not move between the passes ---------------
# as370 evaluated the ORG in both passes: L'FWD was 0 in pass 1 and 5 in pass 2,
# so H landed 5 bytes past its own value. IFOX00 flags IFO231 and leaves the
# counter (JOB00279): H at 000005, A(H) = 5. Now the whole dupundef deck, END
# card excepted, and the IFO231 on the ORG.
./as370 tests/dupundef.s -o /tmp/_og.obj >/tmp/_og.out 2>&1
ogsz=$(wc -c < /tmp/_og.obj); ogrsz=$(wc -c < tests/ref/dupundef.obj)
ognbe=$(( (ogrsz / 80 - 1) * 80 ))
head -c "$ognbe" /tmp/_og.obj > /tmp/_og_a.$$; head -c "$ognbe" tests/ref/dupundef.obj > /tmp/_og_b.$$
if [ "$ogsz" != "$ogrsz" ] || ! cmp -s /tmp/_og_a.$$ /tmp/_og_b.$$; then
    echo "dupundef deck: MISMATCH (not IFOX00's -- ORG *+L'FWD must not move)"; fail=1
elif ! grep -q "IFO231) - FWD in line 23" /tmp/_og.out; then
    echo "dupundef deck: ORG *+L'FWD must be IFO231"; fail=1
else
    echo "dupundef deck: OK (== IFOX00 -- ORG *+L'FWD is IFO231 and moves nothing)"
fi
rm -f /tmp/_og.obj /tmp/_og.out /tmp/_og_a.$$ /tmp/_og_b.$$
# --- an attribute in a macro subscript does not open a string (vref) ---------
# vref() toggled on the ' of N'&SYSLIST, so &SYSLIST(N'&SYSLIST,2) lost its second
# subscript: SETA 0 and AL1((11,22,33)) where IFOX00 assembles 22 and AL1(33)
# (MVSTK5-REF JOB00280). The fixture carries its own controls -- each attribute
# form next to its numeric twin -- and the whole deck is compared, END excepted.
./as370 tests/vrefattr.s -o /tmp/_vr.obj >/tmp/_vr.out 2>&1; rcvr=$?
vrsz=$(wc -c < /tmp/_vr.obj); vrrsz=$(wc -c < tests/ref/vrefattr.obj)
vrnbe=$(( (vrrsz / 80 - 1) * 80 ))
head -c "$vrnbe" /tmp/_vr.obj > /tmp/_vr_a.$$; head -c "$vrnbe" tests/ref/vrefattr.obj > /tmp/_vr_b.$$
if [ $rcvr != 0 ]; then
    echo "vrefattr: expected RC 0, got $rcvr"; fail=1
elif [ "$vrsz" != "$vrrsz" ] || ! cmp -s /tmp/_vr_a.$$ /tmp/_vr_b.$$; then
    echo "vrefattr: MISMATCH (not IFOX00's deck -- &SYSLIST(N'&SYSLIST,2) must be 22)"; fail=1
else
    echo "vrefattr: OK (== IFOX00 -- N'&SYSLIST in a subscript keeps the second subscript)"
fi
rm -f /tmp/_vr.obj /tmp/_vr.out /tmp/_vr_a.$$ /tmp/_vr_b.$$
# --- issue #94: &SYSLIST(n,m) reaches INSIDE a sublist operand ---------------
# &SYSLIST(n) is the n'th positional operand; &SYSLIST(n,m) is the m'th element
# of that operand's sublist. as370 evaluated the whole subscript text as one
# expression -- eval_seta("1,1") stops at the comma and yields 1 -- so the second
# subscript was dropped and the reference returned the operand ENTIRE, parentheses
# included. Used as a name, the generated statement carried `(ALPHA,8,GAMMA)` and
# the module died of an over-long name field: a diagnostic correct about what it
# saw and pointing nowhere near the cause.
#
# tests/ref/syslist.obj and tests/listref/ifox-listing-syslist.txt are IFOX00's
# deck and listing for this fixture (JOB02901, RC 0). The fixture probes both
# operand shapes on purpose, because the non-sublist one decides whether the
# per-level substitution needs a special case:
#
#   operand 1 = (ALPHA,8,GAMMA)   (1,1)=ALPHA  (1,2)=8  (1,3)=GAMMA
#   operand 2 = BETA              (2,1)=BETA   (2,2)=NULL
#
# It does not: sub_elem already returns a value with no leading '(' for index 1
# and nothing for index 2, which is exactly what the guest does.
#
# The fixture also needs LCLA/LCLC. IFOX rejects an undeclared SET symbol with
# IFO006 (22 statements flagged on the first capture attempt) where as370 accepts
# it -- a separate leniency, not this issue.
./as370 tests/syslist.s -o /tmp/_s94.obj >/tmp/_s94.out 2>&1; rc94=$?
./as370 tests/syslist.s -a -o /dev/null >/tmp/_s94.lst 2>/dev/null
s94sz=$(wc -c < /tmp/_s94.obj); r94sz=$(wc -c < tests/ref/syslist.obj)
if [ $rc94 != 0 ]; then
    echo "syslist: expected RC 0, got $rc94"; sed 's/^/          /' /tmp/_s94.out; fail=1
elif grep -q '(ALPHA,8,GAMMA) EQU' /tmp/_s94.lst || grep -q "C'/(ALPHA" /tmp/_s94.lst; then
    # the bug's own signature, not the source line: the CALL statement legitimately
    # reads `SUBL (ALPHA,8,GAMMA),BETA`, so only the GENERATED lines can say this
    echo "syslist: a sublist operand was substituted whole -- the second subscript is being dropped"; fail=1
elif ! grep -q 'ALPHA    EQU   8' /tmp/_s94.lst; then
    echo "syslist: &SYSLIST(1,1)/(1,2) did not yield ALPHA and 8"; fail=1
elif [ "$s94sz" != "$r94sz" ]; then
    echo "syslist: deck $s94sz bytes against IFOX00's $r94sz"; fail=1
else
    n94=$(( (r94sz / 80 - 1) * 80 ))
    head -c "$n94" /tmp/_s94.obj > /tmp/_s94a.$$; head -c "$n94" tests/ref/syslist.obj > /tmp/_s94b.$$
    if cmp -s /tmp/_s94a.$$ /tmp/_s94b.$$; then
        echo "syslist: OK (== IFOX00: GAMMA, BETA, the null element, and ALPHA EQU 8)"
    else
        echo "syslist: deck differs from IFOX00 before the END card"; fail=1
    fi
    rm -f /tmp/_s94a.$$ /tmp/_s94b.$$
fi
rm -f /tmp/_s94.obj /tmp/_s94.out /tmp/_s94.lst
# The balanced scan, on its own: a subscript may carry its own parentheses, and
# strchr(')') would then cut at the wrong bracket. &SYSLIST((&I+1),1) with &I=1
# must reach operand 2's first element.
{ printf '         MACRO\n&NAME    SUBI  &P1,&P2\n         LCLA  &I\n         LCLC  &V\n'
  printf '&I       SETA  1\n'
  printf '&V       SETC  \047&SYSLIST((&I+1),1)\047\n'
  printf 'NESTED   DC    C\047/&V/\047\n         MEND\n'
  printf 'T        CSECT\n         SUBI  (A,1),(DELTA,2)\n         END\n'; } > /tmp/_s94n.s
./as370 /tmp/_s94n.s -o /tmp/_s94n.obj >/tmp/_s94n.out 2>&1; rcn=$?
hexn=$(od -An -tx1 /tmp/_s94n.obj | tr -d ' \n')
if [ $rcn != 0 ]; then
    echo "syslist_nested: expected RC 0, got $rcn"; fail=1
elif ! echo "$hexn" | grep -q "61c4c5d3e3c161"; then
    echo "syslist_nested: a parenthesised subscript truncated the expression -- expected C'/DELTA/'"; fail=1
else
    echo "syslist_nested: OK (a parenthesised subscript is scanned to its own closing bracket)"
fi
rm -f /tmp/_s94n.s /tmp/_s94n.obj /tmp/_s94n.out
# --- issue #93: a parenthesised duplication factor on DC/DS ------------------
# Assembler XF takes an absolute expression in parentheses wherever a decimal
# self-defining term may stand as a duplication factor (xdcds.asm:110 --
# CLI CHAR1,JLPARN / SEE IF EXPRESSION). as370 read the '(' as the constant's
# TYPE, rejected the statement, and reserved nothing -- so every symbol after it
# in the section moved. 126 modules of a real IBM MVS source tree use it; the
# shape is a compiler-generated patch area sized over the distance between two
# labels.
#
# tests/listref/ifox-listing-dupfac.txt is IFOX00's listing for this fixture
# (JOB02900) and settles every case, including the two that decide the design:
#
#   (0)X'00'      LEGAL and silent -- reserves nothing, no diagnostic
#   forward ref   IFO231 + IFO217 + IFO206, and reserves nothing
#
# The forward-reference rule is what makes the construct implementable at all in
# two passes: by pass 2 the symbol IS defined, so a pass-2 re-evaluation would
# allocate where pass 1 allocated nothing and the location counter would move
# between the passes. Because IFOX rejects it outright, pass 1's verdict can
# simply be remembered (dup_rejected()).
#
# IFO217 is severity 12 (jermsgcd.asm SEV217) where IFO231 and IFO206 are 8, so
# ONE forward reference takes the assembly to RC 12. That is the oracle's RC and
# it is reproduced rather than flattened to 8.
#
# No deck oracle: IFOX00 does not punch at severity 12, so the listing is the
# reference here. It carries the LOC and OBJECT CODE columns, which is precisely
# what a duplication factor decides.
./as370 tests/dupfac.s -o /tmp/_d93.obj >/tmp/_d93.out 2>&1; rc93=$?
hex93=$(od -An -tx1 /tmp/_d93.obj | tr -d ' \n')
if [ $rc93 != 12 ]; then
    echo "dupfac: expected RC 12 (IFO217 is severity 12), got $rc93"; fail=1
elif ! echo "$hex93" | grep -q "4000003a"; then
    echo "dupfac: section length is not 0x3A -- the duplication factors did not size as IFOX00's"; fail=1
elif ! echo "$hex93" | grep -q "4000002840400009"; then
    echo "dupfac: no 9-byte TXT at 000028 -- CALCDC's 5 and SIMPLEDC's 4 did not both land"; fail=1
elif ! echo "$hex93" | grep -q "4000003640400004"; then
    echo "dupfac: no 4-byte TXT at 000036 -- the plain decimal control moved"; fail=1
elif ! grep -q 'IFO231) - FWDEND in line 13' /tmp/_d93.out ||
     ! grep -q 'IFO217) in line 13'          /tmp/_d93.out ||
     ! grep -q 'IFO206) in line 13'          /tmp/_d93.out ||
     ! grep -q 'IFO206) in line 15'          /tmp/_d93.out; then
    echo "dupfac: the four messages are not IFO231+IFO217+IFO206 on stmt 13 and IFO206 on stmt 15"; fail=1
elif grep -q 'in line 11' /tmp/_d93.out; then
    echo "dupfac: (0) was flagged -- a zero duplication factor is legal and reserves nothing"; fail=1
elif ! grep -q '2 Statements Flagged' /tmp/_d93.out; then
    echo "dupfac: expected the oracle's 2 flagged statements over 4 messages"; fail=1
else
    echo "dupfac: OK (expression/(0)/decimal size as IFOX00; forward ref and negative rejected at RC 12)"
fi
rm -f /tmp/_d93.obj /tmp/_d93.out
# The balanced scan, on its own. The common shape carries an inner parenthesis,
# so a strchr(')') would cut the expression at the WRONG bracket and value it at
# whatever the truncated text yields -- silently, since the result is still a
# number. A flat factor and a nested one must size the same here.
{ printf 'BAL93    CSECT\nWSTART   DS    0H\n         DS    CL32\nWEND     DS    0H\n'
  printf 'NESTED   DC    ((WEND-WSTART)/8)X\04700\047\n'
  printf 'FLAT     DC    (4)X\04700\047\n         END\n'; } > /tmp/_d93b.s
./as370 /tmp/_d93b.s -o /tmp/_d93b.obj >/tmp/_d93b.out 2>&1; rcb=$?
hexb=$(od -An -tx1 /tmp/_d93b.obj | tr -d ' \n')
if [ $rcb != 0 ]; then
    echo "dupfac_nested: expected RC 0, got $rcb"; sed 's/^/          /' /tmp/_d93b.out; fail=1
elif ! echo "$hexb" | grep -q "40000028"; then
    echo "dupfac_nested: section is not 0x28 -- 4 nested + 4 flat bytes did not both land"; fail=1
else
    echo "dupfac_nested: OK (an inner parenthesis does not truncate the expression)"
fi
rm -f /tmp/_d93b.s /tmp/_d93b.obj /tmp/_d93b.out
# --- issue #88: the summary counts STATEMENTS flagged, not messages ----------
# IFOX00's ERRORTN (ifnx6b.asm:443) holds LSTMTNO, a single fullword initialised
# to -1, and increments ERRQTY only when the statement number differs from the
# immediately preceding one -- so one statement with three diagnostics is one
# flagged statement. as370 used to sum the per-recorder message totals.
#
# Four things have to hold at once, and each has its own trap.
#
# (a) THE PRINT CAP MUST NOT REACH THE COUNT. Every one of the ten recorders
#     still stops its printed list at 128 entries. 200 over-length operand terms
#     are 200 flagged statements; before #88 the summary said 128, silently --
#     the same defect bce38d8 fixed for the continuation recorder, in the ten
#     that were left.
{ printf 'CAPPED   CSECT\n         USING CAPPED,15\n'
  i=0; while [ $i -lt 200 ]; do printf '         L     1,LONGSYMBOL%03d\n' $i; i=$((i + 1)); done
  printf '         BR    14\n         END\n'; } > /tmp/_f88a.s
./as370 /tmp/_f88a.s -o /dev/null >/tmp/_f88a.out 2>&1; rcA=$?
if [ $rcA != 8 ]; then
    echo "flagged_cap: expected RC 8 (IFO236), got $rcA"; fail=1
elif ! grep -q '200 Statements Flagged' /tmp/_f88a.out; then
    echo "flagged_cap: the count did not survive the 128-entry print cap: $(grep 'Assembler Done' /tmp/_f88a.out)"; fail=1
else
    echo "flagged_cap: OK (200 flagged statements counted, 128 printed)"
fi
# (b) TWO RECORDERS, ONE STATEMENT, ONE COUNT. A statement continued onto a card
#     with non-blanks in columns 1-15 (IFO026) that ALSO references an undefined
#     symbol (IFO188) is ONE flagged statement -- the two diagnostics reach the
#     summary through different key spaces (the continuation one is raised while
#     cards are joined, before lines[] exists) and used to be added up.
{ printf 'T        CSECT\n         USING T,15\n'
  printf '%-71sX\n' '         MVC   FIELD(8),'
  printf 'JUNK             0(3)\n'
  printf '         BR    14\n         END\n'; } > /tmp/_f88b.s
./as370 /tmp/_f88b.s -o /dev/null >/tmp/_f88b.out 2>&1
if ! grep -q '1 Statement Flagged' /tmp/_f88b.out; then
    echo "flagged_overlap: one statement in both diagnostic spaces counted more than once: $(grep 'Assembler Done' /tmp/_f88b.out)"; fail=1
else
    echo "flagged_overlap: OK (continuation + undefined symbol on one statement = 1)"
fi
# (c) AND THE RECONCILIATION MUST NOT OVER-REACH. The card number is the only key
#     the two spaces share, and a LIBRARY MEMBER's card numbers are member-
#     relative: member card 4 and primary-source card 4 are different statements.
#     Subtracting on the number alone turns this two-statement module into one --
#     an UNDER-count, which hides a diagnostic, so it is the worse direction.
mlib88=/tmp/_ml88.$$
mkdir -p "$mlib88"
{ printf '         MACRO\n&L       BADM\n'
  printf '%-71sX\n' '&L       MVC   0(8,1),'
  printf 'JUNK             0(2)\n'
  printf '         MEND\n'; } > "$mlib88/badm.macro"
{ printf 'T        CSECT\n         USING T,15\n'
  printf 'LBL      BADM\n'
  printf '         L     1,NOSUCH\n'
  printf '         BR    14\n         END\n'; } > "$mlib88/a.s"
./as370 "$mlib88/a.s" -I "$mlib88" -o /dev/null >"$mlib88/a.out" 2>&1
if ! grep -q '2 Statements Flagged' "$mlib88/a.out"; then
    echo "flagged_libcard: a member-relative card number was merged with a primary-source one: $(grep 'Assembler Done' "$mlib88/a.out")"; fail=1
else
    echo "flagged_libcard: OK (member card 4 and source card 4 stay two statements)"
fi
# (d) THE KNOWN RESIDUAL, PINNED AS A TRIPWIRE -- NOT A PASSING FEATURE.
#     One GENERATED statement that is both badly continued and references an
#     undefined symbol. IFOX00 counts 1; as370 counts 2, because the continuation
#     diagnostic carries a member-relative card number that names no statement in
#     this numbering, so it cannot be reconciled with the lines[] one.
#
#     Closing it needs the origin (member, card) of every generated line threaded
#     through the macro expander -- issue #91. When that lands, this case becomes
#     1 and the assertion below fails, which is the point: it brings whoever does
#     it here instead of leaving the number to be discovered.
#
#     Measured: 0 of 835 ecosystem modules produce a library-member continuation
#     diagnostic at all -- #81 (a library macro is read to its MEND, and no card
#     further) removed the last of them.
mlib89=/tmp/_ml89.$$
mkdir -p "$mlib89"
{ printf '         MACRO\n&L       BOTHM\n'
  printf '%-71sX\n' '&L       MVC   FIELD(8),'
  printf 'JUNK             0(2)\n'
  printf '         MEND\n'; } > "$mlib89/bothm.macro"
{ printf 'T        CSECT\n         USING T,15\n'
  printf 'LBL      BOTHM\n'
  printf '         BR    14\n         END\n'; } > "$mlib89/a.s"
./as370 "$mlib89/a.s" -I "$mlib89" -o /dev/null >"$mlib89/a.out" 2>&1
if grep -q '1 Statement Flagged' "$mlib89/a.out"; then
    echo "flagged_libmac: #91 looks implemented -- this tripwire should now assert 1, not 2"; fail=1
elif grep -q '2 Statements Flagged' "$mlib89/a.out"; then
    echo "flagged_libmac: OK (documented residual #91: a library-member continuation counts on its own, 2 for IFOX00's 1)"
else
    echo "flagged_libmac: neither the documented 2 nor the correct 1: $(grep 'Assembler Done' "$mlib89/a.out")"; fail=1
fi
rm -rf /tmp/_f88a.s /tmp/_f88a.out /tmp/_f88b.s /tmp/_f88b.out "$mlib88" "$mlib89"

# --- a LIBRARY macro is read to its MEND and not one card further ------------
# SYS1.MACLIB members routinely keep their PL/S source as comment cards AFTER
# the MEND, and some of those cards reach column 72: IEFJESCT's MEND is at
# record 57 with continued cards at 81 and 112, GETMAIN's at 416 with one at 419.
# IFOX00 never reads them -- `IEFJESCT ,` assembles RC 0 on the guest, with
# LIBMAC as well, so they are not merely unlisted -- while the identical card
# INSIDE a definition draws IFO026 and eats the model statement behind it
# (JOB02869). Applying the continuation rule to the whole member gave 21 libc370
# and 12 rexx370 modules a warning on cards the guest does not read.
#
# COPY is the other half of that measurement and is deliberately NOT this case:
# `COPY IEFJESCT` reads the member entire and flags both cards (JOB02866).
mlib=/tmp/_mlib.$$
mkdir -p "$mlib"
{ printf '         MACRO\n&L       TRAILM\n&L       DC    F\0475\047\n         MEND\n'
  printf '%-71sX\n' '* PL/S text kept after MEND, reaching column 72'
  printf '* the card a continued comment would eat\n'; } > "$mlib/trailm.macro"
{ printf '         MACRO\n&L       INSIDM\n'
  printf '%-71sX\n' '* a comment INSIDE the definition, reaching column 72'
  printf '&L       DC    F\0476\047\n         MEND\n'; } > "$mlib/insidm.macro"
# the fixture is only a fixture while that card really is 72 columns
if [ "$(awk 'NR==5{print length($0)}' "$mlib/trailm.macro")" != 72 ]; then
    echo "libmac_mend: BROKEN FIXTURE (the trailing card is not 72 columns)"; fail=1
fi
printf 'LIBM     CSECT\nLBL      TRAILM\n         END\n' > "$mlib/a.s"
printf 'LIBM     CSECT\nLBL      INSIDM\n         END\n' > "$mlib/b.s"
./as370 "$mlib/a.s" -I "$mlib" -o "$mlib/a.obj" >"$mlib/a.out" 2>&1; rcA=$?
# --strict-cont for the same reason as diag_cap: what this asserts is that a
# column-72 comment INSIDE a library macro definition eats the model statement
# and is flagged for it, not what severity the flag carries.
./as370 --strict-cont "$mlib/b.s" -I "$mlib" -o "$mlib/b.obj" >"$mlib/b.out" 2>&1; rcB=$?
if [ $rcA != 0 ]; then
    echo "libmac_mend: text after MEND was read (rc $rcA, expected 0)"; cat "$mlib/a.out"; fail=1
elif ! od -An -tx1 "$mlib/a.obj" | tr -d ' \n' | grep -q 00000005; then
    echo "libmac_mend: the macro's own DC F'5' did not survive"; fail=1
elif [ $rcB != 8 ]; then
    echo "libmac_mend: a column-72 comment INSIDE the definition not flagged (rc $rcB, expected 8 -- it eats the model statement)"; fail=1
elif ! grep -q 'IFO026' "$mlib/b.out"; then
    echo "libmac_mend: expected IFO026 for the card inside the definition"; fail=1
elif od -An -tx1 "$mlib/b.obj" | tr -d ' \n' | grep -q 00000006; then
    echo "libmac_mend: the model statement behind that comment should have been eaten"; fail=1
else
    echo "libmac_mend: OK (a library macro stops at MEND; a continued comment inside it still eats the next card)"
fi
rm -rf "$mlib"

# --- issue #305: a COPY'd card inside a macro is not a model statement -------
# #302 made a BLANK in a generated statement stop ending the operand, because
# IFOX00 fixes the field boundaries on the MODEL card and substitutes into them.
# It read that condition off LF_GEN -- "this line came out of a macro expansion"
# -- and a card a COPY brings INTO an expansion satisfies it without being a
# model statement at all: nothing is substituted into it and no model card cut
# its remark off. So the remark joined the operand, and a remark containing a
# COMMA then split into further operands, each beginning with a blank where the
# constant type belongs. JCOMMON's `JLVTMDT DS 0CL24  ASM LEVEL, TIME, DATE'
# gave two of them; three IFNX modules IFOX00 assembles clean went to RC 8.
#
# The fixture asserts BOTH rules, because a fix for either one alone passes half
# of it and the two live one line apart:
#   vor #304 (e28d86e)   rc 8 -- the substituted blank ended the operand
#   main     (7a0cd90)   rc 8 -- the COPY'd remark became two bad operands
#   both correct         rc 0
# Only a remark holding a comma shows the second, which is why it reached three
# modules and not three hundred -- and why the member below carries two.
cpm=/tmp/_cpyrem.$$
mkdir -p "$cpm"
printf '%-71s\n' \
  'GRP      DS    0CL24                    SIZE, TIME AND DATE' \
  'GRPA     DS    CL10                     FIRST PART' \
  'GRPB     DS    CL14                     SECOND, AND LAST' > "$cpm/cpyrem"
# it is only a fixture while the remarks really do carry a comma
if [ "$(grep -c ',' "$cpm/cpyrem")" != 2 ]; then
    echo "copyrem: BROKEN FIXTURE (the COPY'd remarks carry no comma)"; fail=1
fi
printf '%-71s\n' \
  '         MACRO' \
  '         GENC' \
  '         COPY  CPYREM' \
  '         MEND' \
  '         MACRO' \
  '         GENB  &P' \
  '         LCLC  &Z' \
  "&Z       SETC  ' '" \
  '         INNER &P,&Z,LAST' \
  '         MEND' \
  '         MACRO' \
  '         INNER &A,&B,&C' \
  "         AIF   ('&C' EQ 'LAST').OK" \
  "         MNOTE 8,'SUBSTITUTED BLANK ENDED THE OPERAND'" \
  '.OK      ANOP' \
  "GOT&A    DC    C'&C'" \
  '         MEND' \
  'T        CSECT' \
  '         GENC' \
  '         GENB  X' \
  '         DC    AL1(GRPA-GRP)' \
  '         DC    AL1(GRPB-GRP)' \
  '         DC    AL1(GRPB+14-GRP)' \
  '         END' > "$cpm/a.s"
./as370 "$cpm/a.s" -I "$cpm" -o "$cpm/a.obj" >"$cpm/a.out" 2>&1; rcC=$?
if grep -q 'Invalid type declared' "$cpm/a.out"; then
    echo "copyrem: the COPY'd card's remark joined the operand (#305)"; fail=1
elif grep -q 'SUBSTITUTED BLANK' "$cpm/a.out"; then
    echo "copyrem: a substituted blank ended the operand (#302 regressed)"; fail=1
elif [ $rcC != 0 ]; then
    echo "copyrem: rc $rcC, expected 0"; cat "$cpm/a.out"; fail=1
elif ! od -An -tx1 "$cpm/a.obj" | tr -d ' \n' | grep -q 000a18; then
    echo "copyrem: GRPA-GRP / GRPB-GRP / the group length are not 0, 10, 24"; fail=1
else
    echo "copyrem: OK (a COPY'd remark stays a remark; a substituted blank stays in the field)"
fi
rm -rf "$cpm"

# ---- COPY'd symbols carry their attributes (cc370, IFNX5P) ----------------
# T' of a symbol defined inside a COPY member answered 'U', because the
# prescan that builds the attribute table walked the source cards and never
# opened the member.  IFNX5P does `COPY X5COM' and then GOIF1 (APVTMACS)
# tests `T'LNCNT': with 'U' it generates the four-byte CLI where IFOX00
# generates the six-byte CLC, and every branch target after it moves four
# bytes -- 1,600 differing bytes in one module from one attribute.
#
# The control is inside the fixture: LOCAL and CPYSYM are the same DS F,
# one written here and one in the member, so they must answer alike.
cpa=/tmp/_copyattr.$$
mkdir -p "$cpa"
printf '%-71s\n' \
  'CPYSYM   DS    F                        SAME AS LOCAL BELOW' > "$cpa/cpyattr"
printf '%-71s\n' \
  '         MACRO' \
  '         SHOW  &C,&W' \
  "         AIF   (T'&C EQ 'U').ISU" \
  "GOT&W    DC    C'F'" \
  '         MEXIT' \
  '.ISU     ANOP' \
  "GOT&W    DC    C'U'" \
  '         MEND' \
  'T        CSECT' \
  'LOCAL    DS    F' \
  '         COPY  CPYATTR' \
  '         SHOW  LOCAL,A' \
  '         SHOW  CPYSYM,B' \
  '         END' > "$cpa/a.s"
./as370 "$cpa/a.s" -I "$cpa" -o "$cpa/a.obj" >"$cpa/a.out" 2>&1; rcA=$?
gotA=$(od -An -c "$cpa/a.obj" 2>/dev/null | tr -d ' \n' | grep -c . )
if [ $rcA != 0 ]; then
    echo "copyattr: rc $rcA, expected 0"; cat "$cpa/a.out"; fail=1
elif ! od -An -tx1 "$cpa/a.obj" | tr -d ' \n' | grep -q c6c6; then
    # C6 C6 = 'F','F' -- both SHOWs took the not-U path.  A single C6E4
    # ('F','U') is the defect: the local symbol typed, the COPY'd one not.
    echo "copyattr: T' of a COPY'd symbol is not its type (IFNX5P)"; fail=1
else
    echo "copyattr: OK (a COPY'd symbol carries its type attribute)"
fi
rm -rf "$cpa"

# --- issue #307: a COPY'd card inside a macro is substituted, and from the ----
# ---              enclosing expansion's variables ----------------------------
# The other half of #305. IFOX00 splices a COPY'd member into the macro body in
# its edit phase, so the member's cards are model statements of THAT expansion:
# their variable symbols are substituted, and their conditional assembly reads
# the same variables. as370 expanded COPY lazily, substituted nothing into such
# a card, and evaluated its AIF against open code.
#
# ICOMMON's `&COMPNM.X4V01  CONTAINS  EVAL' reached CONTAINS with the LITERAL
# name. CONTAINS stores it in a global array; GOTO takes `'&X0(1)'(4,5)' of it,
# which of `&COMPNM.X4V01' is `MPNM.'; and `L R12,MPNM.' was reported as an
# undefined symbol some 900 statements later, in seven IFNX modules.
#
# The fixture writes the SAME call twice -- once in the macro body, once in a
# member the body COPYs, behind an AIF on the macro's own parameter -- and
# CHECK requires both to have produced ABCCPY01. The equality alone would not
# do: if neither substituted, both would hold `&G.CPY01' and agree. The name is
# asserted, so a wrong answer cannot pass by being wrong twice.
#   main b799ae0    COPY NAME IS ><   (the AIF never saw &SEL)   rc 8
#   this            rc 0
cpv=/tmp/_cpysub.$$
mkdir -p "$cpv"
printf '%-71s\n' \
  "         AIF   ('&SEL' NE 'YES').SKIP" \
  '&G.CPY01 INNER FROMCOPY' \
  '.SKIP    ANOP' > "$cpv/cpysub"
printf '%-71s\n' \
  '         MACRO' \
  '&P       INNER &D' \
  '         GBLC  &SAWC,&SAWB' \
  "         AIF   ('&D' EQ 'FROMCOPY').C" \
  "&SAWB    SETC  '&P'" \
  '         MEXIT' \
  '.C       ANOP' \
  "&SAWC    SETC  '&P'" \
  '         MEND' \
  '         MACRO' \
  '         CHECK' \
  '         GBLC  &SAWC,&SAWB' \
  "         AIF   ('&SAWC' EQ 'ABCCPY01').N1" \
  "         MNOTE 8,'COPY NAME IS >&SAWC<'" \
  ".N1      AIF   ('&SAWB' EQ 'ABCCPY01').N2" \
  "         MNOTE 8,'BODY NAME IS >&SAWB<'" \
  '.N2      ANOP' \
  '         MEND' \
  '         MACRO' \
  '         OUTER &SEL' \
  '         GBLC  &G' \
  "&G       SETC  'ABC'" \
  '         COPY  CPYSUB' \
  '&G.CPY01 INNER INBODY' \
  '         MEND' \
  'T        CSECT' \
  '         OUTER YES' \
  '         CHECK' \
  '         END' > "$cpv/a.s"
./as370 "$cpv/a.s" -I "$cpv" -o "$cpv/a.obj" >"$cpv/a.out" 2>&1; rcV=$?
if grep -q 'COPY NAME IS' "$cpv/a.out"; then
    echo "copysubst: $(grep -o 'COPY NAME IS .*' "$cpv/a.out" | head -1) -- the COPY'd card did not substitute (#307)"; fail=1
elif grep -q 'BODY NAME IS' "$cpv/a.out"; then
    echo "copysubst: $(grep -o 'BODY NAME IS .*' "$cpv/a.out" | head -1) -- the body call itself is wrong"; fail=1
elif [ $rcV != 0 ]; then
    echo "copysubst: rc $rcV, expected 0"; cat "$cpv/a.out"; fail=1
else
    echo "copysubst: OK (a COPY'd card substitutes, and its AIF reads the expansion's variables)"
fi
rm -rf "$cpv"

# --- issue #287: a macro definition is as long as it is ----------------------
# The body was two fixed 4,096-entry arrays and the append was guarded by
# `if (m->nbody < 4096)' with nothing said, and the library reader cut at 4,096
# statements before capture_macro ever saw the rest. NETSOL is 6,881 cards, so
# ISTNSC00 -- which calls it -- lost two whole control sections, 24,909 bytes of
# object, and reported the loss as undefined symbols and addressability errors
# several hundred statements away from the cut.
#
# The fixture needs no oracle: it is a definition whose LAST card is the only
# one that generates anything, so either the byte is there or the body was cut.
# 5,000 macro comments sit in front of it -- above the old cap on both the
# reader and the body array, and cheap to generate.
#   main 847aed7   no object at all, rc 0, nothing said
#   this           DC C'LAST' assembled
bigm=/tmp/_bigmac.$$
mkdir -p "$bigm"
{ printf '         MACRO\n         BIGM\n'
  i=1
  while [ $i -le 5000 ]; do printf '.* filler %d\n' $i; i=$((i + 1)); done
  printf "         DC    C'LAST'\n         MEND\n"; } > "$bigm/bigm.macro"
# it is only a fixture while the body really is longer than the old cap
bodyn=$(wc -l < "$bigm/bigm.macro")
if [ "$bodyn" -le 4096 ]; then
    echo "bigmacro: BROKEN FIXTURE (body is $bodyn cards, not past the 4096 cap)"; fail=1
fi
printf 'T        CSECT\n         BIGM\n         END\n' > "$bigm/a.s"
./as370 "$bigm/a.s" -I "$bigm" -o "$bigm/a.obj" >"$bigm/a.out" 2>&1; rcB=$?
if [ $rcB != 0 ]; then
    echo "bigmacro: rc $rcB, expected 0"; head -3 "$bigm/a.out"; fail=1
elif ! od -An -tx1 "$bigm/a.obj" | tr -d ' \n' | grep -q d3c1e2e3; then
    echo "bigmacro: the last card of a 5002-card macro body was cut (#287)"; fail=1
else
    echo "bigmacro: OK (a macro body past 4096 cards is read and expanded whole)"
fi
rm -rf "$bigm"

# --- issue #334: a macro's parameter VALUES are as many as its prototype ------
# struct ctx's pv[] was 100 where the prototype table beside it is MAXPARM (256)
# and its own comment names the module that needs more -- IDACB2 declares 127.
# Every expansion of it wrote 27 entries, 6,912 bytes, past the end of pv[] and
# into the rest of the context; DEFCCW at 200 parameters wrote 25,600.
# It changed no output, which is why it survived. It was found by adding an
# unrelated field AFTER pv[]: 70 modules then assembled differently and the new
# field turned out to be innocent. AddressSanitizer sees nothing unless pv[] is
# moved to the end of the struct, because the write stays inside the calloc.
# THIS FIXTURE DOES NOT FAIL ON THE PRE-FIX BINARY, and saying so is the point.
# The overflow is silent -- the bytes land in the rest of the context and change
# nothing -- so a 150-parameter macro assembles correctly on fb621ad as well.
# Checked, rather than assumed: it passes on both.
# What it guards is the BOUND. If pv[] is ever narrowed again, or a later change
# makes the landing zone matter, this is the cheap check that says so. The
# instrument that actually shows the write is AddressSanitizer with pv[] moved
# to the END of struct ctx, where the overrun leaves the allocation:
#   ==ERROR: AddressSanitizer: heap-buffer-overflow / WRITE of size 1 / mexp_line
# In its normal position the write stays inside the calloc and no sanitizer sees
# it, which is how it survived.
wide=/tmp/_widemac.$$
mkdir -p "$wide"
# The prototype and the call both need real continuation cards: 150 parameters
# do not fit in columns 16-71. awk builds them -- text to column 71, non-blank
# in 72 on every card but the last.
awk 'BEGIN{
  s=""; for(i=1;i<=150;i++){ s=s (i>1?",":"") "&P" i }
  printf "         MACRO\n"
  emit(s, "         WIDEM ")
  printf "         DC    C'\''&P150'\''\n         MEND\n"
}
function emit(t, head,   line, cut, i) {
  line = head t
  while (length(line) > 71) {
    cut = 71
    while (cut > 16 && substr(line, cut, 1) != ",") cut--
    printf "%-71sX\n", substr(line, 1, cut)
    line = sprintf("%15s%s", "", substr(line, cut + 1))
  }
  print line
}' > "$wide/widem.macro"
awk 'BEGIN{
  s=""; for(i=1;i<=149;i++){ s=s "X," } s=s "LAST"
  printf "T        CSECT\n"
  emit(s, "         WIDEM ")
  printf "         END\n"
}
function emit(t, head,   line, cut) {
  line = head t
  while (length(line) > 71) {
    cut = 71
    while (cut > 16 && substr(line, cut, 1) != ",") cut--
    printf "%-71sX\n", substr(line, 1, cut)
    line = sprintf("%15s%s", "", substr(line, cut + 1))
  }
  print line
}' > "$wide/a.s"
./as370 "$wide/a.s" -I "$wide" -o "$wide/a.obj" >"$wide/a.out" 2>&1; rcW=$?
if [ $rcW != 0 ]; then
    echo "widemac: rc $rcW, expected 0"; head -3 "$wide/a.out"; fail=1
elif ! od -An -tx1 "$wide/a.obj" | tr -d ' \n' | grep -q d3c1e2e3; then
    echo "widemac: the 150th parameter's value did not arrive (#334)"; fail=1
else
    echo "widemac: OK (a 150-parameter macro binds every value inside pv[])"
fi
rm -rf "$wide"

# --- issue #320: the severity IFOX00 gives a card it does not flag -----------
# A comment card reaching column 72 eats the card under it. When that card's
# columns 1-15 are blank, as370 already SAID the right thing -- its message reads
# "IFOX00 does not even warn here" -- and then raised the return code to 4
# anyway. Measured on the oracle: NO STATEMENTS FLAGGED, HIGHEST SEVERITY 0, and
# the deck byte-identical on both sides. Eight modules disagreed with IFOX00 on
# decks that were already right, and ISTNSC00 became the ninth the moment #287
# let the reader reach that far into NETSOL.
# The louder reading is still available: --strict-cont raises exactly these to 8,
# which is where it belongs -- a lost statement nobody is told about is how
# nsf370 shipped a comment card that had eaten a DCBD.
# The deck is in the loop above; what this block asserts is the RETURN CODE,
# which is the whole of the divergence.
#   7ef4000        rc 4
#   IFOX00, this   rc 0, and --strict-cont still 8
./as370 tests/contsev.s -o /dev/null >/tmp/_cs.$$ 2>&1; rcS=$?
./as370 --strict-cont tests/contsev.s -o /dev/null >/dev/null 2>&1; rcT=$?
if [ $rcS != 0 ]; then
    echo "contsev: rc $rcS, expected 0 -- IFOX00 does not flag this card (#320)"; cat /tmp/_cs.$$; fail=1
elif [ $rcT != 8 ]; then
    echo "contsev: --strict-cont gave $rcT, expected 8 -- the guard must survive the default going quiet"; fail=1
elif ! grep -q 'consumed as a continuation' /tmp/_cs.$$; then
    echo "contsev: the card should still be REPORTED, only not counted"; fail=1
else
    echo "contsev: OK (IFOX00's severity 0 by default, still 8 under --strict-cont, still reported)"
fi
rm -f /tmp/_cs.$$

# The deck is in the loop above and cannot show any of this: what IFO220 changes
# is the return code and nothing else. Two flagged, and the two controls silent.
./as370 tests/align.s -o /dev/null >/tmp/_al.$$ 2>&1; rcA=$?
nal=$(grep -c 'IFO220' /tmp/_al.$$ || true)
if [ $rcA != 4 ]; then
    echo "align: rc $rcA, expected 4"; cat /tmp/_al.$$; fail=1
elif [ "$nal" != 2 ]; then
    echo "align: $nal IFO220 diagnostics, expected exactly 2 -- the controls must stay silent (#323)"; grep 'IFO220' /tmp/_al.$$; fail=1
elif grep -q "7(,9)" /tmp/_al.$$; then
    echo "align: the explicit-base operand was flagged; IFOX00 does not check it"; fail=1
elif grep -qE "Alignment error - BX(H|LE)" /tmp/_al.$$; then
    echo "align: a branch target was flagged; that cost 95 modules once already"; fail=1
else
    echo "align: OK (two symbol operands flagged, explicit base and IC silent, == IFOX00)"
fi
rm -f /tmp/_al.$$

# --- issue #325: a continuation card with nothing on it ----------------------
# IFOX00 gives IFO026 for a continuation card that is blank from the continue
# column to 71, and as370 said nothing at all. The message's own wording --
# "characters appear between the begin and continue columns" -- is narrower than
# the condition it is issued for, which is why reading the text rather than
# measuring the behaviour would have missed it.
# Two controls, and the second one is why this took two gate runs:
#   2  a continuation carrying text at column 16 -- an ordinary one.
#   3  a blank card in the MIDDLE of a continuation. Those blanks are DATA
#      inside a character constant, not an empty continuation. `WTO' with a long
#      run of blanks in its message is the shape, and IER8CM, IFDOLT12,
#      ILRPGEXP and four others write exactly that. Flagging them cost seven
#      modules against the three this gains -- the rule without the condition is
#      NET NEGATIVE, and the gate is what said so.
# Measured on the oracle: statement 3 flagged, statements 6 and 11 not,
# severity 4, deck unchanged.
#   1112488        silent, rc 0
#   IFOX00, this   one flagged, rc 4
./as370 tests/blankcont.s -o /dev/null >/tmp/_bc.$$ 2>&1; rcBC=$?
nbc=$(grep -c 'Continuation card is empty' /tmp/_bc.$$ || true)
if [ $rcBC != 4 ]; then
    echo "blankcont: rc $rcBC, expected 4"; cat /tmp/_bc.$$; fail=1
elif [ "$nbc" != 1 ]; then
    echo "blankcont: $nbc empty-continuation diagnostics, expected exactly 1 -- the card with text at column 16 must stay silent (#325)"; fail=1
else
    echo "blankcont: OK (an empty continuation card is IFO026, one with text at column 16 is not)"
fi
rm -f /tmp/_bc.$$

# --- issue #68: the END literal pool belongs to the FIRST control section -----
# IFOX00 (xfour.asm, ENDING) resumes the first control section at its highest
# address when END is reached with a non-empty pool, assembles the pool there and
# restores the counter -- so the pool's bytes are punched LAST but carry the
# first section's ESDID and an address inside it, and every section behind the
# first moves up by what the pool took. as370 used to place the pool wherever the
# location counter had reached at END, which lands it in the LAST section: the
# same place only while the module has one section, which is the whole corpus.
#
# The rule itself is validated against IFOX00's own deck on the reporter's
# three-section ksdsnatr (issue #68, now byte-identical apart from the END-card
# IDR). litpool_csect.s is the mechanism test and covers what ksdsnatr does not:
# an LTORG *after* the first section closes (so the pool END flushes is not the
# one open at the boundary, and the LTORG's own pool must stay put), a literal
# first referenced from a LATER section, and an =A literal in the moved pool.
# There is no oracle deck for this shape, so the bytes below are derived from the
# rule; ksdsnatr is what proves the rule.
#
# One part of the derivation was wrong, and an oracle has since refuted it: the
# L and MVC in POOLA reference literals that the LTORG places in POOLC, and the
# only USING in range is POOLA's. A literal is addressed in the section that
# placed it, so IFOX00 answers that shape with IFO209 and zeroes the instruction
# (MVSTK5-REF JOB00302, tests/xrefcov.s case 10; #581). Until #581 this test
# demanded rc 0 here. The bytes checked below are untouched by it.
./as370 tests/litpool_csect.s -o /tmp/_o68.obj >/tmp/_o68.out 2>&1; rc68=$?
if [ $rc68 != 8 ] || [ "$(grep -c 'ERROR: Addressability error' /tmp/_o68.out)" != 2 ] ||
   ! grep -q 'Addressability error.* in line 42 - L$' /tmp/_o68.out || ! grep -q 'Addressability error.* in line 43 - MVC' /tmp/_o68.out; then
    echo "litpool_csect: FAIL (expected rc 8 and IFO209 on lines 42 and 43, got rc $rc68)"; grep ERROR /tmp/_o68.out; fail=1
else
    hex=$(od -An -tx1 -v /tmp/_o68.obj | tr -d ' \n')   # -v: the card is taken by offset, so no run may collapse
    # ESD: POOLA len 0x20 -- its own 0x12 of content plus the pool at 0x18.
    # POOLB and POOLC are pushed up by it (0x20 and 0x30, not 0x18 and 0x28),
    # and POOLC's length is its own content only: it keeps the LTORG's pool but
    # no longer the END one.
    esd68=d7d6d6d3c14040400000000040000020d7d6d6d3c2404040000000204000000dd7d6d6d3c3404040000000304000000e
    # the pool's TXT card, taken by POSITION: card 4 of 6 (ESD, POOLA's text,
    # POOLC's text, the pool, RLD, END) -- so it is the LAST text card, punched
    # after every other, addressed 0x18 under ESDID 1 (POOLA) and holding =F'2'
    # then =A(ATAB), segment order with first-reference order inside a segment.
    ncards=$(( $(wc -c < /tmp/_o68.obj) / 80 ))
    poolcard=$(echo "$hex" | cut -c481-528)
    # the moved =A's RLD: R=1 P=1 (POOLA, not the section that referenced it)
    rld68=000100010c00001c
    if ! echo "$hex" | grep -q "$esd68"; then
        echo "litpool_csect: FAIL (END pool not charged to the first control section)"; fail=1
    elif [ "$ncards" != 6 ] || [ "$poolcard" != 02e3e7e3400000184040000840400001000000020000000c ]; then
        echo "litpool_csect: FAIL (pool TXT card not last / not addressed in the first section)"; fail=1
    elif ! echo "$hex" | grep -q "$rld68"; then
        echo "litpool_csect: FAIL (moved =A literal does not relocate against the first section)"; fail=1
    elif ! echo "$hex" | grep -q "00000001c1c25820c0165830c01a"; then
        echo "litpool_csect: FAIL (LTORG's own pool moved, or the later references lost their base)"; fail=1
    else
        echo "litpool_csect: OK (END pool in POOLA at 0x18, punched last; LTORG's pool stays in POOLC)"
    fi
fi
rm -f /tmp/_o68.obj /tmp/_o68.out

# --- issue #53 (step 1): nothing may reserve zero storage in silence ---------
# The DC/DS type chain ended in a label-only arm with no default: an unhandled
# type defined its label, reserved nothing, did not advance the location counter
# and returned RC 0 -- so every later symbol in the section moved and the ESD
# length agreed with the short figure. CXD was the same shape one layer worse,
# sitting in note_unknown's skip[] and so exempted from diagnosis outright.
#
# Two message classes, and they must stay distinct. Assembler XF has exactly
# fifteen constant types (C X B P Z L D E F H A Y V Q S -- the letters ORGed to
# a non-zero code in IFOX00's DCTBL, ifnx5d.asm:1164). A letter outside that set
# is IFOX00's ERR198 "INVALID TYPE DECLARED ON DC/DS/DXD CONSTANT", severity 8
# (jermsgcd.asm SEV198). P Z E L S Q are VALID types as370 has not implemented;
# calling those invalid would be as misleading as the silence it replaces.
q="'"
dcfail=0
# (a) every valid Assembler XF type is implemented now: Q and CXD were the last
# (#810, the as370 half of #76).  Q naming something that is not a DXD or a
# DSECT is IFOX00's IFO207 (QKON, ifnx5d.asm:833), and CXD assembles silently.
printf 'T        CSECT\nD1       DC    Q(T)\n         END\n' > /tmp/_d53.s
./as370 /tmp/_d53.s -o /tmp/_d53.obj >/tmp/_d53.out 2>&1
if [ $? -ne 8 ] || ! grep -q "IFO207" /tmp/_d53.out; then
    echo "dc_types: FAIL (DC Q(T) on a CSECT name is not IFO207)"; dcfail=1; fi
printf 'T        CSECT\nD1       DC    Q(X)\nX        DXD   F\n         END\n' > /tmp/_d53.s
./as370 /tmp/_d53.s -o /tmp/_d53.obj >/tmp/_d53.out 2>&1
if [ $? -ne 8 ] || ! grep -q "IFO231" /tmp/_d53.out; then
    echo "dc_types: FAIL (DC Q of a later DXD is not IFO231)"; dcfail=1; fi
printf 'T        CSECT\nX        DXD   F\nD1       DC    Q(X)\n         END\n' > /tmp/_d53.s
./as370 /tmp/_d53.s -o /tmp/_d53.obj >/tmp/_d53.out 2>&1
if [ $? -ne 0 ]; then echo "dc_types: FAIL (DC Q of an earlier DXD must assemble silently)"; dcfail=1; fi
# ...and the other direction, which is what #108 actually changed: S must no
# longer be reported at all.
printf 'T        CSECT\n         USING T,12\nD1       DC    S(T)\n         END\n' > /tmp/_d53.s
./as370 /tmp/_d53.s -o /tmp/_d53.obj >/tmp/_d53.out 2>&1
if [ $? -ne 0 ] || grep -q "not implemented by as370" /tmp/_d53.out; then
    echo "dc_types: FAIL (DC S is implemented now; it must assemble silently)"; dcfail=1; fi
printf 'T        CSECT\nX1       CXD\n         END\n' > /tmp/_d53.s
./as370 /tmp/_d53.s -o /tmp/_d53.obj >/tmp/_d53.out 2>&1
if [ $? -ne 0 ]; then echo "dc_types: FAIL (CXD must assemble silently)"; dcfail=1; fi
# (b) letters outside the fifteen -> RC 8, ERR198 wording
for t in "W${q}99${q}" "G${q}1${q}"; do
    printf 'T        CSECT\nD1       DC    %s\n         END\n' "$t" > /tmp/_d53.s
    ./as370 /tmp/_d53.s -o /tmp/_d53.obj >/tmp/_d53.out 2>&1
    if [ $? -ne 8 ]; then echo "dc_types: FAIL (DC $t did not give RC 8)"; dcfail=1
    elif ! grep -q "Invalid type declared on DC/DS/DXD constant" /tmp/_d53.out; then
        echo "dc_types: FAIL (DC $t not reported as ERR198)"; dcfail=1; fi
done
# (b2) no type letter at all -- a bare DS 0, or an empty element in the operand
# list (a trailing comma that is NOT a column-72 continuation). Both are invalid
# to IFOX00 and both used to pass silently; they get their own wording rather
# than "invalid type - ?".
for src in 'A        DS    0' "B        DC    F${q}1${q},"; do
    printf 'T        CSECT\n%s\n         END\n' "$src" > /tmp/_d53.s
    ./as370 /tmp/_d53.s -o /tmp/_d53.obj >/tmp/_d53.out 2>&1
    if [ $? -ne 8 ] || ! grep -q "has no constant type" /tmp/_d53.out; then
        echo "dc_types: FAIL (typeless operand not flagged: $src)"; dcfail=1; fi
done
# a continued DC (column 72) must still assemble -- the folded operand must not
# look like a trailing-comma list to the check above
{ echo 'T        CSECT'
  printf '%-71sX\n' "L1       DC    F${q}1${q},F${q}2${q},"   # continuation marker in column 72
  echo "               F${q}3${q}"
  echo '         END'; } > /tmp/_d53.s
./as370 /tmp/_d53.s -o /tmp/_d53.obj >/dev/null 2>&1 || { echo "dc_types: FAIL (continued DC wrongly rejected)"; dcfail=1; }

# (c) control -- the nine implemented types must NOT be over-rejected. Y(0),
# not Y(T): a relocatable Y-con is IFO205 at severity 4 under IFOX00's default
# YFLAG (#582), so it cannot be a must-assemble-clean control.
for t in "C${q}A${q}" "X${q}01${q}" "B${q}1${q}" "F${q}1${q}" "H${q}1${q}" "D${q}1${q}" "A(T)" "Y(0)" "V(EXTFOO)" "P${q}1${q}" "Z${q}1${q}" "E${q}1.5${q}" "L${q}1.5${q}"; do
    printf 'T        CSECT\nD1       DC    %s\n         END\n' "$t" > /tmp/_d53.s
    if ! ./as370 /tmp/_d53.s -o /tmp/_d53.obj >/dev/null 2>&1; then
        echo "dc_types: FAIL (implemented type $t wrongly rejected)"; dcfail=1; fi
done
[ $dcfail = 0 ] && echo "dc_types: OK (Q: IFO207/IFO231 as IFOX00, CXD and S silent; W/G as ERR198; implemented types unmoved)"
fail=$((fail + dcfail))
rm -f /tmp/_d53.s /tmp/_d53.obj /tmp/_d53.out

# --- issue #53 (step 2): packed and zoned decimal ----------------------------
# Bytes pinned to IFOX00's PKON/ZKON (ifnx5d.asm:572-663), not to an oracle deck
# -- nothing in the ecosystem uses P or Z, so there is no reference object to
# compare against. See tests/dc_decimal.s for what each case demonstrates.
dzfail=0
if ! ./as370 tests/dc_decimal.s -o /tmp/_d53b.obj >/dev/null 2>&1; then
    echo "dc_decimal: ASSEMBLE FAILED"; dzfail=1
else
    hex=$(od -An -tx1 /tmp/_d53b.obj | tr -d ' \n')
    #     P'123'  P'1234'   P'-123' P'0' PL8'123'          PL2'123456'
    want=123c01234c123d0c000000000000123c456c
    #        Z'456' Z'-456' ZL5'456'    ZL2'12345' P'1.25' 2P'7' P'12,34'
    want=${want}f4f5c6f4f5d6f0f0f4f5c6f4c5125c7c7c012c034c
    if ! echo "$hex" | grep -q "$want"; then echo "dc_decimal: FAIL (bytes not as pinned to PKON/ZKON)"; dzfail=1; fi
    # DS PL8 + DS P reserve 9 more bytes with no text: section length 0x30
    if ! echo "$hex" | grep -q 40000030; then echo "dc_decimal: FAIL (DS PL8 / DS P did not reserve their length)"; dzfail=1; fi
fi
rm -f /tmp/_d53b.obj
# the issue's headline case: PACKED must take 2 bytes and AFTER must land on 8
printf 'TEST     CSECT\nBEFORE   DC    F%s1%s\nPACKED   DC    P%s123%s\nAFTER    DC    F%s2%s\n         DC    A(BEFORE,PACKED,AFTER)\n         END\n' "$q" "$q" "$q" "$q" "$q" "$q" > /tmp/_d53c.s
if ! ./as370 /tmp/_d53c.s -o /tmp/_d53c.obj >/dev/null 2>&1; then
    echo "dc_decimal: FAIL (layout case did not assemble)"; dzfail=1
elif ! od -An -tx1 /tmp/_d53c.obj | tr -d ' \n' | grep -q 00000001123c000000000002000000000000000400000008; then
    echo "dc_decimal: FAIL (BEFORE/PACKED/AFTER not at 0/4/8)"; dzfail=1; fi
rm -f /tmp/_d53c.s /tmp/_d53c.obj
# 65 nominal values in one operand, over three cards. The value-list cap used to
# be 64 and the operand splitter drops the overflow without a diagnostic -- the
# #50 defect, reappearing inside #53's own fix, and worse here: the storage of a
# dropped value is never reserved, so lc under-advances at RC 0 and every later
# symbol shifts. 65 one-byte constants must give a 65-byte section.
if ! ./as370 tests/dc_decimal_list.s -o /tmp/_d53e.obj >/dev/null 2>&1; then
    echo "dc_decimal: FAIL (65-value list did not assemble)"; dzfail=1
elif ! od -An -tx1 /tmp/_d53e.obj | tr -d ' \n' | grep -q 40000041; then
    echo "dc_decimal: FAIL (65-value list: section is not 65 bytes -- a value was dropped)"; dzfail=1
else
    # Once the fixture's comment block was trimmed off column 72 (#72 -- the
    # over-long comment continued and IFOX00 ate the `T CSECT` behind it), this
    # one assembles on the guest too, so it is pinned to a real deck rather than
    # to a section length: tests/ref/dc_decimal_list.obj is IFOX00's own.
    dref=tests/ref/dc_decimal_list.obj
    mysz=$(wc -c < /tmp/_d53e.obj); refsz=$(wc -c < "$dref")
    if [ "$mysz" != "$refsz" ]; then
        echo "dc_decimal: FAIL (65-value deck $mysz vs IFOX00 $refsz bytes)"; dzfail=1
    else
        nbe=$(( (refsz / 80 - 1) * 80 ))
        head -c "$nbe" /tmp/_d53e.obj > /tmp/_da.$$; head -c "$nbe" "$dref" > /tmp/_db.$$
        cmp -s /tmp/_da.$$ /tmp/_db.$$ || { echo "dc_decimal: FAIL (65-value list != IFOX00 deck)"; dzfail=1; }
        rm -f /tmp/_da.$$ /tmp/_db.$$
    fi
fi
rm -f /tmp/_d53e.obj
# nominal values the constant's own rules reject -- each RC 8, none silent.
# The blanks matter: PKON tests each character against J9 (X'09') and JBLANK is
# X'2F' (jcommon.asm), so a blank falls through to XBERR1 and IFOX raises ERR236.
# Skipping a leading one, or stopping at an embedded one, would silently accept
# P' 123' and quietly truncate P'1 2' to 1C.
for t in "P${q}1.2.3${q}" "P${q}12X4${q}" "P${q}123456789012345678901234567890123${q}" "Z${q}12345678901234567${q}" "PL20${q}1${q}" "P${q}${q}" "P" "P${q} 123${q}" "P${q}1 2${q}" "Z${q}4 5${q}"; do
    printf 'T        CSECT\nD1       DC    %s\n         END\n' "$t" > /tmp/_d53d.s
    ./as370 /tmp/_d53d.s -o /tmp/_d53d.obj >/dev/null 2>&1
    [ $? -eq 8 ] || { echo "dc_decimal: FAIL (DC $t accepted, expected RC 8)"; dzfail=1; }
done
rm -f /tmp/_d53d.s /tmp/_d53d.obj
[ $dzfail = 0 ] && echo "dc_decimal: OK (P/Z bytes pinned to PKON/ZKON; layout fixed; 65-value list intact; 10 value errors rejected)"
fail=$((fail + dzfail))

# --- issue #53 (step 3): floating point, against IFOX00's own deck ------------
# tests/ref/fltoracl.obj is IFOX00's deck for tests/fltoracl.s, assembled on an
# MVS 3.8j guest and fetched back byte-for-byte. Unlike hello/arith/litmove this
# oracle is ours rather than the reporter's -- it had to be, and that is the
# point: the mvslovers corpus contains no floating-point constant and no D/E/L
# literal at all, and the reporter's COBOL-74 compiler cannot emit one (see #53),
# so nothing in reach could have validated these encodings.
#
# The deck rather than the listing, because IFOX prints at most eight object
# bytes per statement line: the LOW halves of the 16-byte L constants and the
# second element of D'1.5,2.5' exist only here.
#
# What used to happen, all at RC 0: D sat in the integer arm, so D'1.5' assembled
# as 0000000000000001 where IFOX says 4118000000000000 and D'-1.5' as all ones;
# E and L reserved nothing; on the literal path the converter was reached only
# when the text contained a '.', 'e' or 'E', so =D'2' and =E'1' took the integer
# route; and =L had no arm at all, so it reserved four bytes instead of sixteen
# and sorted into the pool's fullword segment instead of its doubleword one.
#
# No macros, so it runs from a plain checkout -- no SYS1MAC, no skip.
if ! ./as370 tests/fltoracl.s -o /tmp/_f53.obj >/dev/null 2>&1; then
    echo "fltoracl: ASSEMBLE FAILED"; fail=1
else
    fref=tests/ref/fltoracl.obj
    fmy=$(wc -c < /tmp/_f53.obj); frf=$(wc -c < "$fref")
    if [ "$fmy" != "$frf" ]; then echo "fltoracl: MISMATCH (deck $fmy vs $frf bytes)"; fail=1
    else
        fn=$(( (frf / 80 - 1) * 80 ))
        head -c "$fn" /tmp/_f53.obj > /tmp/_fa.$$; head -c "$fn" "$fref" > /tmp/_fb.$$
        if cmp -s /tmp/_fa.$$ /tmp/_fb.$$; then
            echo "fltoracl: OK (== IFOX00 -- D/E/L values, extended low halves, rounding, and the =D/=E/=L pool)"
        else
            echo "fltoracl: MISMATCH"; fail=1
        fi
        rm -f /tmp/_fa.$$ /tmp/_fb.$$
    fi
fi
rm -f /tmp/_f53.obj

# --- issue #52: a REAL IFOX00 deck as the oracle for the multi-CSECT shape ----
# tests/ref/hello.obj is IFOX00's own object deck for tests/hello.s, contributed
# by the #52 reporter along with the source. It is generated output from a
# COBOL-74 compiler, not a constructed case: three CSECTs -- the program, COBWS
# for WORKING-STORAGE, COBRT for the runtime -- with all four ENTRY points
# defined in the THIRD control section and V-type adcons between them.
#
# That matters because it is the one thing the corpus cannot give us. libc370
# has 14 multi-CSECT modules and not one of them has an ENTRY or a cross-section
# adcon to an ordinary label, so #52's ESD/RLD/END fix was pinned to a reading of
# the object format rather than to an oracle. This deck IS the oracle: 31 cards
# byte-identical, the END card differing only in the translator identification
# (15741SC103 against ASM370) and its Julian date, which is why -- as everywhere
# else in this file -- the comparison stops before the END card.
#
# It needs SYS1.MACLIB's SPIE and TIME, which libc370's sysmac mirror does not
# carry (mvslovers/libc370#155). They come from maclib370 (mvslovers/mbt#234),
# a sibling checkout like libc370 -- its maclib/ directory is SYS1.MACLIB
# member for member, NAME.macro in capitals. Override with MACLIB370=<checkout>
# or SYS1MAC=<dir>; without the two members the fixture SKIPS rather than
# failing, so a plain checkout stays green and the gap stays visible.  The
# guard accepts either case: a capital name is what maclib370 ships, and a
# case-sensitive file system (Linux CI) finds nothing under the lowercase one.
SYS1MAC=${SYS1MAC:-$MACMVS/maclib}
have_sys1mac() {
    { [ -f "$SYS1MAC/SPIE.macro" ] || [ -f "$SYS1MAC/spie.macro" ]; } &&
    { [ -f "$SYS1MAC/TIME.macro" ] || [ -f "$SYS1MAC/time.macro" ]; }
}
if ! have_sys1mac; then
    echo "hello: SKIPPED (needs SYS1.MACLIB SPIE + TIME from maclib370; set MACLIB370=<checkout> or SYS1MAC=<dir>)"
elif ! ./as370 tests/hello.s $MACLIB -I "$SYS1MAC" -o /tmp/_hel.obj >/dev/null 2>&1; then
    echo "hello: ASSEMBLE FAILED"; fail=1
else
    href=tests/ref/hello.obj
    hmy=$(wc -c < /tmp/_hel.obj); hrf=$(wc -c < "$href")
    if [ "$hmy" != "$hrf" ]; then
        echo "hello: MISMATCH (deck $hmy vs $hrf bytes)"; fail=1
    else
        hn=$(( (hrf / 80 - 1) * 80 ))
        head -c "$hn" /tmp/_hel.obj > /tmp/_ha.$$; head -c "$hn" "$href" > /tmp/_hb.$$
        if cmp -s /tmp/_ha.$$ /tmp/_hb.$$; then
            echo "hello: OK (== IFOX00 -- 3 CSECTs, 4 ENTRYs in the third, V-adcons between)"
        else
            echo "hello: MISMATCH"; fail=1
        fi
        rm -f /tmp/_ha.$$ /tmp/_hb.$$
    fi
fi
rm -f /tmp/_hel.obj

# --- issue #61: CSECT origins on real generated code -------------------------
# tests/litmove.s is contributed generated output; the three ESD cards below are
# IFOX00's own, byte for byte, from the deck the reporter assembled on an MVS
# 3.8j guest. COBWS is 13 bytes at 0x398 and so ends at 0x3A5, off a doubleword:
# IFOX00 rounds COBRT's origin up to 0x3A8 and leaves COBWS's length at 13. That
# pair -- rounded origin, unrounded length -- is the whole of #61, and it cannot
# be got from a single pinned number.
#
# The ESD cards only, deliberately. Three text bytes still differ and neither is
# an as370 defect: the source's [ and ] reached the guest as X'AD'/X'BD' while
# as370 maps them per CP037 to X'BA'/X'BB', the table the mvslovers upload path
# uses -- tracked as #74. Its companion arith became a full-deck fixture when
# #64 (SRP) landed, and ksdsnatr is the third.
if ! have_sys1mac; then
    echo "litmove: SKIPPED (needs SYS1.MACLIB SPIE + TIME from maclib370; set MACLIB370=<checkout> or SYS1MAC=<dir>)"
elif ! ./as370 tests/litmove.s $MACLIB -I "$SYS1MAC" -o /tmp/_lm.obj >/dev/null 2>&1; then
    echo "litmove: ASSEMBLE FAILED"; fail=1
else
    lmhex=$(od -An -tx1 /tmp/_lm.obj | tr -d ' \n')
    lm1=02c5e2c4404040404040003040400001d3c9e3d4d6e5c5400000000040000398c3d6c2c4c9e2d7400200000040404040c3d6c2e3c5d9d4400200000040404040
    lm2=02c5e2c4404040404040003040400004c3d6c2e6e2404040000003984000000dc3d6c2d9e3404040000003a840000474c3d6c2c4c9e2d740010003a840000005
    lm3=02c5e2c4404040404040003040404040c3d6c2e3c5d9d4400100042040000005c3d6c2e6d9d340400100057840000005c3d6c2c4c1e3c5400100045640000005
    lmbad=0
    for w in "$lm1" "$lm2" "$lm3"; do echo "$lmhex" | grep -q "$w" || lmbad=1; done
    if [ $lmbad = 0 ]; then
        echo "litmove: OK (ESD == IFOX00 -- COBRT origin rounded to 0x3A8, COBWS length still 13)"
    else
        echo "litmove: FAIL (ESD does not match IFOX00's)"; fail=1
    fi
fi
rm -f /tmp/_lm.obj

# --- issue #64: SRP's length nibble and its rounding digit --------------------
# SRP is the third shape in the X'Fx' SS group: one length in the HIGH nibble and
# an IMMEDIATE -- the rounding digit -- in the low one. as370 treated it as a
# one-length instruction, writing the length across the whole byte and never
# parsing the third operand, so the length reached the machine as the rounding
# digit and every SRP that asked for rounding got none. Both at RC 0.
srpfail=0
printf 'T        CSECT\n         USING T,12\n         SRP   P1(8),1,0\n         SRP   P1(8),64-2,5\nP1       DS    PL8\n         END\n' > /tmp/_s64.s
if ! ./as370 /tmp/_s64.s -o /tmp/_s64.obj >/dev/null 2>&1; then
    echo "srp: ASSEMBLE FAILED"; srpfail=1
elif ! od -An -tx1 /tmp/_s64.obj | tr -d ' \n' | grep -q f070c00c0001f075c00c003e; then
    echo "srp: FAIL (encoding not L1 in the high nibble, I3 in the low)"; srpfail=1
fi
# the three operands SRP rejects. A missing one is IFOX00's ERR177 at severity
# 12, not the 8 the others carry -- assert the RC so the distinction cannot be
# quietly flattened back to a shared floor.
printf 'T        CSECT\n         USING T,12\n         SRP   P1(8),1\nP1       DS    PL8\n         END\n' > /tmp/_s64.s
./as370 /tmp/_s64.s -o /tmp/_s64.obj >/tmp/_s64.out 2>&1
[ $? -eq 12 ] && grep -q "needs a third operand" /tmp/_s64.out || { echo "srp: FAIL (missing I3 not RC 12 / ERR177)"; srpfail=1; }
for t in "SRP   P1(8),1,10" "SRP   P1(8),1,P1"; do
    printf 'T        CSECT\n         USING T,12\n         %s\nP1       DS    PL8\n         END\n' "$t" > /tmp/_s64.s
    ./as370 /tmp/_s64.s -o /tmp/_s64.obj >/dev/null 2>&1
    [ $? -eq 8 ] || { echo "srp: FAIL ($t accepted, expected RC 8)"; srpfail=1; }
done
[ $srpfail = 0 ] && echo "srp: OK (F0 70 / F0 75 pinned; missing I3 = RC 12, out-of-range and relocatable = RC 8)"
fail=$((fail + srpfail))
rm -f /tmp/_s64.s /tmp/_s64.obj /tmp/_s64.out
# tests/ref/arith.obj is IFOX00's own deck for tests/arith.s -- the same
# contributor, the same extraction path as hello. Five SRP occurrences and the
# #61 origin rounding in one module, so it is the end-to-end regression for both.
if ! have_sys1mac; then
    echo "arith: SKIPPED (needs SYS1.MACLIB SPIE + TIME from maclib370; set MACLIB370=<checkout> or SYS1MAC=<dir>)"
elif ! ./as370 tests/arith.s $MACLIB -I "$SYS1MAC" -o /tmp/_ar.obj >/dev/null 2>&1; then
    echo "arith: ASSEMBLE FAILED"; fail=1
else
    aref=tests/ref/arith.obj
    amy=$(wc -c < /tmp/_ar.obj); arf=$(wc -c < "$aref")
    if [ "$amy" != "$arf" ]; then echo "arith: MISMATCH (deck $amy vs $arf bytes)"; fail=1
    else
        an=$(( (arf / 80 - 1) * 80 ))
        head -c "$an" /tmp/_ar.obj > /tmp/_ara.$$; head -c "$an" "$aref" > /tmp/_arb.$$
        if cmp -s /tmp/_ara.$$ /tmp/_arb.$$; then
            echo "arith: OK (== IFOX00 -- 5 SRP, and COBRT's origin rounded to 0x580)"
        else
            echo "arith: MISMATCH"; fail=1
        fi
        rm -f /tmp/_ara.$$ /tmp/_arb.$$
    fi
fi
rm -f /tmp/_ar.obj

# --- #68 / #61 / #63: the third full deck, and the one that found all three ---
# tests/ref/ksdsnatr.obj is IFOX00's own deck for tests/ksdsnatr.s, contributed
# by the #52/#61 reporter with permission to carry it here (#68). It is the most
# informative of the three: arith carries SRP and hello the multi-CSECT ENTRY
# shape, but this module has three control sections, VSAM macro expansions and a
# literal pool at once, so one comparison regresses three rules together --
# #61's origin rounding and section lengths, #63's DCB expansion, and #68's END
# pool going to the FIRST control section.
#
# 1336 differing bytes when it arrived; byte-identical now. Nothing constructed
# would have found those three, and nothing in the corpus contains them: it has
# no genuinely multi-section module at all, and no literal referenced before a
# later section.
#
# Same SPIE + TIME dependency as hello and arith, so it skips the same way.
if ! have_sys1mac; then
    echo "ksdsnatr: SKIPPED (needs SYS1.MACLIB SPIE + TIME from maclib370; set MACLIB370=<checkout> or SYS1MAC=<dir>)"
elif ! ./as370 tests/ksdsnatr.s $MACLIB -I "$SYS1MAC" -o /tmp/_ks.obj >/dev/null 2>&1; then
    echo "ksdsnatr: ASSEMBLE FAILED"; fail=1
else
    kref=tests/ref/ksdsnatr.obj
    kmy=$(wc -c < /tmp/_ks.obj); krf=$(wc -c < "$kref")
    if [ "$kmy" != "$krf" ]; then echo "ksdsnatr: MISMATCH (deck $kmy vs $krf bytes)"; fail=1
    else
        kn=$(( (krf / 80 - 1) * 80 ))
        head -c "$kn" /tmp/_ks.obj > /tmp/_ka.$$; head -c "$kn" "$kref" > /tmp/_kb.$$
        if cmp -s /tmp/_ka.$$ /tmp/_kb.$$; then
            echo "ksdsnatr: OK (== IFOX00 -- 3 CSECTs, VSAM expansions, and the END pool in the first section)"
        else
            echo "ksdsnatr: MISMATCH"; fail=1
        fi
        rm -f /tmp/_ka.$$ /tmp/_kb.$$
    fi
fi
rm -f /tmp/_ks.obj

# --- issue #63: two silent truncations that made a DCB twelve bytes short ------
# Both had the same shape -- a bound exceeded without a word said -- and both
# showed up only as wrong object bytes at RC 0.
#
#  (a) parse() writes up to 1023 characters of operand, and two callers gave it
#      a 128-byte buffer. Continuations are folded before a macro library is
#      read, so a macro body carrying a multi-card statement overflowed the
#      stack; SYS1.MACLIB's DCB has seven such statements, the longest 1376
#      characters. Confirmed with AddressSanitizer, which named parse() called
#      from capture_macro().
#  (b) the list of names known to be global capped at 64 and dropped the rest.
#      In a module that also expands the VSAM macros, 138 names were dropped --
#      among them IHB01's &COMSW, so `&COMSW SETB 1` went to IHB01's own local
#      table and DCB read back an unset, and therefore false, switch. The macro
#      then took the wrong branch and skipped the common-interface block.
#
# tests/vsam_dcb.s is the end-to-end regression, and it needs the VSAM macros in
# front of the DCB -- an isolated DCB expands correctly even with the bug, which
# is why this needed a real module to surface. The QSAM DCB must carry BUFNO,
# BUFCB, BUFL, DSORG and IOBAD ahead of its DDNAME, X'4000' being DSORG=PS.
dcbfail=0
if ! ./as370 tests/vsam_dcb.s $MACLIB -o /tmp/_d63.obj >/dev/null 2>&1; then
    echo "dcb: ASSEMBLE FAILED"; dcbfail=1
elif ! od -An -tx1 /tmp/_d63.obj | tr -d ' \n' | grep -q 0000000100004000000000010000000100000000c3c1d9c4c9d54040; then
    echo "dcb: FAIL (common-interface block missing -- DCB is 12 bytes short)"; dcbfail=1
fi
rm -f /tmp/_d63.obj
# and the global-name cap on its own: 80 declared globals, the last one SET by an
# inner macro and read by the outer. Past 64 the name was no longer known to be
# global, so the assignment went to the inner macro's local table and vanished.
{ echo '         MACRO'; echo '         SETLAST'; echo '         GBLB  &GLAST'
  echo '&GLAST   SETB  1'; echo '         MEND'
  echo '         MACRO'; echo '         BIGGBL'
  i=1; while [ $i -le 80 ]; do
      l='         GBLB  '; j=0
      while [ $j -lt 8 ] && [ $i -le 80 ]; do
          n=$(printf 'G%03d' $i); [ $j -gt 0 ] && l="$l,"; l="$l&$n"; i=$((i+1)); j=$((j+1))
      done; echo "$l"
  done
  echo '         GBLB  &GLAST'; echo '         SETLAST'
  echo '         AIF   (NOT &GLAST).NO'; echo "YES      DC    C'YES'"; echo '         AGO   .E'
  echo '.NO      ANOP'; echo "NO       DC    C'NO'"; echo '.E       ANOP'; echo '         MEND'
  echo 'T        CSECT'; echo '         BIGGBL'; echo '         END'; } > /tmp/_g63.s
if ! ./as370 /tmp/_g63.s -o /tmp/_g63.obj >/dev/null 2>&1; then
    echo "dcb: global-cap ASSEMBLE FAILED"; dcbfail=1
elif ! od -An -tx1 /tmp/_g63.obj | tr -d ' \n' | grep -q e8c5e2; then
    echo "dcb: FAIL (a global past the 64th is silently dropped)"; dcbfail=1
fi
rm -f /tmp/_g63.s /tmp/_g63.obj
[ $dcbfail = 0 ] && echo "dcb: OK (QSAM DCB carries its common-interface block; the 65th global survives)"
fail=$((fail + dcbfail))

# START and ISEQ (cc370#127, #128).  Both were "undefined operation code" until
# now, which is why they showed up in a survey of MVS system source as MISSING
# MACROS: an unknown mnemonic looks the same either way.  START alone is the
# first cause of failure in 51 modules, ISEQ in 25.
#
# Every expectation below is IFOX00's own answer, measured on MVS/CE and not
# derived from the manual:
#
#   START 0    SD 0001 000000 ...     byte for byte the CSECT entry
#   START      SD 0001 000000 ...     the same
#   START 256  SD 0001 000100 ...     operand DECIMAL, and the ESD carries it
#   START 5    SD 0001 000008 ...     ROUNDED UP to a doubleword -- 256 is
#                                     already aligned and hides this; 5 shows it
#
# ISEQ emits nothing and does not advance the location counter, and an
# out-of-sequence statement is still assembled (IFO025 is a diagnostic, not a
# rejection).  So the assertion is that the object is IDENTICAL to the same
# source without it -- what is not yet reproduced is IFO025 itself.
startfail=0
for spec in "0:000000" ":000000" "256:000100" "5:000008"; do
    val=${spec%%:*}; want=${spec##*:}
    { echo "TESTX    START $val"; echo '         BR    14'; echo "FIELD    DC    F'1'"
      echo '         END'; } > /tmp/_st.s
    if ! ./as370 /tmp/_st.s -o /tmp/_st.obj >/dev/null 2>&1; then
        echo "start: ASSEMBLE FAILED for 'START $val'"; startfail=1; continue
    fi
    got=$(python3 -c "
import sys
d = open('/tmp/_st.obj','rb').read()
for o in range(0, len(d)-79, 80):
    c = d[o:o+80]
    if c[:4] == bytes((0x02,0xC5,0xE2,0xC4)):
        print('%06x' % int.from_bytes(c[16+9:16+12],'big')); break
")
    if [ "$got" != "$want" ]; then
        echo "start: FAIL 'START $val' -> SD ADDR $got, IFOX00 says $want"; startfail=1
    fi
done
{ echo 'SEQT     CSECT'; echo '         ISEQ  73,80'; echo '         BR    14'
  echo '         ISEQ'; echo '         END'; } > /tmp/_iq.s
{ echo 'SEQT     CSECT'; echo '         BR    14'; echo '         END'; } > /tmp/_nq.s
# rc 4 is allowed: these cards carry no sequence numbers, and since #128 the
# blank field after the first is "not greater" -- IFO025 at severity 4,
# derived from IFNX1A RSEQCHK (not measured on the oracle). What this checks
# is that ISEQ emits nothing.
./as370 /tmp/_iq.s -o /tmp/_iq.obj >/dev/null 2>&1
if [ $? -gt 4 ]; then
    echo "iseq: ASSEMBLE FAILED"; startfail=1
elif ./as370 /tmp/_nq.s -o /tmp/_nq.obj >/dev/null 2>&1 && ! cmp -s /tmp/_iq.obj /tmp/_nq.obj; then
    echo "iseq: FAIL (ISEQ changed the object; it must emit nothing)"; startfail=1
fi
rm -f /tmp/_st.s /tmp/_st.obj /tmp/_iq.s /tmp/_iq.obj /tmp/_nq.s /tmp/_nq.obj
[ $startfail = 0 ] && echo "start/iseq: OK (four START forms match IFOX00's ESD; ISEQ is object-neutral)"
fail=$((fail + startfail))

# DC/DS type S (cc370#108).  A halfword carrying 4 bits of base register and 12
# of displacement.  Every byte below is IFOX00's own, one CSECT under
# USING TESTS,12, submitted to MVS/CE and read from SYSPRINT:
#
#   SA  DC  S(0)          0000    absolute -> displacement, base 0
#   SB  DC  S(4(3))       3004    explicit base 3, displacement 4
#   SC  DC  S(TARGET)     C010    base 12 from the USING
#   SD  DS  S             --      two bytes reserved, NO object code
#   SE  DC  2S(0,TARGET)  0000C0100000C010
#   TARGET DC F'7'        00000007        section length 000014
#
# S(0) is the row worth having.  Resolving an ABSOLUTE expression through the
# active USING gives C000, which is what a reasonable implementation does and
# what this one did until the oracle said otherwise -- and S(0) is the common
# null S-con, so it would have been wrong everywhere at once.
{ echo 'TESTS    CSECT'; echo '         USING TESTS,12'
  echo 'SA       DC    S(0)'; echo 'SB       DC    S(4(3))'
  echo 'SC       DC    S(TARGET)'; echo 'SD       DS    S'
  echo 'SE       DC    2S(0,TARGET)'; echo "TARGET   DC    F${q}7${q}"
  echo '         END'; } > /tmp/_s108.s
sfail=0
if ! ./as370 /tmp/_s108.s -o /tmp/_s108.obj >/dev/null 2>&1; then
    echo "stype: ASSEMBLE FAILED"; sfail=1
else
    # Address-keyed, not concatenated: DS S reserves two bytes and emits NONE,
    # so the text arrives as TWO records with a hole at 0x0006.  That hole is
    # itself the assertion -- a DS that emitted zeros would join the records and
    # still look plausible.
    got=$(python3 -c "
d = open('/tmp/_s108.obj','rb').read()
recs = []
esd = ''
for o in range(0, len(d)-79, 80):
    c = d[o:o+80]
    if c[:4] == bytes((0x02,0xE3,0xE7,0xE3)):
        n = (c[10] << 8) | c[11]
        recs.append('%06x:%s' % (int.from_bytes(c[5:8],'big'), c[16:16+n].hex()))
    if c[:4] == bytes((0x02,0xC5,0xE2,0xC4)):
        esd = '%06x' % int.from_bytes(c[16+13:16+16],'big')
print(' '.join(recs) + ' ' + esd)
")
    want="000000:00003004c010 000008:0000c0100000c01000000007 000014"
    if [ "$got" != "$want" ]; then
        echo "stype: FAIL"
        echo "       as370  $got"
        echo "       IFOX00 $want"
        sfail=1
    fi
fi
# ...and without addressability.  IFOX00, measured: the halfword is 0000 -- not
# the unresolved displacement -- and it raises IFO209 with the SAME wording it
# uses for an instruction operand, because it is the same situation.  as370 gave
# 0008 and a message of its own until the oracle said otherwise; two texts for
# one condition read as two defects.
{ echo 'NOADDR   CSECT'; echo 'SA       DC    S(TARGET)'; echo '         L     1,TARGET'
  echo "TARGET   DC    F${q}7${q}"; echo '         END'; } > /tmp/_s209.s
./as370 /tmp/_s209.s -o /tmp/_s209.obj >/tmp/_s209.out 2>&1
nmsg=$(grep -c "no active USING covers the operand" /tmp/_s209.out)
if [ "$nmsg" -ne 2 ]; then
    echo "stype: FAIL (IFO209 wording differs between the DC and the instruction: $nmsg of 2)"; sfail=1
elif ! python3 -c "
import sys
d = open('/tmp/_s209.obj','rb').read()
for o in range(0, len(d)-79, 80):
    c = d[o:o+80]
    if c[:4] == bytes((0x02,0xE3,0xE7,0xE3)) and int.from_bytes(c[5:8],'big') == 0:
        sys.exit(0 if c[16:18] == b'\x00\x00' else 1)
sys.exit(1)
"; then
    echo "stype: FAIL (an unaddressable S-con must assemble as 0000)"; sfail=1
fi
rm -f /tmp/_s209.s /tmp/_s209.obj /tmp/_s209.out
rm -f /tmp/_s108.s /tmp/_s108.obj
[ $sfail = 0 ] && echo "stype: OK (five S-type forms, the section length, and IFO209 match IFOX00)"
fail=$((fail + sfail))

# &SYSECT (cc370#132).  Unimplemented until now, and it expanded to NOTHING --
# the silent form: a macro line reading ((*-&SYSECT)/40) became ((*-)/40), and
# the duplication-factor check then reported IFO217, which is the consequence and
# not the cause.  61 macros in the mirrors use it, and 597 of 1,256 failing
# modules call one directly.
#
# Three rules, all measured on IFOX00 (MVS/CE), and the second is the one a
# reasonable implementation gets wrong:
#
#   1. the section in effect WHERE THE MACRO WAS CALLED; a DSECT counts
#   2. it does NOT follow a section change made INSIDE the expansion -- a macro
#      that opens INNER CSECT in its own body still yields the calling section
#      on the line after
#   3. in open code it is undefined (IFO006), not empty -- left to #97
#
# Rule 2 is why the value is frozen per invocation instead of looked up when the
# reference is resolved.  Looking it up is the obvious implementation, and it is
# wrong the same way resolving an absolute S-con through USING was in #108.
{ echo '         MACRO'; echo '         SHOWSECT'
  echo "         DC    C${q}&SYSECT${q}"
  echo 'INNER    CSECT'
  echo "         DC    C${q}&SYSECT${q}"
  echo '         MEND'
  echo 'FOURTH   CSECT'; echo '         SHOWSECT'; echo '         END'; } > /tmp/_se.s
{ echo '         MACRO'; echo '         SHOWSECT'
  echo "         DC    C${q}&SYSECT${q}"; echo '         MEND'
  echo 'THIRD    DSECT'; echo '         SHOWSECT'; echo '         END'; } > /tmp/_sd.s
sefail=0
if ! ./as370 /tmp/_se.s -o /tmp/_se.obj >/dev/null 2>&1; then
    echo "sysect: ASSEMBLE FAILED"; sefail=1
else
    # C'FOURTH' is C6D6E4D9E3C8, and it must appear TWICE in the TEXT -- the
    # second time AFTER the macro's own INNER CSECT.  Once would mean rule 2 is
    # not held.  Counted in the TXT records only: the name also stands in the
    # ESD as the section's own, which an object-wide count picks up as a third.
    n=$(python3 -c "
d = open('/tmp/_se.obj','rb').read()
t = b''
for o in range(0, len(d)-79, 80):
    c = d[o:o+80]
    if c[:4] == bytes((0x02,0xE3,0xE7,0xE3)):
        t += c[16:16+((c[10]<<8)|c[11])]
print(t.hex().count('c6d6e4d9e3c8'))
")
    if [ "$n" -ne 2 ]; then
        echo "sysect: FAIL (&SYSECT yielded the calling section $n time(s), expected 2)"; sefail=1
    fi
fi
# A DSECT generates no text, so the value is checked in the LISTING instead of
# the object -- asserting only that it assembles would pass on an empty &SYSECT,
# which is exactly the silent failure this closes.
./as370 -a /tmp/_sd.s -o /tmp/_sd.obj > /tmp/_sd.lst 2>&1
if ! grep -q "DC    C'THIRD'" /tmp/_sd.lst; then
    echo "sysect: FAIL (&SYSECT in a DSECT did not expand to THIRD)"
    grep -m1 "DC    C'" /tmp/_sd.lst || true
    sefail=1
fi
rm -f /tmp/_se.s /tmp/_se.obj /tmp/_sd.s /tmp/_sd.obj
[ $sefail = 0 ] && echo "sysect: OK (frozen at the call; a section opened inside the expansion does not move it)"
fail=$((fail + sefail))

# Cross-section duplication factor (cc370#133).  The counterpart to the case
# above, and the reason both are tested together: xrl_ counts how MANY
# relocatable terms an expression has, not which SECTIONS they came from, so
#
#     (*-TESTP)/40        one section, absolute      -> IFOX assembles it
#     (OTHER-TESTQ)       two sections, not absolute -> IFOX gives IFO206, RC 8
#
# both net to zero and were indistinguishable.  as370 read the second as the
# absolute value 0, which is a LEGAL and silent duplication factor: the statement
# vanished and the assembly ended RC 0.
#
# It moves no byte, which is why it survived this long.  The damage is a wrong
# CATEGORY -- a module IFOX rejects went into the recovery comparison as
# "assembled", differed, and the difference was charged to the source.
#
# The positive half is asserted in the same case, because the obvious fix breaks
# it: '*' is relocatable and belongs to the CURRENT section, and forgetting to
# tally it that way makes (*-TESTP) look cross-section and rejects valid code.
# That happened here on the first attempt.
dupfail=0
{ echo 'TESTQ    CSECT'; echo 'OTHER    CSECT'
  echo "BAD      DC    (OTHER-TESTQ)C${q}X${q}"; echo '         END'; } > /tmp/_x133.s
./as370 /tmp/_x133.s -o /tmp/_x133.obj >/tmp/_x133.out 2>&1
if [ $? -ne 8 ]; then
    echo "dupsect: FAIL (a cross-section duplication factor must give RC 8, IFOX00 IFO206)"; dupfail=1
elif ! grep -q "not from one section" /tmp/_x133.out; then
    echo "dupsect: FAIL (flagged, but not as IFO206): $(grep -m1 ERROR /tmp/_x133.out)"; dupfail=1
fi
{ echo 'TESTP    CSECT'; echo '         USING TESTP,12'; echo '         DS    (80)X'
  echo 'PATCH    DC    ((*-TESTP)/40)S(*)'; echo "AFTER    DC    X${q}FF${q}"
  echo "DUP2     DC    ((AFTER-TESTP)/8)C${q}AB${q}"; echo '         END'; } > /tmp/_y133.s
if ! ./as370 /tmp/_y133.s -o /tmp/_y133.obj >/dev/null 2>&1; then
    echo "dupsect: FAIL (a same-section factor is absolute and must still assemble)"; dupfail=1
else
    # ...and it must produce IFOX00's bytes, not merely assemble: c050c052 is the
    # pair of S-cons, and '*' advancing per copy is what makes them differ.
    got=$(python3 -c "
d = open('/tmp/_y133.obj','rb').read()
t = b''
for o in range(0, len(d)-79, 80):
    c = d[o:o+80]
    if c[:4] == bytes((0x02,0xE3,0xE7,0xE3)):
        t += c[16:16+((c[10]<<8)|c[11])]
print(t.hex()[:12])
")
    if [ "$got" != "c050c052ff" ] && [ "${got#c050c052}" = "$got" ]; then
        echo "dupsect: FAIL (same-section factor assembled but the bytes moved: $got)"; dupfail=1
    fi
fi
rm -f /tmp/_x133.s /tmp/_x133.obj /tmp/_x133.out /tmp/_y133.s /tmp/_y133.obj
[ $dupfail = 0 ] && echo "dupsect: OK (cross-section rejected IFO206; same-section still absolute and unmoved)"
fail=$((fail + dupfail))

# Compare two decks up to (not including) the END card, which differs only in
# the optional translator IDR. Written as a function over temp files because
# run.sh runs under sh: no process substitution.
deck_eq() {
    de_ref_sz=$(wc -c < "$2"); de_my_sz=$(wc -c < "$1")
    [ "$de_ref_sz" = "$de_my_sz" ] || return 1
    de_n=$(( (de_ref_sz / 80 - 1) * 80 ))
    head -c "$de_n" "$1" > /tmp/_de_a.$$; head -c "$de_n" "$2" > /tmp/_de_b.$$
    cmp -s /tmp/_de_a.$$ /tmp/_de_b.$$; de_rc=$?
    rm -f /tmp/_de_a.$$ /tmp/_de_b.$$
    return $de_rc
}

# sysparm_substr is the issue's own named case, rebuilt as our own code:
# '&SYSPARM'(1,4) on an empty &SYSPARM, in open code AND in a macro body, the
# way the real IEDHJN writes it. IFOX00 raises IFO117 in both and counts TWO
# flagged statements over THREE messages -- the open-code SETC, and the macro
# CALL line carrying both of the body's. That is why the diagnostic lives in
# eval_setc rather than in the open-code path: 420 MVSBLD modules call such a
# macro, and as370 called every one of them clean.
#
# setc_substr and var_opcode are byte-identity fixtures too, but they return 8
# BY DESIGN and so cannot ride in the loop above, which treats RC>=8 as a failed
# assembly. Both decks are IFOX00's, captured with --deck-on-error.
#
# setc_substr pins all four substring boundaries in one assembly, and the
# STATEMENT NUMBERS matter as much as the bytes: IFOX00 flags 25, 27, 28 and 29.
# var_opcode pins the operation-field rule -- '&O' holding 'DC' is substituted
# and assembles, '&P' holding a MACRO NAME is substituted and then REJECTED,
# because macro calls are already resolved when substitution runs.
# kwundef is the #162 oracle and returns 8 by design: a keyword the prototype
# does not declare is IFO092 KEYWORD PARAMETER <name> UNDEFINED IN MACRO
# DEFINITION, severity 8, one message per keyword -- and the expansion goes ahead.
# Going ahead is the point, not a leniency: the 118 modules this reaches already
# have decks byte-identical to IFOX00's, because MODID emits nothing for an
# operand it does not know and neither do we. Refusing the call would turn 115
# identities into differences; the divergence is the RETURN CODE, which a byte
# comparison cannot see.
# C3 carries TWO undeclared keywords in ONE statement: two messages, one flagged
# statement. That separates the message count from the statement count, and
# without it the counting rule is not tested at all.
rc8fail=0
for s8 in setc_substr:4:8 var_opcode:1:8 sysparm_substr:2:8 kwundef:2:8 actr:1:8 \
          emptydc:9:8; do
    f8=${s8%%:*}; rest8=${s8#*:}; nf8=${rest8%%:*}; rc8=${rest8##*:}
    ./as370 "tests/$f8.s" -o "/tmp/_$f8$$.obj" >/dev/null 2>"/tmp/_$f8$$.err"; got8=$?
    if [ $got8 != $rc8 ]; then
        echo "$f8: FAIL (expected RC $rc8, got $got8)"; rc8fail=1
    elif ! deck_eq "/tmp/_$f8$$.obj" "tests/ref/$f8.obj"; then
        echo "$f8: FAIL (deck differs from IFOX00)"; rc8fail=1
    elif [ "$nf8" != 1 ] && ! grep -q "$nf8 Statements Flagged" "/tmp/_$f8$$.err"; then
        echo "$f8: FAIL (expected IFOX's $nf8 flagged statements)"; rc8fail=1
    else
        echo "$f8: OK (== IFOX00, RC $rc8, $nf8 flagged)"
    fi
    rm -f "/tmp/_$f8$$.obj" "/tmp/_$f8$$.err"
done
fail=$((fail + rc8fail))

# #151 is CLOSED: a SETC value is held to IFOX00's 255 characters, not 95.
# This block used to assert the DIVERGENCE and was written to fail the day the
# defect was fixed -- "drop this test and compare the decks". It did exactly
# that when the macro-path buffers were raised, so the fixture has moved into
# the deck loop above and its oracle now stands as a plain byte-identity check.
# tests/ref/setc_len95.obj is unchanged; only what we assert about it is.

# --- issue #141: variable symbols are substituted in OPEN CODE ---
# --- issue #141: variable symbols are substituted in OPEN CODE ---------------
# The issue's own fixture. as370 emitted BA50C1BBBA50C2BB -- the variable NAMES
# as data -- at rc 0, where IFOX00 emits BABBBAC2C3C4BB and returns 8. Three
# things are asserted because the defect had three faces: the deck, the listing
# and the return code.
#
# The listing is the part that is easy to get half right. IFOX00 lists the
# conditional-assembly statements (ALOGIC is on by default) and prints a
# substituted model statement TWICE -- the source card with no location, then
# the generated card with the object code and the '+'. So the DC is statement 23
# and 24+, not statement 20.
#
# The statement NUMBER and the "in line N" number are different things and both
# are checked: as370 reports the input CARD (line_org), which for this fixture
# is 21 and happens to equal IFOX's statement number only because every card
# ahead of it is a listed statement.
sofail=0
./as370 tests/setc_open.s -o /tmp/_so$$.obj -a >/tmp/_so$$.lst 2>/tmp/_so$$.err; rcso=$?
nbe=$(( ($(wc -c < tests/ref/setc_open.obj) / 80 - 1) * 80 ))
if [ $rcso != 8 ]; then
    echo "setc_open: FAIL (expected RC 8 for IFO117, got $rcso)"; sofail=1
elif ! deck_eq /tmp/_so$$.obj tests/ref/setc_open.obj; then
    echo "setc_open: FAIL (deck differs from IFOX00 -- substitution or the substring)"; sofail=1
elif ! grep -q 'IFO117) in line 21' /tmp/_so$$.err; then
    echo "setc_open: FAIL (no IFO117 on the SETC card)"; sofail=1
elif ! grep -q '1 Statement Flagged /   8 was Highest Severity' /tmp/_so$$.err; then
    echo "setc_open: FAIL (not IFOX's 1 flagged statement at severity 8)"; sofail=1
elif ! grep -qE '^ +23 +DC +C.\[&A\]\[&B\]' /tmp/_so$$.lst; then
    echo "setc_open: FAIL (the model statement is not listed as statement 23)"; sofail=1
elif ! grep -qE '^000000 BABBBAC2C3C4BB +24\+' /tmp/_so$$.lst; then
    echo "setc_open: FAIL (no generated statement 24+ carrying the object code)"; sofail=1
elif ! grep -qE "^ +21 &A +SETC" /tmp/_so$$.lst; then
    echo "setc_open: FAIL (the SETC statement is not listed -- ALOGIC)"; sofail=1
else
    echo "setc_open: OK (deck == IFOX00, RC 8, IFO117, model 23 + generated 24+)"
fi
rm -f /tmp/_so$$.obj /tmp/_so$$.lst /tmp/_so$$.err

# The remarks field is NOT substituted, and a system variable pairs like any
# other substitution. Both measured in tests/listref/ifox-listing-remark_sub.txt:
# statement 24+ carries 'BEMERKUNG &X UND & ENDE' verbatim -- the reference to
# &X and the bare '&' both survive -- and &SYSDATE produces its own 26/27+ pair.
# Listing-only by construction: &SYSDATE would date-stamp a deck.
./as370 tests/remark_sub.s -o /dev/null -a >/tmp/_rs$$.lst 2>&1
if ! grep -qE '^000000 E9 +24\+' /tmp/_rs$$.lst; then
    echo "remark_sub: FAIL (no generated statement 24+ for the substituted DC)"; sofail=1
elif ! grep -q 'BEMERKUNG &X UND & ENDE' /tmp/_rs$$.lst; then
    echo "remark_sub: FAIL (the remarks field was substituted -- it must be verbatim)"; sofail=1
elif ! grep -qE '^ +26 C +DC +C.&SYSDATE' /tmp/_rs$$.lst; then
    echo "remark_sub: FAIL (&SYSDATE did not produce a model/generated pair)"; sofail=1
else
    echo "remark_sub: OK (remarks verbatim; &SYSDATE pairs)"
fi
rm -f /tmp/_rs$$.lst

# tests/setc_undef.s is #97's first oracle: an open-code reference to &U, which
# nothing declares. IFOX00 raises IFO006 at severity 8, generates NO object code
# for the statement and takes no cross-reference entry for its name -- so the
# deck is AZB + END. as370 used to leave the reference verbatim (`A&U.B', rule
# R2 of #141) to avoid trading one class of wrong bytes for another while #97 was
# open; the whole deck is compared now.
./as370 tests/setc_undef.s -o /tmp/_su$$.obj >/tmp/_su$$.err 2>&1
rcsu=$?
if [ $rcsu != 8 ]; then
    echo "setc_undef: FAIL (expected RC 8 for IFO006, got $rcsu)"; sofail=1
elif ! grep -q '&U is an undefined variable symbol' /tmp/_su$$.err; then
    echo "setc_undef: FAIL (no IFO006 naming &U)"; cat /tmp/_su$$.err; sofail=1
elif ! deck_eq /tmp/_su$$.obj tests/ref/setc_undef.obj; then
    echo "setc_undef: FAIL (deck differs from IFOX00 -- the &U statement must generate nothing)"; sofail=1
else
    echo "setc_undef: OK (&X substituted; the &U statement flagged IFO006 and generates nothing -- IFOX00's deck)"
fi
rm -f /tmp/_su$$.err
rm -f /tmp/_su$$.obj
fail=$((fail + sofail))

# '&&' folding, and where it belongs. Measured against IFOX00 three ways:
# tests/amp_fold.s (no variable symbol in the module at all -- DC folds anyway),
# tests/amp_subst.s (the generated line still carries '&&' and emits three
# bytes, so substitution passes the pair through and only DC folds) and
# tests/amp_selfdef.s (C'&&' is one byte in an EXPRESSION too, and a literal's
# length counts the pair as one).
#
# as370 used to do the exact opposite on both counts -- msub folded, the DC
# scanner did not -- so the two defects cancelled and 950 modules of deck
# byte-identity could never show it. amp_subst is in the byte-identity loop
# above and is what holds the pair together: repair either half alone and it
# fails.
#
# amp_fold and amp_selfdef were NOT byte-identical, and not because of '&&':
# L' of a C constant with no explicit length was 1 where IFOX00 gives the
# constant's length (#148). This test used to pin the difference to exactly
# those two bytes -- 104 and 99 -- and to FAIL once they matched, so the defect
# could not be fixed unnoticed. #148 is fixed, both bytes match, and the two
# fixtures have moved into the byte-identity loop above where they belong.
#
# len_attr.s went with them. It is the #148 oracle proper: eight symbols whose
# L' is read three different ways -- from an explicit length (CL7), from a
# type's fixed implied length (F, H, A), and from the nominal value (C, X, and
# a duplicated 3C'AB' whose L' is 2, the length of ONE constant, not the
# field's 6). The boundary is in the deck, so a repair that fixes only the
# first group cannot pass.

# msub's destination is bounded. Substitution EXPANDS, by a factor no call site
# can bound from its own input: a reference costs two characters to write and
# vref returns up to 95, so the worst case is 47.5x -- and all four call sites
# hand msub a 256- or 1024-byte automatic buffer. Ten cards of ordinary
# conditional assembly walked off eval_setc's sub[256], mexp_macro's ex[1024]
# and render_model's sub[256], and as370 STILL EXITED 0. Only a sanitizer sees
# it, so this test builds one; where the host compiler has none it skips rather
# than pretending to have checked.
asanfail=0
asanbin=/tmp/_as370_asan$$
if ${CC:-cc} -fsanitize=address -O0 -g -Iinclude -I../common/include \
        -o $asanbin src/as370.c ../common/src/mvs370.c ../common/src/obj370.c \
        >/dev/null 2>&1; then
    ASAN_OPTIONS=detect_leaks=0 $asanbin tests/msub_overflow.s -o /tmp/_msub$$.obj \
        >/tmp/_msub$$.out 2>&1
    rcm=$?
    if grep -q "AddressSanitizer" /tmp/_msub$$.out; then
        echo "msub_overflow: FAIL (sanitizer report -- msub wrote past its destination)"
        grep -m2 -E "ERROR: AddressSanitizer|in msub " /tmp/_msub$$.out
        asanfail=1
    elif [ $rcm -ge 128 ]; then
        echo "msub_overflow: FAIL (as370 died with signal $((rcm - 128)))"; asanfail=1
    else
        echo "msub_overflow: OK (bounded -- no sanitizer report on a 47.5x expansion)"
    fi
    rm -rf $asanbin $asanbin.dSYM /tmp/_msub$$.obj /tmp/_msub$$.out
else
    echo "msub_overflow: SKIPPED (host compiler has no -fsanitize=address)"
fi
fail=$((fail + asanfail))

# ---------------------------------------------------------------- chain_pc --
# The implicit private-code section is CHAINED, so a named CSECT that follows
# it starts after it instead of on top of it.
#
# assign_origins() walks sect_ord alone, and only the CSECT/START handler used
# to append to it -- so a section opened any other way kept origin 0. Content
# before the first CSECT opens private code that way, and the named section
# then got origin 0 as well: two sections overlapping inside one module.
#
# The assertion is structural and needs no oracle: no two sections of one deck
# may overlap. IFOX00 produced no such deck in 5,528; as370 produced five
# (BNGC3270 BNGCDISP BNGCLOCL BNGCMENU BNGCRMOT), three of which became
# byte-identical when this was fixed. The measured oracle for the origins
# themselves is tests/ref/extrn_csect.obj (JOB00221): private code 20 bytes at
# 0, the named section at x'18'.
cat > /tmp/_chain$$.s <<'EOF'
         DC    F'1'               implicit private code, no CSECT yet
A        CSECT
         DC    XL4'AAAAAAAA'
         END
EOF
./as370 /tmp/_chain$$.s -o /tmp/_chain$$.obj >/dev/null 2>&1
python3 - /tmp/_chain$$.obj <<'PY'
import sys
def be(b): return int.from_bytes(b, 'big')
d = open(sys.argv[1], 'rb').read()
sec = []
for i in range(0, len(d), 80):
    c = d[i:i+80]
    if c[1:4] != b"\xc5\xe2\xc4": continue          # 'ESD' in EBCDIC
    n = be(c[10:12])
    for off in range(16, 16 + n, 16):
        it = c[off:off+16]
        if len(it) < 16: break
        if it[8] in (0x00, 0x04, 0x05):               # SD, PC, CM
            sec.append((it[0:8].decode('cp037').rstrip() or "(blank)",
                        be(it[9:12]), be(it[13:16])))
bad = [(a, b) for i, a in enumerate(sec) for b in sec[i+1:]
       if a[2] and b[2] and a[1] < b[1] + b[2] and b[1] < a[1] + a[2]]
if bad:
    print("chain_pc: FAIL -- sections overlap: %s" % (bad,)); sys.exit(1)
if len(sec) != 2 or sec[0][0] != "(blank)" or sec[0][1] != 0 or sec[1][1] != 8:
    print("chain_pc: FAIL -- expected blank PC at 0 and A at 8, got %s" % (sec,)); sys.exit(1)
print("chain_pc: OK (private code at 0, the named section chained after it)")
PY
[ $? = 0 ] || fail=$((fail + 1))
rm -f /tmp/_chain$$.s /tmp/_chain$$.obj

# ------------------------------------------------------------------ ccwstar --
# cc370#210 / #211: the deck (RLD at 09, 11, 19 -- K4's DSECT target gets none)
# and IFO158 on K4 alone, rc 8, one statement flagged, as IFOX00
# (tests/listref/ifox-listing-ccwstar.txt).
./as370 tests/ccwstar.s -o /tmp/_ccw$$.obj >/tmp/_ccw$$.out 2>&1
rcc=$?
if [ $rcc != 8 ]; then
    echo "ccwstar: FAIL -- expected RC 8, got $rcc"; fail=$((fail + 1))
elif ! grep -q "IFO158) in line 22$" /tmp/_ccw$$.out || ! grep -q "1 Statement Flagged" /tmp/_ccw$$.out; then
    echo "ccwstar: FAIL -- IFOX00 flags K4 (line 22) alone with IFO158"; cat /tmp/_ccw$$.out; fail=$((fail + 1))
else
    n=$(( $(wc -c < tests/ref/ccwstar.obj) / 80 - 1 ))
    head -c $((n * 80)) /tmp/_ccw$$.obj > /tmp/_ccwa$$; head -c $((n * 80)) tests/ref/ccwstar.obj > /tmp/_ccwb$$
    if [ $(wc -c < /tmp/_ccw$$.obj) = $(wc -c < tests/ref/ccwstar.obj) ] && cmp -s /tmp/_ccwa$$ /tmp/_ccwb$$; then
        echo "ccwstar: OK (== IFOX00, IFO158 on K4, rc 8)"
    else echo "ccwstar: MISMATCH (deck)"; fail=$((fail + 1)); fi
fi
rm -f /tmp/_ccw$$.obj /tmp/_ccw$$.out /tmp/_ccwa$$ /tmp/_ccwb$$

# -------------------------------------------------------------- extrn_csect --
# cc370#290: a name declared EXTRN may not name a control section. IFOX00
# answers IFO196 and opens PRIVATE CODE; the name stays an ER, so a DC A(name)
# still relocates against it.
#
# Not in the byte-identity list above, because that loop requires RC < 8 and
# this assembly is RC 8 on both sides -- which is itself part of what is
# asserted. tests/ref/extrn_csect.obj is a real IFOX00 deck, captured on the
# pinned oracle MVSTK5-REF (JOB00032). The earlier provisional capture from
# MVSCE-DEV was byte-identical to it outside the END date stamp.
./as370 tests/extrn_csect.s -o /tmp/_x290$$.obj >/tmp/_x290$$.out 2>&1
rcx=$?
if [ $rcx != 8 ]; then
    echo "extrn_csect: FAIL -- expected RC 8, got $rcx"; fail=$((fail + 1))
elif ! grep -q "3 Statements Flagged" /tmp/_x290$$.out; then
    echo "extrn_csect: FAIL -- IFOX00 flags all three occurrences, including the resume"
    grep -i "flagged" /tmp/_x290$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_x290$$.obj tests/ref/extrn_csect.obj <<'PY'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80)
            if d[i+1:i+4] != b"\xc5\xd5\xc4"]           # END excluded: the IDR differs
a, b = body(sys.argv[1]), body(sys.argv[2])
if a != b:
    print("extrn_csect: FAIL -- deck differs from IFOX00 in %d of %d cards"
          % (sum(1 for x, y in zip(a, b) if x != y), len(b)))
    sys.exit(1)
print("extrn_csect: OK (deck byte-identical to IFOX00: one PC of 20 bytes, "
      "the named section at x'18', DC A(C) relocated against the ER)")
PY
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_x290$$.obj /tmp/_x290$$.out

# ------------------------------------------------------------- unnamed_dsect --
# An unnamed DSECT must not share the implicit private code's symbol. It used
# to take `""', so it marked the private code as a DSECT and defined the symbol
# without an ESD entry -- and a later unnamed control section then emitted TXT
# under ESDID 0. That is the malformed deck #290 warned about, and no oracle is
# needed to reject it: every TXT must name an ESDID the ESD declares.
#
# What this scores, measured rather than assumed: it PASSES on the binary before
# #290 (there is no unnamed control section to reuse the symbol yet) and FAILS on
# the naive #290 -- the rejection without this separation -- with
# `TXT names an ESDID the ESD does not declare: [(0, 8)]'. On that same binary
# extrn_csect above is green, which is the whole reason both tests exist: the
# byte-identity fixture carries no unnamed DSECT, so it cannot see this at all.
cat > /tmp/_ud$$.s <<'EOF'
T        CSECT
         EXTRN X
         DC    A(X)
         DSECT
D1       DS    XL8
X        CSECT
         DC    F'7'
         END
EOF
./as370 /tmp/_ud$$.s -o /tmp/_ud$$.obj >/dev/null 2>&1
python3 - /tmp/_ud$$.obj <<'PY'
import sys
def be(b): return int.from_bytes(b, 'big')
d = open(sys.argv[1], 'rb').read()
ids, txt = set(), []
for i in range(0, len(d), 80):
    c = d[i:i+80]
    if c[1:4] == b"\xc5\xe2\xc4":                        # ESD
        n = be(c[10:12]); eid = be(c[14:16])
        for off in range(16, 16 + n, 16):
            if len(c[off:off+16]) < 16: break
            ids.add(eid); eid += 1
    elif c[1:4] == b"\xe3\xe7\xe3":                      # TXT
        txt.append((be(c[14:16]), be(c[5:8])))
orphan = [t for t in txt if t[0] not in ids]
if orphan:
    print("unnamed_dsect: FAIL -- TXT names an ESDID the ESD does not declare: %s" % (orphan,))
    sys.exit(1)
print("unnamed_dsect: OK (private code keeps its own ESD entry; no orphan TXT)")
PY
[ $? = 0 ] || fail=$((fail + 1))
rm -f /tmp/_ud$$.s /tmp/_ud$$.obj

# ---------------------------------------------------------------- relocerr --
# cc370#26 / #362: an operand that is not simply relocatable. IFOX00 raises two
# different messages and ZEROES the instruction, so this decides bytes as well.
# Not in the byte-identity loop above because that requires RC < 8 and this is
# RC 12 on both sides -- which is itself asserted. Oracle: MVSTK5-REF JOB00035.
./as370 tests/relocerr.s -o /tmp/_rl$$.obj >/tmp/_rl$$.out 2>&1
rcr=$?
if [ $rcr != 12 ]; then
    echo "relocerr: FAIL -- expected RC 12, got $rcr"; fail=$((fail + 1))
elif ! grep -q "4 Statements Flagged" /tmp/_rl$$.out; then
    echo "relocerr: FAIL -- four statements are flagged, two controls are not"
    grep -i flagged /tmp/_rl$$.out; fail=$((fail + 1))
elif [ "$(grep -c 'IFO217' /tmp/_rl$$.out)" != 1 ] || [ "$(grep -c 'IFO213' /tmp/_rl$$.out)" != 3 ]; then
    # the message must match the SHAPE. One IFO217 (the multiply) and three
    # IFO213 (two unpaired terms, a cross-section pair, a lone negative term).
    # Raising IFO217 for all four would pass every other check here: right
    # severity, right zeroing, wrong message -- and IFO213 appears in 0 of the
    # 926 recorded corpus diagnostics, so nothing else will ever catch it.
    echo "relocerr: FAIL -- expected 1x IFO217 and 3x IFO213"
    grep -cE 'IFO217|IFO213' /tmp/_rl$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_rl$$.obj tests/ref/relocerr.obj <<'PY'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]
a, b = body(sys.argv[1]), body(sys.argv[2])
if a != b:
    print("relocerr: FAIL -- deck differs from IFOX00"); sys.exit(1)
print("relocerr: OK (1x IFO217, 3x IFO213, four instructions zeroed, deck == IFOX00)")
PY
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_rl$$.obj /tmp/_rl$$.out

# ---------------------------------------------------------------- opsyntax --
# cc370#946: a malformed machine operand. The evaluator stopped at the first
# character it could not use and nobody looked at the rest, so `LR 2,/' was
# 1820 and `MVC 0(2,5)(4),W' was D201 5000 ..., both silent at rc 0. IFOX00
# flags each, severity 8, and zeroes the instruction at its full length.
# Oracle: TK5 JOB00046 -- 12 statements flagged, highest severity 8:
#   IFO170 x4  a `/' where a term belongs
#   IFO234 x3  the operand ends where a term belongs
#   IFO178 x5  something after a complete operand
# and the controls between them (unary +/-, (W-T)(9), 4((3),5)) assemble.
# `W(4)X' and `W(3)X' are IFO178 only: as370 used to call X an undefined
# symbol there (IFO188), which zeroed the right bytes for the wrong reason.
./as370 tests/opsyntax.s -o /tmp/_os$$.obj >/tmp/_os$$.out 2>&1
rco=$?
if [ $rco != 8 ]; then
    echo "opsyntax: FAIL -- expected RC 8, got $rco"; fail=$((fail + 1))
elif ! grep -q "12 Statements Flagged" /tmp/_os$$.out; then
    echo "opsyntax: FAIL -- twelve statements are flagged, the controls are not"
    grep -i flagged /tmp/_os$$.out; fail=$((fail + 1))
elif [ "$(grep -c 'IFO170' /tmp/_os$$.out)" != 4 ] || [ "$(grep -c 'IFO234' /tmp/_os$$.out)" != 3 ] \
     || [ "$(grep -c 'IFO178' /tmp/_os$$.out)" != 5 ] || grep -q 'Undefined symbol' /tmp/_os$$.out; then
    echo "opsyntax: FAIL -- expected 4x IFO170, 3x IFO234, 5x IFO178 and no undefined symbol"
    grep ERROR /tmp/_os$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_os$$.obj tests/ref/opsyntax.obj <<'PY'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]
a, b = body(sys.argv[1]), body(sys.argv[2])
if a != b:
    print("opsyntax: FAIL -- deck differs from IFOX00"); sys.exit(1)
print("opsyntax: OK (4x IFO170, 3x IFO234, 5x IFO178, twelve instructions zeroed, deck == IFOX00)")
PY
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_os$$.obj /tmp/_os$$.out

# --------------------------------------------------------------- usingreloc --
# cc370#362: the same rule on a USING base, where IFOX00 answers IFO217 for
# every failure -- including the two-section sum that is IFO213 in a machine
# operand above. Oracle: MVSTK5-REF JOB00036, tests/listref/ifox-listing-
# usingreloc.txt: 3 statements flagged, severity 12, four IFO217 (the multiply
# twice, once from EVAL and once from the USING processor). The binary before
# the fix gave rc 8, 1 flagged, no IFO217 at all.
./as370 tests/usingreloc.s -o /tmp/_ur$$.obj >/tmp/_ur$$.out 2>&1
rcu=$?
if [ $rcu != 12 ]; then
    echo "usingreloc: FAIL -- expected RC 12, got $rcu"; fail=$((fail + 1))
elif ! grep -q "3 Statements Flagged" /tmp/_ur$$.out; then
    echo "usingreloc: FAIL -- three statements are flagged, three controls are not"
    grep -i flagged /tmp/_ur$$.out; fail=$((fail + 1))
elif [ "$(grep -c 'IFO217' /tmp/_ur$$.out)" != 4 ] || [ "$(grep -c 'IFO213' /tmp/_ur$$.out)" != 0 ]; then
    echo "usingreloc: FAIL -- expected 4x IFO217 and no IFO213"
    grep -E 'IFO217|IFO213' /tmp/_ur$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_ur$$.obj tests/ref/usingreloc.obj <<'PY'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]
if body(sys.argv[1]) != body(sys.argv[2]):
    print("usingreloc: FAIL -- deck differs from IFOX00"); sys.exit(1)
print("usingreloc: OK (4x IFO217 on three USINGs, no IFO213, deck == IFOX00)")
PY
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_ur$$.obj /tmp/_ur$$.out

# ------------------------------------------------------------------ end254 --
# cc370#441: END's second operand is checked by position (IFNX5A END200-
# END240). `END TESTA,(C'PLS1911',0701)' -- two fields, not three -- is
# IFO254 at rc 4 under IFOX00 (MVSTK5-REF, with #435's END forms); the
# three-field form and a bare END are clean. The binary before gave rc 0.
e254=0
for c in "TESTA,(C'PLS1911',0701):4" "TESTA,(C'PLS1911',0701,78177):0" "TESTA:0"; do
    printf 'TESTA    CSECT\n         BR    14\n         END   %s\n' "${c%:*}" > /tmp/_e2$$.s
    ./as370 /tmp/_e2$$.s -o /dev/null >/tmp/_e2$$.out 2>&1; r=$?
    if [ "$r" != "${c##*:}" ]; then echo "end254: FAIL -- END ${c%:*} gave rc $r, want ${c##*:}"; e254=1; fi
done
if [ $e254 = 0 ]; then echo "end254: OK (two-field second operand IFO254 rc 4; three-field and bare END clean)"; else fail=$((fail + 1)); fi
rm -f /tmp/_e2$$.s /tmp/_e2$$.out

# ------------------------------------------------------------------ hdr085 --
# cc370#427: a library member whose first statement is not MACRO is not
# expanded, and IFOX00 does not call it undefined either: every call gets
# IFO085 MACRO HEADER MISSING at severity 8 (IFNX1A SSEQ45/MEND25, IFNX1J
# MACREND code 12, IFNX3A LOGERR85). Four members: `%GOTO' on card 1 (the
# bi-lingual IKJOCMTB shape), a comment card first (must still expand),
# comment cards only (IHASPCT), and none at all (still undefined, IFO078).
# The binary before reported all of them as undefined operation codes.
h85=/tmp/_h85.$$
mkdir -p "$h85"
printf '         %%GOTO SKIP;  /* BI-LINGUAL\n         MACRO\n         PCTM\n         DC    F%s1%s\n         MEND\n' "'" "'" > "$h85/pctm.macro"
printf '*        A COMMENT CARD\n         MACRO\n         CMTM\n         DC    F%s2%s\n         MEND\n' "'" "'" > "$h85/cmtm.macro"
printf '*        COMMENTS ONLY\n*        NOTHING ELSE\n' > "$h85/onlyc.macro"
printf 'T        CSECT\n         PCTM\n         CMTM\n         ONLYC\n         NOSUCH\n         PCTM\n         BR    14\n         END\n' > "$h85/a.s"
./as370 "$h85/a.s" -I "$h85" -o /dev/null >"$h85/a.out" 2>&1; r=$?
n85=$(grep -c 'IFO085' "$h85/a.out"); nun=$(grep -c 'Undefined operation code.*NOSUCH' "$h85/a.out"); ncm=$(grep -c 'CMTM' "$h85/a.out")
if [ "$r" = 8 ] && [ "$n85" = 3 ] && [ "$nun" = 1 ] && [ "$ncm" = 0 ] && grep -q ' 4 Statements Flagged' "$h85/a.out"; then
    echo "hdr085: OK (IFO085 on each call of a header-missing member; comment-first member expands; missing member undefined)"
else
    echo "hdr085: FAIL -- rc $r, IFO085 x$n85 (want 3), NOSUCH undefined x$nun (want 1), CMTM mentioned x$ncm (want 0)"; fail=$((fail + 1))
fi
rm -rf "$h85"

# ---------------------------------------------------------------- scaleint --
# cc370#258: S' and I' were 0 for every symbol. Every value and message in
# tests/scaleint.s is IFOX00's (MVSTK5-REF JOB00320); the binary before gave
# AL1(0),AL1(0) throughout and no diagnostic.
./as370 tests/scaleint.s -a -o /dev/null >/tmp/_si$$.out 2>&1; r=$?
si_bad=""
for v in "3),AL1(28" "0),AL1(15" "2),AL1(12" "0),AL1(16" "2),AL1(3" "1),AL1(6" "1),AL1(2"; do
    grep -q "DC    AL1($v)" /tmp/_si$$.out || si_bad="$si_bad AL1($v)"
done
[ "$(grep -c 'WARNING.*IFO123' /tmp/_si$$.out)" = 2 ] || si_bad="$si_bad IFO123x2"
[ "$(grep -c 'WARNING.*IFO124' /tmp/_si$$.out)" = 1 ] || si_bad="$si_bad IFO124"
[ "$(grep -c 'WARNING.*IFO080' /tmp/_si$$.out)" = 2 ] || si_bad="$si_bad IFO080x2"
if [ "$r" = 4 ] && [ -z "$si_bad" ]; then
    echo "scaleint: OK (S'/I' per type; IFO123/IFO124/IFO080 at sev 4)"
else
    echo "scaleint: FAIL -- rc $r, missing:$si_bad"; fail=$((fail + 1))
fi
rm -f /tmp/_si$$.out

# ---------------------------------------------------------------- terms168 --
# cc370#272: an expression outside conditional assembly is held to 20 terms
# (IFO168, severity 8, value 0); a SETA is not. See tests/terms168.s. The
# binary before assembled all of them at rc 0.
./as370 tests/terms168.s -a -o /dev/null >/tmp/_t168$$.out 2>&1; r=$?
t168=$(grep -c 'ERROR:.*IFO168' /tmp/_t168$$.out)
if [ "$r" = 8 ] && [ "$t168" = 3 ] && grep -q '00000014 .* T20 ' /tmp/_t168$$.out \
   && grep -q '00000000 .* T21 ' /tmp/_t168$$.out && grep -q '00000032 .*TN ' /tmp/_t168$$.out; then
    echo "terms168: OK (21+ terms IFO168 and zero; 20 terms and a 50-term SETA clean)"
else
    echo "terms168: FAIL -- rc $r, IFO168 x$t168 (want 3)"; fail=$((fail + 1))
fi
rm -f /tmp/_t168$$.out

# --------------------------------------------------------------- protomnem --
# cc370#297: a macro may not be named after an operation IFOX00 owns. The
# prototype `M &A,&B' is IFO043 (severity 8, IFNX1A PUTOC25 -> BDPTO) and the
# definition is dropped, so the call assembles as Multiply. Measured on the
# oracle in the issue; the binary before said nothing. (IFOX00 then also
# raises IFO218/IFO220 on `M 1,2' -- a separate gap, not checked here.)
./as370 tests/protomnem.s -o /dev/null >/tmp/_pm$$.out 2>&1; r=$?
if [ "$r" = 8 ] && [ "$(grep -c IFO043 /tmp/_pm$$.out)" = 1 ] && ! grep -q "MACRO M CALLED" /tmp/_pm$$.out; then
    echo "protomnem: OK (IFO043 on the prototype, the call is the instruction)"
else
    echo "protomnem: FAIL -- rc $r, $(grep -c IFO043 /tmp/_pm$$.out) x IFO043"; fail=$((fail + 1))
fi
rm -f /tmp/_pm$$.out

# -------------------------------------------------------------------- iseq --
# cc370#128: ISEQ 73,80 sequence-checks every card read; a card whose field is
# not greater than the previous one is IFO025 (severity 4) and still assembled
# (IFOX00, measured in the issue: the out-of-order BR 14 lands at 000004).
# A bare ISEQ stops the checking, so the out-of-order cards after it are not
# flagged. One statement flagged, rc 4; the binary before gave rc 0. The 26
# MVSBLD modules carrying ISEQ raise no IFO025 here, as under IFOX00.
./as370 tests/iseq.s -o /tmp/_is$$.obj >/tmp/_is$$.out 2>&1; r=$?
if [ "$r" = 4 ] && [ "$(grep -c IFO025 /tmp/_is$$.out)" = 1 ] && grep -q ' 1 Statement Flagged' /tmp/_is$$.out; then
    echo "iseq: OK (one IFO025, rc 4, checking off after a bare ISEQ)"
else
    echo "iseq: FAIL -- rc $r, $(grep -c IFO025 /tmp/_is$$.out) x IFO025"; fail=$((fail + 1))
fi
rm -f /tmp/_is$$.obj /tmp/_is$$.out

# --------------------------------------------------------------- mnotezero --
# cc370#682: a written severity is flagged even when it is 0. IFOX00 counts
# `MNOTE 0,text' among the flagged statements (BLSR3270 stmt 1881: 20 flagged,
# as370 said 19); `MNOTE *,' and the bare form stay unflagged (#39). So the
# four forms flag two statements, and severity 0 adds nothing to the rc.
./as370 tests/mnotezero.s -o /dev/null >/tmp/_mz$$.out 2>&1; r=$?
if [ "$r" = 4 ] && grep -q ' 2 Statements Flagged /   4 was Highest' /tmp/_mz$$.out; then
    echo "mnotezero: OK (MNOTE 0 and 4 flagged, * and bare not; rc 4)"
else
    echo "mnotezero: FAIL -- rc $r, $(tail -1 /tmp/_mz$$.out)"; fail=$((fail + 1))
fi
rm -f /tmp/_mz$$.out

# ----------------------------------------------------------------- diagcap --
# cc370#86: past 128 diagnostics of one kind the printed list is cut, and the
# return code must not be. Operand errors and MNOTEs differ in severity per
# entry, and their maximum came from the 128 kept entries only:
#   130 x DC P'1.2.3' (8) + SRP (12)     gave rc 8,  is 12
#   131 MNOTEs, the last one severity 12  gave rc 4,  is 12 -- a passing build
# and a cut list said nothing (200 unknown opcodes listed 128, silently).
for c in operr:12 mnote:12 unk:8; do f=${c%%:*}; want=${c#*:}
    ./as370 tests/diagcap_$f.s -o /dev/null >/tmp/_dc$$.out 2>&1; r=$?
    if [ "$r" != "$want" ]; then
        echo "diagcap $f: FAIL -- rc $r, want $want"; fail=$((fail + 1))
    elif ! grep -q ' further ' /tmp/_dc$$.out; then
        echo "diagcap $f: FAIL -- the cut list does not say it was cut"; fail=$((fail + 1))
    else
        echo "diagcap $f: OK (rc $r, $(grep ' further ' /tmp/_dc$$.out | sed 's/^ *//'))"
    fi
done
rm -f /tmp/_dc$$.out

# ---------------------------------------------------------------- usingreg --
# cc370#693: IFO195 on a USING or DROP register. Oracle: MVSTK5-REF JOB00319,
# tests/listref/ifox-listing-usingreg.txt: 10 statements flagged, severity 12,
# nine IFO195 and one IFO209. The deck pins what each path leaves live: the
# register after a bad one in a USING is not entered (FLD+8192 is IFO209),
# `DROP 9,6' with 9 unused keeps 6 (base 6), `DROP UNDEFR,6' drops it (base 5).
# The binary before the fix gave rc 8, 2 flagged, no IFO195 and other bases.
./as370 tests/usingreg.s -o /tmp/_ug$$.obj >/tmp/_ug$$.out 2>&1
rcg=$?
if [ $rcg != 12 ]; then
    echo "usingreg: FAIL -- expected RC 12, got $rcg"; fail=$((fail + 1))
elif ! grep -q "10 Statements Flagged" /tmp/_ug$$.out; then
    echo "usingreg: FAIL -- ten statements are flagged"
    grep -i flagged /tmp/_ug$$.out; fail=$((fail + 1))
elif [ "$(grep -c 'IFO195' /tmp/_ug$$.out)" != 9 ]; then
    echo "usingreg: FAIL -- expected 9x IFO195"
    grep IFO195 /tmp/_ug$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_ug$$.obj tests/ref/usingreg.obj <<'PY'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]
if body(sys.argv[1]) != body(sys.argv[2]):
    print("usingreg: FAIL -- deck differs from IFOX00"); sys.exit(1)
print("usingreg: OK (9x IFO195 on USING and DROP, what stays live, deck == IFOX00)")
PY
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_ug$$.obj /tmp/_ug$$.out

# ------------------------------------------------------------------ equfwd --
# cc370#556: a name defined twice is IFO196 and the FIRST definition stands --
# `DUP EQU 1' / `DUP EQU 2' leaves A(DUP) = 1. Oracle: MVSTK5-REF JOB00297,
# tests/listref/ifox-listing-equfwd.txt. The binary before the fix gave rc 0,
# no message and A(DUP) = 2, the one byte its deck differed in.
# cc370#89 on the same fixture: a forward symbol in an EQU is IFO231 once per
# SYMBOL (FD EQU LAB2-LAB1 draws two), a symbol never defined is IFO188, and
# the value is 0 either way. Five statements flagged, as in IFOX00's listing;
# before #89 as370 raised none of the five forward messages.
./as370 tests/equfwd.s -o /tmp/_ef$$.obj >/tmp/_ef$$.out 2>&1
rce=$?
if [ $rce != 8 ]; then
    echo "equfwd: FAIL -- expected RC 8 (IFO196 is severity 8), got $rce"; fail=$((fail + 1))
elif [ "$(grep -c 'IFO196' /tmp/_ef$$.out)" != 1 ] || ! grep -q 'IFO196) - DUP in line 26' /tmp/_ef$$.out; then
    echo "equfwd: FAIL -- expected one IFO196, on DUP, statement 26"
    grep IFO196 /tmp/_ef$$.out; fail=$((fail + 1))
elif ! grep -q "5 Statements Flagged" /tmp/_ef$$.out ||
     [ "$(grep -c 'IFO231' /tmp/_ef$$.out)" != 4 ] ||
     ! grep -q 'IFO231) - FB in line 19'   /tmp/_ef$$.out ||
     ! grep -q 'IFO231) - LAB2 in line 22' /tmp/_ef$$.out ||
     ! grep -q 'IFO231) - LAB1 in line 22' /tmp/_ef$$.out ||
     ! grep -q 'IFO231) - LAB1 in line 23' /tmp/_ef$$.out ||
     ! grep -q 'Undefined symbol in line 21 - NEVER' /tmp/_ef$$.out; then
    echo "equfwd: FAIL -- expected IFO231 on FB/LAB2/LAB1/LAB1 (stmts 19, 22 twice, 23), IFO188 on NEVER (21), 5 flagged"
    grep -E 'IFO|Undefined|Flagged' /tmp/_ef$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_ef$$.obj tests/ref/equfwd.obj <<'PY'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]
if body(sys.argv[1]) != body(sys.argv[2]):
    print("equfwd: FAIL -- deck differs from IFOX00 (A(DUP) must be 1)"); sys.exit(1)
print("equfwd: OK (4x IFO231, IFO188 on NEVER, IFO196 on the second DUP, deck == IFOX00)")
PY
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_ef$$.obj /tmp/_ef$$.out

# -------------------------------------------------------------- entryprobe --
# cc370#559: ENTRY of a name the linkage editor cannot be given -- absolute, or
# never defined -- is IFO189 and gets NO LD. Oracle: MVSTK5-REF JOB00298,
# tests/listref/ifox-listing-entryprobe.txt: LDs for E1, E2, E5 only, IFO189
# four times on the ENTRY. The binary before the fix wrote LDs for all seven.
# cc370#563, same capture: `ORG *+FWDO' with FWDO defined further down is
# IFO231 and the counter does not move, so the section is x'28' and
# A(AFTER-BEFORE) = 0 sits at x'24'. The binary before that fix was silent,
# moved by 8 in pass 2 only, and put the constant at x'2C' in a section of
# x'30'. With both fixes (and #564's) the deck is IFOX00's but for the END card.
./as370 tests/entryprobe.s -o /tmp/_ep$$.obj >/tmp/_ep$$.out 2>&1
rcp=$?
if [ $rcp != 8 ]; then
    echo "entryprobe: FAIL -- expected RC 8, got $rcp"; fail=$((fail + 1))
elif [ "$(grep -c 'IFO189' /tmp/_ep$$.out)" != 4 ] ||
     ! grep -q 'IFO189) - E3 in line 20' /tmp/_ep$$.out || ! grep -q 'IFO189) - E4 in line 20' /tmp/_ep$$.out ||
     ! grep -q 'IFO189) - E6 in line 20' /tmp/_ep$$.out || ! grep -q 'IFO189) - E7 in line 20' /tmp/_ep$$.out; then
    echo "entryprobe: FAIL -- expected IFO189 on E3, E4, E6, E7 (statement 20)"
    grep IFO189 /tmp/_ep$$.out; fail=$((fail + 1))
elif [ "$(grep -c 'IFO231) - FWDO' /tmp/_ep$$.out)" != 1 ] || ! grep -q 'IFO231) - FWDO in line 37' /tmp/_ep$$.out; then
    echo "entryprobe: FAIL -- expected one IFO231 on FWDO (statement 37, the forward ORG)"
    grep IFO231 /tmp/_ep$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_ep$$.obj tests/ref/entryprobe.obj <<'PY2'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]   # END card left out (IDR)
if body(sys.argv[1]) != body(sys.argv[2]):
    print("entryprobe: FAIL -- deck differs from IFOX00's"); sys.exit(1)
print("entryprobe: OK (IFO189 on E3/E4/E6/E7, LDs for E1/E2/E5 only, IFO231 on the forward ORG, deck == IFOX00)")
PY2
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_ep$$.obj /tmp/_ep$$.out

# --------------------------------------------------------------- orgnever --
# cc370#563: an ORG whose operand names a symbol not defined yet is IGNORED --
# the counter stays. Oracle: MVSTK5-REF JOB00300,
# tests/listref/ifox-listing-orgnever.txt. Four cases that tell "ignored" from
# "the term is 0": ORG NEVERC, ORG NEVERX+4 and ORG FWDL (a label further down)
# in a CSECT, ORG NEVERD in a DSECT. IFO188 on the three never-defined names,
# IFO231 on FWDL, section x'1B'. The binary before the fix set the counter to 0
# for the never-defined names (overlaying F'1') and to FWDL's pass-2 value, x'16'.
./as370 tests/orgnever.s -o /tmp/_on$$.obj >/tmp/_on$$.out 2>&1
rcp=$?
if [ $rcp != 8 ]; then
    echo "orgnever: FAIL -- expected RC 8, got $rcp"; fail=$((fail + 1))
elif [ "$(grep -c 'ERROR' /tmp/_on$$.out)" != 4 ] ||
     ! grep -q 'Undefined symbol in line 19 - NEVERC' /tmp/_on$$.out || ! grep -q 'Undefined symbol in line 23 - NEVERX' /tmp/_on$$.out ||
     ! grep -q 'IFO231) - FWDL in line 26' /tmp/_on$$.out || ! grep -q 'Undefined symbol in line 38 - NEVERD' /tmp/_on$$.out; then
    echo "orgnever: FAIL -- expected IFO188 on NEVERC/NEVERX/NEVERD and IFO231 on FWDL"
    grep ERROR /tmp/_on$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_on$$.obj tests/ref/orgnever.obj <<'PY2'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]   # END card left out (IDR)
if body(sys.argv[1]) != body(sys.argv[2]):
    print("orgnever: FAIL -- deck differs from IFOX00's"); sys.exit(1)
print("orgnever: OK (ORG to a symbol not defined yet leaves the counter; deck == IFOX00)")
PY2
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_on$$.obj /tmp/_on$$.out

# ------------------------------------------------------------- extrnredef --
# cc370#564: `EXTRN XE' then `XE DS F'. IFOX00 raises IFO196 on the DS and the
# declaration stands: XE stays the ER, the DS still reserves its four bytes, and
# DC A(XE) is 00000000 at x'20' under an RLD against the ER (ESDID 2). Oracle:
# MVSTK5-REF JOB00298, tests/listref/ifox-listing-entryprobe.txt. The binary
# before the fix was silent and wrote 8 -- the label's offset -- under the same
# RLD, so the linked address came out XE+8. Only statement 29 and the word at
# x'20' are compared here; the whole deck is entryprobe's.
./as370 tests/entryprobe.s -o /tmp/_xr$$.obj >/tmp/_xr$$.out 2>&1
if [ "$(grep -c 'IFO196' /tmp/_xr$$.out)" != 1 ] || ! grep -q 'IFO196) - XE in line 29' /tmp/_xr$$.out; then
    echo "extrnredef: FAIL -- expected one IFO196 on XE (statement 29)"
    grep IFO196 /tmp/_xr$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_xr$$.obj <<'PY2'
import sys
d = open(sys.argv[1], 'rb').read(); img = {}; rld = []; er = None
for i in range(0, len(d), 80):
    c = d[i:i+80]; n = int.from_bytes(c[10:12], 'big')
    if c[1:4] == b"\xe3\xe7\xe3":                                   # TXT
        a = int.from_bytes(c[5:8], 'big')
        for k in range(n): img[a + k] = c[16 + k]
    elif c[1:4] == b"\xd9\xd3\xc4":                                 # RLD
        rld.append(c[16:16 + n])
    elif c[1:4] == b"\xc5\xe2\xc4":                                 # ESD
        esdid = int.from_bytes(c[14:16], 'big')
        for j in range(16, 16 + n, 16):
            if c[j:j+8] == "XE      ".encode('cp037') and c[j+8] == 2: er = esdid
            if c[j+8] != 1: esdid += 1                             # an LD takes no ESDID
word = bytes(img.get(0x20 + k, 0xFF) for k in range(4))
if er != 2 or word != b"\0\0\0\0" or b"".join(rld) != bytes.fromhex("000200010c000020"):
    print("extrnredef: FAIL -- XE ESDID %s, A(XE) = %s, RLD %s (IFOX00: 2, 00000000, 000200010c000020)"
          % (er, word.hex(), b"".join(rld).hex())); sys.exit(1)
print("extrnredef: OK (IFO196 on the DS, XE stays the ER, A(XE) = 0 under its RLD)")
PY2
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_xr$$.obj /tmp/_xr$$.out

# ------------------------------------------------------------- parendepth --
# cc370#529: an expression keeps six levels of parentheses. A seventh is IFO233
# (severity 8) and the expression is 0: A6 = 1, A7 = A8 = 0, DC A(A6,A7,A8) is
# 00000001 00000000 00000000 (MVSTK5-REF JOB00285, tests/parendepth.s). The
# EQUs are valued in pass 1, so the message is held until pass 2 reaches them.
# The binary before the fix accepted all three, rc 0, and wrote 1 three times.
./as370 tests/parendepth.s -o /tmp/_pd$$.obj >/tmp/_pd$$.out 2>&1; rcpd=$?
if [ $rcpd != 8 ] || [ "$(grep -c 'IFO233' /tmp/_pd$$.out)" != 2 ] ||
   ! grep -q 'IFO233) in line 3$' /tmp/_pd$$.out || ! grep -q 'IFO233) in line 4$' /tmp/_pd$$.out; then
    echo "parendepth: FAIL -- expected rc 8 and IFO233 on statements 3 and 4, got rc $rcpd"; grep -E 'ERROR|Done' /tmp/_pd$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_pd$$.obj tests/ref/parendepth.obj <<'PY2'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]   # END card left out (IDR)
if body(sys.argv[1]) != body(sys.argv[2]):
    print("parendepth: FAIL -- deck differs from IFOX00's (A7, A8 must be 0)"); sys.exit(1)
print("parendepth: OK (IFO233 past six levels, the expression is 0, deck == IFOX00)")
PY2
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_pd$$.obj /tmp/_pd$$.out

# ---------------------------------------------------------------- sdtlen5 --
# cc370#531: a C self-defining term holds at most four characters. `A EQU
# C'ABCDE'' is IFO169 (severity 8) and A = 0; the four-character control B is
# C1C2C3C4 (MVSTK5-REF JOB00287, tests/sdtlen5.s). The binary before the fix
# dropped the first character, rc 0, A = C2C3C4C5. The second half checks the
# rest of xeval's test, derived from the source rather than measured: X'' of
# nine digits and an empty C'' are IFO169 too; X'FFFFFFFF' and C (two
# quotes, doubled) are not.
./as370 tests/sdtlen5.s -o /tmp/_sd$$.obj >/tmp/_sd$$.out 2>&1; rcsd=$?
if [ $rcsd != 8 ] || [ "$(grep -c 'IFO169' /tmp/_sd$$.out)" != 1 ] || ! grep -q 'IFO169) in line 2$' /tmp/_sd$$.out; then
    echo "sdtlen5: FAIL -- expected rc 8 and IFO169 on statement 2 only, got rc $rcsd"; grep -E 'ERROR|Done' /tmp/_sd$$.out; fail=$((fail + 1))
elif ! python3 - /tmp/_sd$$.obj tests/ref/sdtlen5.obj <<'PY2'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]   # END card left out (IDR)
sys.exit(body(sys.argv[1]) != body(sys.argv[2]))
PY2
then
    echo "sdtlen5: FAIL -- deck differs from IFOX00's (A(A) must be 00000000)"; fail=$((fail + 1))
else
    cat > /tmp/_sd$$.s <<'EOF'
T        CSECT
X9       EQU   X'123456789'
CE       EQU   C''
X8       EQU   X'FFFFFFFF'
Q2       EQU   C''''''
         END
EOF
    ./as370 /tmp/_sd$$.s -o /tmp/_sd$$.obj >/tmp/_sd$$.out 2>&1
    if [ "$(grep -c 'IFO169' /tmp/_sd$$.out)" != 2 ] || ! grep -q 'IFO169) in line 2$' /tmp/_sd$$.out || ! grep -q 'IFO169) in line 3$' /tmp/_sd$$.out; then
        echo "sdtlen5: FAIL -- X'123456789' and C'' must be IFO169, X'FFFFFFFF' and C not"; grep -E 'ERROR' /tmp/_sd$$.out; fail=$((fail + 1))
    else
        echo "sdtlen5: OK (IFO169 past 4 characters / 8 hex digits and on an empty term, the expression is 0, deck == IFOX00)"
    fi
fi
rm -f /tmp/_sd$$.obj /tmp/_sd$$.out /tmp/_sd$$.s

# ------------------------------------------------------------- titlenamed --
# cc370#530: only one TITLE may carry a name. An unnamed TITLE, then NAM1, then
# NAM2: IFOX00 flags the third statement IFO104 (severity 4), NAM1 stays the
# deck id in columns 73-80 and heads every listing page in columns 1-8
# (MVSTK5-REF JOB00286, tests/listref/ifox-listing-titlenamed.txt). The binary
# before the fix was silent, rc 0, and left columns 1-8 blank.
./as370 -a tests/titlenamed.s -o /tmp/_tn$$.obj >/tmp/_tn$$.lst 2>/tmp/_tn$$.out; rctn=$?
if [ $rctn != 4 ] || [ "$(grep -c 'IFO104' /tmp/_tn$$.out)" != 1 ] || ! grep -q 'IFO104) in line 3$' /tmp/_tn$$.out; then
    echo "titlenamed: FAIL -- expected rc 4 and IFO104 on statement 3 only, got rc $rctn"; grep -E 'IFO|Done' /tmp/_tn$$.out; fail=$((fail + 1))
elif [ "$(tr -d '\f' < /tmp/_tn$$.lst | grep -c 'PAGE  *[0-9]')" != "$(tr -d '\f' < /tmp/_tn$$.lst | grep -c '^NAM1 .*PAGE  *[0-9]')" ]; then
    echo "titlenamed: FAIL -- not every page heading starts with NAM1"; tr -d '\f' < /tmp/_tn$$.lst | grep 'PAGE  *[0-9]'; fail=$((fail + 1))
else
    echo "titlenamed: OK (IFO104 on the second named TITLE; NAM1 heads every page)"
fi
rm -f /tmp/_tn$$.obj /tmp/_tn$$.lst /tmp/_tn$$.out

# -------------------------------------------------------------- aifbagob --
# cc370#533: AIFB and AGOB are Assembler F's spellings of AIF and AGO, plain
# aliases in XF (genop; tests/xfdirect.s, MVSTK5-REF JOB00288 assembles them
# at rc 0). The xfdirect probe cannot show a branch -- its target is the next
# statement -- so this one skips: in a macro (MB A -> Y, MB B -> N) and in open
# code (C'X' and C'Z' jumped over), text YNE. It must give the deck the same
# source with AIF/AGO gives. The binary before the fix answered both with
# "Undefined operation code", six times, rc 8.
cat > /tmp/_ab$$.s <<'EOF'
         MACRO
         MB    &X
         AIFB  ('&X' EQ 'A').SKIP
         DC    C'N'
         AGOB  .END
.SKIP    DC    C'Y'
.END     MEND
T        CSECT
         MB    A
         MB    B
         AIFB  (1 EQ 1).OC
         DC    C'X'
.OC      ANOP
         AGOB  .OD
         DC    C'Z'
.OD      ANOP
         DC    C'E'
         END
EOF
sed 's/AIFB/AIF /; s/AGOB/AGO /' /tmp/_ab$$.s > /tmp/_ab$$.ref.s
./as370 /tmp/_ab$$.s -o /tmp/_ab$$.obj >/tmp/_ab$$.out 2>&1; rcab=$?
./as370 /tmp/_ab$$.ref.s -o /tmp/_ab$$.ref.obj >/dev/null 2>&1
if [ $rcab != 0 ]; then
    echo "aifbagob: FAIL -- expected rc 0, got $rcab"; grep ERROR /tmp/_ab$$.out; fail=$((fail + 1))
elif ! cmp -s /tmp/_ab$$.obj /tmp/_ab$$.ref.obj; then
    echo "aifbagob: FAIL -- the deck differs from the AIF/AGO spelling's"; fail=$((fail + 1))
elif [ "$(python3 -c "
import sys; d=open(sys.argv[1],'rb').read(); t=b''
for i in range(0,len(d),80):
    c=d[i:i+80]
    if c[1:4]==bytes([0xE3,0xE7,0xE3]): t+=c[16:16+int.from_bytes(c[10:12],'big')]
print(t.hex())" /tmp/_ab$$.obj)" != e8d5c5 ]; then
    echo "aifbagob: FAIL -- text is not YNE (the branches were not taken)"; fail=$((fail + 1))
else
    echo "aifbagob: OK (AIFB/AGOB branch as AIF/AGO, in a macro and in open code)"
fi
rm -f /tmp/_ab$$.s /tmp/_ab$$.ref.s /tmp/_ab$$.obj /tmp/_ab$$.ref.obj /tmp/_ab$$.out

# ------------------------------------------------------------------- ictl --
# cc370#534: `ICTL 1,71,16' as the first card is accepted at rc 0 (MVSTK5-REF
# JOB00288, tests/xfdirect.s). Other columns are valid XF that as370's card
# reader cannot honour: severity 12, said rather than misread. An ICTL past the
# first card is IFO012, severity 8 (ifnx1a SSEQ47; from the source). The binary
# before the change answered all three with "Undefined operation code".
printf '         ICTL  1,71,16\nT        CSECT\n         DC    F%s1%s\n         END\n' "'" "'" > /tmp/_ic$$.a.s
printf '         ICTL  1,72,16\nT        CSECT\n         END\n' > /tmp/_ic$$.b.s
printf 'T        CSECT\n         ICTL  1,71,16\n         END\n' > /tmp/_ic$$.c.s
./as370 /tmp/_ic$$.a.s -o /tmp/_ic$$.obj >/tmp/_ic$$.a.out 2>&1; rca=$?
./as370 /tmp/_ic$$.b.s -o /tmp/_ic$$.obj >/tmp/_ic$$.b.out 2>&1; rcb=$?
./as370 /tmp/_ic$$.c.s -o /tmp/_ic$$.obj >/tmp/_ic$$.c.out 2>&1; rcc=$?
if [ $rca != 0 ] || grep -q ERROR /tmp/_ic$$.a.out; then
    echo "ictl: FAIL -- ICTL 1,71,16 first: rc $rca, expected a clean 0"; cat /tmp/_ic$$.a.out; fail=$((fail + 1))
elif [ $rcb != 12 ] || ! grep -q 'ICTL with columns other than 1,71,16' /tmp/_ic$$.b.out; then
    echo "ictl: FAIL -- ICTL 1,72,16: rc $rcb, expected 12 and the not-implemented message"; cat /tmp/_ic$$.b.out; fail=$((fail + 1))
elif [ $rcc != 8 ] || ! grep -q 'IFO012) in line 2$' /tmp/_ic$$.c.out; then
    echo "ictl: FAIL -- ICTL on the second card: rc $rcc, expected 8 and IFO012"; cat /tmp/_ic$$.c.out; fail=$((fail + 1))
else
    echo "ictl: OK (standard columns accepted first; other columns refused at 12; late ICTL is IFO012)"
fi
rm -f /tmp/_ic$$.a.s /tmp/_ic$$.b.s /tmp/_ic$$.c.s /tmp/_ic$$.a.out /tmp/_ic$$.b.out /tmp/_ic$$.c.out /tmp/_ic$$.obj

# ------------------------------------------------------------------ punch --
# cc370#535: PUNCH puts its operand into the deck as an 80-column card, where a
# REPRO card would go. IFOX00 (MVSTK5-REF JOB00288, tests/xfdirect.s, card 2 of
# tests/ref/xfdirect.obj) has ` PUNCHED CARD' between the TXT and the END card,
# blank in 73-80 and not counted in the sequence. The fixture itself still
# needs OPSYN (#532), so the probe here is the same PUNCH after a TXT, and the
# card is compared byte for byte with IFOX00's. A null operand is IFO165,
# severity 4 (jermsgcd; not measured). The binary before the change answered
# "Undefined operation code" and punched nothing.
printf 'T        CSECT\n         DC    F%s1%s\n         PUNCH %s PUNCHED CARD%s\n         END\n' "'" "'" "'" "'" > /tmp/_pu$$.s
printf 'T        CSECT\n         PUNCH %s%s\n         END\n' "'" "'" > /tmp/_pu$$.n.s
./as370 /tmp/_pu$$.s -o /tmp/_pu$$.obj >/tmp/_pu$$.out 2>&1; rcpu=$?
./as370 /tmp/_pu$$.n.s -o /tmp/_pu$$.n.obj >/tmp/_pu$$.n.out 2>&1; rcpn=$?
if [ $rcpu != 0 ]; then
    echo "punch: FAIL -- expected rc 0, got $rcpu"; cat /tmp/_pu$$.out; fail=$((fail + 1))
elif ! python3 - /tmp/_pu$$.obj tests/ref/xfdirect.obj <<'PY2'
import sys
a = open(sys.argv[1], 'rb').read(); b = open(sys.argv[2], 'rb').read()
kinds = [a[i+1:i+4] for i in range(0, len(a), 80)]
ok = len(a) == 320 and kinds[1] == b"\xe3\xe7\xe3" and kinds[3] == b"\xc5\xd5\xc4" \
     and a[160:240] == b[160:240] and a[312:320] == "00000003".encode('cp037')
sys.exit(0 if ok else 1)
PY2
then
    echo "punch: FAIL -- the card is not IFOX00's, or not between TXT and END, or it took a sequence number"; fail=$((fail + 1))
elif [ $rcpn != 4 ] || ! grep -q 'IFO165' /tmp/_pu$$.n.out; then
    echo "punch: FAIL -- a null PUNCH operand must be IFO165 at rc 4, got rc $rcpn"; cat /tmp/_pu$$.n.out; fail=$((fail + 1))
else
    echo "punch: OK (the card is IFOX00's, between TXT and END, unsequenced; null operand is IFO165)"
fi
rm -f /tmp/_pu$$.s /tmp/_pu$$.n.s /tmp/_pu$$.obj /tmp/_pu$$.n.obj /tmp/_pu$$.out /tmp/_pu$$.n.out

# ------------------------------------------------------------------ opsyn --
# cc370#532: `LR2 OPSYN LR' makes LR2 mean LR -- `LR2 1,2' is 1812 -- and with
# it tests/xfdirect.s (ICTL, OPSYN, AIFB/AGOB, PUNCH; MVSTK5-REF JOB00288)
# assembles at rc 0 to IFOX00's deck but for the END card. The second probe
# holds what follows from the source rather than the oracle: a chain (L3 -> L2
# -> LR) and a redefinition (the later AR2 wins: SR, 1B34); the third the
# rejections -- an unknown target is IFO014, a blank operand (deletion) is
# refused at 12, an OPSYN after the first CSECT is IFO012. The binary before
# the change answered OPSYN and every synonym with "Undefined operation code".
./as370 tests/xfdirect.s -o /tmp/_os$$.obj >/tmp/_os$$.out 2>&1; rcos=$?
cat > /tmp/_os$$.1.s <<'EOF'
         TITLE 'OPSYN PROBE'
L2       OPSYN LR
L3       OPSYN L2
AR2      OPSYN AR
AR2      OPSYN SR
T        CSECT
         L3    1,2
         AR2   3,4
         END
EOF
cat > /tmp/_os$$.2.s <<'EOF'
BADOP    OPSYN NOSUCH
DEL      OPSYN
T        CSECT
LATE     OPSYN LR
         END
EOF
./as370 /tmp/_os$$.1.s -o /tmp/_os$$.1.obj >/tmp/_os$$.1.out 2>&1; rco1=$?
./as370 /tmp/_os$$.2.s -o /tmp/_os$$.2.obj >/tmp/_os$$.2.out 2>&1; rco2=$?
txt() { python3 -c "
import sys; d=open(sys.argv[1],'rb').read(); t=b''
for i in range(0,len(d),80):
    c=d[i:i+80]
    if c[1:4]==bytes([0xE3,0xE7,0xE3]): t+=c[16:16+int.from_bytes(c[10:12],'big')]
print(t.hex())" "$1"; }
if [ $rcos != 0 ] || ! python3 - /tmp/_os$$.obj tests/ref/xfdirect.obj <<'PY2'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]   # END card left out (IDR)
sys.exit(body(sys.argv[1]) != body(sys.argv[2]))
PY2
then
    echo "opsyn: FAIL -- xfdirect: rc $rcos, or the deck differs from IFOX00's"; grep -E 'ERROR|Done' /tmp/_os$$.out; fail=$((fail + 1))
elif [ $rco1 != 0 ] || [ "$(txt /tmp/_os$$.1.obj)" != 18121b34 ]; then
    echo "opsyn: FAIL -- chain/redefinition: rc $rco1, text $(txt /tmp/_os$$.1.obj), expected 18121b34"; grep ERROR /tmp/_os$$.1.out; fail=$((fail + 1))
elif [ $rco2 != 12 ] || ! grep -q 'IFO014) in line 1$' /tmp/_os$$.2.out || ! grep -q 'blank operand.*in line 2$' /tmp/_os$$.2.out ||
     ! grep -q 'IFO012) in line 4$' /tmp/_os$$.2.out; then
    echo "opsyn: FAIL -- expected IFO014 (1), deletion refused (2), IFO012 (4), rc 12; got rc $rco2"; grep ERROR /tmp/_os$$.2.out; fail=$((fail + 1))
else
    echo "opsyn: OK (xfdirect == IFOX00; chains and redefinition resolve; IFO014, IFO012, deletion refused)"
fi
rm -f /tmp/_os$$.obj /tmp/_os$$.out /tmp/_os$$.1.s /tmp/_os$$.2.s /tmp/_os$$.1.obj /tmp/_os$$.2.obj /tmp/_os$$.1.out /tmp/_os$$.2.out

# ----------------------------------------------------------------- lblorg --
# cc370#526: a name on an ORG is the counter BEFORE the ORG moves it, length 1.
# `L1 ORG P2LORG+16' after 8 bytes gives L1 = 8 and DC A(L1) = 00000008, rc 0
# (MVSTK5-REF JOB00282, tests/lblorg.s, tests/listref/ifox-listing-lblorg.txt).
# The binary before the fix left L1 undefined: IFO188, rc 8, A(L1) = 0.
./as370 tests/lblorg.s -o /tmp/_lo$$.obj >/tmp/_lo$$.out 2>&1; rclo=$?
if [ $rclo != 0 ]; then
    echo "lblorg: FAIL -- expected rc 0, got $rclo"; cat /tmp/_lo$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_lo$$.obj tests/ref/lblorg.obj <<'PY2'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]   # END card left out (IDR)
if body(sys.argv[1]) != body(sys.argv[2]):
    print("lblorg: FAIL -- deck differs from IFOX00's (A(L1) must be 00000008)"); sys.exit(1)
print("lblorg: OK (a labelled ORG names the counter before it, deck == IFOX00)")
PY2
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_lo$$.obj /tmp/_lo$$.out

# ------------------------------------------------------------- extrnafter --
# cc370#579, #564's opposite order: `XDEF DS F' then `EXTRN XDEF'. IFOX00 raises
# IFO196 on the EXTRN and writes NO ER: the ESD is XREFCOV SD 1, VONLY ER 2,
# F1 LD, XREFB SD 3. Oracle: MVSTK5-REF JOB00302, tests/xrefcov.s case 5,
# tests/listref/ifox-listing-xrefcov.txt. The binary before the fix was silent
# and wrote XDEF ER 2, so VONLY and XREFB came out one ESDID higher and every
# RLD naming them with them. Only the ESD cards are compared: the rest of the
# deck still differs by #581 (case 10).
./as370 tests/xrefcov.s -o /tmp/_xa$$.obj >/tmp/_xa$$.out 2>&1
if [ "$(grep -c 'IFO196) - XDEF' /tmp/_xa$$.out)" != 1 ] || ! grep -q 'IFO196) - XDEF in line 41' /tmp/_xa$$.out; then
    echo "extrnafter: FAIL -- expected one IFO196 on XDEF (statement 41, the EXTRN)"
    grep IFO196 /tmp/_xa$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_xa$$.obj tests/ref/xrefcov.obj <<'PY2'
import sys
def esd(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] == b"\xc5\xe2\xc4"]
if not esd(sys.argv[2]) or esd(sys.argv[1]) != esd(sys.argv[2]):
    print("extrnafter: FAIL -- ESD differs from IFOX00's (no ER for XDEF, VONLY ER 2, XREFB SD 3)"); sys.exit(1)
print("extrnafter: OK (IFO196 on the EXTRN, no ER for XDEF, ESD == IFOX00)")
PY2
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_xa$$.obj /tmp/_xa$$.out
# ---------------------------------------------------------------- vcononly --
# cc370#580: `DC V(VONLY)' then `DC A(VONLY)'. A V-con makes an ER but no symbol
# of the assembly, so IFOX00 answers the A-con with IFO188, assembles it as
# 00000000 at x'64' and writes NO RLD entry for it. Oracle: MVSTK5-REF JOB00302,
# tests/xrefcov.s case 6, tests/listref/ifox-listing-xrefcov.txt. The binary
# before the fix was silent and relocated x'64' against the ER, so the deck
# linked where IFOX00's would not have been accepted.
./as370 tests/xrefcov.s -o /tmp/_vo$$.obj >/tmp/_vo$$.out 2>&1
if [ "$(grep -c 'ERROR.*VONLY' /tmp/_vo$$.out)" != 1 ] || ! grep -q 'Undefined symbol in line 43 - VONLY' /tmp/_vo$$.out; then
    echo "vcononly: FAIL -- expected one IFO188 on VONLY (statement 43, the A-con)"
    grep 'ERROR.*VONLY' /tmp/_vo$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_vo$$.obj <<'PY2'
import sys
d = open(sys.argv[1], 'rb').read(); img = {}; addrs = []
for i in range(0, len(d), 80):
    c = d[i:i+80]; n = int.from_bytes(c[10:12], 'big')
    if c[1:4] == b"\xe3\xe7\xe3":                                   # TXT
        a = int.from_bytes(c[5:8], 'big')
        for k in range(n): img[a + k] = c[16 + k]
    elif c[1:4] == b"\xd9\xd3\xc4":                                 # RLD: R/P pairs only when the flag says so
        b = c[16:16 + n]; j = 0; full = True
        while j < len(b):
            if full: j += 4
            f = b[j]; addrs.append(int.from_bytes(b[j+1:j+4], 'big')); j += 4; full = not (f & 1)
word = bytes(img.get(0x64 + k, 0xFF) for k in range(4))
if word != b"\0\0\0\0" or 0x64 in addrs:
    print("vcononly: FAIL -- A(VONLY) = %s, RLD addresses %s (IFOX00: 00000000, none at 000064)"
          % (word.hex(), [hex(a) for a in addrs])); sys.exit(1)
print("vcononly: OK (IFO188 on A(VONLY), 0, no RLD entry)")
PY2
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_vo$$.obj /tmp/_vo$$.out
# ---------------------------------------------------------------- litsect --
# cc370#581: two LAs in XREFCOV reference literals that the LTORG in XREFB
# pools, and the only USING in range is XREFCOV's. A literal is addressed in
# the section that placed it, so IFOX00 answers both with IFO209 and assembles
# them as 41100000 (MVSTK5-REF JOB00302, tests/xrefcov.s case 10). The binary
# before the fix resolved them through XREFCOV's base across the section
# boundary -- 4110F0CC and 4110F14A, silently. The TXT cards are compared with
# their ESDID field left out: that number is #579's, not this test's.
./as370 tests/xrefcov.s -o /tmp/_ls$$.obj >/tmp/_ls$$.out 2>&1
if [ "$(grep -c 'ERROR: Addressability error' /tmp/_ls$$.out)" != 2 ] ||
   ! grep -q 'Addressability error.* in line 46 - LA' /tmp/_ls$$.out || ! grep -q 'Addressability error.*(statement 47) - LA' /tmp/_ls$$.out; then
    echo "litsect: FAIL -- expected IFO209 on statements 46 and 47"
    grep 'Addressability' /tmp/_ls$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_ls$$.obj tests/ref/xrefcov.obj <<'PY2'
import sys
def txt(p):
    d = open(p, 'rb').read()
    return [d[i:i+14] + d[i+16:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] == b"\xe3\xe7\xe3"]
if not txt(sys.argv[2]) or txt(sys.argv[1]) != txt(sys.argv[2]):
    print("litsect: FAIL -- TXT differs from IFOX00's (both LAs must be 41100000)"); sys.exit(1)
print("litsect: OK (IFO209 on both LAs, zeroed, TXT == IFOX00 but for the ESDID)")
PY2
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_ls$$.obj /tmp/_ls$$.out
# --------------------------------------------------------------- xrefdiag --
# cc370#582: three statements IFOX00 flags and as370 assembled in silence, all
# with unchanged bytes (MVSTK5-REF JOB00302, tests/xrefcov.s cases 3 and 4,
# tests/listref/ifox-listing-xrefcov.txt; severities from jermsgcd):
#   31  SPACE ONE              IFO242, severity 4
#   32  MNOTE ZERO,'XREFCOV'   IFO178, severity 8, no MNOTE printed
#   36  DC Y(F1)               IFO205, severity 4 (YFLAG, IFOX00's default)
# and a listing-only one: the duplicate `DUPE EQU 6' (statement 39) prints its
# own value 00006 in ADDR2, not the surviving 00005. The binary before the fix
# printed the MNOTE as a note, flagged none of the three, and listed 00005.
./as370 -a tests/xrefcov.s -o /tmp/_xd$$.obj >/tmp/_xd$$.lst 2>/tmp/_xd$$.out
if ! grep -q 'IFO242) in line 31' /tmp/_xd$$.out || ! grep -q 'ERROR: .*IFO178) in line 32' /tmp/_xd$$.out ||
   ! grep -q 'WARNING: .*IFO205) in line 36' /tmp/_xd$$.out || grep -q 'NOTE: MNOTE' /tmp/_xd$$.out; then
    echo "xrefdiag: FAIL -- expected IFO242 (31), IFO178 (32, no MNOTE) and IFO205 (36)"
    grep -E 'IFO242|IFO178|IFO205|MNOTE' /tmp/_xd$$.out; fail=$((fail + 1))
elif ! grep -q '^                            00006    39 DUPE     EQU   6' /tmp/_xd$$.lst ||
     ! grep -q "^                                     32          MNOTE ZERO,'XREFCOV'" /tmp/_xd$$.lst; then
    echo "xrefdiag: FAIL -- listing: DUPE EQU 6 must show 00006, the MNOTE its own statement"
    grep -E ' 39 DUPE| 32 ' /tmp/_xd$$.lst; fail=$((fail + 1))
else
    # control: `SPACE ,' opens a remark and `SPACE 2' is the ordinary form --
    # both silent in IFOX00 (BLSDMSGS, IFNX6A and three more, rc 0 there)
    printf 'T        CSECT\n         SPACE ,                 A REMARK\n         SPACE 2\n         SPACE\n         END\n' > /tmp/_xd$$.s
    if ! ./as370 /tmp/_xd$$.s -o /tmp/_xd$$.obj >/tmp/_xd$$.out 2>&1 || grep -q IFO242 /tmp/_xd$$.out; then
        echo "xrefdiag: FAIL -- SPACE , / SPACE 2 / SPACE must be silent"; cat /tmp/_xd$$.out; fail=$((fail + 1))
    else
        echo "xrefdiag: OK (IFO242, IFO178, IFO205; a duplicate EQU lists its own value; SPACE , silent)"
    fi
fi
rm -f /tmp/_xd$$.obj /tmp/_xd$$.lst /tmp/_xd$$.out /tmp/_xd$$.s

# ------------------------------------------------------------- litplusterm --
# cc370#528: a literal combined with another term, `L 2,=F'1'+4'. IFOX00 says
# IFO161 INVALID LITERAL at severity 8, zeroes the instruction and does not pool
# the literal, so the section is 12 bytes and =F'2' sits at 8. as370 pooled F'1'
# as `=F'1'+4', dropped the +4 and assembled 5820 F008 at rc 0. RC 8 on both
# sides, so it is not in the byte-identity loop. Oracle: MVSTK5-REF JOB00284.
# litplusctl is the control: an operator, sign or modifier INSIDE a literal is
# not a second term, and eleven such literals must assemble at rc 0.
#   main e35a573   rc 0, 5820 F008, pool 1 2, section 16 bytes
#   IFOX00, this   rc 8, 0000 0000, pool 2, section 12 bytes
./as370 tests/litplusterm.s -o /tmp/_lp$$.obj >/tmp/_lp$$.out 2>&1
rcl=$?
if [ $rcl != 8 ]; then
    echo "litplusterm: FAIL -- expected RC 8, got $rcl"; fail=$((fail + 1))
elif [ "$(grep -c 'IFO161' /tmp/_lp$$.out)" != 1 ] || ! grep -q "1 Statement Flagged" /tmp/_lp$$.out; then
    echo "litplusterm: FAIL -- expected exactly one statement flagged, IFO161"
    grep -iE 'IFO|flagged' /tmp/_lp$$.out; fail=$((fail + 1))
elif ! ./as370 tests/litplusctl.s -o /dev/null >/dev/null 2>&1; then
    echo "litplusterm: FAIL -- a control literal was flagged (litplusctl)"; fail=$((fail + 1))
else
    python3 - /tmp/_lp$$.obj tests/ref/litplusterm.obj <<'PY'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]
a, b = body(sys.argv[1]), body(sys.argv[2])
if a != b:
    print("litplusterm: FAIL -- deck differs from IFOX00"); sys.exit(1)
print("litplusterm: OK (IFO161, instruction zeroed, literal not pooled, deck == IFOX00)")
PY
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_lp$$.obj /tmp/_lp$$.out

# --------------------------------------------------------------- undeclset --
# cc370#97: a SET symbol nothing declares. IFOX00 raises IFO006 at severity 8
# and does not process the statement -- the reference generates no object code
# -- and it checks the dictionary at DEFINITION time as well as in the
# expansion (tests/ref/undeclset.obj, tests/listref/ifox-listing-undeclset.txt).
#
# The deck is IFOX00's, and since #659 so is the flagged count: SIX statements --
# the definition-time pair (the definition is listed since #150), the two of the
# expansion and the two in open code.
./as370 tests/undeclset.s -o /tmp/_us$$.obj >/tmp/_us$$.out 2>&1
rcu=$?
if [ $rcu != 8 ]; then
    echo "undeclset: FAIL -- expected RC 8, got $rcu"; fail=$((fail + 1))
elif ! grep -q "6 Statements Flagged" /tmp/_us$$.out; then
    echo "undeclset: FAIL -- expected 6 flagged, as IFOX00 (the definition-time pair included)"
    grep -i flagged /tmp/_us$$.out; fail=$((fail + 1))
elif [ "$(grep -c '&LOOSE is an undefined variable symbol' /tmp/_us$$.out)" != 4 ] \
     || [ "$(grep -c '&OSET is an undefined variable symbol' /tmp/_us$$.out)" != 2 ]; then
    echo "undeclset: FAIL -- expected IFO006 four times on &LOOSE (definition and expansion, 46 47 59 60)"
    echo "           and twice on &OSET (open code), as IFOX00"
    grep 'IFO006' /tmp/_us$$.out; fail=$((fail + 1))
elif ! deck_eq /tmp/_us$$.obj tests/ref/undeclset.obj; then
    echo "undeclset: FAIL -- deck differs from IFOX00 (12 bytes: /TIGHT/ /P/ //)"; fail=$((fail + 1))
else
    echo "undeclset: OK (RC 8, IFO006 on every use; IFOX00's 12-byte deck)"
fi
rm -f /tmp/_us$$.obj /tmp/_us$$.out

# -------------------------------------------------------------- undeclset2 --
# cc370#97: WHICH dictionary decides. tests/ref/undeclset2.obj (MVSTK5-REF
# JOB00293) settles it, and every case punches its own letters:
#   A/E an LCLC an AGO jumps over still DECLARES -- static, macro and open code
#       alike -- and the symbol holds its null value: C'AA', C'EE', silent
#   B   a reference on the card BEFORE its LCLC is IFO006 -- text order
#   C/F a SETC using an undeclared symbol assigns nothing: C'CC', C'FF'
#   D/G an AIF using one does not branch: C'D1', C'G1'
# IFOX00 flags EIGHT statements, three of them in the definitions; so does
# as370 since #659.
./as370 tests/undeclset2.s -o /tmp/_u2$$.obj >/tmp/_u2$$.out 2>&1
rcu2=$?
if [ $rcu2 != 8 ]; then
    echo "undeclset2: FAIL -- expected RC 8, got $rcu2"; fail=$((fail + 1))
elif ! grep -q "8 Statements Flagged" /tmp/_u2$$.out; then
    echo "undeclset2: FAIL -- expected 8 flagged, as IFOX00 (three at definition time)"
    grep -i flagged /tmp/_u2$$.out; fail=$((fail + 1))
elif grep -qE '&SKIP|&OSKIP|&T3 is|&OT is' /tmp/_u2$$.out; then
    echo "undeclset2: FAIL -- a symbol declared by a skipped LCLC was flagged (the dictionary is static)"
    cat /tmp/_u2$$.out; fail=$((fail + 1))
elif ! deck_eq /tmp/_u2$$.obj tests/ref/undeclset2.obj; then
    echo "undeclset2: FAIL -- deck differs from IFOX00 (AA CC D1 EE FF G1)"; fail=$((fail + 1))
else
    echo "undeclset2: OK (static, text-ordered dictionary; IFOX00's 12-byte deck)"
fi
rm -f /tmp/_u2$$.obj /tmp/_u2$$.out

# ------------------------------------------------------------------ badopt --
# cc370#104: an argument the parser does not recognise fell through to
# `src = argv[ai]', so a typo or a build-script flag became the source filename
# and was overwritten by the next one -- silently, at rc 0.
#
# XF's own scan is the model: an option not in PARMTAB sets JINVOPT and the scan
# CONTINUES (ifox0d.asm:232); at the end IFO258 `INVALID ASSEMBLER OPTION ON
# EXEC CARD -- OPTION IGNORED' is printed and SEVCDE becomes X'10'
# (ifnx6b.asm:338-346, text at :930). Report, ignore, keep going, return 16.
#
# The two controls are the point: a false positive here breaks every build, and
# `-a=FILE' is the form that `-a FILE' was silently mistaken for.
printf "T        CSECT\n         END\n" > /tmp/_bo$$.s
./as370 --bogus -o /tmp/_bo$$.obj /tmp/_bo$$.s >/tmp/_bo$$.out 2>&1
rcb=$?
./as370 /tmp/_bo$$.s /tmp/_bo$$.s -o /tmp/_bo$$.obj >/tmp/_bo2$$.out 2>&1
rcb2=$?
./as370 -a=/tmp/_bo$$.lst -o /tmp/_bo$$.obj /tmp/_bo$$.s >/tmp/_bo3$$.out 2>&1
rcb3=$?
if [ $rcb != 16 ]; then
    echo "badopt: FAIL -- an unknown option must give RC 16, got $rcb"; fail=$((fail + 1))
elif ! grep -q "IFO258" /tmp/_bo$$.out; then
    echo "badopt: FAIL -- the diagnostic must name IFO258"; cat /tmp/_bo$$.out; fail=$((fail + 1))
elif [ $rcb2 != 16 ] || ! grep -q "more than one source file" /tmp/_bo2$$.out; then
    echo "badopt: FAIL -- a second source file must be reported, RC 16 (got $rcb2)"
    cat /tmp/_bo2$$.out; fail=$((fail + 1))
elif [ $rcb3 != 0 ] || [ -s /tmp/_bo3$$.out ] || [ ! -s /tmp/_bo$$.lst ]; then
    echo "badopt: FAIL -- -a=FILE must stay silent at RC 0 and write the listing (got $rcb3)"
    cat /tmp/_bo3$$.out; fail=$((fail + 1))
else
    echo "badopt: OK (unknown option and a second source file -> IFO258, RC 16; -a=FILE silent)"
fi
rm -f /tmp/_bo$$.s /tmp/_bo$$.obj /tmp/_bo$$.lst /tmp/_bo$$.out /tmp/_bo2$$.out /tmp/_bo3$$.out

# ------------------------------------------------------------------ symexp --
# cc370#373: the symbol table as data. Everything the export needs was already
# in `syms[]' -- value, length, type, section, ESDID, and is_dsect_id() for the
# DSECT flag -- and there was no way to get any of it out: emit_listing_a writes
# three column-exact SYSPRINT pages and nothing else, and `-a's `s'/`x' letters
# were parsed into a_xref and never read.
#
# ON THE PRE-CHANGE BINARY (63f372f): `as370: invalid option '--sym=...'
# - option ignored (IFOX00 IFO258)', RC 16, and no file -- so every branch below
# fails on it, which is what #104's own fix made the old binary say.
#
# The checker resolves the fixture's displacements out of the export and is the
# part that can be wrong: the answers are written into tests/symexp.s by hand.
# Its two controls are the ones that cost a reader a false symbol rather than a
# missing one -- offset 8 means TCBFSA in TCB and PARMPTR in the CSECT, and
# neither TCBLEN nor R12 is an address although both carry a section. The first
# draft of the header told a reader to scan on (sect, value) alone, which
# answers R4 for 4(,12) in every module that writes R0 EQU 0 .. R15 EQU 15.
# Here: silence, RC 0, the deck NOT moving, `-' as the destination, and a
# destination that cannot be opened being the invocation's error the way an
# unopenable source already is.
./as370 tests/symexp.s -o /tmp/_sx$$.obj --sym=/tmp/_sx$$.tsv >/tmp/_sx$$.out 2>&1
rcs=$?
./as370 tests/symexp.s -o /tmp/_sx2$$.obj >/dev/null 2>&1
./as370 tests/symexp.s -o /dev/null --sym=- 2>/dev/null | head -1 > /tmp/_sx3$$.out
./as370 tests/symexp.s -o /dev/null --sym=/nonexistent$$/x.tsv >/dev/null 2>&1
rcs2=$?
if [ $rcs != 0 ] || [ -s /tmp/_sx$$.out ]; then
    echo "symexp: FAIL -- --sym must be silent at RC 0, got $rcs"
    cat /tmp/_sx$$.out; fail=$((fail + 1))
elif ! cmp -s /tmp/_sx$$.obj /tmp/_sx2$$.obj; then
    echo "symexp: FAIL -- the deck moved with --sym; the export is output only"
    fail=$((fail + 1))
elif ! head -1 /tmp/_sx3$$.out | grep -q '^#as370-sym	1$'; then
    echo "symexp: FAIL -- --sym=- must write the export to stdout"
    cat /tmp/_sx3$$.out; fail=$((fail + 1))
elif [ $rcs2 != 16 ]; then
    echo "symexp: FAIL -- an unwritable --sym destination must give RC 16, got $rcs2"
    fail=$((fail + 1))
elif ! python3 tests/symexp_check.py /tmp/_sx$$.tsv; then
    fail=$((fail + 1))
fi
rm -f /tmp/_sx$$.obj /tmp/_sx2$$.obj /tmp/_sx$$.tsv /tmp/_sx$$.out /tmp/_sx3$$.out

# ------------------------------------------------------------------ useexp --
# cc370#393: the USING/DROP/PUSH/POP events as data. --sym exports the symbol
# ---- --stmts, one record per generated statement (cc370#411) -------------
# The export dasm370's repair contract (#385) needs and NO LISTING CAN REPLACE.
#
# RESERVE vs ALIGN is the field it exists for. In an OBJECT a `DS 0F' pad and a
# `DS CL1' reservation are both bytes no TXT card covers, and the caller
# measured two defensible object-side rules that disagree 1 % against 14 % about
# the size of that population. Two methods that cannot agree on a population's
# SIZE is what "a source fact" means once measured.
#
# AND `org' RATHER THAN `stmt'. Over 30 modules' real sources, 61,252 open-code
# cards: `stmt' locates the card in 0.8 % of them and `org' in 99.9 %. A
# continued statement occupies several cards and carries ONE statement number,
# so the two counters diverge and never converge -- IEFAB493 parts company at
# statement 2. A repair edits cards, so it needs `org' and `cards'.
#
# The expectations below are written BY HAND. An expectation generated from the
# export's own output would agree with any export at all.
# ---- IFO068: a COPY member that is not on the path (cc370#416) -------------
# as370 fell through and let the COPY card stand as an ordinary statement -- RC 0,
# nothing on either stream -- and every offset after it moved, because a COPY that
# resolves to nothing has changed the program. IFFAAA01 then reports eight
# undefined symbols and names the member NOWHERE.
#
# IFOX00 is the reference and the severity is ITS number: erms.asm:84 has the
# text, jermsgcd.asm:95 has SEV68 EQU 8, and ifnx1a.asm:1524 takes the snapshot
# and then READS THE NEXT STATEMENT -- so it abandons the COPY and carries on,
# exactly as as370 does. This changes no byte and no return code; it changes what
# the message names.
#
# Measured over the corpus: 5 modules, 25 occurrences, all BNGC* -- and the
# members named AGREE with IFOX00's own diagnostics MEMBER FOR MEMBER on all
# five. QTRKCALC does not appear on either side: its COPY sits behind
# AIF ('&SYSPARM' NE 'TEST'), and neither assembler reports what it never reached.
cpmdir=/tmp/_cpm$$
mkdir -p "$cpmdir"
# LOWERCASE, and since #425 that is no longer forced: lib_path() used to
# lowercase the member name and try nothing else, so `COPY CPYOK' opened only
# `cpyok'. Written as CPYOK this passed on macOS -- a case-insensitive
# filesystem matched it -- and failed on CI's Linux, where the resolving control
# silently became a second missing member; the fixture could not fail on the
# machine it was written on. The name as written is tried first now, so either
# spelling would do here. It stays lowercase on purpose: that keeps this an
# exercise of the RETAINED fallback, and copycase below covers the uppercase
# member, which is how a real library is stored.
printf '%-71s\n' 'OKSYM    DS    CL4                      the member that resolves' \
    > "$cpmdir/cpyok"
./as370 -I "$cpmdir" -o /tmp/_cpm$$.obj tests/copymiss.s >/tmp/_cpm$$.out 2>/tmp/_cpm$$.err
rccp=$?
cpn=$(grep -c 'IFO068' /tmp/_cpm$$.err)
if [ "$cpn" != 1 ]; then
    echo "copymiss: FAIL -- expected exactly one IFO068, got $cpn"; cat /tmp/_cpm$$.err
    fail=$((fail + 1))
elif [ $rccp != 8 ]; then
    echo "copymiss: FAIL -- SEV68 is 8, as370 returned $rccp"; fail=$((fail + 1))
elif ! grep -q 'COPY member NOSUCHM not found' /tmp/_cpm$$.err; then
    echo "copymiss: FAIL -- the message must NAME the member; that is the whole"
    echo "          point, since the consequences already name everything else"
    cat /tmp/_cpm$$.err; fail=$((fail + 1))
elif grep -q 'CPYOK' /tmp/_cpm$$.err; then
    echo "copymiss: FAIL -- the RESOLVING copy must be silent; a check that fired"
    echo "          on every COPY would pass a fixture carrying only the missing one"
    cat /tmp/_cpm$$.err; fail=$((fail + 1))
else
    echo "copymiss: OK (one IFO068 at severity 8 naming the member; the COPY that"
    echo "          resolves stays silent)"
fi
rm -rf "$cpmdir" /tmp/_cpm$$.obj /tmp/_cpm$$.out /tmp/_cpm$$.err

# ---- #425: a COPY member resolves by the name AS WRITTEN --------------------
# lib_path() lowercased the member name and never tried it as written, so
# `COPY CPYUPR' opened only `cpyupr'. An MVS member name IS uppercase: across
# the ten -I directories gate.sh passes, 2,041 files are uppercase, 0 are
# lowercase, and the single mixed name is amaclib-live/README.md. On a
# case-sensitive filesystem lib_path resolved NONE of the 2,041.
#
# THIS TEST CANNOT FAIL WHERE run.sh RUNS IT, BEFORE OR AFTER THE FIX: /tmp is
# on the case-insensitive root volume, and APFS answers open("cpyupr") with
# CPYUPR, so both spellings resolve whichever pass finds them. The pre-fix score
# the header of this file demands was therefore taken elsewhere, twice:
#
#   CI's Linux, pre-fix, gcc AND clang: copycase FAIL, rc 8, IFO068 on CPYUPR,
#   the A1A2A3A4 bytes absent.                    run 35215871686
#
#   A case-sensitive APFS image on this Mac, which is the part worth knowing:
#   THE CLASS IS LOCALLY REPRODUCIBLE AFTER ALL. `hdiutil create -fs
#   'Case-sensitive APFS'`, copy the macro libraries and MVSBLD onto it, and
#   as370 1bab9a3c assembles 1,131 of 5,528 modules clean against 4,639 here.
#   The fix takes it to 4,639 -- 3,508 recovered, 0 regressed -- and the 5,528
#   decks then come out BYTE-IDENTICAL to the ones this host produces.
#
# So do not write "only CI can see this". CI is the cheap instrument; a
# case-sensitive image is the one that can measure the tree.
#
# ASSERT THE RESOLUTION, NEVER THE ABSENCE OF A DIAGNOSTIC. A check for "no
# IFO068" passes on this host BECAUSE THE LOOKUP SUCCEEDED and on Linux because
# the fix worked -- two different reasons, indistinguishable from the log. The
# member's own BYTES in the deck go red on both hosts for the same reason.
#
# CPYUPR is the target case: uppercase on disk, which is how every real library
# is stored. cpylow is the CONTROL in the other direction -- lowercase on disk,
# named in uppercase by the source, so it can only resolve through the retained
# lowercase pass. It guards the fallback ON LINUX ONLY; here the as-written pass
# already matches it case-insensitively, so this host cannot witness the
# fallback at all and no fixture can make it.
ccdir=/tmp/_cc425$$
mkdir -p "$ccdir"
printf '%-71s\n' "         DC    X'A1A2A3A4'            the UPPERCASE member" \
    > "$ccdir/CPYUPR"
printf '%-71s\n' "         DC    X'B1B2B3B4'            the lowercase member" \
    > "$ccdir/cpylow"
./as370 -I "$ccdir" -o /tmp/_cc425$$.obj tests/copycase.s >/tmp/_cc425$$.out 2>/tmp/_cc425$$.err
rccc=$?
cchex=$(od -An -tx1 /tmp/_cc425$$.obj 2>/dev/null | tr -d ' \n')
if [ $rccc != 0 ]; then
    echo "copycase: FAIL -- both members resolve, so the assembly is clean; rc $rccc"
    cat /tmp/_cc425$$.err; fail=$((fail + 1))
elif grep -q 'IFO068' /tmp/_cc425$$.err; then
    echo "copycase: FAIL -- neither COPY is missing; IFO068 means a member did"
    echo "          not resolve"; cat /tmp/_cc425$$.err; fail=$((fail + 1))
elif ! printf '%s' "$cchex" | grep -q 'a1a2a3a4'; then
    echo "copycase: FAIL -- the UPPERCASE member CPYUPR did not reach the deck."
    echo "          This is the case that fails on a case-sensitive filesystem,"
    echo "          and it is the bytes that say so -- an absent diagnostic would"
    echo "          not have."; fail=$((fail + 1))
elif ! printf '%s' "$cchex" | grep -q 'b1b2b3b4'; then
    echo "copycase: FAIL -- the lowercase member cpylow did not reach the deck;"
    echo "          the lowercase fallback was dropped rather than kept beside"
    echo "          the as-written attempt"; fail=$((fail + 1))
else
    echo "copycase: OK (a member resolves by the name AS WRITTEN, and the"
    echo "          lowercase fallback is still there beside it)"
fi
rm -rf "$ccdir" /tmp/_cc425$$.obj /tmp/_cc425$$.out /tmp/_cc425$$.err

# ---- IFO007: subscripted use of an undimensioned variable (cc370#421) ------
# IFOX00 raises IFO007 at severity 8 and generates NO OBJECT CODE for the
# statement; as370 substituted nothing and assembled the result, so IEAVEXS's
# `LA 0,&CODE(,0)' became `LA 0,0(0,0)' and the section was 432 against 428.
#
# THE TWO CASES THAT MUST NOT DRAW IFO007 ARE THE CHECK. &A(1) against `LCLA
# &A(10)' is a correct subscripted use and stays silent; &Z(1) is the UNDECLARED
# case, cc370#97's, which is IFO006 and generates nothing as well -- so the
# IFO007 statement lands at X'08'. This check keys on a POSITIVE DECLARATION OF
# THE WRONG SHAPE and fires in 2 modules of 5,528, which are exactly the two
# IFOX00 flags IFO007.
./as370 tests/ifo007.s -a -o /tmp/_i7$$.obj > /tmp/_i7$$.lst 2>/tmp/_i7$$.err
rci7=$?
i7n=$(grep -c 'IFO007' /tmp/_i7$$.err)
i7f=$(grep -c 'Statement Flagged' /tmp/_i7$$.err)
if [ "$i7n" != 1 ]; then
    echo "ifo007: FAIL -- expected exactly one IFO007, got $i7n"; cat /tmp/_i7$$.err; fail=$((fail + 1))
elif [ $rci7 != 8 ]; then
    echo "ifo007: FAIL -- IFOX00's severity is 8, as370 returned $rci7"; fail=$((fail + 1))
elif ! grep -q 'Usage of &C is inconsistent' /tmp/_i7$$.err; then
    echo "ifo007: FAIL -- the message must name the symbol, and in full"; cat /tmp/_i7$$.err
    fail=$((fail + 1))
elif grep 'IFO007' /tmp/_i7$$.err | grep -qE '&A|&Z' || grep -q '&A is an undefined' /tmp/_i7$$.err \
     || [ "$(grep -c '&Z is an undefined variable symbol' /tmp/_i7$$.err)" != 2 ]; then
    echo "ifo007: FAIL -- &A(1) is a correct subscripted use and stays silent;"
    echo "        &Z(1) is the UNDECLARED case and draws IFO006 -- at the definition"
    echo "        and at the expansion (#659) -- never IFO007"; cat /tmp/_i7$$.err
    fail=$((fail + 1))
# THE HALF THAT MOVES BYTES: the flagged statement generates nothing, so the
# location counter does not advance. Without it the diagnostic is cosmetic and
# IEAVEXS stays four bytes long.
# Only GENERATED lines (a `+' after the number) count: the macro definition is
# listed too since #150, and its model cards carry the same text.
elif ! awk '/[0-9]\+ +LA +(2,&A|2,5)/ {seen=1} /[0-9]\+ +LA    0,/ && seen {print; exit}' /tmp/_i7$$.lst \
        | grep -qE '^000008 +[0-9]+\+ +LA    0,$'; then
    echo "ifo007: FAIL -- the flagged statement must emit nothing and leave the"
    echo "        counter where it was"; grep -E '^0000' /tmp/_i7$$.lst; fail=$((fail + 1))
elif ! grep -qE '^000008 07FE' /tmp/_i7$$.lst; then
    echo "ifo007: FAIL -- the statement after it must sit at 000008 (both flagged statements emit nothing)"
    grep -E '^0000' /tmp/_i7$$.lst; fail=$((fail + 1))
else
    echo "ifo007: OK (one IFO007 at severity 8, naming the symbol; a dimensioned"
    echo "        subscript silent, an undeclared one IFO006 and not IFO007; both"
    echo "        flagged statements emit nothing and the counter does not advance)"
fi
rm -f /tmp/_i7$$.obj /tmp/_i7$$.lst /tmp/_i7$$.err

./as370 tests/stmtexp.s --stmts=/tmp/_st$$.tsv -o /tmp/_st$$.obj >/tmp/_st$$.out 2>&1
rcs=$?
./as370 tests/stmtexp.s -o /tmp/_st2$$.obj >/dev/null 2>&1
# Keyed on the statement TEXT and on the COLUMN NAME, never on a number. Both
# were learned the hard way in one session: expectations keyed on listing
# statement numbers silently re-pointed when a comment in the fixture was
# shortened, and expectations keyed on column positions broke the moment two
# columns were inserted. A name survives both.
stf() { awk -F"\t" -v pat="$1" -v want="$2" '
    /^sect\t/ { for (i = 1; i <= NF; i++) if ($i == want) c = i; next }
    /^#/ { next }
    c && index($(NF), pat) == 1 { print $c; exit }' /tmp/_st$$.tsv; }
if [ $rcs != 0 ] || [ -s /tmp/_st$$.out ]; then
    echo "stmtexp: FAIL -- --stmts must be silent at RC 0, got $rcs"; cat /tmp/_st$$.out; fail=$((fail + 1))
elif ! cmp -s /tmp/_st$$.obj /tmp/_st2$$.obj; then
    echo "stmtexp: FAIL -- the deck moved with --stmts; the export is output only"; fail=$((fail + 1))
elif [ "$(stf "B        DS    0F" reserves)" != 0 ] || [ "$(stf "A        DS    CL1" reserves)" != 1 ]; then
    echo "stmtexp: FAIL -- DS 0F must be reserves=0 and DS CL1 reserves=1"
    fail=$((fail + 1))
elif [ "$(stf "FIRST " mcall_stmt)" = "$(stf "SECOND " mcall_stmt)" ]; then
    echo "stmtexp: FAIL -- two calls of one macro must have DIFFERENT mcall_stmt"; fail=$((fail + 1))
elif [ "$(stf "FIRST " mcall_name)" != PADPAIR ] || [ "$(stf "SECOND " mcall_name)" != PADPAIR ]; then
    echo "stmtexp: FAIL -- a generated card must name the macro that produced it"; fail=$((fail + 1))
elif [ "$(stf "FIRST " org)" = "$(stf "SECOND " org)" ]; then
    echo "stmtexp: FAIL -- two calls must sit at DIFFERENT org lines"; fail=$((fail + 1))
elif [ "$(stf "FIRST " org)" = "$(stf "FIRST " stmt)" ]; then
    echo "stmtexp: FAIL -- org and stmt agree everywhere, so this fixture cannot"
    echo "         tell them apart and proves nothing about either"
    fail=$((fail + 1))
# THE THREE BELOW ARE THE #385 TRANSLATOR'S READING OF THIS EXPORT, and each was
# measured over the 5,528-module corpus before being written down. Only the ORG
# one scores against the pre-change binary; the other two pin behaviour that was
# already right and DOCUMENTED WRONG, which is the defect they close.
#
# ORG moves the counter and never occupies what it moves over. `ORG ,' here has
# len 7 and used to report reserves=1, so it claimed seven bytes it does not own
# -- 602,740 bytes over 2,295 of the 5,528 modules. A repair told the ORG card
# occupies them edits the ORG.
elif [ "$(stf "         ORG   ," reserves)" != 0 ] || [ "$(stf "         ORG   TBL" reserves)" != 0 ]; then
    echo "stmtexp: FAIL -- ORG moves the counter and must be reserves=0"; fail=$((fail + 1))
# len is the ADVANCE, not the bytes emitted: BR 14 at the odd offset 15 forces an
# alignment byte, so 3. And it is NEGATIVE where the counter moves back: 59,443
# records in 3,758 modules. A consumer reading len as a byte count gets both wrong.
elif [ "$(stf "         BR    14" len)" != 3 ]; then
    echo "stmtexp: FAIL -- len is the counter ADVANCE: BR at an odd offset is 3, not 2"
    fail=$((fail + 1))
elif [ "$(stf "         ORG   TBL" len)" -ge 0 ]; then
    echo "stmtexp: FAIL -- an ORG backwards must carry a NEGATIVE len"; fail=$((fail + 1))
# loc is not a key: after the ORG, OVER sits where TBL sits. If these two ever
# stop colliding the fixture has stopped testing the ambiguity it exists for.
elif [ "$(stf "OVER     DC" loc)" != "$(stf "TBL      DC" loc)" ]; then
    echo "stmtexp: FAIL -- the ORG must make two statements claim ONE offset"; fail=$((fail + 1))
# AND WHICH CLAIMANT THE DECK HOLDS, which the line above does not ask. It would
# pass just as happily if the deck held TBL's 00 at that offset, and the half
# #385 rests on is that the LAST claimant in listing order is the one there.
elif [ "$(python3 -c "
import sys
d = open('/tmp/_st$$.obj','rb').read(); img = bytearray(64)
for o in range(0, len(d)-79, 80):
    c = d[o:o+80]
    if c[:4] == bytes((0x02,0xE3,0xE7,0xE3)):
        a = int.from_bytes(c[5:8],'big'); n = int.from_bytes(c[10:12],'big')
        img[a:a+n] = c[16:16+n]
print('%02X' % img[20])")" != FF ]; then
    echo "stmtexp: FAIL -- the deck must hold the LAST claimant's byte at 000014"
    echo "         (OVER's FF, not TBL's 00) -- that is what makes the collision"
    echo "         a fact about the object and not only about the export"
    fail=$((fail + 1))
# mdepth 2: mcall_name is the INNERMOST macro, whose call card is inside OUTER's
# body, while org still names the outermost open-code call -- the only card of the
# three a caller can edit. 20.3 % of generated records over the corpus are here.
elif [ "$(stf "DEEP " mdepth)" != 2 ] || [ "$(stf "DEEP " mcall_name)" != INNER ]; then
    echo "stmtexp: FAIL -- at depth 2 mcall_name must be the INNERMOST macro"; fail=$((fail + 1))
elif [ "$(stf "DEEP " org)" = "$(stf "DEEP " mcall_stmt)" ]; then
    echo "stmtexp: FAIL -- at depth 2 org is the OUTERMOST call and mcall_stmt the"
    echo "         inner one; equal here means the fixture cannot tell them apart"
    fail=$((fail + 1))
else
    echo "stmtexp: OK (reserves separates DS 0F from DS CL1 and excludes ORG; two calls"
    echo "         of one macro are distinguished; org is the call site and differs from"
    echo "         stmt; len is the counter advance and goes negative; two statements"
    echo "         claim one offset; depth 2 separates org from mcall_stmt)"
fi
rm -f /tmp/_st$$.tsv /tmp/_st$$.obj /tmp/_st2$$.obj /tmp/_st$$.out

# THE TWO-SECTION CASE, and it is separate because stmtexp.s cannot be it: every
# record there is sect=1 secorg=0, so subtracting secorg is a no-op and an export
# reader that ignores the field entirely passes -- while sect/secorg are exactly
# what 221c875 added. SECTA is opened, LEFT and RESUMED, so the counter continues
# where SECTA left off while SECTB carries its own origin.
#
# THE DECK IS THE ORACLE HERE, not arithmetic on the export: the checker reads
# the ESD origins and the TXT cards and requires every column to agree with them.
# An export checked against itself agrees with any export at all.
./as370 tests/stmtsect.s --stmts=/tmp/_sc$$.tsv -o /tmp/_sc$$.obj >/tmp/_sc$$.out 2>&1
rcc=$?
if [ $rcc != 0 ] || [ -s /tmp/_sc$$.out ]; then
    echo "stmtsect: FAIL -- must be silent at RC 0, got $rcc"; cat /tmp/_sc$$.out
    fail=$((fail + 1))
elif ! python3 -c "
import sys
d = open('/tmp/_sc$$.obj','rb').read()
esd, txt = {}, {}
for o in range(0, len(d)-79, 80):
    c = d[o:o+80]
    if c[:4] == bytes((0x02,0xC5,0xE2,0xC4)):
        first = int.from_bytes(c[14:16],'big'); n = int.from_bytes(c[10:12],'big')
        for k in range(n // 16):
            e = c[16+k*16:32+k*16]
            esd[e[:8].decode('cp037').strip()] = (int.from_bytes(e[9:12],'big'),
                                                  int.from_bytes(e[13:16],'big'),
                                                  first + k)
    if c[:4] == bytes((0x02,0xE3,0xE7,0xE3)):
        a = int.from_bytes(c[5:8],'big'); n = int.from_bytes(c[10:12],'big')
        txt.setdefault(int.from_bytes(c[14:16],'big'), []).append((a, c[16:16+n].hex().upper()))
rows, hdr = [], None
for line in open('/tmp/_sc$$.tsv'):
    if line.startswith('#'): continue
    f = line.rstrip('\\n').split('\\t')
    if hdr is None: hdr = {n: i for i, n in enumerate(f)}; continue
    rows.append(f)
bad = []
# every record's secorg must be its section's ESD origin, and the deck must file
# that section's text under that section's ESD id at loc (module-absolute).
for r in rows:
    nm = r[hdr['sectname']]
    if nm not in esd: bad.append('section %s is in no ESD' % nm); continue
    org, ln, eid = esd[nm]
    if int(r[hdr['secorg']]) != org:
        bad.append('%s secorg %s but ESD says %d' % (nm, r[hdr['secorg']], org))
    if int(r[hdr['loc']]) - org < 0 or int(r[hdr['loc']]) - org > ln:
        bad.append('%s loc %s - secorg %d is outside its %d-byte section'
                   % (nm, r[hdr['loc']], org, ln))
# the resumed section must come back to its OWN sect id and origin, with the
# counter continuing -- not restarting and not following the section it left.
ids = [r[hdr['sect']] for r in rows]
if ids.count(ids[0]) < 2 or ids[0] == ids[-1] and len(set(ids)) < 2:
    bad.append('no section is opened, left and resumed: %s' % ids)
a = [r for r in rows if r[hdr['sectname']] == 'SECTA' and int(r[hdr['len']]) > 0]
b = [r for r in rows if r[hdr['sectname']] == 'SECTB' and int(r[hdr['len']]) > 0]
if len(a) != 2 or len(b) != 1: bad.append('expected two SECTA bodies and one SECTB')
elif int(a[1][hdr['loc']]) != int(a[0][hdr['loc']]) + int(a[0][hdr['len']]):
    bad.append('SECTA resumed at %s, not where it left off' % a[1][hdr['loc']])
elif int(b[0][hdr['loc']]) - esd['SECTB'][0] != 0:
    bad.append('SECTB body is not at its own offset 0')
# and the deck agrees: SECTB's text is filed under SECTB's id at SECTB's origin
for nm, want in (('SECTA', ['AABB','EE']), ('SECTB', ['CCDD'])):
    got = [h for _, h in sorted(txt.get(esd[nm][2], []))]
    if got != want: bad.append('%s TXT %s, expected %s' % (nm, got, want))
if bad:
    for m in bad: print('  ' + m)
    sys.exit(1)
" ; then
    echo "stmtsect: FAIL -- see above; a column disagreed with the deck"; fail=$((fail + 1))
else
    echo "stmtsect: OK (two sections and a resumed one: secorg is each section's own"
    echo "          ESD origin, loc - secorg its offset in it, and the deck files each"
    echo "          section's TXT under its own ESD id at that origin)"
fi
rm -f /tmp/_sc$$.tsv /tmp/_sc$$.obj /tmp/_sc$$.out

# TABLE; usings[] is live STATE and holds nothing by the end of an assembly, so
# the events have to be collected as they happen and there was no way to see
# them at all. The listing cannot answer it either -- measured: a USING shows
# its resolved base in ADDR2 and no location counter, and DROP, PUSH USING and
# POP USING have no address column whatsoever.
#
# ON THE PRE-CHANGE BINARY (51034a4): `as370: invalid option '--usings=...'
# - option ignored (IFOX00 IFO258)', RC 16, and no file. So every branch here
# fails on it, and the hints block in dasm370 says why that is worth stating
# rather than claiming the fixture proves something: an additive option cannot
# score against a binary that rejects it.
#
# The checker's answers are written into tests/useexp_check.py BY HAND. An
# expectation generated from the export's own output would agree with any
# export at all.
./as370 tests/useexp.s -o /tmp/_ue$$.obj --usings=/tmp/_ue$$.tsv >/tmp/_ue$$.out 2>&1
rcu=$?
./as370 tests/useexp.s -o /tmp/_ue2$$.obj >/dev/null 2>&1
./as370 tests/useexp.s -o /dev/null --usings=- 2>/dev/null | head -1 > /tmp/_ue3$$.out
./as370 tests/useexp.s -o /dev/null --usings=/nonexistent$$/x.tsv >/dev/null 2>&1
rcu2=$?
# `DROP 6' names a register that was never based, and since cc370#693 that is
# IFO195 at severity 12, as in IFOX00 (tests/usingreg.s case 7, JOB00319): the
# one message the run may print. The noop record is still written.
if [ $rcu != 12 ] || [ "$(grep -c . /tmp/_ue$$.out)" != 3 ] || ! grep -q 'IFO195) - 6 in line 35' /tmp/_ue$$.out; then
    echo "useexp: FAIL -- --usings must print only DROP 6's IFO195, RC 12, got $rcu"
    cat /tmp/_ue$$.out; fail=$((fail + 1))
elif ! cmp -s /tmp/_ue$$.obj /tmp/_ue2$$.obj; then
    echo "useexp: FAIL -- the deck moved with --usings; the export is output only"
    fail=$((fail + 1))
elif ! head -1 /tmp/_ue3$$.out | grep -q '^#as370-usings	1$'; then
    echo "useexp: FAIL -- --usings=- must write the export to stdout"
    cat /tmp/_ue3$$.out; fail=$((fail + 1))
elif [ $rcu2 != 16 ]; then
    echo "useexp: FAIL -- an unwritable --usings destination must give RC 16, got $rcu2"
    fail=$((fail + 1))
elif ! python3 tests/useexp_check.py /tmp/_ue$$.tsv; then
    fail=$((fail + 1))
fi
rm -f /tmp/_ue$$.obj /tmp/_ue2$$.obj /tmp/_ue$$.tsv /tmp/_ue$$.out /tmp/_ue3$$.out

# ------------------------------------------------------------------ opcinv --
# cc370#374: the opcode table has to invert, because #112's disassembler reads
# the same table as370 encodes from and a second copy would drift in silence.
#
# tests/opcinv.c is compiled here rather than run through as370, and that is
# the point: it is the SECOND file to #include opc_table.h, so the header
# staying self-contained is tested by this line existing. as370 only ever
# encodes -- op_find() keys on the mnemonic -- so nothing in the assembler
# would notice if it stopped.
#
# The scores against the pre-#374 shape of the table are in opcinv.c's own
# comment: 52 failures with every entry PRIMARY, 17 with the duplicate BCT.
if cc -O2 -Wall -Wextra -Werror -Iinclude -o /tmp/_oi$$ tests/opcinv.c 2>/tmp/_oi$$.err
then
    if /tmp/_oi$$ > /tmp/_oi$$.out 2>&1
    then echo "opcinv: OK$(sed -n 's/^opcinv: OK//p' /tmp/_oi$$.out)"
    else echo "opcinv: FAIL"; cat /tmp/_oi$$.out; fail=$((fail + 1))
    fi
else
    echo "opcinv: FAIL -- opc_table.h is not includable on its own"
    cat /tmp/_oi$$.err; fail=$((fail + 1))
fi
rm -f /tmp/_oi$$ /tmp/_oi$$.out /tmp/_oi$$.err

# ------------------------------------------------------------------ endesd --
# cc370: the END card's ESDID comes from the FIRST sub-operand.  as370 handed
# sym_find the whole operand, so `END name,(C'PLS1911',0701,78177)' resolved
# nothing and the card went out as address 0 / ESDID 0.  IEWL answers IEW0102
# and ENDS THE INPUT MODULE there -- three INCLUDEs became three load modules
# on MVSTK5-BLD.  1,834 of MVSBLD's 5,528 modules write this form.
#
# The suite's own ref-deck comparison CANNOT see this: it stops before the END
# card, whose IDR is legitimately IFOX-specific.  So this block reads the two
# fields directly.
#
# THE ENTRY POINT IS IN THE SECOND SECTION ON PURPOSE: it separates "resolve
# the symbol" from "write a constant 0001", which the target case alone does
# not.
#
# This comment first claimed the fixture was the ONLY instrument that could
# separate them, on a measurement that in every one of the 5,528 MVSBLD modules
# writing this form, the entry symbol IS the first CSECT's name.  That
# measurement is right and the conclusion drawn from it was wrong: the ESDID is
# not the symbol.  A source with statements before its first CSECT puts an
# unnamed private-code section on ESD 1 and pushes the named one to 2, so TEN
# corpus modules resolve to 0002 -- AHLMCER, AHLREADR, AMDPRLPA, IDA019ST,
# IDA019SU, IRBMFEVT, IRBMFLCV, IRBMFLMV, IRBMFLPV, ISTCSCMR.  All ten agree
# with IFOX00 and all ten read 0000 before the fix, so the tree-wide gate would
# have caught a constant-0001 repair after all.
#
# The fixture is the FASTEST instrument that separates them, not the only one.
# Keep both arms: the wrong version of this sentence argues for dropping a
# tree-wide run that does discriminate.
#
# Pre-fix scores (as370 from main, 3bc0812):
#   endesd   000000/0000   wanted 000008/0002   <- fails
#   endesd1  000008/0002                        <- control, already right
#   endesd0  404040/4040                        <- control, blank stays blank
# IFOX00 on MVSTK5-REF writes the same ESDID for both operand forms, including
# the two-field second operand it rejects with IFO254 and still stamps.
endfail=0
for t in endesd endesd1 endesd0; do
    case $t in
        endesd|endesd1) wantaddr=000008; wantesd=0002 ;;
        endesd0)        wantaddr=404040; wantesd=4040 ;;
    esac
    rm -f /tmp/_end$$.obj
    if ! ./as370 -o /tmp/_end$$.obj tests/$t.s >/dev/null 2>&1; then
        echo "$t: FAIL -- as370 did not assemble it"; endfail=1; continue
    fi
    got=$(od -An -v -tx1 /tmp/_end$$.obj | tr -d ' \n' | \
          awk '{ for (i = 1; i <= length($0); i += 160) {
                     c = substr($0, i, 160)
                     if (substr(c, 1, 2) == "02" && substr(c, 3, 6) == "c5d5c4")
                         printf "%s/%s", substr(c, 11, 6), substr(c, 29, 4) } }')
    if [ "$got" = "$wantaddr/$wantesd" ]; then
        echo "$t: OK (END card $got)"
    else
        echo "$t: FAIL -- END card $got, wanted $wantaddr/$wantesd"; endfail=1
    fi
done
[ $endfail = 0 ] || fail=$((fail + 1))
rm -f /tmp/_end$$.obj

# --- issue #483: a UTF-8 source is read one byte per CHARACTER --------------
# brexx370 vtocchek.asm: `DC C'  = ¬=< <=> >='' with a sequence field. Read byte
# by byte, `¬' (C2 AC) became X'62' X'5F' -- the operator table one byte long --
# and the extra byte pushed the `G' of `014G' into column 72, so the comment card
# under it was eaten as a continuation (IFO026).
#   pre-fix binary: rc 4, 18 text bytes (62 5F, 62 4A), IFO026; wide: rc 0.
# Controls, each able to fail in a direction the target cannot:
#   latin1  the same source in Latin-1 (single X'AC') must assemble identically
#           -- libc370/brexx370 macros and 2,089 MVSBLD modules are Latin-1, so a
#           fix that decoded everything as UTF-8 would break them;
#   rawsub  a Latin-1 file with a raw X'1A' in a constant stays rc 0 (two MVSBLD
#           modules have one): only a DECODED character with no image is an error;
#   lib     a UTF-8 COPY member is decoded as well (the second reader);
#   wide    U+2013 on a comment card is severity 4 and eats nothing; in a
#           constant it is 8 (the libc370 jesiropn.s shape, `SETC '––...'').
u8=/tmp/_u8.$$; mkdir -p "$u8"
python3 - "$u8" <<'EOF'
import sys
d = sys.argv[1]
def card(s, seq=''): return (s.ljust(72) + seq.ljust(8)).rstrip()
body = [card("U8       CSECT"),
        "OPERS2   DC    C'  = ¬=< <=> >='".ljust(67) + "014G 10410000",
        card("* A COMMENT CARD THAT MUST NOT BE EATEN"),
        card("L2       DC    C'¢|'"),
        card("         COPY  U8COPY"),
        card("         END")]
open(d + "/utf8.s", "w", encoding="utf-8").write("﻿" + "\n".join(body) + "\n")
open(d + "/latin1.s", "w", encoding="latin-1").write("\n".join(body) + "\n")
open(d + "/U8COPY.copy", "w", encoding="utf-8").write(card("L3       DC    C'¬'") + "\n")
open(d + "/rawsub.s", "wb").write(b"R        CSECT\n         DC    C'\xac\x1a'\n         END\n")
open(d + "/widec.s", "w", encoding="utf-8").write(
    card("W        CSECT") + "\n" + card("* EN DASH – IN A COMMENT") + "\n" +
    card("         DC    C'A'") + "\n" + card("         END") + "\n")
open(d + "/wided.s", "w", encoding="utf-8").write(
    card("W        CSECT") + "\n" + card("         DC    C'––X'") + "\n" + card("         END") + "\n")
EOF
u8txt() { python3 -c "
import sys; d=open(sys.argv[1],'rb').read(); t=b''
for i in range(0,len(d),80):
    c=d[i:i+80]
    if c[1:4]==bytes([0xE3,0xE7,0xE3]): t+=c[16:16+int.from_bytes(c[10:12],'big')]
print(t.hex())" "$1"; }
./as370 "$u8/utf8.s"   -I "$u8" -o "$u8/utf8.obj"   >"$u8/utf8.out"   2>&1; rcU=$?
./as370 "$u8/latin1.s" -I "$u8" -o "$u8/latin1.obj" >"$u8/latin1.out" 2>&1; rcL=$?
./as370 "$u8/rawsub.s" -o "$u8/rawsub.obj" >"$u8/rawsub.out" 2>&1; rcR=$?
./as370 "$u8/widec.s"  -o "$u8/widec.obj"  >"$u8/widec.out"  2>&1; rcC=$?
./as370 "$u8/wided.s"  -o "$u8/wided.obj"  >"$u8/wided.out"  2>&1; rcD=$?
want=40407e405f7e4c404c7e6e406e7e4a4f5f
if [ $rcU != 0 ] || [ "$(u8txt "$u8/utf8.obj")" != "$want" ]; then
    echo "utf8src: FAIL -- rc $rcU, text $(u8txt "$u8/utf8.obj"), wanted rc 0 and $want"; cat "$u8/utf8.out"; fail=$((fail + 1))
elif [ $rcL != 0 ] || [ "$(u8txt "$u8/latin1.obj")" != "$want" ]; then
    echo "utf8src: FAIL -- the Latin-1 control changed: rc $rcL, text $(u8txt "$u8/latin1.obj")"; cat "$u8/latin1.out"; fail=$((fail + 1))
elif [ $rcR != 0 ] || [ "$(u8txt "$u8/rawsub.obj")" != 5f3f ]; then
    echo "utf8src: FAIL -- a raw X'1A' in a Latin-1 file: rc $rcR, text $(u8txt "$u8/rawsub.obj"), wanted rc 0 and 5f3f"; fail=$((fail + 1))
elif [ $rcC != 4 ] || ! grep -q 'U+2013' "$u8/widec.out" || [ "$(u8txt "$u8/widec.obj")" != c1 ]; then
    echo "utf8src: FAIL -- U+2013 on a comment card: rc $rcC (want 4), text $(u8txt "$u8/widec.obj") (want c1)"; cat "$u8/widec.out"; fail=$((fail + 1))
elif [ $rcD != 8 ] || [ "$(u8txt "$u8/wided.obj")" != 3f3fe7 ]; then
    echo "utf8src: FAIL -- U+2013 in a constant: rc $rcD (want 8), text $(u8txt "$u8/wided.obj") (want 3f3fe7)"; cat "$u8/wided.out"; fail=$((fail + 1))
else
    echo "utf8src: OK (UTF-8 decoded per character, columns kept; Latin-1 unchanged; no-image character 4 on a card, 8 in a constant)"
fi
rm -rf "$u8"

# --- issue #662: L' in conditional assembly, IFO120 / IFO080 -----------------
# IFOX00 (tests/listref/ifox-listing-lenattr.txt) flags two macro calls whose
# AIF asks L' and gets the default 1: `QL EQ4,1' (EQ4 EQU 4, a defaulted
# length) with IFO120 at statement 55, `QL NODEF,1' (undefined) with IFO080 at
# 57 -- severity 4 both, two statements flagged, the branches unchanged.
./as370 tests/lenattr.s -o /dev/null >/tmp/_la$$.out 2>&1
rcl=$?
if [ $rcl != 4 ] || ! grep -q 'IFO120) in line 52 (statement 55)' /tmp/_la$$.out \
   || ! grep -q 'NODEF (IFOX00 IFO080) in line 53 (statement 57)' /tmp/_la$$.out \
   || ! grep -q '2 Statements Flagged' /tmp/_la$$.out; then
    echo "lattrdiag: FAIL -- want rc 4, IFO120 at 55 and IFO080 at 57 (got rc $rcl)"; cat /tmp/_la$$.out; fail=1
else echo "lattrdiag: OK (IFO120 on QL EQ4,1 and IFO080 on QL NODEF,1, rc 4, as IFOX00)"; fi
rm -f /tmp/_la$$.out

# --- issue #140: a binary literal is sized and valued like its DC ----------
# The pool holds, in its byte-or-halfword groups, exactly the bytes of the four
# DCs (0B, 0005, 01FF, FF) -- as370 had four bytes of zero per literal.
./as370 tests/binlit.s -a -o /tmp/_bl$$.obj > /tmp/_bl$$.lst 2>&1
blp=$(awk '/[0-9]+ {16}=B/ {print $2}' /tmp/_bl$$.lst | sort | tr '\n' ' ')
bld=$(awk '/ DC +B/ {print $2}' /tmp/_bl$$.lst | sort | tr '\n' ' ')
if [ -n "$bld" ] && [ "$blp" = "$bld" ] && [ "$bld" = "0005 01FF 0B FF " ]; then echo "binlit: OK (=B literals == their DCs: $bld)"
else echo "binlit: FAIL -- pool '$blp', DCs '$bld'"; fail=1; fi
rm -f /tmp/_bl$$.obj /tmp/_bl$$.lst

# --- issue #333: T' of a macro parameter follows what was written ----------
# An argument written as a SET variable -- local or global, SETA or SETC --
# gives U; a literal or the caller's own parameter keeps its value's N
# (measured on MVSTK5-REF, the issue's table). Every argument is 6.
./as370 tests/tattr_setarg.s -o /tmp/_ts$$.obj >/dev/null 2>&1
tsa=$(python3 -c "
d=open('/tmp/_ts$$.obj','rb').read()
print(b''.join(d[i+16:i+16+int.from_bytes(d[i+10:i+12],'big')] for i in range(0,len(d),80) if d[i+1:i+4]==b'\\xe3\\xe7\\xe3').decode('cp037'))")
if [ "$tsa" = "UNNUUU" ]; then echo "tattr_setarg: OK (U N N U U U, as IFOX00)"
else echo "tattr_setarg: FAIL -- got '$tsa', IFOX00 has UNNUUU"; fail=1; fi
rm -f /tmp/_ts$$.obj

# --- issue #199: DC 0V(name) enters no ER -----------------------------------
# HMASMTMD's three `DC 0V(...)' names are absent from IFOX00's ESD; as370 had
# them as three extra ER entries, one ESD card more. ONE is the control.
./as370 tests/zerovcon.s -o /tmp/_zv$$.obj >/dev/null 2>&1
zv=$(python3 - /tmp/_zv$$.obj <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
names = []
for i in range(0, len(d), 80):
    c = d[i:i+80]
    if c[1:4] != b'\xc5\xe2\xc4': continue
    n = int.from_bytes(c[10:12], 'big')
    for k in range(n // 16):
        e = c[16 + 16*k:32 + 16*k]
        if e[8] == 2: names.append(e[:8].decode('cp037').rstrip())
print(' '.join(names))
PY
)
if [ "$zv" = "ONE" ]; then echo "zerovcon: OK (no ER for DC 0V(ZERO), one for DC V(ONE))"
else echo "zerovcon: FAIL -- ER entries: '$zv', want 'ONE'"; fail=1; fi
rm -f /tmp/_zv$$.obj

# --- issue #645: an EQU value in ADDR2 -- eight digits, up to three leading
# zeros blanked (IFNX5P PRL300). sdtlen5's C'ABCD' is the measured case; the
# six- and seven-digit widths are the source's rule, which no reference holds.
ew=/tmp/_eqw.$$
printf 'T        CSECT\nA        EQU   5\nB        EQU   X%s\nC        EQU   X%s\nD        EQU   -1\n         END\n' \
    "'123456'" "'1234567'" > $ew.s
./as370 $ew.s -a=$ew.lst -o /dev/null >/dev/null 2>&1
got=$(grep ' EQU ' $ew.lst | cut -c1-33 | tr ' ' '.')
want=$(printf '%s\n' '............................00005' '...........................123456' '..........................1234567' '.........................FFFFFFFF')
if [ "$got" = "$want" ]; then echo "equwidth: OK (ADDR2 of an EQU five to eight digits, as PRL300)"
else echo "equwidth: MISMATCH"; printf '%s\n' "$got"; fail=1; fi
rm -f $ew.s $ew.lst

# --- issue #776: IFO203, a fixed-point or Y constant that does not fit -------
# tests/ifo203.s is an ORACLE INPUT (MVSTK5-REF JOB00343, snapshots
# -20261004-1610 either side); tests/listref/ifox-listing-ifo203.txt is IFOX00's
# listing, and the statement numbers below are read from its diagnostics page,
# so fixture and listing move together or not at all.  F, H, FLn/HLn and Y take
# the signed range of the field, A is never flagged, one message per nominal
# value and one per duplicated operand; severity 4, bytes = the low-order bytes.
# Statement 44, FE9'3', is flagged because the exponent modifier makes it 3E9
# (#782); statements 49-52 are IFO201/IFO239 since #783, which makes the run
# rc 8, as IFOX00's was.  Every diagnostic is compared, not only IFO203.
# Before #776 as370 was silent, rc 0.
./as370 tests/ifo203.s -a -o /tmp/_i203$$.obj >/tmp/_i203$$.lst 2>&1; i203rc=$?
want=$(grep -E '^ +[0-9]+  IFO[0-9]+' tests/listref/ifox-listing-ifo203.txt | awk '{print $1":"$2}' | sort | tr '\n' ' ')
got=$(grep -oE '\(IFOX00 IFO[0-9]+\) in line [0-9]+' /tmp/_i203$$.lst | awk '{print $5":"$2}' | tr -d ')' | sort | tr '\n' ' ')
bytes=$(python3 - tests/listref/ifox-listing-ifo203.txt /tmp/_i203$$.lst <<'PY203'
import re, sys
def objs(path):
    d = {}
    for l in open(path, errors="replace"):
        m = re.match(r"^([0-9A-F]{6}) ([0-9A-F ]{14}) .{14} *(\d+) ", l)
        if m: d[int(m.group(3))] = (m.group(1), m.group(2).strip())
    return d
r, a = objs(sys.argv[1]), objs(sys.argv[2])
skip = set()
bad = [n for n in range(8, 53) if n not in skip and r.get(n) != a.get(n)]
print("ok" if not bad and len(r) > 40 else "differ at %s" % bad)
PY203
)
if [ "$i203rc" = 8 ] && [ "$got" = "$want" ] && [ "$bytes" = ok ]; then
    echo "ifo203: OK (the same $(echo $want | wc -w | tr -d ' ') diagnostics as IFOX00, rc 8, bytes identical)"
else echo "ifo203: FAIL -- rc $i203rc; IFOX00 [$want] as370 [$got]; bytes $bytes"; fail=1; fi
rm -f /tmp/_i203$$.obj /tmp/_i203$$.lst

# --- a local SET symbol shadows a global of the same name ------------------
# The global list was process-wide: once any context declared GBLA &M, &M was
# global in every context, and a macro's LCLA &M wrote -- and reset -- the open
# code's global.  IFNX5M (IFOX00's own instruction processor) calls DBV, whose
# LCLA &M reset the open code's &M from 3 to 0: the FAR table came out 384
# bytes short and 44 cards differed, with nothing flagging it (#786).
# tests/lclscope.s covers the macro local over an open-code global, an
# open-code local under a macro global, an array, macro-to-macro, and SETC;
# every DC names its value in the remark.
# Oracle: MVSTK5-REF JOB00344, tests/ref/lclscope.obj,
# tests/listref/ifox-listing-lclscope.txt.  Before the fix 5 of the 12 differed.
./as370 tests/lclscope.s -o /tmp/_ls$$.obj >/tmp/_ls$$.out 2>&1; r=$?
lsref=tests/ref/lclscope.obj; lsn=$(( ($(wc -c < "$lsref") / 80 - 1) * 80 ))
head -c "$lsn" /tmp/_ls$$.obj > /tmp/_ls$$a; head -c "$lsn" "$lsref" > /tmp/_ls$$b
if [ "$r" = 0 ] && [ "$(wc -c < /tmp/_ls$$.obj)" = "$(wc -c < "$lsref")" ] && cmp -s /tmp/_ls$$a /tmp/_ls$$b; then
    echo "lclscope: OK (LCLx shadows GBLx only in its own context -- deck == IFOX00)"
else echo "lclscope: FAIL (rc $r, deck vs tests/ref/lclscope.obj)"; fail=1; fi
rm -f /tmp/_ls$$.obj /tmp/_ls$$.out /tmp/_ls$$a /tmp/_ls$$b

# --- DC modifiers: scale and exponent on F, H, E, D, L (#782, #761, #783) ----
# tests/dcmod.s is an ORACLE INPUT (MVSTK5-REF JOB00345, snapshots
# -20261004-1823 -> -1833 unchanged); tests/ref/dcmod.obj is IFOX00's deck,
# captured at rc 8 (IFO202 on ES6 is severity 8) with --deck-on-error.  The
# regions are checked as each issue lands; dcmod_check.py names the region.
#   fixed  X'34'-X'67'  F/H with an exponent modifier and a value exponent:
#          10**n, half away from zero, E before S (#782)
#   fscale X'00'-X'33'  E/D/L with a scale modifier (#761)
#   fexp   X'68'-X'87'  E/D/L with an exponent modifier (#761)
python3 tests/dcmod_check.py ./as370 fixed fscale fexp || fail=1
# IFO202 on statement 11 (ES6'1.5', every bit shifted out) and nowhere else.
d202=$(./as370 tests/dcmod.s -o /dev/null 2>&1 | grep -oE 'IFO202\) in line [0-9]+' | awk '{print $4}' | tr '\n' ' ')
if [ "$d202" = "11 " ]; then echo "dcmod IFO202: OK (statement 11 only, as IFOX00)"
else echo "dcmod IFO202: FAIL -- as370 [$d202], IFOX00 [11]"; fail=1; fi
# The open-code MNOTE at statement 32 substitutes &X: listed as written, then
# 33+ with X=ABC, and the message on 33 -- as IFOX00 lists it (#799).
mn=$(./as370 tests/dcmod.s -a -o /dev/null 2>&1)
src=$(printf '%s\n' "$mn" | grep -E '^ +32 +MNOTE 1,.X=&X.$' | wc -l | tr -d ' ')
gen=$(printf '%s\n' "$mn" | grep -E '^ +33\+ +1,X=ABC$' | wc -l | tr -d ' ')
msg=$(printf '%s\n' "$mn" | grep -c 'MNOTE in line 32 (statement 33) - X=ABC')
if [ "$src" = 1 ] && [ "$gen" = 1 ] && [ "$msg" = 1 ]; then echo "open-code MNOTE: OK (32 as written, 33+ X=ABC, message on 33 -- as IFOX00)"
else echo "open-code MNOTE: FAIL -- source $src, generated $gen, message $msg"; fail=1; fi
# tests/dcscale.s (MVSTK5-REF JOB00347, rc 0) separates the scale rules: round
# to the normalised precision, then shift and DROP, and IFO202 only when no bit
# is left -- .123458 -> 012345 and .12345F8 -> 012346, neither flagged.
./as370 tests/dcscale.s -o /tmp/_dsc$$.obj >/tmp/_dsc$$.out 2>&1; r=$?
dsref=tests/ref/dcscale.obj; dsn=$(( ($(wc -c < "$dsref") / 80 - 1) * 80 ))
head -c "$dsn" /tmp/_dsc$$.obj > /tmp/_dsc$$a; head -c "$dsn" "$dsref" > /tmp/_dsc$$b
if [ "$r" = 0 ] && cmp -s /tmp/_dsc$$a /tmp/_dsc$$b; then echo "dcscale: OK (round, shift, drop; no IFO202 while a bit survives -- deck == IFOX00)"
else echo "dcscale: FAIL (rc $r, deck vs tests/ref/dcscale.obj)"; fail=1; fi
rm -f /tmp/_dsc$$.obj /tmp/_dsc$$.out /tmp/_dsc$$a /tmp/_dsc$$b

# --- #783: floating-point range and modifier limits --------------------------
# tests/dcfperr.s is an ORACLE INPUT (MVSTK5-REF JOB00346, rc 8, captured with
# --deck-on-error; snapshots -1823 -> -1833).  Under Decision A (#160) an rc 8
# deck is an oracle only where the diagnostics agree, so both are compared:
# every (statement, IFO code) pair and the whole deck.  The rules: a value
# exponent plus modifier outside -85..75 is IFO201 and taken as zero (E'1E76'
# is 1.0); a characteristic outside 0..127 is IFO239 and the constant is all
# zeros, sign included; modifier limits per DCTABLE are IFO200 / IFO201.
python3 - tests/dcfperr.s tests/ref/dcfperr.obj tests/listref/ifox-listing-dcfperr.txt <<'PY783' || fail=1
import re, subprocess, sys, tempfile, os
src, ref, lst = sys.argv[1:4]
with tempfile.TemporaryDirectory() as td:
    out = os.path.join(td, "x.obj")
    r = subprocess.run(["./as370", src, "-o", out], capture_output=True, text=True)
    mine_deck = open(out, "rb").read() if os.path.exists(out) else b""
msgs = r.stdout + r.stderr
mine = sorted((int(m.group(2)), m.group(1)) for m in re.finditer(r"\(IFOX00 (IFO\d+)[^)]*\)\S* in line (\d+)", msgs))
ifox = sorted((int(a), b) for a, b in re.findall(r"^ +(\d+)  (IFO\d+)", open(lst).read(), re.M))
rd = open(ref, "rb").read(); n = (len(rd) // 80 - 1) * 80
ok = mine == ifox and r.returncode == 8 and len(mine_deck) == len(rd) and mine_deck[:n] == rd[:n]
if ok:
    print(f"dcfperr: OK ({len(ifox)} diagnostics and the deck == IFOX00, rc 8)")
else:
    print(f"dcfperr: FAIL -- rc {r.returncode}; as370 {mine} IFOX00 {ifox}; deck {'same' if mine_deck[:n] == rd[:n] else 'differs'}")
sys.exit(0 if ok else 1)
PY783

# --- #824: negative relocation terms ------------------------------------------
# A unary minus was not counted and an external fell in with whatever section
# its sym held, so A(-RLNEG), A(-X) and AL3(-X) were relocated POSITIVELY and
# A(X-RLNEG), A(-RLNEG+X), A(RLNEG-X) got NO entry -- wrong addresses at rc 0,
# the text byte-identical.  Oracle: MVSTK5-REF JOB00348, tests/ref/rlneg.obj
# (snapshots -2333 either side), listing tests/listref/ifox-listing-rlneg.txt.
./as370 tests/rlneg.s -o /tmp/_rn$$.obj >/tmp/_rn$$.out 2>&1; r=$?
rnref=tests/ref/rlneg.obj; rnn=$(( ($(wc -c < "$rnref") / 80 - 1) * 80 ))
head -c "$rnn" /tmp/_rn$$.obj > /tmp/_rn$$a; head -c "$rnn" "$rnref" > /tmp/_rn$$b
if [ "$r" = 0 ] && [ "$(wc -c < /tmp/_rn$$.obj)" = "$(wc -c < "$rnref")" ] && cmp -s /tmp/_rn$$a /tmp/_rn$$b; then
    echo "rlneg: OK (negative and mixed-sign terms, sections and externals -- deck == IFOX00)"
else echo "rlneg: FAIL (rc $r, deck vs tests/ref/rlneg.obj)"; fail=1; fi
rm -f /tmp/_rn$$.obj /tmp/_rn$$.out /tmp/_rn$$a /tmp/_rn$$b

# --- #810/#229: COM, DXD, CXD and Q-type constants ----------------------------
# None of the four existed: COM and DXD were undefined operation codes, CXD and
# Q "not implemented".  Oracles on MVSTK5-REF: comdxd (JOB00349) has Q ahead of
# its DXD, which is IFO231 at rc 8 with the entry still written; comq (JOB00350,
# snapshots -0045/-0055, 2789 unchanged) has the clean cases and one IFO158 of
# its own, A(M2) on a DSECT label.  Both decks == IFOX00 up to the END card;
# both listings are compared by tests/listref.
# comref (#840, JOB00351): COM/DXD names in A-cons and literals, IFO204/IFO158.
for qc in comdxd comq comref; do
    ./as370 tests/$qc.s -o /tmp/_qc$$.obj >/tmp/_qc$$.out 2>&1; r=$?
    qref=tests/ref/$qc.obj; qn=$(( ($(wc -c < "$qref") / 80 - 1) * 80 ))
    head -c "$qn" /tmp/_qc$$.obj > /tmp/_qc$$a; head -c "$qn" "$qref" > /tmp/_qc$$b
    if [ "$r" = 8 ] && [ "$(wc -c < /tmp/_qc$$.obj)" = "$(wc -c < "$qref")" ] && cmp -s /tmp/_qc$$a /tmp/_qc$$b; then
        echo "$qc: OK (COM/DXD/CXD/Q -- rc 8 as IFOX00, deck == IFOX00)"
    else echo "$qc: FAIL (rc $r, deck vs $qref)"; fail=1; fi
done
rm -f /tmp/_qc$$.obj /tmp/_qc$$.out /tmp/_qc$$a /tmp/_qc$$b

# --- #840: IFO204 -- a relocatable A-con of 1-2 bytes, a Y-con of 1 ---------
# AYKON (ifnx5d.asm:720, APAR AX21436): severity 8, value 0, no RLD entry.
# Measured on AL2(PR1) (comref, JOB00351); a CSECT name takes the same branch.
i204=0
for c in "AL2(T):8" "AL1(T):8" "YL1(T):8" "AL3(T):0" "AL2(4):0"; do
    printf 'T        CSECT\nX        DC    %s\n         END\n' "${c%%:*}" > /tmp/_i204$$.s
    ./as370 /tmp/_i204$$.s -o /tmp/_i204$$.obj -a=/tmp/_i204$$.lst >/tmp/_i204$$.out 2>&1; r=$?
    if [ "$r" != "${c##*:}" ]; then echo "ifo204: FAIL (${c%%:*} rc $r)"; i204=1
    elif [ "$r" = 8 ] && { ! grep -q IFO204 /tmp/_i204$$.out || grep -q 'RELOCATION DICTIONARY' /tmp/_i204$$.lst; }; then
        echo "ifo204: FAIL (${c%%:*} without IFO204, or with an RLD entry)"; i204=1; fi
done
[ $i204 = 0 ] && echo "ifo204: OK (AL1/AL2/YL1 relocatable -> IFO204, no RLD; AL3 and an absolute AL2 clean)"
fail=$((fail + i204)); rm -f /tmp/_i204$$.s /tmp/_i204$$.obj /tmp/_i204$$.lst /tmp/_i204$$.out

# --- #811: -v is verbose, -V the version ---------------------------------------
# -v adds the macro path, each macro with where it came from, and the summary
# line on a clean run, all on stderr; the deck does not move.
printf 'T        CSECT\n         PDPPRLG CINDEX=0,FRAME=88,BASER=12,ENTRY=YES\n         PDPEPIL\n         END\n' > /tmp/_v811$$.s
./as370 /tmp/_v811$$.s -o /tmp/_v811$$a.obj >/tmp/_v811$$a.err 2>&1; r0=$?
./as370 -v /tmp/_v811$$.s -o /tmp/_v811$$b.obj >/tmp/_v811$$b.err 2>&1; r1=$?
if [ $r0 = 0 ] && [ $r1 = 0 ] && [ ! -s /tmp/_v811$$a.err ] && cmp -s /tmp/_v811$$a.obj /tmp/_v811$$b.obj \
   && grep -q '^as370: macro path 1: ' /tmp/_v811$$b.err && grep -qi '^as370: macro PDPPRLG from .*pdpprlg\.macro$' /tmp/_v811$$b.err \
   && grep -q 'Assembler Done   0 Statements Flagged /   0 was Highest Severity' /tmp/_v811$$b.err \
   && ! grep -q "$(./as370 -V)" /tmp/_v811$$b.err; then
    echo "verbose: OK (-v: macro path, macro origins, clean summary; deck unchanged; silent without it)"
else echo "verbose: FAIL (rc $r0/$r1)"; fail=1; fi
rm -f /tmp/_v811$$.s /tmp/_v811$$a.obj /tmp/_v811$$b.obj /tmp/_v811$$a.err /tmp/_v811$$b.err

# --- #822: a wrong command line writes no object; -a=FILE; IFOnnn ---------------
printf 'T        CSECT\n         BR    14\n         END\n' > /tmp/_822$$.s
f822=0
rm -f /tmp/_822$$a.obj /tmp/_822$$b.obj /tmp/_822$$c.obj
./as370 --bogus /tmp/_822$$.s -o /tmp/_822$$a.obj >/dev/null 2>&1; r1=$?
./as370 /tmp/_822$$.s /tmp/_822$$.s -o /tmp/_822$$b.obj >/dev/null 2>&1; r2=$?
./as370 /tmp/_822$$.s -o /tmp/_822$$c.obj -a=/nonexist/_822.lst >/tmp/_822$$.out 2>/tmp/_822$$.err; r3=$?
[ $r1 = 16 ] && [ ! -e /tmp/_822$$a.obj ] || { echo "inv822: FAIL (invalid option: rc $r1, or an object was written)"; f822=1; }
[ $r2 = 16 ] && [ ! -e /tmp/_822$$b.obj ] || { echo "inv822: FAIL (second source: rc $r2, or an object was written)"; f822=1; }
[ $r3 = 16 ] && [ ! -e /tmp/_822$$c.obj ] && [ ! -s /tmp/_822$$.out ] && grep -q 'cannot write listing' /tmp/_822$$.err \
    || { echo "inv822: FAIL (-a=unwritable: rc $r3, stdout $(wc -l < /tmp/_822$$.out) lines)"; f822=1; }
printf 'T        CSECT\n         SRP   0(4,1),2\n         END\n' > /tmp/_822$$.s
./as370 /tmp/_822$$.s -o /dev/null 2>/tmp/_822$$.err
grep -q 'IFOX00 IFO177' /tmp/_822$$.err && ! grep -q 'ERR177' /tmp/_822$$.err || { echo "inv822: FAIL (message number: $(cat /tmp/_822$$.err | head -1))"; f822=1; }
[ $f822 = 0 ] && echo "inv822: OK (rc 16 writes no object, unwritable -a=FILE is rc 16 with no stdout fallback, IFOnnn numbers)"
fail=$((fail + f822))
rm -f /tmp/_822$$*

# --- #872: a WXTRN after the V-cons that name it ------------------------------
# cc370 writes a weak reference's WXTRN at the end of the assembly; IFOX00 gives
# the same WX entry as for one ahead of them (MVSTK5-REF JOB00354).
./as370 tests/wxlate.s -o /tmp/_wx$$.obj >/dev/null 2>&1; r=$?
wxref=tests/ref/wxlate.obj; wxn=$(( ($(wc -c < "$wxref") / 80 - 1) * 80 ))
head -c "$wxn" /tmp/_wx$$.obj > /tmp/_wx$$a; head -c "$wxn" "$wxref" > /tmp/_wx$$b
if [ "$r" = 0 ] && cmp -s /tmp/_wx$$a /tmp/_wx$$b; then echo "wxlate: OK (late WXTRN is WX, deck == IFOX00)"
else echo "wxlate: FAIL (rc $r, deck vs $wxref)"; fail=1; fi
rm -f /tmp/_wx$$.obj /tmp/_wx$$a /tmp/_wx$$b

# --- #919: A(name) where name is both an ER (from V) and a label here ---------
# The symbol keeps the ER's ESDID once its label arrives, in either order, and
# A(name) relocated against the ER: the linker then added the label's address
# to a value that already held it -- X'1404' for X'0A02' (IEWL, MVSTK5-REF
# JOB00356).  IFOX00 relocates against the section holding the label.  Oracle:
# MVSTK5-REF JOB00355, tests/ref/erldacon.obj (snapshots 1544/1554 either side).
# The pre-fix binary misses six of the nine entries.
./as370 tests/erldacon.s -o /tmp/_el$$.obj >/dev/null 2>&1; r=$?
elref=tests/ref/erldacon.obj; eln=$(( ($(wc -c < "$elref") / 80 - 1) * 80 ))
head -c "$eln" /tmp/_el$$.obj > /tmp/_el$$a; head -c "$eln" "$elref" > /tmp/_el$$b
if [ "$r" = 0 ] && [ "$(wc -c < /tmp/_el$$.obj)" = "$(wc -c < "$elref")" ] && cmp -s /tmp/_el$$a /tmp/_el$$b; then
    echo "erldacon: OK (A-con to an ER that is also a label relocates against its section -- deck == IFOX00)"
else echo "erldacon: FAIL (rc $r, deck vs $elref)"; fail=1; fi
rm -f /tmp/_el$$.obj /tmp/_el$$a /tmp/_el$$b

# --- #918: a 17th macro library is an error, and never displaces the defaults --
# An AS370_MACLIB entry past the 16th was dropped without a word (rc 8, the
# macro undefined); a 17th -I left its directory to be read as a second source
# file, rc 16 under the wrong message; and 16 user entries pushed
# <exedir>/../macros and ../libc370/macros out of the path. The pre-fix binary
# fails all three checks below.
m918=/tmp/_918$$; mkdir -p $m918/m
printf '         MACRO\n         MYMAC\n         DC    F%s7%s\n         MEND\n' "'" "'" > $m918/m/MYMAC.macro
printf 'T        CSECT\n         MYMAC\n         END\n' > $m918/t.s
i15=""; for k in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do i15="$i15 -I $m918/e$k"; done
f918=0
./as370 $m918/t.s $i15 -I $m918/m -o $m918/a.obj >/dev/null 2>&1
[ $? = 0 ] && [ -s $m918/a.obj ] || { echo "maclib918: FAIL (16th -I not searched)"; f918=1; }
./as370 -v $m918/t.s $i15 -I $m918/m -o /dev/null 2>&1 | grep -q 'macro path 19: .*/libc370/macros' \
    || { echo "maclib918: FAIL (16 -I pushed the built-in defaults out)"; f918=1; }
./as370 $m918/t.s $i15 -I $m918/e16 -I $m918/m -o $m918/b.obj >/dev/null 2>$m918/err; r=$?
[ $r = 16 ] && [ ! -e $m918/b.obj ] && grep -q "too many macro libraries -- -I '$m918/m'" $m918/err \
    || { echo "maclib918: FAIL (17th -I: rc $r, no message or an object written)"; f918=1; }
AS370_MACLIB=$m918/x1:$m918/m ./as370 $m918/t.s $i15 -o $m918/c.obj >/dev/null 2>$m918/err; r=$?
[ $r = 16 ] && [ ! -e $m918/c.obj ] && grep -q "AS370_MACLIB '$m918/m'" $m918/err \
    || { echo "maclib918: FAIL (17th library from AS370_MACLIB: rc $r)"; f918=1; }
[ $f918 = 0 ] && echo "maclib918: OK (16 libraries searched, the 17th is rc 16 with its name, defaults always kept)"
fail=$((fail + f918))
rm -rf $m918

# --- maclib370: the MVS macros are found in the 2.x and the 1.x layout (cc370#974) ---
# An installed as370 finds SYS1.MACLIB with no -I. A copy of the binary (the
# path is resolved through symlinks, so a link would point back here) in a tree
# with maclib370 beside bin/ assembles hello -- SPIE and TIME from that slot
# only -- to IFOX00's deck: once with the 2.x directory maclib370/mvs/macros, once
# with the 1.x directory maclib370/macros alone (the fallback, not an error).
# Skips like hello without maclib370.
if ! have_sys1mac; then
    echo "maclib370slot: SKIPPED (no maclib370; set MACLIB370=<checkout> or SYS1MAC=<dir>)"
else
    hn=$(( ($(wc -c < tests/ref/hello.obj) / 80 - 1) * 80 ))
    for lay in mvs/macros macros; do
        t370=/tmp/_m370$$; mkdir -p $t370/bin $t370/maclib370/$(dirname $lay)
        cp ./as370 $t370/bin/as370
        ln -s "$(cd "$SYS1MAC" && pwd)" $t370/maclib370/$lay
        # libc370's own directories only: SAVE, WTO, SPIE and TIME have to come
        # from the slot, not from an -I naming maclib370.
        $t370/bin/as370 -v tests/hello.s $LIBCMAC -o $t370/h.obj 2>$t370/err; r=$?
        head -c "$hn" $t370/h.obj > $t370/a; head -c "$hn" tests/ref/hello.obj > $t370/b
        if [ "$r" = 0 ] && cmp -s $t370/a $t370/b && grep -q "macro TIME from .*_m370$$/bin/../maclib370/$lay/" $t370/err; then
            echo "maclib370slot: OK (SPIE/TIME from <exedir>/../maclib370/$lay, hello == IFOX00 with no SYS1.MACLIB -I)"
        else echo "maclib370slot: FAIL ($lay: rc $r, deck or macro source)"; fail=1; fi
        rm -rf $t370
    done
fi

# --- cc370#974: where the built-in macro path looks, and -mcms ---------------
# Synthetic macros, so it runs from a plain checkout. MV2 sits in maclib370/mvs/macros,
# MV1 in maclib370/macros (the 1.x layout, kept by 2.0.0 as a transition copy),
# CM in maclib370/cms/macros, and SAME in both mvs/ and macros/ with a different
# value in each: the 2.x directory has to win. -mcms takes the CMS directory
# only: the MVS macros are undefined there (rc 12), never found by fallback, and
# the path -v prints names no MVS directory. The pre-fix binary assembles MV2
# not at all and reads -mcms as an unknown option.
m974=/tmp/_974$$; mkdir -p $m974/bin $m974/maclib370/mvs/macros $m974/maclib370/macros $m974/maclib370/cms/macros
cp ./as370 $m974/bin/as370
mk974() { printf '         MACRO\n         %s\n         DC    F%s%s%s\n         MEND\n' "$2" "'" "$3" "'" > "$1/$2.macro"; }
mk974 $m974/maclib370/mvs/macros MV2 2
mk974 $m974/maclib370/macros MV1 1
mk974 $m974/maclib370/cms/macros CM 3
mk974 $m974/maclib370/mvs/macros SAME 20
mk974 $m974/maclib370/macros SAME 10
f974=0
asm974() { k974=$1; shift; printf 'T        CSECT\n' > $m974/$k974.s; for m in "$@"; do printf '         %s\n' "$m" >> $m974/$k974.s; done; printf '         END\n' >> $m974/$k974.s; }
asm974 mvs MV2 MV1 SAME
AS370_MACLIB= $m974/bin/as370 -v $m974/mvs.s -o $m974/mvs.obj >/dev/null 2>$m974/err; r=$?
[ $r = 0 ] && grep -q "macro MV2 from .*/maclib370/mvs/macros/" $m974/err \
  && grep -q "macro MV1 from .*/maclib370/macros/" $m974/err \
  && grep -q "macro SAME from .*/maclib370/mvs/macros/" $m974/err \
  || { echo "maclib974: FAIL (MVS: rc $r, 2.x directory first, 1.x as the fallback)"; f974=1; }
asm974 cms CM
AS370_MACLIB= $m974/bin/as370 -mcms -v $m974/cms.s -o $m974/cms.obj >/dev/null 2>$m974/err; r=$?
[ $r = 0 ] && grep -q "macro CM from .*/maclib370/cms/macros/" $m974/err \
  && ! grep -q "macro path.*/maclib370/mvs/macros\|macro path.*/maclib370/macros\|macro path.*/libc370/macros\|macro path.*/macros/mvs" $m974/err \
  && grep -q "macro path 1: .*/macros/cms" $m974/err \
  || { echo "maclib974: FAIL (-mcms: rc $r, CMS directory only)"; f974=1; }
asm974 cmsmvs MV2
AS370_MACLIB= $m974/bin/as370 -mcms $m974/cmsmvs.s -o $m974/cmsmvs.obj >/dev/null 2>&1; r=$?
[ $r != 0 ] || { echo "maclib974: FAIL (-mcms found an MVS macro)"; f974=1; }
AS370_MACLIB= $m974/bin/as370 $m974/cms.s -o $m974/cms2.obj >/dev/null 2>&1; r=$?
[ $r != 0 ] || { echo "maclib974: FAIL (MVS default found a CMS macro)"; f974=1; }
[ $f974 = 0 ] && echo "maclib974: OK (MVS: mvs/macros then macros/; -mcms: cms directories only)"
fail=$((fail + f974))
rm -rf $m974

# ------------------------------------------------------------------ dispr --
# cc370#959: an absolute displacement outside 0..4095 was masked to twelve bits,
# silently at rc 0 -- `LA 2,-1' 4120 0FFF, `LA 2,4096' 4120 0000.  IFOX00
# answers IFO208 (severity 8) and zeroes the instruction, in every format with a
# storage operand.  The same fixture has `USING 4096,9', whose self-defining
# base as370 did not take for an absolute domain: `LA 2,5000' came out 4120 0388
# where IFOX00 has 4120 9388.  Oracle: TK5 JOB00043, 15 statements flagged.
./as370 tests/dispr.s -o /tmp/_dr$$.obj >/tmp/_dr$$.out 2>&1
rcd=$?
if [ $rcd != 8 ]; then
    echo "dispr: FAIL -- expected RC 8, got $rcd"; fail=$((fail + 1))
elif ! grep -q "15 Statements Flagged" /tmp/_dr$$.out || [ "$(grep -c 'IFO208' /tmp/_dr$$.out)" != 15 ]; then
    echo "dispr: FAIL -- expected 15 statements flagged, 15x IFO208"
    grep -cE 'IFO208' /tmp/_dr$$.out; fail=$((fail + 1))
else
    python3 - /tmp/_dr$$.obj tests/ref/dispr.obj <<'PY'
import sys
def body(p):
    d = open(p, 'rb').read()
    return [d[i:i+72] for i in range(0, len(d), 80) if d[i+1:i+4] != b"\xc5\xd5\xc4"]
a, b = body(sys.argv[1]), body(sys.argv[2])
if a != b:
    print("dispr: FAIL -- deck differs from IFOX00"); sys.exit(1)
print("dispr: OK (15x IFO208, every format zeroed; USING 4096,9 covers LA 2,5000; deck == IFOX00)")
PY
    [ $? = 0 ] || fail=$((fail + 1))
fi
rm -f /tmp/_dr$$.obj /tmp/_dr$$.out

# ---------------------------------------------------------------- maxlines --
# cc370#955: the statement arrays held 131,072 and a longer source was cut
# there without a word.  Two cases.  140,002 cards whose last 40,000 define
# symbols the first 40,000 refer to: the binary before flagged S31071 up as
# undefined (8,929 statements, RC 8).  And MAXLINES + 1 cards of DC: the
# binary before gave RC 0 and an object of the first 131,072 cards only; the
# limit itself must now be an error, RC 16, not another cut.
ml=/tmp/_ml.$$
awk 'BEGIN { print "T        CSECT"
    for (i = 0; i < 40000; i++) printf "         DC    A(S%d)\n", i
    for (i = 0; i < 60000; i++) print "         DC    F'"'"'0'"'"'"
    for (i = 0; i < 40000; i++) printf "S%-7d DC    F'"'"'0'"'"'\n", i
    print "         END" }' > $ml.a.s
./as370 $ml.a.s -o $ml.a.obj >$ml.a.out 2>&1; r1=$?
awk 'BEGIN { print "T        CSECT"
    for (i = 0; i < 1048576; i++) print "         DC    F'"'"'0'"'"'"
    print "         END" }' > $ml.b.s
./as370 $ml.b.s -o $ml.b.obj >$ml.b.out 2>&1; r2=$?
if [ "$r1" = 0 ] && ! grep -q 'Undefined symbol' $ml.a.out \
   && [ "$r2" = 16 ] && grep -q 'longer than 1048576 cards' $ml.b.out; then
    echo "maxlines: OK (140,002 cards assemble whole; past MAXLINES is RC 16, not a cut)"
else
    echo "maxlines: FAIL -- rc $r1 / $r2 (want 0 / 16)"; fail=$((fail + 1))
fi
rm -f $ml.a.s $ml.a.obj $ml.a.out $ml.b.s $ml.b.obj $ml.b.out

[ $fail = 0 ] && echo "ALL SAMPLES BYTE-IDENTICAL TO IFOX00" || echo "FAILURES"
exit $fail
