# CC/370 (cc370)

CC/370 is a **host-native cross-toolchain for MVS 3.8j** (TK4-, TK5, MVS/CE): compile,
assemble, link and package MVS programs entirely on the host (macOS / Linux), so
the only thing that touches the mainframe is the finished load module.

```sh
cc370 hello.c -o hello                       # -> hello : an MVS load module (LMOD)
cc370 hello.c -o hello -flinker-output=xmit  # -> hello + hello.xmit : compile+assemble+link+package
```

`-o` always writes the load-module member; `-flinker-output=xmit` *additionally*
emits `hello.xmit` (and `=iebcopy` an `hello.iebcopy` unloaded-PDS image). That
`hello.xmit` ships to MVS and is installed into a load library with one `RECV370`
step — no IFOX00, no IEWL, no IEBCOPY, no JCL round-trip.

## The tools

| Tool | Role | Built from |
|------|------|------------|
| **cc370** | the driver + C → i370 HLASM compiler (`cc370/gcc/`) | a GCC 3.4.6 fork for the `i370-ibm-mvspdp` target (`TARGET_PDPMAC`) |
| **as370** | `.s`/`.asm` → OS/360 object deck — byte-identical to IBM's IFOX00 | `as370/src/as370.c` |
| **ld370** | object decks → MVS load module (replaces IEWL) + automatic library call + `-iebcopy`/`-xmit` host→MVS transport | `ld370/src/ld370.c` |
| **ar370** | object decks → `.a` archive with an ESD symbol index | `ar370/src/ar370.c` |
| **file370** | read-only inspector — identify + analyze any of the formats above (`file`/`objdump` for the toolchain) | `file370/src/file370.c` |
| **xmit370** | host directory → TSO TRANSMIT file holding a source PDS (samplib, JCL, macros) or an object library with aliases; also lists + extracts XMIT files | `xmit370/src/xmit370.c` |

