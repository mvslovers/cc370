# ld370 against the linkage editor — divergences, options, and how they were found

**What this is.** The reference half of a differential reading of `ld370` against
the actual IEWL implementation — not against documentation, and not against
IEWL's *output*. It holds the material that has no other owner: the method, the
option comparison, the provenance caution, and the pointers to the issues the
reading produced.

**The findings themselves live in the tracker**, one issue each, with the
reproducer and the code citation:

| | finding | state |
|---|---|---|
| [#99](https://github.com/mvslovers/cc370/issues/99) | a WX parsed before an ER leaves a hard unresolved reference unreported | **fixed**, `62e4f1a` |
| [#100](https://github.com/mvslovers/cc370/issues/100) | every linked module is marked RENT+REUS; IEWL defaults to neither | **fixed**: default neither since #100 (measured IEWL `03F2`); `--rent`/`--reus`/`--refr` set them |
| [#101](https://github.com/mvslovers/cc370/issues/101) | the module image buffer is a fixed 1 MB static with no bounds check | latent, not active |
| [#102](https://github.com/mvslovers/cc370/issues/102) | a duplicate CSECT keeps the last definition; IEWL keeps the first | **fixed**: IEWL measured (JOB01408, JOB01409), ld370 drops the later copy and compacts as IEWL does |
| [#103](https://github.com/mvslovers/cc370/issues/103) | a second COMMON takes the last length; IEWL takes the maximum | derived, needs a fixture |

#99 and #102 were reproduced and are fixed. #99 — `g_intern`
promotes a `WX` matched by anything but another `WX` to `ER`, the way `HEWLFESD`
does. #102 follows the measured IEWL layout (`tests/run_iewl_dupcsect_oracle.py`,
`run.sh`). #103 names the input that would trigger it and nothing more — and
ld370 also places a COMMON inside its object, where IEWL puts it at the end of
the module, so the length rule is not the whole of it.

It is worth recording what shape #99 turned out to be, because it is **not** the
buffer shape below. Nothing overflowed and nothing was truncated: two tests
decided one symbol's fate off two different tables, and the merge function that
fed them updated a type only when it *created* an entry. Order of the input
objects then decided whether a hard reference was diagnosed. The general lesson
is narrower than "check your bounds" — **a merge rule that only ever writes on
first sight is an order dependency**, and an order dependency in a linker is
invisible until someone reorders the link.

The fix turns a silent `rc 0` into a hard link failure for one input shape, so
"no current build acquires a new failure" was measured, not argued:
`ld370/tests/esd_scan.py` reads the ESD of a whole corpus of decks and reports
any weak external that is also referenced by a hard `ER`. Over the ecosystem as
it stood on 2026-09-04 — 2563 decks in 1419 `.o`/`.a` files — `@@STKLEN` and
`@@CTCLUP` are the only weak externals present and neither is paired with one.
Re-run it before touching the promotion rule, or when a project starts using
`WXTRN`:

```sh
python3 ld370/tests/esd_scan.py ~/repos/mvs -x mike-orig -x ifox-src -x mvsbld
```

---

## The settled record — four defects of one shape

Kept because it is the pattern, not the history. All four are fixed.

| defect | symptom | fix |
|---|---|---|
| `o->text` fixed `[1<<14]`; TXT cards past 16 K silently dropped | S0C1 past ~16 KB, module already short on disk | `de39a60` |
| `rld[512]` / `ld[64]` fixed, no bounds check; RLD spill overwrote LD entries | exported LD symbols vanish → "unresolved" at a *later* link | `6e4dbef` |
| RLD *records* emitted oversized | fetch reads past its 256-byte `FTRBUF` → S106 rsn 0E | `47a6cc7` |
| `--pack` PDS directory built in one fixed `dir[256]` | SIGABRT at ≥7 members, no diagnostic | `c914122` |

Same shape every time: **a fixed-size buffer, no bounds check, silent wrong
output.** None produced a diagnostic; each surfaced as a runtime abend or a
phantom link failure, far from its cause. Two of them stayed latent purely
because the corpus had never contained the triggering input — one needed an
object with >512 RLD items, the other a 7th member. #101 is the same array
pattern still in the file.

Two lessons from PM-2026-002 (`knowledge/postmortems/`), worth restating:

> When "the image is complete" is an inference, scan the bytes before theorising
> about the reader. AMBLIST, the control records and the CCW counts are all the
> linker's own account of itself. They are perfectly consistent with a linker
> that declares N bytes and writes fewer.

> Our own tools produced structurally valid, silently wrong output. Suspect them
> before suspecting MVS.

Full write-ups: `knowledge/postmortems/PM-2026-002-ld370-text-truncation.md`,
`internals/multitext-fetch-truncation.md`,
`rexx370/internals/toolchain-ld370-ld-symbol-resolution.md`,
`rexx370/internals/toolchain-ld370-pack-directory-overflow.md`.

---

## Empty private sections

A source with a statement in front of its first CSECT carries an empty private
section (PC, length 0) at that CSECT's origin. Measured with
`ld370/tests/run_iewl_emptypc_oracle.py` (BLKSIZE 19069):

- IEWL drops it. Its CESD entry is gone, or is a null entry (type X'07'), and
  no control record lists it.
- ld370 keeps the CESD entry, and a block of at most maxtext bytes lists it
  with length 0. A block that has to be split names the one CSECT only, as
  IEWL does.
- The text records have the same origin and length in both.

A module in which every section is empty or common is an error for both: IEWL
ends with `IEW0143 NO TEXT` (RC 12), ld370 with RC 1 and no module.

The empty section used to move the end of a text block back and so cut the
CSECT in front of it out of the module (#1052). Since then ld370 checks its
own text records before it writes.

One oddity is left alone: an empty section at the very end of the text has the
origin of the first common section, which can then sort among the text
sections and appear in the last ID/length list, with a length that is not in
the text record. This happens only when the common fits the block; one that
does not ends the list in front of it.

## Reviewed and sound — no action

Recorded so nobody re-derives them.

**ESD-ID numbering for LD entries is correct.** Checked specifically because it
is easy to get wrong. `parse_object` skips LD items *before* incrementing the ID
counter, so LD entries do not consume ESDIDs; `as370` assigns them the same way
(only `ESD_SECT` and `ESD_ER` take an id). Reader and writer agree, and both
agree with the object-deck format — an ESD card's cols 15-16 hold the ESDID of
the first *non-LD* item, and as370 leaves the field blank on an LD-only card.

**RLD emission is sound.** The R/P continuation bit is reset at every record
boundary, the input object's own continuation bit is masked out of the inherited
flag, and `RLDMAX = 236` holds. (The one defect this area did have — an inherited
continuation bit surviving onto a record's last item — was #41, fixed.)

**`SD` + `LR` on the same name is a note, not a finding.** The guard in the LD
loop only catches entries that are already resolved LRs, so an LD whose name
matches an existing CSECT stamps `type = 0x03` onto an `is_sect = 1` entry. IEWL
diagnoses this instead (`ESD15` → `DBLDEF`, message text *"IS DOUBLY DEFINED --
ESD TYPE"*). Whether `as370` can even emit an ENTRY with the same name as a
CSECT was **not checked** — verify that before spending time on it.

**Pseudo registers (PR, ESD type `0x06`) are not handled.** Only a PR collects a
PR, the length is the maximum and the alignment the OR of both values
(`ESD9`/`ESD10`); `FREELINE` additionally forces a fresh CESD line for PRs, with
IBM's own comment noting pseudo registers must be in order of appearance — so
the order is part of the contract. This is the linker half of
[#76](https://github.com/mvslovers/cc370/issues/76), and a C toolchain does not
generate pseudo registers.

---

## Options, against IEWL's PARM table

Reference: `OPTFIELD` in `HEWLFOPT` (`lked3.txt:12793-12831`) — 22 positive
options plus 8 `NO...` forms. The parallel action list at `:12833` holds one
instruction per option, EXecuted on match, so it is **not** a defaults table;
the defaults are set in `HEWLFINT`, which is how #100 was established.

**ld370 supports:** `-o`, `-e/--entry`, `-i/--include`, `-l`/`-L`,
`--allow-unresolved`, `--ac`, `--norent`, `--noreus`, `--blocksize`, `--dsn`,
`--name`, `--pack`, `--verbose`, `--warn-shadow`, `--map`, `--xref`, `-xmit`, `-iebcopy`, `-v`.

Most absences are not defects — ld370 is a declared subset. Two are worth acting
on:

- **MAP and XREF: `--map FILE [--xref]`, not in IEWL's format.** IEWL has
  `MAP` (module structure) and `XREF` (cross-reference including the map).
  `--map` (#9) writes the structure: every section in origin order with the
  input it came from — object path, or `archive(member)` and whether `--include`
  or autocall pulled it — its entries beneath, and any unresolved names.
  `--xref` adds, under each section, every address constant that names an
  external symbol, at its offset in the section, with the address and section it
  resolved to. Like IEWL's `XREF` it only comes with the map. The layout is
  deliberately not IEWL's: no clock, no page headers, offsets relative to the
  section, so two maps of two links `diff` line by line, which is the use the
  issue was filed for.
- **`ld370 --help` does not exist.** It is parsed as a filename:
  `--help: No such file or directory`. There is only a usage string on the error
  path. `as370` has a proper `--help`. Trivial, unfiled, and awkward for a tool
  being handed to anyone else.

**Present in IEWL, absent in ld370, no known consequence** — `OL`, `NE`, `TEST`,
`REFR`, `DC`, `DCBS`, `HIAR`, `SIZE`, `SCTR`, `ALIGN2`, `TERM`, `LET`, `LIST`,
`XCAL`, `NCAL`/`CALL` (ld370 autocalls only when `-l` is given, so `NCAL` is the
implicit default). Of these, **`REFR` is done** — `--refr`, added with `--rent`
and `--reus` under #100.

**This line said `PDS2ATR1` and that was wrong; REFR is `PDS2ATR2`.** Recording
the correction rather than quietly fixing it, because of how it would have
failed: `0x01` of ATR1 is `PDS21BLK`, which the template already sets, so a
`--refr` written from this sentence would have changed no byte and still looked
implemented. Measured against IEWL on MVS 3.8j — three links differing only in
`PARM`, read with `IEHLIST LISTPDS FORMAT`: `03F2` plain, `03F3` with `REFR`,
`C3F3` with `RENT,REFR`, and IEHLIST's own index naming bit 15 `REFR`. IBM's
`IHAPDS` agrees (`PDS2REFR EQU BIT7` under `PDS2ATR2`), and so did our own
`file370` decoder all along — **the error was in the prose, in two places, while
two implementations had it right.** That is what this file's own caution at the
end is about: confirm against the option table and the artefact, not the notes.

`OVLY` is **not** an option gap: ld370 has no overlay support at all. Different
conversation.

### A caution about the reference itself — `PRINT` / `NOPRINT`

`HEWLFOPT`'s own header comment documents them as options 7 and 8
(`lked3.txt:12072`), there is a supporting mask constant `NOXML` at `:12246`
described as turning off XREF, MAP and LIST for NOPRINT, and a section comment
at `:12459` claiming to delete header messages under NOPRINT.

**None of it is implemented in this version.** `PRINT`/`NOPRINT` do not appear in
`OPTFIELD`; `NOXML` occurs exactly once in the entire 23 000-line source — its own
definition — and is never referenced; and the code under that section comment
contains no NOPRINT test at all.

The method note that follows from it: **in this source the prose and the code
disagree, and the option table is the authority.** Anyone mining IEWL for
behaviour should confirm against `OPTFIELD` and the action list rather than the
header comments. The same caution applies to IFOX00 — see
`as370/internals/ifox-option-parity.md`.

---

## Automatic library call finds entries, not only members

IEWL's automatic library call looks a name up in the `SYSLIB` directory, by
member name or alias. A name that is only an `ENTRY` inside some member stays
unresolved (`IEW0132`). ld370 resolves through the archive's ESD index, which
lists every entry of every member. cc370 depends on that: a C translation unit
exports its functions as `LD` entries of one unnamed section. Measured on
MVSCE-LAB, JOB01408 (`ld370/tests/run_iewl_autocall_oracle.py`, test TB).

The price is a choice IEWL never has to make. A directory holds each name once,
and IEWL refuses a duplicate when the library is built (`IEW0543`, RC 12, test
BD). An archive's index can hold one name for several members, and then the
member order decides. So ld370 warns when another member of the same archive
defines the name it resolved (cc370#8). Across archives it follows IEWL: the
first one searched wins, silently (test TA), and `--warn-shadow` names the
others. An autocalled member that defines an entry again is reported like
`IEW0241` (test TC). A duplicate CSECT is not reported; IEWL does not report it
either (test TC2), and since cc370#102 ld370 keeps the first of the two, as IEWL
does, dropping the later copy's text, space and RLDs.

## Reference sources

**IBM OS/VS2 Release 3.7 Linkage Editor source**, as distributed on the SLAC
`LKED37` tape (SLAC modifications by B. J. Plescher and G. J. Mushial, 1977).
Local copy: `~/Downloads/lked_src/`, one `.txt` per tape file. Not in this
repository and not to be committed to it.

All `lked3.txt:NNNN` citations refer to **file 3 (`SOURCE`)** — the complete
linkage-editor source in IEBUPDTE format, 23 members. The relevant member
throughout is **`HEWLFESD`**, the ESD card processor / CESD collection logic
(`lked3.txt:4374-5254`).

Two practical notes for anyone opening these files:

- The doc files (`lked12`–`lked14`) contain `0xD7` overstrike bytes. A `grep`
  wrapper configured with `-I` (skip binary files) silently returns **no
  matches** on them. Use `command grep -a`.
- File 3 is a merged, already-modified source. File 4 is the SLAC patch deck
  against IBM's virgin source, in **IEBUPDTX** format (not IEBUPDTE — the control
  cards differ). Of the 25 CSECTs the build links, 24 are present in file 3; only
  `HEWLFDEF`, the defaults CSECT, is absent.

**Provenance — read before going further.** This is OS/VS2 R3.7. The
public-domain argument commonly made in the hobbyist community applies
specifically to MVS **3.8/3.8j** and should not be assumed to carry over; the
SLAC modifications additionally have their own authorship. The findings above
were produced by *reading the reference to establish record-format and collection
semantics* — facts about a file format, also documented in IBM's public Program
Logic Manuals — not by transliterating its code, and this document deliberately
cites routines and line numbers rather than reproducing the source. Keep that
line.

**IFOX00 assembler source** — `~/repos/mvs/ifox-src/`, ~15 MB of HLASM.
Authoritative for what the *producer* of an object deck emits, and cited in #103.
Useful entry points: `ifnx5a.asm` (assembly phase: DC/DS/DXD processors,
`RLDOUT`), `ifnx5p.asm` (`PUNRTN`, the object-deck punch). The sources are
macro-driven (`JCSECT`, `JCALL`, `GOIF`, `JHEAD`), so a plain grep for `CSECT`
finds nothing — search for the macro names or the comment text instead.

**Our own format documentation** — independent of the above, and the better first
stop: `internals/object-module-format.md`, `internals/load-module-format.md`,
`internals/entry-point-resolution.md`, `internals/unload-format.md`, `internals/xmit-format.md`.

Code cited throughout: `ld370/src/ld370.c`, `as370/src/as370.c`.
