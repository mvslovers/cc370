# Third-party content

Everything in this repository that is not written by this project: what it is,
where it comes from (project, commit or release), under which licence, and
where it lies in the tree. The licence column says what the files themselves
state. Where a file states none, the entry says so and grants nothing.

Checksums stay in the README next to the files; each entry links to it.

The tools (`as370`, `ld370`, `ar370`, `file370`, `xmit370`, `dasm370`,
`idrdump370`, `cmplmd370`, `common/`, `runtime/`) and the books under
`docs/books/` are written here and are not listed.

## The compiler: the GCC fork

| | |
|---|---|
| What | GCC 3.4.6, slimmed to the i370 target: `cc370/gcc/` (compiler), `cc370/libiberty/`, `cc370/intl/`, `cc370/include/`, `cc370/config/` and the build scripts at the top of `cc370/` |
| Origin | a snapshot of `mvslovers/i370-gcc`, branch `feature/ebcdic-char-constants`, commit `0710af0c`. That tree descends from the gccmvs / [i370-gcc](https://github.com/linas/i370-gcc) line; see "Provenance" in `README.md` |
| Licence | GNU General Public License, version 2 or later (`COPYING`, `cc370/gcc/COPYING`) for the compiler. GNU Library General Public License, version 2 or later (`cc370/COPYING.LIB`, `cc370/gcc/COPYING.LIB`) for the files whose header says so, among them files of `cc370/libiberty/` and `cc370/intl/`. A few files carry other terms in their header: BSD (The Regents of the University of California) in `cc370/gcc/gmon.c` and several files of `cc370/libiberty/`, public domain in other files of `cc370/libiberty/`, X Consortium (MIT style) in `cc370/install-sh`. Several runtime sources (among them `cc370/gcc/libgcc2.c`, `crtstuff.c`, `libgcov.c`, `unwind-dw2.c`) carry the GPL with the Free Software Foundation's added permission to link the compiled file into other programs. The GCC manuals (`cc370/gcc/doc/*.texi`, `cc370/libiberty/libiberty.texi`) are under the GNU Free Documentation License, version 1.2 or later, with invariant sections (text in `cc370/gcc/doc/include/fdl.texi`). The header of each file is authoritative |
| Path | `cc370/` |

Two details a reader should know:

- The i370 machine description is the work of others, kept under their
  copyright notices: Jan Stein (original), Dave Pitts (OS/390 Language
  Environment C), Linas Vepstas (Linux-ELF/390, bug fixes), Paul Edwards (bug
  fixes). Files: `cc370/gcc/config/i370/` (`i370.c`, `i370.h`, `i370.md`,
  `mvspdp.h`, `i370-c.c`, ...). The target is under the same GPL.
- `cc370/config.sub` and `cc370/config.guess` are newer than GCC 3.4.6: the
  headers read "Copyright 1992-2024 Free Software Foundation", GNU General
  Public License version 3 or later with the Autoconf configure-script
  exception stated in the file.

## The compiler macros `PDPTOP`, `PDPPRLG`, `PDPEPIL` (MVS)

| | |
|---|---|
| What | the three assembler members every `.s` of cc370 starts with and calls |
| Origin | libc370's `maclib/`. `PDPTOP` was written by Paul Edwards; `PDPPRLG` and `PDPEPIL` by Chris Langford and Dave Jones, August 2006. `PDPTOP` is unchanged. `PDPPRLG` and `PDPEPIL` were changed here: they write out the instructions of IBM's `SAVE` and `RETURN` instead of calling them |
| Licence | public domain, as the header of each member states |
| Path | `macros/mvs/pdptop.copy`, `macros/mvs/pdpprlg.macro`, `macros/mvs/pdpepil.macro`; shipped by `make install` |
| Details | [`macros/README.md`](macros/README.md) |

## The CMS target (arrives with the CMS target, stage 1)

The files of this section are added by the CMS changes; the entries stand
first so that no file arrives without its entry.

### CMS compiler macros

| | |
|---|---|
| What | the CMS versions of `PDPTOP`, `PDPPRLG` and `PDPEPIL` |
| Origin | CMS-370-GCCLIB, <https://github.com/RossPatterson/CMS-370-GCCLIB>, branch `develop`, commit `8babe4674df8206e8666af3a991b8c0a166fe32a`, byte for byte |
| Licence | The Unlicense (the repository's `LICENSE`); each member also states "Released to the public domain" |
| Path | `macros/cms/pdptop.copy`, `macros/cms/pdpprlg.macro`, `macros/cms/pdpepil.macro`; shipped by `make install` |
| Checksums | [`macros/README.md`](macros/README.md) |

### GCCLIB member TEXT decks (test fixture)

| | |
|---|---|
| What | 21 object decks of the CMS-370-GCCLIB runtime, the members the VM/370 loader pulls in for the `hello` fixture, and the whole `GCCLIB TXTLIB` as its DISK DUMP (26 members) |
| Origin | the `GCCLIB TXTLIB` of the VM/370 Community Edition guest image (`rosspatterson/vm370:1.6.12`), split into members on the host. The README names the TXTLIB's checksum |
| Licence | The Unlicense (CMS-370-GCCLIB) |
| Path | `ld370/tests/cms/fixtures/hello/members/*.text`, `ld370/tests/cms/fixtures/hello/oracle/gcclib.txtlib.dump`; test fixture only, not installed |
| Checksums | [`ld370/tests/cms/fixtures/hello/README.md`](ld370/tests/cms/fixtures/hello/README.md) and `oracle/gcclib.txtlib.sha256` beside it |

The oracle MODULE of that fixture (`oracle/hello.module.*`) is the guest's own
output for `hello.text` and these members; it contains their code.

## Test material of as370

All of it is test input or oracle output. None of it is installed.

### Contributed IFOX00 oracles

| | |
|---|---|
| What | `hello.s`, `arith.s` and `ksdsnatr.s`, assembler output of a COBOL-74 compiler for MVS 3.8j, each with IFOX00's object deck |
| Origin | the reporter of cc370#52 and #61, <https://github.com/brazilofmux>. `hello.s` and `arith.s` come from the gists named in their headers. `ksdsnatr.s` comes from `tests/ksdsnatr.asm` of <https://github.com/brazilofmux/cobc370>, and the reporter agreed to carry it here (#68) |
| Licence | `ksdsnatr.s`: MIT, the licence of cobc370. `hello.s` and `arith.s`: the files state none |
| Path | `as370/tests/hello.s`, `arith.s`, `ksdsnatr.s`; `as370/tests/ref/hello.obj`, `arith.obj`, `ksdsnatr.obj` |

### IFOX00 output for this project's own fixtures

| | |
|---|---|
| What | object decks (`as370/tests/ref/*.obj`) and SYSPRINT listings (`as370/tests/listref/ifox-*.txt`) that IBM's assembler IFOX00 produced from the fixtures beside them. The listings print macro expansions, among them those of IBM's macros |
| Origin | IFOX00 on an MVS 3.8j system, captured with `as370/tests/oracle/capture.py` (see its README) |
| Licence | IBM output. The repository states none and grants none |
| Path | `as370/tests/ref/`, `as370/tests/listref/` |

### The libc370 corpus

| | |
|---|---|
| What | a frozen snapshot of libc370's assembler sources (`src/`: 29 hand-written sources, 724 `.s` generated by cc370 from libc370's C sources), its macro libraries (`maclib/`, `sysmac/`), cc370's three macros of that day (`ccmacros/`) and IFOX00's deck for every module (`ifox/`) |
| Origin | libc370 `66688a8` and its working tree of 2026-10-04, as the header of `manifest.tsv` records |
| Licence | `src/`: libc370's licence (its `LICENSE`, BSD 2-clause). Several members carry the public-domain notices of their first authors (Paul Edwards, Gerhard Postpischil, Chris Langford, Dave Jones), which stay. `maclib/`: libc370's, with the same notices. `sysmac/`: see below. `ifox/`: IBM output, none stated |
| Path | `as370/tests/libcorpus/` |
| Checksums | `as370/tests/libcorpus/manifest.tsv`; [`README.md`](as370/tests/libcorpus/README.md) |

`as370/tests/libcorpus/sysmac/` holds 123 IBM macros of MVS 3.8j (for example
`dcbd.macro`, `ieziob.macro`, `racinit.macro`). The members carry IBM's own
headers, some with "LICENSED MATERIAL - PROGRAM PROPERTY OF IBM". The
repository states no licence for them and grants none.

## Test material of ld370

| | |
|---|---|
| What | IBM linker (IEWL) and IEBCOPY output for this project's own fixtures: `*.iewl-map.txt`, `*.iewl-amblist.txt`, `cs941.iewl.txt`, `alias.iewl.xmit`, `e2e.iewl.xmit`, `e2e.iewl-member.bin`, `*.iebcopy-unload.bin` |
| Origin | IEWL and IEBCOPY on an MVS 3.8j system, captured with the `run_*_mvs.py` and `run_*_oracle.py` scripts in `ld370/tests/`; `ld370/tests/run.sh` names the run behind each file |
| Licence | IBM output. The repository states none and grants none |
| Path | `ld370/tests/fixtures/` |