`cc370` is the single front-end; `as370`/`ld370`/`ar370` are ordinary binaries it
drives (and which you can also run standalone); `file370` is a standalone
inspector that reads the formats the others write, and `xmit370` packs the
non-code half of a distribution — sample JCL, parameter members, macros — into
the same TSO TRANSMIT envelope `ld370` ships load modules in. The C library it links against is
**[LIBC/370 (libc370)](https://github.com/mvslovers/libc370)**, installed into the
CC/370 sysroot — see *Sysroot* below. The system macros `as370` assembles with
(SYS1.MACLIB and SYS1.AMODGEN of MVS 3.8j) are a package of their own,
**[maclib370](https://github.com/mvslovers/maclib370)**, installed beside it.

## Install a release

Every release from 1.1.0 carries prebuilt toolchains (#523):

```sh
curl -fsSL https://github.com/mvslovers/cc370/releases/latest/download/install.sh | sh
```

installs CC/370 into `~/.local` (`PREFIX=` to change it) **and maclib370 and
LIBC/370 beside it**: the latest maclib370 into `cc370/maclib370`, and the
newest LIBC/370 release whose `libc370-<v>-metadata.json` accepts the CC/370
just installed. Every download is checked against its release's `SHA256SUMS`.
Without a fitting LIBC/370 it installs CC/370 and maclib370 alone and says so;
`NO_MACLIB370=1` leaves maclib370 out, `MACLIB370_VERSION=` names one.
The release list comes from the GitHub API, which allows 60 requests an hour
per address; when that is used up `install.sh` says so and stops. Retry later,
set `GITHUB_TOKEN`, or name the releases with `CC370_VERSION=`,
`MACLIB370_VERSION=` and `LIBC370_VERSION=`.

| Platform | CC/370 assets |
|---|---|
| Linux amd64, arm64 | `cc370-<v>-linux-<arch>.tar.gz` (statically linked, any distribution), `cc370_<v>_<arch>.deb`, `cc370-<v>.<x86_64\|aarch64>.rpm` |
| macOS arm64, Intel | `cc370-<v>-darwin-<arch>.tar.gz` (macOS 11 / 10.15 and later) |
| Homebrew (macOS, Linux) | `brew trust mvslovers/tap`, then `brew install mvslovers/tap/cc370` -- pulls `mvslovers/tap/libc370` and `mvslovers/tap/maclib370` with it; `brew install mvslovers/tap/libc370` alone works too |
| Windows | WSL2 and the Linux assets (#698) |

- **Tarball:** a relocatable tree; unpack it anywhere and use its `bin/`.
  LIBC/370's `libc370-<v>-sysroot.tar.gz` goes into the tree's `cc370/`
  directory, maclib370's `maclib370-<v>.tar.gz` into `cc370/maclib370/`.
  Over an older LIBC/370, first delete from `cc370/macros` the files named in
  the new tarball's `share/libc370/sysmac-removed.txt`: an older copy left
  there shadows maclib370's member. `install.sh` does that itself. A tarball downloaded with a browser on macOS needs
  `xattr -d com.apple.quarantine` on the unpacked tree; `install.sh` does
  not, curl sets no quarantine flag.
- **Homebrew:** Homebrew 7 loads a formula's dependencies only from a tap
  you trust, so `brew trust mvslovers/tap` comes first; without it, the
  install stops at the first dependency, LIBC/370 or maclib370 ("untrusted
  tap"). The same holds for `brew install mvslovers/tap/libc370` on its own.
  If `brew install` stops with "Broken pipe" on Linux, set
  `HOMEBREW_GITHUB_API_TOKEN` (any GitHub token with read access) or run it
  again: Homebrew looks for macOS keychain credentials there too, and that
  lookup sometimes ends the install.
- **`.deb` / `.rpm`:** the tree under `/usr/lib/cc370`, symlinks in
  `/usr/bin` and `/usr/share/man/man1`. CC/370 and LIBC/370 depend on each
  other (below), so install the two packages together, e.g.
  `apt install ./cc370_1.1.0_amd64.deb ./libc370-dev_2.1.0_all.deb`.
  A CC/370 after 1.5.0 also depends on `maclib370` (>= 1.0.0), which installs
  into `/usr/lib/cc370/cc370/maclib370`; add `./maclib370_1.0.0_all.deb`.

## Compatibility with LIBC/370

CC/370 and [LIBC/370](https://github.com/mvslovers/libc370) are versioned
separately; each states the range of the other it works with.

| | needs |
|---|---|
| LIBC/370 2.4.x and later | CC/370 >= 1.4.0, < 2 (every header checks `__CC370__`) |
| LIBC/370 2.1.x - 2.3.x | CC/370 >= 1.1.0, < 2 |
| CC/370 1.4.x and later | LIBC/370 >= 2.3.0 (the C startup `@@CRT0` is in `libc.a`; the `.deb` / `.rpm` dependencies) |
| CC/370 1.1.x - 1.3.x | LIBC/370 >= 2.1.0 (the `.deb` / `.rpm` dependencies) |
| CC/370 1.0.0 | LIBC/370 <= 2.0.x |

Who owns what, why the ranges are what they are, and what a release of
either project has to do: [internals/releasing.md](internals/releasing.md).

## Build & install

GCC 3.4.6 is old K&R-ish C; a modern clang/gcc host must be told not to error on
it. The top-level `Makefile` wraps the whole thing:

```sh
make            # build the whole toolchain: cc370 + as370/ld370/ar370 + man pages
make tools      # only the three tools (fast; skips the slow compiler build)
make compiler   # just the driver (cc370) + the compiler proper (cc1), out-of-tree in build/
make install    # build (if needed) + install everything under $(PREFIX) (default ~/.local)
```

Knobs: `PREFIX` (default `~/.local`) and `TRIPLE` (default `cc370`). The
version is not a knob: it comes from the `VERSION` file, which the install
paths and every binary's `--version` share (`cc370 1.0.0 (<commit>), based on
GCC 3.4.6`, `as370 1.0.0 (<commit>)`, ...; see `CHANGELOG.md`). Source code
tests the compiler's version with the predefined `__CC370__`
(`MAJOR*10000 + MINOR*100 + PATCH`; from 1.1.0, 1.0.0 lacks it). After
`make install` you get:

```
<prefix>/bin/cc370                          the driver
<prefix>/bin/{as370,ld370,ar370}            symlinks -> ../cc370/bin/* (PATH access)
<prefix>/libexec/cc370/1.0.0/cc1            the compiler proper (driver-private)
<prefix>/libexec/cc370/1.0.0/{as,ld,ar}     symlinks beside cc1; the driver's tooldir
<prefix>/cc370/bin/{as370,ld370,ar370}      the real tool binaries
<prefix>/cc370/{include,lib,macros}         the LIBC/370 sysroot (headers, libc.a, crtm.o, macros)
<prefix>/cc370/macros/{mvs,cms}             CC/370's own prologue macros, one directory per target
<prefix>/cc370/libc370/{include,lib,macros} optional: a LIBC/370 kept in its own tree and
                                            linked in here (Homebrew), searched after the above
<prefix>/lib/cc370/1.0.0/                    empty: GCC's libsubdir, but required (see below)
```

The target name is `cc370` (a `config.sub` alias for the real `i370-ibm-mvspdp`
backend); nothing user-facing carries the old triple. Everything for the target
lives in one `cc370/` tree; only the user-facing binaries sit on `PATH`. The
empty `lib/cc370/1.0.0/` is GCC's *libsubdir*: it holds no libgcc (we ship none),
but the driver locates the whole `cc370/` sysroot — both `<stdio.h>` and `-lc` —
via a path relative to it, so it must exist. Builds on x86-64 and ARM64.

### Sysroot — where CC/370 finds the libc

cc370 searches `<prefix>/cc370/{include,lib}` by default (the `cc370` component is
the target name, from `-dumpmachine`).
[LIBC/370](https://github.com/mvslovers/libc370) drops its headers, `libc.a` (which
carries the C startup `@@CRT0` since 2.3.0), the nested startup `crtm.o` and the
assembler macros all under `<prefix>/cc370/` (`include`, `lib`, `macros`); as370,
whose real binary lives in `<prefix>/cc370/bin`, finds the macros via its
`<exedir>/../macros` default (and the prologue macros of CC/370 itself in
`<exedir>/../macros/mvs`). After that the toolchain is self-contained:

```sh
make -C ../libc370 install                   # populate the sysroot once
cc370 hello.c -o hello -flinker-output=xmit  # no -I, no -L, no -lc needed
```

The system macros come from maclib370: unpack its `maclib370-<v>.tar.gz` into
`<prefix>/cc370/maclib370/`, and as370 searches its `mvs/macros/` after LIBC/370's
(`<exedir>/../maclib370/mvs/macros`), so a LIBC/370 macro or a prologue macro
wins over an IBM original of the same name. With a maclib370 1.x tree it falls
back to `<exedir>/../maclib370/macros`; there is no error and the members are
the same.

## Optimization: `-O1`, and `-Os` as experimental

**`-O1` is the validated level** and MBT's default.

**`-Os` is experimental.** It makes code about 5 % smaller across the ecosystem
(rexx370 8.5 %). Three defects that kept it from even assembling are fixed:

- an unconditional `B` at the end of a code page could land behind the next
  page's `USING` (#575);
- unit-at-a-time dropped `static` tables held only by a global pointer and
  moved top-level `asm` ahead of the code (#590) -- now off by default;
- strict aliasing reorders code that casts between control-block layouts, for
  0.1 % of size (#592) -- now off by default.

With them, all 1,017 ecosystem sources that compile also assemble at
`-Os`. Validated on MVS so far: one run of the rexx370 suite, with
`-Os` test modules (64 tests, batch and TSO, 5,685 assertions, 0 failures;
mvsdev JOB01477). Modules the tests load from the production LINKLIB were
still `-O1`, and no other project has been run. **A project that adopts `-Os`
validates it with its own tests.** An earlier note that `-Os` "miscompiles the
rexx parser (loops → S322)" has no recorded measurement and did not reproduce.

`-O2`/`-O3` are untested and not supported. They get the same two defaults;
`-funit-at-a-time` / `-fstrict-aliasing` still turn the passes back on.

## Layout

```
cc370/             the GCC 3.4.6 fork — the compiler (driver + cc1)
  gcc/config/i370/   the i370/mvspdp target backend — check here first for codegen bugs
  gcc/ libiberty/ intl/ include/ config/   GCC core + build deps, largely upstream
as370/   src/ include/ tests/   as370 — host-native MVS assembler  (as370/README.md)
ld370/   src/ tests/            ld370 — host-native linker (replaces IEWL)
ar370/   src/                   ar370 — .a archiver (ld370 autocalls against it)
file370/ src/                   file370 — format inspector (file/objdump for the formats above)
xmit370/ src/ tests/            xmit370 — TSO TRANSMIT for source and object PDSes
common/  src/ include/          format primitives shared by the tools (CP037, CKD, NETDATA)
internals/                      maintainer notes: formats, measurements, roadmap, releasing
Makefile                        make (whole toolchain) / make tools / make compiler
```

Deep dives: [`CLAUDE.md`](CLAUDE.md) (architecture + gotchas),
[`as370/README.md`](as370/README.md), and `internals/` (the on-the-wire formats).

## Provenance

The compiler is a fork of GCC **3.4.6** — the last GCC to carry the i370 machine
definition — for the `i370-ibm-mvspdp` target (`TARGET_PDPMAC`: HLASM/EBCDIC,
`COPY PDPTOP` / `PDPPRLG` / `PDPEPIL`, [LIBC/370](https://github.com/mvslovers/libc370)-compatible
calling conventions), slimmed to that one target.

It descends from the gccmvs / [i370-gcc](https://github.com/linas/i370-gcc) line
(Paul Edwards, Dave Pitts, and others). Specifically, this tree is a snapshot of
`mvslovers/i370-gcc` @ `feature/ebcdic-char-constants` (commit `0710af0c`),
brought in as v2.0 because the upstream PRs to linas went unanswered — so the
compiler is developed against the ecosystem's own requirements from here on. The
earlier GCC 3.2.3-based generation is the frozen `mvslovers/c2asm370` repo
(**v1.x**), kept as a fallback for projects still on the old name.

[`THIRD-PARTY.md`](THIRD-PARTY.md) lists every piece of third-party content in
the tree: origin, licence, path.

What this snapshot carries over stock GCC 3.4.6:

- **EBCDIC charset (CP037 + ecosystem NEL):** char constants and string literals
  map to CP037; `\n` maps to EBCDIC NEL `0x15` (byte-identical to the ecosystem
  httpd `cp037_atoe`/`cp037_etoa`, so it matches mvsMF upload and HTTP output);
  `\x..`/`\NNN` escapes stay binary-literal.
- **Codegen for IFOX00:** fixed-column assembler text, valid MVS symbol names for
  private statics, signed 32-bit literals; the `asm()`-extern address-of fix.
- **Host portability:** builds on macOS and Linux, x86-64 and ARM64, modern
  clang/gcc-14 hosts.
- **Slimmed to i370:** the tree was cut from ~20 640 to ~1 100 tracked files
  (other GCC targets, other-language front ends, the test suite, other-language
  runtimes), then the leftover build cruft (changelogs, contrib, stale objects).

### Building the compiler by hand

`make compiler` wraps this; the equivalent direct invocation (the GCC 3.4.6 fork
needs the old-C `-w`/`-Wno-*` flags on a modern host):

```sh
CF="-g -O0 -fcommon -std=gnu89 -Wno-implicit-int -Wno-implicit-function-declaration \
    -Wno-int-conversion -Wno-error -Wno-return-type -Wno-deprecated-non-prototype"
mkdir build && cd build
CFLAGS="$CF" CFLAGS_FOR_BUILD="$CF" ../cc370/configure \
  --target=i370-ibm-mvspdp --enable-languages=c \
  --disable-threads --disable-nls --disable-shared --without-headers
make all-gcc CFLAGS="$CF" CFLAGS_FOR_BUILD="$CF"   # -> build/gcc/{cc1,xgcc}
```

Maintained by the [mvslovers](https://github.com/mvslovers) community.
