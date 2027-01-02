# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/), and
the project follows [Semantic Versioning](https://semver.org/) as a compiler
applies it (cc370#523):

- **MAJOR** — generated code or the ABI changes incompatibly: the calling
  convention, runtime helper names (as in libc370#190), the object or load
  module format, the `@@CRT0` interface.
- **MINOR** — additions: new options, tool features, diagnostics, helpers.
- **PATCH** — fixes that change neither what compiles nor how it links.

One version covers the whole toolchain. It comes from the `VERSION` file, and
every binary reports it with the commit it was built from:
`cc370 --version` prints `cc370 1.0.0 (<commit>), based on GCC 3.4.6`, and
each tool `<tool> 1.0.0 (<commit>)`. The GCC base is reported separately so
neither number is mistaken for the other.

## [Unreleased]

### Added
- **`ld370 --cms-module -vmarc`: also write the MODULE as a VMARC archive**
  (#969). `OUT.vmarc` holds the file `FN MODULE A1` as one VMARC member
  (method STORE, no compression), a plain stream of 80-byte records that the
  guest's `VMARC UNPACK` turns back into the MODULE, so a module built on the
  host reaches a CMS disk without a card deck. `--name FN` sets the file name
  (default: the output name up to the first period). The archive is
  byte-identical to the one the guest's `VMARC PACK` writes for the same
  MODULE (VM/370 Community Edition V1 R1.2: `rc12`, `adcon`, `big`, `huge`),
  and the unpacked modules ran on the guest. The member date is the time of
  the link, or `LDDATE`/`LDTIME`. File names are 1-8 letters, digits and
  `$ + - : _`; `#` and `@` are refused although UNPACK takes them, because
  the console cannot type them. Format, measurements and the fixtures:
  `internals/vmarc-format.md`, `ld370/tests/cms/fixtures/vmarc/`.
- **`ld370 --cms-module --pack -vmarc -o OUT FN.FT=FILE...`: pack files into a
  VMARC archive** (#969). No link: each operand becomes one member `FN FT A1`
  of `OUT.vmarc` (method STORE). `FT` is `MODULE` (a `--cms-module` output,
  copied record by record) or `TEXT` (an F 80 file, its size a multiple of
  80); any other type is refused, as is a file that is not what its type says.
  All files are checked before the archive is opened, so a refused operand
  leaves no archive. The archives are byte-identical to the guest's
  `VMARC PACK ... (STORE` / `(APPEND` for a TEXT member, a TEXT and a MODULE
  member, and the four MODULEs of `-vmarc` (VM/370 Community Edition V1
  R1.2); the guest unpacked the archive and the TEXT and the MODULE ran. The
  MVS side is unchanged: without `-vmarc`, `--pack` is still refused under
  `--cms-module`.
- **`ld370 --cms-module`: write a VM/370 CMS MODULE** (#957). The object decks
  that `ld370` links for MVS can now be linked into a CMS MODULE file instead,
  the file that `LOAD` and `GENMOD` write on VM/370, so a CMS program can be
  cross-built on the host. `--load-address` sets the address the module is
  linked for (default `X'20000'`), `--entry` the entry point (otherwise the
  first END address, then the first TXT address); libraries are searched in
  the order of the CMS loader. The result is identical, record for record, to the
  module the guest writes for the same decks (VM/370 Community Edition V1
  R1.2: `rc12`, `adcon`, entry-point cases, large images and a C `hello` with
  the GCCLIB runtime), and the modules ran on the guest. Also written (#975):
  common areas, pseudo-registers and `CXD`, Q-type constants, weak externals,
  subtracted address constants, sections not assembled at origin 0, duplicate
  definitions (a warning, as `LOAD` gives, the first definition kept), the
  options of `GENMOD` and `LOAD` as `--genmod` and `--cms-load` (`map`, `nomap`,
  `all`, `system`, `dos`, `noauto`, `nolibe`, ...), the transient area
  (`--load-address trans`, the F form of a `SYSTEM` module) and the rule for
  several libraries. Each case is checked against the guest's own module.
  Not covered: `GENMOD FROM`/`TO`, overlays. Format and measurements:
  `internals/cms-module-format.md`.
- **`ar370` and `ld370` read a CMS TXTLIB** (#976). `ar370 t LIB.txtlib` lists
  a TXTLIB's members and directory entries, and `ar370 x LIB.txtlib [-o DIR]
  [MEMBER...]` writes each member out as the TEXT deck it holds, byte for byte.
  `ld370 --cms-module` takes a file named `*.txtlib` as a library and resolves
  against its directory without unpacking it; `hello` linked against the
  GCCLIB TXTLIB of the VM/370 Community Edition image is identical to the
  module the guest writes. A TXTLIB that does not have the measured layout
  (another directory flag, comment records between members, members of several
  decks, no `DMSLIB` header) is refused with the reason, not read in part.
- **`ar370 rc LIB.txtlib DECK...` writes a CMS TXTLIB** (#977). A library name
  ending in `.txtlib` makes `rc` write a TXTLIB instead of an archive: one
  member per TEXT deck, in the order given, for host-built libraries that are
  shipped to CMS. The file is byte for byte what `TXTLIB GEN` writes on VM/370
  Community Edition from the same decks (and what `TXTLIB GEN` plus `TXTLIB ADD`
  write), checked on the guest for the 26 members of the GCCLIB TXTLIB and for
  edge cases (common, DXD, ER, several SDs, duplicates); `TXTLIB MAP`, a `LOAD`
  of `hello` against it and `TXTLIB ADD` on it give the same results as on a
  TXTLIB the guest built. A deck that `TXTLIB GEN` refuses (no SD or LD name) or
  that was not measured (control cards, several decks in one file) is refused
  with the reason and no library is written.
- **`as370 -mcms`** (#974): assemble for VM/370 CMS. The built-in macro path is
  then `<exedir>/../macros/cms` and `<exedir>/../maclib370/cms/macros` only;
  no MVS directory is searched, because CMS ships its own OS macros and one
  taken from the MVS set would give a wrong deck without a message. `-I` and
  `AS370_MACLIB` still come first.
- **`cc370 -mcms`: C to a CMS MODULE** (#973). The driver builds for VM/370 CMS
  with no manual step: `cc370 -mcms hello.c GCCLIB.txtlib -o hello.module`.
  `__CMS__` replaces `__MVS__` (and `#system(cms)` `#system(mvs)`); the code
  generation is the same. The system headers come from `<sysroot>/cms/include`
  (CMS-370-GCCLIB's) and not from `libc370/include`; `as370 -mcms` reads
  `<sysroot>/macros/cms` and `<sysroot>/maclib370/cms/macros`; a link runs
  `ld370 --cms-module` with no `--entry`, no `libc.a` and no C startup, and
  pulls in `<sysroot>/cms/lib/libcc370rt.a`, the 64-bit helpers GCCLIB lacks,
  as TEXT (`make install` builds and installs it; `-print-libgcc-file-name`
  names it). A missing macro directory or runtime library is reported by the
  driver before any tool runs, and so is `-flinker-output=xmit` or `=iebcopy`
  on a linking command (#1000): there is no such wrapper for CMS, use
  `-Wl,-vmarc`. `as370` return code 8 is an error; the
  name-collision warning says "CMS name". `wchar_t` stays `int` under
  `-mcms`: a program that includes GCCLIB's `stddef.h` and uses `L"..."` gets a
  type conflict until stage 3. `hello` and `fileio` built this way run on a
  VM/370 Community Edition guest with return code 0. The MVS output of
  `cc370` is byte-identical to before.

### Changed
- **`cc370 -mcms` links libc370's CMS build and has one calling convention**
  (#1017). `macros/cms/` holds cc370's own `PDPTOP`, `PDPPRLG` and `PDPEPIL`:
  the members of `macros/mvs`, with `&OS SETC 'CMS'` in `PDPTOP`. `PDPPRLG`
  takes its frame from the next available byte in `76(13)` and `PDPEPIL` gives
  it back; there is no run-time stub and no dynamic stack. The compiler's
  output is the same as before, the macros are what changed. The members of
  CMS-370-GCCLIB that were there are gone. `libcc370rt.a` for CMS is
  assembled with the new macros.
  Under `-mcms` the link line is the MVS one, runtime, C library, runtime, with
  `<sysroot>/cms/lib/libc.a` by path, and no `--entry`: `@@MAIN` is the entry
  and pulls the start-up `@@CRT0` out of the library. A sysroot without
  `cms/lib/libc.a` is refused before ld370 runs, naming the file. A program is
  built with `cc370 -mcms -o hello hello.c -Wl,-vmarc`, no TXTLIB on the
  command line.
- **The books and man pages for `-mcms` no longer name GCCLIB** (#1018). The
  User's Guide (building for CMS, installation), the Command Reference (cc370,
  ld370) and the man pages of cc370 and ar370 describe the headers in
  `cms/include` and the library `cms/lib/libc.a` that libc370 installs with
  `make install-cms`; nothing is copied from a CMS system. The examples are new
  runs: the build, the library of one's own and the sessions on the guest. The
  section in which CMS linked a TXTLIB of one's own is gone, since libc370's
  CMS library is an archive and not a TXTLIB.
- **The compiler macros are installed once per target** (#970).
  `PDPTOP`, `PDPPRLG` and `PDPEPIL` for MVS moved from `<sysroot>/macros` to
  `<sysroot>/macros/mvs`, unchanged byte for byte, and the CMS versions of the
  same three (from CMS-370-GCCLIB) are installed in `<sysroot>/macros/cms`.
  `as370` searches `macros/mvs` before `macros` without an option, so an MVS
  build needs no change; `as370 -v` shows one more entry in the macro path. An
  earlier copy of the three members in `macros` is no longer read when
  `macros/mvs` has them, and may be deleted.
- **`as370` searches `<exedir>/../maclib370/mvs/macros`** (#974), the MVS
  directory of maclib370 2.x, and then `<exedir>/../maclib370/macros`, the
  1.x layout that maclib370 2.0.0 keeps as a transition copy. With a maclib370
  1.x installation the second one is found: a fallback, not an error, and the
  object deck is the same because the two sets are member for member
  identical. `-v` marks the absent directory. The packages need maclib370
  2.0.0 (`.deb`, `.rpm`, Homebrew), and `install.sh` refuses a maclib370
  tarball without `mvs/macros/`.

### Fixed
- **`cc370` no longer drops a test and always takes the same branch** (#1062).
  A test such as `flags & 0x10` could be compiled as if its result were always
  zero, so that `!(flags & 0x10)` was always true (seen with `-Os` and `-O2`):
  the load and the `AND` were gone, what was left was `SLR r,r` / `LTR r,r`,
  and the function returned a wrong result. `cc370` said nothing. The
  if-conversion pass moved an instruction ahead of a branch and kept a note
  about its value that was true only behind the branch. `-fno-gcse` avoided
  the case that was reported, but the fault is not in GCSE. The code of that
  pass is the same in every earlier release. Where a program was affected,
  compile it again. The fix also changes the register use of other functions,
  at `-O1` as well.
- **The generated code no longer depends on the C library of the host** (#1064).
  Two sorts in `cc1`, over the operands of a sum and over the bit tests of a
  `switch`, left the order of equal entries to the host's `qsort()`. A `cc1`
  built on glibc and the static one of the Linux tarballs could therefore
  compile the same source into different code. Both were correct, but a program
  could not be rebuilt byte for byte with the other compiler. Equal entries now
  stay in the order they were in. Compared with 1.6.6, the order of such
  operands can therefore differ, depending on the `cc1` you used.
- **`ld370 --cms-module -vmarc` with an invalid `LDDATE` or `LDTIME`** (#969)
  returned RC 2 but left an empty `OUT` and `OUT.vmarc` behind. The date is
  now resolved before any output file is opened, so nothing is written.
  `LDDATE=26366` (day 366 of a common year) is accepted and written as
  `26/12/31`, the clamp `-xmit` applies too; this is documented now.

## [1.6.6] - 2026-12-27

### Fixed
- **`ld370` no longer leaves a control section out of a load module** (#1052).
  A source with a statement in front of its first CSECT, an `EQU` for example,
  carries an empty private section; an empty CSECT has the same effect. The
  packer of the text records let such an empty section move the end of a text
  block back. Depending on where the block ended, a CSECT was then missing from
  the module (zero storage on MVS: S0C1 or wrong data), written twice, or a
  control record with a text length of 0 was written; one such module ended
  with S106-0F when it was loaded. `ld370` ended RC 0 and said nothing.
  Modules that were complete before are unchanged, byte for byte, with one
  exception: with `--sparse-text`, 1.6.5 could record the text of a CSECT under
  the ID of an empty control section. `ld370` now records it under the CSECT,
  so such a module differs although its text is the same. A module linked with
  1.6.5 or older can be affected: link it again.
- **`ld370` checks its text records before it writes anything.** A section
  that is not completely in them, text in two records or a record of length 0
  is now an error with RC 1, and no module is written.
- **A module with no text at all is an error.** When every control section is
  empty or common, `ld370` reports `no text` and ends RC 1, as the linkage
  editor does (`IEW0143`). Before, it wrote a module with an empty text record,
  or with no text record at all when there were only common sections.

## [1.6.5] - 2026-12-23

### Fixed
- **A 64-bit compare against zero no longer branches on the sign** (#1031).
  `tstsi` printed `LTR r,r` whatever jump followed, and `LTR` sets the
  condition code by the sign of the word. A `long long` compare that GCC
  splits into word compares reads a high word with `BH`/`BNH`/`BL`/`BNL`,
  the unsigned order masks, and for a word with its top bit set they came
  out wrong: `x <= 0xFFFFFFFF` was true for every `unsigned long long x >=
  2^63`, and at `-O1`, where GCC folds `c >= INT32_MIN && c <= INT32_MAX`
  into one unsigned compare, every `c` below -2^31 passed. The low word of a
  signed compare is read the same way: `(long long) 0x80000000 > 0` was
  false. A test ahead of an unsigned order branch is now `CL r,=F'0'`; ahead
  of `BE`/`BNE` and of the signed branches it stays `LTR`. Present in 1.6.3
  and 1.6.4 at `-O0`, `-O1` and `-Os`.

## [1.6.4] - 2026-12-22

### Added
- **`xmit370`: object libraries and aliases** (#954). `xmit370 create
  --binary` takes every file as raw fixed-length records, without translation
  — the shape of a library of object decks for the linkage editor's `SYSLIB`;
  ISPF statistics default to off there. `--alias ALIAS=MEMBER` adds an alias
  entry, and `--esd-aliases` makes every SD and LD name in a deck an alias of
  its member, which is how the linkage editor's automatic call finds a routine
  by an entry name. When names collide, an `--alias` beats an entry name, an
  entry name that is already a member's name makes no alias, and an entry two
  members define is an error until an `--alias` chooses. `extract --binary`
  writes members back byte for byte.

### Changed
- **`xmit370 list` and `extract` recognise alias entries** in any
  transmission, load libraries included (#954). `list` shows an alias as
  `alias of MEMBER` instead of decoding its user data as ISPF statistics, and
  `extract` no longer writes a second copy of a member under each alias name. Verified on MVS 3.8j: libraries received with `RECEIVE`, and the
  linkage editor resolved calls through aliases alone.

### Fixed
- **A signed byte compare no longer sign-extends its operands in place**
  (#1019). `cmpqi`'s signed path did `SLL`/`SRA 24` on both registers before
  the `CR` (or `C`), and neither register was the compare's to write: in
  `for (i = 0; i < n; i++) if (b[i] != (unsigned char)i)` the second operand
  was the loop counter, which never got past 127, so the loop did not end for
  `n > 128`; `(signed char)x < 5` with `x` used afterwards went on with the
  sign-extended `x`. Seen at `-O1`, `-O2` and `-Os` for the loop and at every
  level for the constant form, on MVS and CMS alike. The compare now biases
  both bytes by `X'80'` in the scratch area and compares them there
  (`STC`/`XI`/`CLI` against a constant, `STC`/`STC`/`XC`/`CLC` for two
  registers); both registers keep their value. Unsigned byte compares
  (`CLI`, `CLM`, `CLC`) were never affected.
- **`cc370`: page labels stay within eight characters past 999 pages** (#1012). The
  page number counts across the whole file and names each page's labels;
  `@@PGE`, `@@PGT` and `@@FEN` were five characters, so the thousandth page
  or function made `@@PGE1000` or `@@FEN1000`, nine, which as370 and IFOX00
  refuse (a compiler of 987 functions came to 1,022 pages). They are now
  `@@PE`, `@@PT` and `@@FE`, four characters like `@@PG`, which leaves room to
  9999. The labels are local equates, so object decks are unchanged.
- **`cc370`: a `short` result is compared as a `short`** (#960). The code
  generator keeps a `short` in a 32-bit register sign-extended and compares
  the whole register, but an addition, subtraction, negation, absolute value or
  decrement left the untruncated 32-bit result there, so
  `(short)(a + b) < 0` for `a = b = 20000` (a sum of -25536 as a `short`)
  came out false, at `-O0` as well as `-O1`. Each of these now re-extends its
  result (8 bytes more per operation; 11 places in the C library). Negation and
  absolute value also no longer overwrite their input register.
- **`as370`: a displacement outside 0 to 4095 is diagnosed** (#959). An
  absolute displacement was cut to twelve bits without a word, so `LA 2,-1`
  assembled to `4120 0FFF` and `LA 2,4096` to `4120 0000` at return code 0.
  It is now IFO208 at severity 8 with the instruction written as zeros, as
  IFOX00 does, in every instruction format with a storage operand, and the
  listing shows the value in six digits as IFOX00 prints it. In the same
  change, a `USING` whose base is a self-defining term (`USING 4096,9`) now
  covers absolute operands: `LA 2,5000` under it assembled with base 0 and a
  truncated displacement instead of `4120 9388`.
- **`as370`: a source longer than 131,072 statements is no longer cut off**
  (#955). The statement arrays had a fixed size and every store into them
  stopped at the limit without a word, so the rest of the source was dropped:
  symbols defined past the cut came out undefined, or, with none there, the
  assembly ended at return code 0 with a truncated object. The limit is now
  1,048,576 statements, and a source or macro expansion past it is return
  code 16 with a message.
- **`cc370`: a test of an integer sum or difference keeps its `LTR`** (#951).
  At `-O1` the compiler reused the condition code of `A`, `S`, `LCR` or `LPR`
  for a following sign or zero test and dropped the `LTR`. On fixed-point
  overflow those instructions set condition code 3, which says nothing about
  the wrapped result, so `((a - b) & 0x80000000u) != 0` returned 0 for
  `a - b == 0x80000000`, as did `(int)(a - b) < 0` and `a + b == 0` for a sum
  that wraps to zero. Unsigned arithmetic wraps by definition, so the test now
  always stays. Floating point, which has no condition code 3, is unchanged.
  Over libc370, 14 places gain one `LTR` each and nothing else moves.
- **`as370`: a malformed machine-instruction operand is diagnosed and the
  instruction zeroed, as IFOX00 does** (#946). The expression evaluator stopped
  at the first character it could not use and the rest of the operand was
  never looked at, so `LR 2,/` assembled to `1820` and `MVC 0(2,5)(4),W` to
  `D201 5000 ...`, both at return code 0 — a host build passed what the
  assembler on MVS rejects. Now, at severity 8, with the instruction written
  as zeros at its full length:
  - IFO170 for a `/` where a term belongs (`LR 2,/`, `LR 2,3//1`);
  - IFO234 for an operand that ends where a term belongs (`LR 2,3+`, `LR 2,)`);
  - IFO178 for anything after a complete operand (`LR 2,3)`, `MVC 0(2,5)(4),W`,
    `L 2,W(3)(4)`, `MVC W(4)X,W` — the last one used to be reported as an
    undefined symbol `X`).

  A leading `+` or `-` stays unary and `*` in term position stays the location
  counter. The assembler listing's ADDR1/ADDR2 columns on such a statement
  still show zeros where IFOX00 can print an address.

## [1.6.3] - 2026-10-14

### Fixed
- **`as370`/`dasm370`: `MVCK`, `MVCP` and `MVCS` encode their two registers**
  (#947). These three carry R1 and R3 in the second byte, written
  `D1(R1,B1),D2(B2),R3`. as370 took the R1 subscript for a length, wrote it
  minus one across the whole byte and never read R3: `MVCK 0(4,2),0(5),3`
  came out `D903 2000 5000` where the machine needs `D943 2000 5000`, at
  rc 0. A missing R3 now fails at severity 12, and an R1 or R3 outside 0-15
  at severity 8. dasm370 decoded the same byte as a length, so a disassembly
  now reads `MVCK 0(4,2),0(5),3` instead of `MVCK 0(68,2),0(5)`; the bytes
  reassemble unchanged either way. Assembler XF does not know these three
  instructions, so their encoding follows the Principles of Operation.
  `TPROT` was not affected.

## [1.6.2] - 2026-10-13

### Fixed
- **`ld370`: a common area of the name of a control section binds to the
  control section, in either order** (#941). When an object with `NAME COM`
  came after one with `NAME CSECT`, ld370 turned the CSECT into a common area:
  its text was dropped -- an initial value such as `DC F'100'` was gone -- and
  every reference went to an empty area, rc 0. A common before the CSECT was
  already right. Now the CSECT keeps its place and its data however the
  objects are ordered, as the IBM linkage editor does (measured: identical
  text). A common longer than the control section of its name is an error,
  as there (IEW0552): ld370 names both lengths, ends with rc 1 and writes no
  module.

### Documentation
- **Homebrew on Linux: "Broken pipe".** Homebrew 7 looks for macOS keychain
  credentials on Linux too, and that lookup sometimes ends `brew install`
  with "Broken pipe". The README and the User's Guide say what helps: set
  `HOMEBREW_GITHUB_API_TOKEN` to any GitHub token with read access, or run
  the command again.

## [1.6.1] - 2026-10-11

### Fixed
- **`install.sh` removes the macro files a newer LIBC/370 no longer ships**
  (#933). It copied the new sysroot over the old one and removed nothing,
  so after an upgrade to LIBC/370 2.8 the 118 system macros it used to
  carry stayed in `cc370/macros` and were found before maclib370's members
  of the same name, without a message. From LIBC/370 2.8.1 the release
  lists them (`share/libc370/sysmac-removed.txt`), and `install.sh` deletes
  those files before it copies the new sysroot in, naming how many. Only
  names on the list are touched. Homebrew and the `.deb`/`.rpm` packages
  were not affected.

## [1.6.0] - 2026-10-11

### Added
- **`as370` searches `<exedir>/../maclib370/macros`**, after
  `<exedir>/../macros` and `<exedir>/../libc370/macros`. That is where the
  SYS1.MACLIB and SYS1.AMODGEN of MVS 3.8j go when they are installed as a
  package of their own, so an installed as370 then assembles a program using
  any system macro with no `-I`. The directory comes last, so a macro of
  the C library and the prologue macros win over an IBM original of the same
  name; when it is absent, nothing changes. It has a reserved place in the
  search path like the other two.
- **maclib370 is installed with CC/370.** The `.deb` depends on
  `maclib370 (>= 1.0.0)` and the `.rpm` requires it; the Homebrew formula
  depends on `mvslovers/tap/maclib370` and links it in as
  `cc370/maclib370`; `install.sh` installs its latest release into
  `$PREFIX/cc370/maclib370` (`MACLIB370_VERSION=` names one, `NO_MACLIB370=1`
  leaves it out). maclib370 depends on nothing. A program using a system
  macro such as `TIME` now assembles with no `-I`.

### Fixed
- **`cc370`: `strstr` and `strpbrk` with a one-character literal search for
  the right byte** (#916). At `-O1` the compiler turns `strstr(s, "}")` and
  `strpbrk(s, "}")` into `strchr(s, c)`, and took `c` as the host (ASCII)
  value of the character instead of its EBCDIC one: `"}"` searched for
  X'7D', a quote in CP037, instead of X'D0'. Every one-character needle
  whose ASCII and EBCDIC codes differ was searched for wrongly, without a
  diagnostic. The byte now goes through the same translation as every other
  character constant. Code built with an earlier release that uses this
  pattern needs a rebuild.
- **`as370`: `A(name)` relocates against the section that holds `name`, even
  when `V(name)` also made it an external reference** (#919). A name both
  called through `V(name)` and defined in the same assembly (typically as an
  `ENTRY` in a second CSECT) kept the external reference's ESD id, in either
  order, and an `A(name)` was relocated against it. The constant already
  holds the label's address, so the linkage editor added that address a
  second time: measured with IEWL on MVS, X'1404' where IFOX00's deck gives
  X'0A02', and ld370 links the same. The text was byte-identical and the
  return code 0. A `V(name)` still relocates against the external
  reference. Measured on 184 generated programs: 7 had such a constant, and
  all 184 decks now match IFOX00's. Across the 5,528 modules of the MVS 3.8j
  tree no deck changed.
- **`as370`: a macro library beyond the limit is an error, and the
  toolchain's own libraries are always searched** (#918). `-I` and
  `AS370_MACLIB` together name at most 16 directories. A further
  `AS370_MACLIB` entry was dropped without a word, so its macros were
  undefined; a 17th `-I` left its directory to be read as a second source
  file, rc 16 under a message about the wrong thing; and 16 entries pushed
  `<exedir>/../macros` and `<exedir>/../libc370/macros` out of the path.
  Now the directory beyond the limit is named, the run ends with rc 16 and
  writes no object, and the two built-in libraries keep places of their own.

## [1.5.0] - 2026-10-07

### Added
- **`-mrent` and `-Wwritable-data`: writable data in a reentrant module is
  reported by the compiler** (#885). A reentrant load module is one copy
  shared by every task that LINKs it, and cc370 keeps a C `static` or a
  non-const global in the module itself, so such a definition is shared,
  unsynchronised state. Under `-mrent` every definition that is not `const`
  warns -- globals, `static` at file scope and inside functions, and
  `const volatile` objects; `extern` declarations and string literals do
  not, and `-fwritable-strings` warns once. `const char *p` is writable (the
  pointer is), `char *const p` is not. `__stklen` is exempt: the startup
  reads it as the stack size. The warning is on by default under `-mrent`,
  an error under `-Werror`, and `-Wno-writable-data` switches it off.
  `-mrent` changes no generated code. A build tool that marks a module
  RENT passes `-mrent` to every translation unit of it; code that automatic
  library call pulls from a library was compiled without it and is not
  checked.
- **The manuals are attached to the release.** ML01-0001 (User's Guide)
  and ML01-0002 (Command Reference), Draft edition, are built from the
  tagged sources and attached as `ml01-0001-0.pdf` and `ml01-0002-0.pdf`,
  listed in `SHA256SUMS` (#893).

### Fixed
- **A compound literal at file scope is emitted** (#890). `static int *p =
  (int[]){1, 2};` compiled to `DC A(@V2)` with no `@V2`, and as370 stopped
  with rc 8, at every optimization level. The literal is a deferred static
  that is written only when a reference marks its name, and the back end
  renamed static variables to `@Vn` without moving the name the reference
  is checked against. It now does; the same mechanism had also dropped a
  static table referenced only from a global pointer under
  `-funit-at-a-time`. Under `-mrent` a writable compound literal warns as
  "a compound literal", and a `const` one, such as `(const int[]){1, 2}`,
  does not. Nothing else in the generated code changes: 824 sources across
  the ecosystem compile to identical output.
- **`ld370 --help` no longer says a bare member packs at entry 0** (#896).
  Since 1.3.0 (#850) a bare member's entry is `--entry NAME`, else `@@CRT0`,
  looked up in its CESD; the manual page already said so.
- **`ld370` checks the member name it writes** (#895). The name from `-o`
  is the base name up to the first period (`-o upcase.lm` is `UPCASE`), but
  the validity check cut at the last one: `-o app.v1.lm -xmit` was refused
  as `APP.V1` although `APP` would have been written. Both now use the same
  name. A name longer than eight characters is still refused, not cut.
- **`ld370 --pack` refuses a link input instead of dropping it** (#894). An
  object deck or archive named before `--pack` went into the link list,
  which a pack ignores: `ld370 A.iebcopy --pack B.iebcopy -o lib -xmit`
  ended with rc 0 and a library holding B alone. `--pack` with no member
  linked the other operands instead, and `-l`/`-L` were searched for
  nothing. Every operand after `--pack` is a member; any input file named
  before `--pack` (a member to pack included), `-l` or `-L` on a `--pack`
  command, and a `--pack` naming no member, are now refused with rc 2,
  naming the operand, and nothing is written.
- **`install.sh` names a failed GitHub API call instead of reporting "no
  libc370 release fits"** (#879). When the API's rate limit (60 requests an
  hour per address) was used up, the release list came back empty and the
  script said that no libc370 fitted, installed cc370 alone and ended with
  rc 0. Since 1.4.0 a link needs libc370, so the result was a compiler that
  could not link, with a message pointing at the wrong problem. Every API
  call is now checked: a rate limit is named with the minutes until it
  resets, any other HTTP status and a failed connection likewise, and the
  script ends with rc 1. "No release fits" is kept for a list that was read
  and had no match. `GITHUB_TOKEN` is sent to the API when set, and a
  release list on one line is read whole. Run by zsh (`| zsh`), the script
  skipped libc370 with the same message, because zsh does not split words;
  it now turns that on. The 1.4.0 release's `install.sh` asset was replaced
  with this version on 2026-10-05 (and its `SHA256SUMS` line with it); the
  toolchain archives and packages were not changed.

## [1.4.0] - 2026-10-05

### Changed
- **The link no longer names `crt0.o`; it needs libc370 >= 2.3.0**
  (libc370#159). Since libc370 2.3.0 the startup `@@CRT0` is a member of
  `libc.a`, and `main`'s stub refers to it, so the automatic library call
  pulls it like any other routine. The driver's startfile is empty, and the
  packages require libc370 2.3.0 (`.deb` Depends/Breaks, `.rpm`
  Requires/Conflicts). With an older libc370 a `main` would not link.
  `@@CRT0` no longer has to sit at offset 0: the directory's entry points to
  it, and `ld370 --pack` takes a bare member's entry from its CESD (#850).

The manuals ML01-0001 and ML01-0002 (Draft edition) and their `SHA256SUMS`
lines were added to the 1.4.0 release on 2026-10-07. That addition changed
no other asset; the `install.sh` asset had been replaced on 2026-10-05 (see
[Unreleased]).

## [1.3.1] - 2026-10-05

### Fixed
- **cc370: weak definitions are exported, and a weak name may be defined
  after it is used** (#872). Both were broken in 1.3.0.
  - A weak definition was compiled but not exported (`ENTRY=NO`, no LD), so
    nothing could link to it. It is now exported like the ordinary
    definition it is.
  - A name declared weak, used and then defined in the same file got its
    `WXTRN` at the first use, and the definition then failed with IFO196,
    rc 8. The `WXTRN` is now written at the end of the assembly and only for
    a weak name that stayed undefined; measured on IFOX00, a `WXTRN` after
    the V-cons gives the same WX entry.

## [1.3.0] - 2026-10-05

### Added
- **cc370: weak references** (`__attribute__((weak))` on a declaration).
  - A weak reference becomes a `WXTRN` (ESD type WX), written ahead of the
    first reference. Unresolved it is 0 (`if (f) f();`), and automatic
    library call does not pull a definer for it -- IEWL's rule, which ld370
    already followed.
  - An unreferenced weak declaration produces nothing.
  - MVS has no weak definition: one is compiled as an ordinary definition and
    warns with `-Wweak-definition` (on by default, so an `-Werror` build
    stops; `-Wno-weak-definition` switches it off).
  - `__CC370_WEAK__` is predefined, so a library can test for the feature
    rather than for a version.
- **as370: `COM`, `DXD`, `CXD` and Q-type constants** (#810, #229). They were
  the last Assembler XF statements and constant types it lacked: `COM` and
  `DXD` were undefined operation codes, `CXD` and `DC Q(...)` "not
  implemented".
  - `COM` opens a common section (ESD type CM): its own counter from zero, can
    be resumed, holds no text, and its symbols relocate against it.
  - `DXD` defines an external dummy section (XD) with the length and alignment
    of its operands.
  - `CXD` reserves a fullword that is not punched, with an RLD entry of type 3.
  - `Q(name)` gives an RLD entry of type 2 against the DXD or DSECT it names;
    a DSECT named this way becomes an XD. IFO231 is reported for a name not yet
    defined and IFO207 for one that is neither.
  - Decks and listings were measured on IFOX00 and are byte-identical up to the
    END card.
  - **ld370 does not handle pseudo registers yet:** they stay unresolved (#76).
    Common sections are allocated since #837.
- **as370: IFO203** (#776), severity 4, for a fixed-point or Y-type constant
  that does not fit its field: `F'2147483648'`, `H'65535'`, `FL1'128'`,
  `Y(32768)`. The signed range of the field decides, A-type is never flagged,
  and the bytes stay the low-order ones as before. Measured on IFOX00: as370
  flags the same 27 values in `as370/tests/ifo203.s` (`FE9'3'` since the
  exponent modifier, #782).

### Changed
- **cc370: trigraphs under every `-std`** (#832). They were on by default
  and off under `-std=gnu89`/`gnu99`, so `"x??!y"` was `x|y` in one build and
  `x??!y` in another. They are now always on (the library spells `||` as
  `??!??!`); write `?\?!` for a literal `??!`.
- **cc370: `-mpickax` is gone** (#834). It set a flag nothing read.
- **cc370: `-pipe` is accepted and ignored** (#831). As370 reads a file, so
  `-pipe` failed rc 2 with no object; the output is the same without it.
- **cc370: `#pragma map` and `#pragma linkage` warn that they have no effect**
  (#830). Both were dropped silently, so the external name stayed cc370's
  own; use `__asm__("NAME")`.
- **`-v` is verbose and `-V` the version, in every tool** (#811). **Read this
  first:** `as370 -v` and `dasm370 -v` used to print the version and now turn
  on verbose output. Use `--version` or `-V` instead.
  - as370 `-v`: the macro search path, each macro with the file it came from,
    and the summary line even on a clean assembly, all on stderr; the deck is
    unchanged.
  - dasm370 `-v`: the section read, with its origin, length, RLD and LD entries.
    dasm370 now asks as370 for its version with `--version`.
  - ar370: a trailing `v` (`rcv`) names each member written, as GNU ar does.
  - `-V` is new in as370, dasm370 and cmplmd370, and `-h` in as370 and dasm370,
    so every tool takes `--version`/`-V` and `--help`/`-h`.
  - The cc370 driver as well: `-V` prints the version and `-h` the usage. Its
    `-v` stays GCC's verbose mode. `--version` is now the one line
    `cc370 <version> (<commit>), based on GCC 3.4.6`, without GCC's copyright
    and warranty lines. GPLv2 asks for that announcement only from a program
    that reads commands interactively; the licence is in `COPYING`.
  - The driver refuses `-b` and `-V<version>` (#833). In GCC they start another
    installed driver: `cc370 -bogus` tried to run `ogus-gcc-1.2.0`.
- **The eyecatcher in front of `main` names cc370** (#813). A program's
  `main` module carried `DC C'GCCMVS!!'`, after the compiler cc370 descends
  from; it is now `DC C'CC370',AL1(major,minor,patch)` -- in a dump
  `C3C3F3F7F0 010201` for 1.2.1 -- so a module shows which cc370 built it.
  Same 8 bytes, `@@MAIN` still at offset 8.

### Fixed
- **as370 writes no object on a wrong command line** (#822).
  - An invalid option or a second source file ended rc 16 and still wrote
    the object. The assembly still runs and reports, but no object is
    written.
  - `-a=FILE` that cannot be written fell back to stdout at rc 0. It is now
    rc 16 ("cannot write listing"), checked before the assembly.
  - Diagnostics name `IFO177`, `IFO178`, `IFO224` and `IFO236`, where four
    of them said `ERR` -- IFOX00's internal label for the same number.
- **ld370 leftovers of #807** (#821).
  - `--pack` warns that `--warn-shadow` is ignored and refuses `--include`.
  - A `--pack` input that is not a load module (a C source, say) is rc 2,
    where it was warned about as a bare module and then failed rc 1.
  - Write errors carry the `ld370:` prefix.
  - An unwritable `--map`, `.xmit` or `.iebcopy` is reported before the member
    is written, so no member is left behind.
  - The return codes follow one rule: rc 2 when the command line is wrong
    whatever the files hold, rc 1 when a file or the link fails. A name used
    twice in a library (a member, or an alias naming the member or given
    twice) and more than 32 archives are therefore rc 2; a library or
    member not found, a file that is not an archive, and a member with a
    block larger than `--blocksize` stay rc 1.
- **idrdump370 decodes the linkage-editor and translator records** (#809).
  - LKED: program, version, modification, date and time (`5752SC104 V03 M08
    date=26170 time=045427`), where it printed stray characters.
  - Translator: each translator with its level, date and the sections it
    applies to.
  - `--json` lists an empty HMASPZAP record too, so `idr` and `records` agree.
  - `--csect` filters the HMASPZAP and IDENTIFY entries only; the
    linkage-editor and translator records are always shown.
  - A file that is not a load module is a format error, rc 2.
- **cmplmd370 pairs unnamed and empty sections** (#809).
  - Private code (an unnamed section) paired only when a single one was left
    over, so a module linked from several C objects compared with ITSELF was
    "not in the reference" throughout. An unnamed section now pairs by its
    first entry point and is reported under it, as `(ADDUP)`.
  - The entry-point pairing works both ways: a named section, such as the SD
    of `cc370 -mcsect`, also pairs with the unnamed section that owns the
    same entry.
  - An empty section is left out of the comparison.
  - A refusal (`--csect` naming no section, an incomplete image, nothing to
    compare) comes before
    anything is written to stdout; `--json` keeps its shape and `--difout`
    still carries every range.
  - The usage calls the operands NEW and REFERENCE, each an object deck or a
    load module.
- **cc370 `-mcsect` no longer opens an empty private-code section** (#809).
  `COPY PDPTOP`'s absolute EQUs ahead of the CSECT card opened one, as they do
  on IFOX00. The CSECT card now comes first and is resumed after the COPY. The
  text is unchanged.
- **ld370's bare-member warning prints the entry point in six hex digits**
  (`entry 000026`), as file370 does.
- **dasm370 details** (#809).
  - A file that is neither an object deck nor a load module is refused with
    rc 16 ("not an object deck or a load module"), where it used to be taken
    for an incomplete module, rc 2.
  - Called with no arguments, it prints the usage on stderr and ends rc 2, as
    cmplmd370 and idrdump370 do.
  - A common (CM) section is neither listed nor disassembled; `--csect` on one
    says it holds no text.
  - In a linked module, a section's first instruction was named after an entry
    point of another section that sits at module address 0 (`@@CRT0`). Labels
    now come from the section's own entries only.
  - The usage no longer lists `--reach` and `--reach-OLD`, which are refused;
    `--reach-OLD` is now an unknown option.
  - The usage and the messages carry no issue numbers or corpus statistics.
  - The man page gives the JSON schema as `dasm370-repair/3`.
- **ld370 `--pack` takes a bare member's entry point from its CESD** (#850).
  A bare load module (one not linked with `-iebcopy`) was always packed with
  entry 0, and `--entry` was ignored. That held only while `@@CRT0` came first
  in the module. Now `--pack` uses the address of `--entry NAME`, or of
  `@@CRT0`, in the member's own CESD. A name it does not find is refused with
  rc 1, and a module without `@@CRT0` keeps entry 0, warned as before. A packed
  bare member is now identical to the direct `-iebcopy` link of the same module.
- **ld370 allocates common sections** (#837). A CM section was placed at
  origin 0 of its object, on top of the object's first section, and was not
  counted in the module length, at rc 0. Now, as with IEWL, each common name
  becomes one area as long as its longest contribution. These areas follow
  every object on doubleword boundaries, carry no text, and count in the module
  length. Measured with IEWL on two objects sharing a common section of
  different lengths: CESD, control, text and RLD records are identical.
  `--xref` lists the address constants that point at a common section, as
  IEWL's cross-reference does (#845).
- **as370: COM and DXD names in address constants** (#840).
  - `A(BLK)`, `A(BLK+4)` and `=A(BLK)` on a COM section's own name got their
    value and no RLD entry at rc 0. They now relocate against the CM entry, as
    a field inside the section already did.
  - A `=Q(PR)` literal got no RLD entry; it now gets the same type-2 entry as
    `DC Q(PR)`.
  - A DXD name in an A-con is a dummy-section term, as on IFOX00: `A(PR)` is
    IFO158.
  - The ESD page of the listing printed an ER that shares its name with a
    section under the section's id.
- **as370: IFO204** (#840). A relocatable A-type constant of 1 or 2 bytes, or a
  Y-type of 1, was assembled with an RLD entry of that length at rc 0. IFOX00
  rejects it: severity 8, value 0, no RLD entry.
- **The cc370 driver** (#808):
  - An as370 warning (return code 4) no longer fails the command and deletes
    the object. 8 and above still do.
  - `-c`/`-S` with several sources and `-o` is refused. It used to run one
    cc1 over all of them and write one combined output.
  - `--target-help` prints cc1's target options with rc 0. It used to pass
    the option to as370 and ld370, which refused it, and then try a link.
  - `-flinker-output=` takes `xmit` or `iebcopy` and refuses anything else,
    on a link of objects alone as well.
  - `-print-libgcc-file-name` names `libcc370rt.a`.
  - `--help` sends bug reports to the cc370 issue tracker.
  - A reference whose 8-character external name collides with another name
    of the same unit, defined or referenced, is warned like two definitions
    already were.
  - `make test-driver` runs these checks on an installed tree.
- **as370 relocates negative and mixed-sign address terms right** (#824).
  `A(-SECT)`, `A(-EXT)` and `AL3(-EXT)` got a positive RLD entry, and
  `A(EXT-SECT)`, `A(-SECT+EXT)`, `A(SECT-EXT)` none at all, so a module
  linked from them held wrong addresses with no diagnostic. A unary minus
  now counts, and an external reference is a relocation target of its own:
  one entry per term, in its own direction, as IFOX00 writes them.
- **xmit370 checks what it used to take or cut silently** (#804). A derived
  member name longer than 8 characters was cut (`verylongname.txt` became
  `VERYLONG`); it is refused with the `--member` hint. `--member` names and
  `--userid` are upper-cased, and a userid over 8 characters is refused.
  `--recfm f` takes the record length as block size and refuses another;
  an impossible `--stats-date` is refused, not normalised; a non-numeric
  `--tabs`, `--lrecl` or `--blocksize` is refused. `list`/`extract` on a
  file that is not a transmission say so (rc 1 was silent). `--latin1` on
  a UTF-8 file warns. An option given to a command it does not belong to is
  an error, `--help`/`--version` work anywhere, and INMR03's INMRECFM is
  named -- the same decoding as file370's, which now shows FB (not F) and
  INMR01's INMNUMF.
- **ld370 refuses what it used to take silently** (#807). A file that is not
  an object deck linked at rc 0 into an empty member; it is refused with
  rc 1. An unknown option, or an option given last without its value, was
  taken as an input file; both are rc 2, and `--help`/`-h` and `-V` are new.
  A member name from `--name` or `-o` that is not a valid MVS name was
  accepted or cut (`verylongname` became `VERYLONG`); where it reaches a
  directory or the map it is refused. `--ac` above 255 (300 stored as 44)
  and a non-numeric `--blocksize` are refused. `--pack` names an XMIT, an
  archive or an object deck given as a member, refuses `--name`, and warns
  that `--sparse-text`/`--allow-unresolved` do not apply. A dropped duplicate
  CSECT is named in a note (rc unchanged, as IEWL's). The LKED IDR carries
  the toolchain's version, not V01 M00, and `-v` counts an LR as an LR.
- **file370 reads source libraries and large transmissions right** (#806).
  The directory of a source library (as `xmit370 create` writes it) was
  decoded as a load library's, its ISPF statistics shown as entry point,
  length and attributes; COPYR1's RECFM now decides, and the heading names
  it. Data of a transmission past 4 MB was cut without a word; it is kept
  whole. `--json` over several files is one JSON array (one file still one
  object), names are escaped, an object deck carries its ESD as a load
  module carries its CESD, and any other file reports its format;
  `--json` implies `--csects`. INMR03's record format is named, `-` reads
  standard input, and a text file beginning with a space or `@`..`O` is no
  longer taken for a load module.
- **ar370 no longer drops or cuts anything silently** (#805). More than 2048
  objects or 16384 symbols were dropped at rc 0; they have no limit now. A
  member name longer than 15 characters was cut to 16 bytes; it goes into a
  GNU `//` long-name member, which ld370 already reads, and a name longer
  than 63 characters is refused. Only object decks are stored -- a source
  file or an archive given as input is an error. The operation is matched
  whole (`ar370 --version x` created an empty archive `x`); `--help`/`-h`
  and `-V` are new. `t` lists member names without the trailing `/` and
  names the member behind every symbol. `rc` replaces an existing archive;
  the manual now says so.
- **as370: an open-code MNOTE substitutes its variable symbols** (#799).
  `MNOTE 1,'X=&X'` printed `X=&X`; it is now listed as written, followed by
  the generated statement `1,X=ABC` with its `+`, and the message is on that
  one -- as IFOX00 lists it. MNOTEs inside macros were never affected.
- **as370: floating-point range and modifier limits** (#783). `E'1E76'` was
  silent with a wrapped characteristic; IFOX00 says IFO201 and writes 1.0,
  because a value exponent plus modifier outside -85..75 is taken as zero
  (ifnx5f). A characteristic outside 0..127 (`E'7.3E75'`, `E'1E-80'`) is
  IFO239 and the constant all zeros; a scale or exponent modifier outside
  DCTABLE's limits is IFO200 / IFO201 and taken as zero. All severity 8,
  measured on IFOX00 (`as370/tests/dcfperr.s`).
- **as370: the scale and exponent modifiers on E, D and L** (#761). `DS2'1.5'`
  was written normalised (`41180000…`); it is `43001800…`. The fraction is
  rounded at its normalised precision, shifted right S hex digits with the
  characteristic raised by S, and the shifted-out digits are dropped;
  IFO202 (severity 8) when no bit of the fraction is left, as ifnx5f tests
  it. `En` adds to the value's exponent. Measured on IFOX00
  (`as370/tests/dcmod.s`, `as370/tests/dcscale.s`).
- **as370: the exponent modifier on F and H** (#782). `FE9'2'` assembled as
  2; it is 2E9. The value is mantissa x 10**(value exponent + modifier) x
  2**scale in exact arithmetic, rounded half away from zero, the exponent
  before the scale -- all measured on IFOX00 (`as370/tests/dcmod.s`). A value
  exponent alone (`F'1E2'`) is honoured too, on the DC and the literal path.
  `FE9'3'` now gets the IFO203 that #780 had left open.
- **as370: a macro's LCLx no longer overwrites a global** (#786). A name
  declared GBLx anywhere was global in every context, so a macro's `LCLA &M`
  wrote and reset the open code's global `&M`. IFNX5M lost 384 bytes of its
  opcode table at rc 8; it is now identical to IFOX00, and nothing else in
  the 5,528-module tree moved.
- **A fullword constant is emitted signed** (#776). The words of a floating
  constant reached the backend unsigned on a 64-bit host, so the low word of
  `1e32` came out as `DC F'3558193243'`, which IFOX00 flags IFO203 (rc 4).
  Now `DC F'-736774053'`: the same bits, so the deck does not change. Of
  libc370's 724 C sources only `strtod.c` was affected.

## [1.2.0] - 2026-10-04

### Added
- **A second sysroot** (#726): besides its own `cc370/{include,lib,macros}`,
  cc370 searches `cc370/libc370/{include,lib,macros}` -- headers in cc1,
  `crt0.o` and `-lc` through the driver, macros in as370 -- after the tree's
  own. A libc370 kept in its own tree can be linked in with one symlink;
  the Homebrew formula moves to that with this release, so a file a later
  libc370 adds no longer needs `brew reinstall cc370`. `make test-sysroot`
  (part of `make test-cc370`) checks all four with a stand-in libc370.
- **Homebrew** (#699): `brew trust mvslovers/tap`, then
  `brew install mvslovers/tap/cc370` from the tap `mvslovers/homebrew-tap`,
  on macOS and Linux (Homebrew 7 refuses a dependency from an untrusted
  tap); it depends on
  `mvslovers/tap/libc370` and links libc370's sysroot into its own tree.
  `release.yml` renders the formula (`packaging/homebrew/`) and pushes it to
  the tap with a deploy key held in the `release` environment (v* tags
  only); `homebrew.yml` then installs it from the tap on all four hosts. A
  file a later libc370 adds is seen after `brew reinstall cc370` until cc370
  searches a second sysroot (#726).
  With this release the formula links libc370 with one symlink, and that
  restriction is gone (#732).
- **as370: `TPROT` and `IPTE`**, in the formats IFOX00 gives them (#56,
  measured against IFOX00): TPROT is SSE `D1(B1),D2(B2)`, IPTE the
  S-format `D2(B2)` -- not RRE.
- **as370: `S'` and `I'`** are evaluated in conditional assembly (#258); every
  value confirmed against IFOX00.
- **ld370: `--entry` seeds automatic library call** (#107), so the CRT can live
  inside an archive: an entry still undefined after the fixpoint is pulled by
  name.
- **New as370 diagnostics, as IFOX00 raises them:** IFO025 for an
  out-of-sequence card under ISEQ (#128), IFO043 for a macro prototype named
  after an operation (#297), IFO254 for an ill-formed second operand of END
  (#441), IFO085 for a library member without a MACRO header (#427), IFO168
  for an expression of more than 20 terms (#272), IFO211 for an S instruction
  with a second operand (#56), IFO123/IFO124 for `S'`/`I'` without a scale
  (#258).
- **ld370 warns when two explicit objects define the same entry** (#478), as
  IEWL does (IEW0241); the first definition is kept, as before.

### Changed
- **ld370 links modules neither RENT nor REUS by default** (#100) -- IEWL's
  default (a plain IEWL link lists ATTR `03F2`); until now every module was
  marked RENT+REUS unless told otherwise. That claim had consequences: a
  server that loads a module once shares one copy of a RENT module between
  concurrent requests (measured on MVS: use count 3), and cc370 keeps
  writable statics in the CSECT. **A module that declares no attributes is
  now linked with neither RENT nor REUS; declare them** with `--rent`,
  `--reus` and `--refr` -- orthogonal, so IEWL's RENT is `--rent --reus`.
  `--norent`/`--noreus` are still accepted and now change nothing on their
  own. A `--pack` of a pre-built `-iebcopy` keeps that member's own
  attributes.
- **ld370 keeps the first definition of a duplicate CSECT** (#102), as IEWL
  does: the later copy is dropped with its text, space, RLDs and entries, and
  the sections after it move up, as in IEWL's layouts (measured on MVS).
  Until now the last copy won and every copy's text stayed in the module.
- **dasm370 names every section of a multi-section deck on stderr** (#439),
  and returns rc 4 when the section it took is empty while another is not.
- **xmit370: the unloaded form declares at least BLKSIZE 296** (#118), so a
  RECFM=F library with BLKSIZE 80 RECEIVEs (measured on MVS; 288 is refused).

### Fixed
- **Nested functions** (#686): the static chain was passed in R10, which every
  prologue reloads with the page table, so a nested function read its parent's
  variables through the wrong address -- silently. It is now R0; the
  trampoline no longer clobbers R14, its label fits in 8 characters, and it is
  copied with `memcpy`. Measured on MVS.
- **xmit370: INMR02 #2 INMRECFM is 4802** (#117), as every real transmission
  carries (a RECEIVE on MVS accepts it).
- **as370: the return code no longer depends on the 128-entry diagnostic
  lists** (#86); `MNOTE 0` counts among the flagged statements (#682);
  `BRXH`/`BRXLE` are undefined operation codes, as in IFOX00 (#56).
- **`make test-corpus` builds its baseline again** (#744).

## [1.1.1] - 2026-10-03

A packaging release: the prebuilt toolchains are stripped. The compiler, the
runtime and the macros are unchanged, so nothing changes for libc370 or for
what compiles and links.

### Changed
- **The release binaries are stripped** (#718): `make dist` strips the
  driver, `cc1` and the tools after installing the tree, so the release
  tarballs and packages carry no symbol tables or debug info; the Linux smoke
  test fails on an ELF binary that is not stripped. `make install` is
  unchanged and keeps them for development.

## [1.1.0] - 2026-10-03

**The compiler takes over its runtime.** The helper routines its code calls
and the prologue macros its assembler output needs now ship with cc370
instead of libc370, so cc370 assembles its own output without libc370, and
the two projects no longer have to release in lockstep when a helper changes.
libc370 2.1.0 is the matching release: it drops its copies and requires
`cc370 >= 1.1.0` (checked at compile time through `__CC370__`). From this
release cc370 is also published prebuilt for Linux and macOS.

**Upgrading:** the cc370 driver links `-lcc370rt` itself; a build system that
calls ld370 directly must link `-lcc370rt` ahead of `-lc` before it moves to
libc370 2.1. An installed libc370 2.0 keeps working with cc370 1.1.0: the
runtime is linked first and wins over its copies.

### Added
- **Prebuilt releases** (#523): `cc370-<v>-{linux-amd64,linux-arm64,
  darwin-arm64,darwin-amd64}.tar.gz` (the Linux ones statically linked
  against musl), `.deb` and `.rpm` for both Linux arches, `install.sh`
  (cc370 plus a matching libc370 into `~/.local`) and `SHA256SUMS`, built and
  smoke-tested by `.github/workflows/package.yml` and attached by
  `release.yml`. The packages depend on `libc370-dev`/`-devel >= 2.1.0` and
  break/replace (RPM: conflict with) older ones, whose macro files cc370 now
  ships (#688). `make dist` builds the tarball for the host.
- **`libcc370rt.a`, the compiler runtime** (#687): the routines cc370 itself
  emits calls to, as libgcc is to gcc -- 64-bit multiply, divide and negate,
  float <-> long long conversions, the popcount/parity/clz/ctz/ffs builtins.
  Moved from libc370 unchanged, same external names. New in it: the
  `-ftrapv` helpers (`@@ADDVDI @@SUBVDI @@MULVDI @@MULVSI @@NEGVDI`, which
  abort on overflow) and `__ffssi2` (`@@FFSSI2`), which `__builtin_ffs(int)`
  now calls instead of libc's `ffs()`. Installed as `<sysroot>/lib/libcc370rt.a`;
  the driver links `-lcc370rt` ahead of `-lc`, so it wins over the copies
  libc370 before 2.1 still carries. A build system that calls ld370 itself
  links it the same way, when the file exists.
- **The prologue macros ship with cc370** (#688): `PDPTOP`, `PDPPRLG` and
  `PDPEPIL`, the members every `.s` the compiler writes depends on, install
  into `<sysroot>/macros` with the compiler, so its output assembles without
  libc370. `PDPPRLG` and `PDPEPIL` no longer call the IBM macros `SAVE` and
  `RETURN`; they write out the same instructions, and no object deck moves
  (`make test-macros`). libc370 2.1 stops shipping them (libc370#313).
- **`__CC370__`, the compiler's version as a number** (#704):
  `MAJOR*10000 + MINOR*100 + PATCH`, so 1.1.0 is `10100`, with
  `__CC370_MAJOR__`, `__CC370_MINOR__` and `__CC370_PATCH__` beside it. A
  library requires a minimum compiler with
  `#if !defined(__CC370__) || __CC370__ < 10100` (libc370#315). 1.0.0 does not
  define it, so a missing macro means 1.0.0 or older.

### Fixed
- **ld370 names a missing input object** (#519, #713) instead of ending the
  link at rc 1 with no message: `ld370: cannot open PATH: <reason>`.

## [1.0.0] - 2026-10-02

The first release: the toolchain as it already stood, given a version a
project can name. A libc370 release can now require `cc370 >= 1.0.0` instead
of a commit, and a build system can pin it.

### Added
- **The toolchain**, as it stands on `main`:
  - `cc370` — the driver and C → i370 HLASM compiler, a GCC 3.4.6 fork for
    MVS 3.8j (`-O1` validated, `-Os` experimental).
  - `as370` — host-native Assembler XF (IFOX00) clone: object decks and the
    `-a` SYSPRINT listing.
  - `ld370` — host-native linker (replaces IEWL) with automatic library call,
    and the `-iebcopy` / `-xmit` host-to-MVS transport.
  - `ar370` — static archives with an ESD symbol index for `ld370 -l`.
  - `file370` — inspector for every format the toolchain reads or writes.
  - `xmit370` — TSO TRANSMIT files holding a source PDS, created, listed and
    extracted on the host.
  - `dasm370`, `cmplmd370`, `idrdump370` — disassembler, load module
    comparison and IDR dump.
- **A version for the toolchain** (#523): the `VERSION` file is its one
  source, for the install paths and for what every binary reports.
  `--version` on every binary (`-v` stays on `as370` and `dasm370`, `-V` on
  `file370`, `xmit370` and `idrdump370`); the commit gains `-dirty` when the
  tree had uncommitted changes, and reads `unknown` outside a git checkout.
- `make test-version` checks that every binary reports the same version and
  the commit the tree is at.
- `cc370/tests/helpers.sh` (#685), part of `make test-cc370`: every runtime
  helper the compiler can emit is named as expected and links against the
  sysroot. The six that do not link yet (`__builtin_ffs` and the five
  `-ftrapv` helpers) are expected failures against #687.
- A release workflow: a `v*` tag builds the tools and the compiler, runs the
  suites, checks that `VERSION` matches the tag and publishes the release
  notes from this file.

### Changed
- `cc370 --version` and `cc370 -v` print the version and commit instead of
  the build date; the tools no longer print a fixed `V1.0` and the build date.
- The GCC version string reads `3.4.6 - cc370 1.0.0` (was
  `3.4.6 - cc370 version 2.0`, which no release ever carried).
