# hello

`hello.c` linked with the GCCLIB runtime into a CMS MODULE: the oracle that the guest's
`LOAD` + `GENMOD` write, and the `ld370 --cms-module` comparison (`ld370/tests/cms/run.sh`).

| Path | Content |
|---|---|
| `hello.c`, `hello.s`, `hello.text` | the program, its assembler source and the as370 TEXT deck |
| `members/*.text` | the 21 GCCLIB members the guest's library phase pulls in for `hello`, in the order of `oracle/load.map` |
| `oracle/hello.module.dump`, `hello.module.recs` | DISK DUMP of `HELLO MODULE A1` and its decoded records (header, two image records, loader table of 223 entries) |
| `oracle/load.map`, `load.map.dump` | the `LOAD MAP A` file (F 100, 221 lines) |
| `oracle/hello.text.dump` | DISK DUMP of the TEXT deck as the guest read it |
| `oracle/console.log` | the session: `GLOBAL TXTLIB`, `LOAD`, `GENMOD`, the run (`Hello, world`), `MODMAP` |
| `oracle/gcclib.txtlib.list`, `gcclib.txtlib.sha256`, `gcclib.txtlib.dump` | directory listing, checksum and DISK DUMP of the TXTLIB the members were split from; `ar370` and `ld370` read it (`diskdump.py raw` gives the file) |
| `ld370/console.log` | the `ld370` module on the guest: `DISK LOAD`, `MODMAP`, run (`Hello, world`) |

## How it was built

`hello.text` (the deck is checked in and not rebuilt by `run.sh`: the rebuild needs the GCCLIB
headers and `cc370 -mcms`, and `run.sh` requires only gcc and python3):

    cc370 -mcms -S -O1 -nostdinc -I<GCCLIB headers> hello.c -o hello.s
    as370 -I macros/cms hello.s -o hello.text

On the guest (`rosspatterson/vm370:1.6.12`, procedure in `ld370/tests/cms/README.md`): send
`hello.text` to the reader, `GLOBAL TXTLIB GCCLIB`, `LOAD hello (CLEAR MAP`, `TYPE LOAD MAP A`
(copied to `oracle/load.map` through a DISK DUMP), `GENMOD hello`, `hello`, `MODMAP hello`.

The members come from the guest's `GCCLIB TXTLIB` (DISK DUMP, 2741 records, sha256 in
`oracle/gcclib.txtlib.sha256`), split on the host:

    python3 ld370/tests/cms/txtlib.py list  gcclib.txtlib.dump
    python3 ld370/tests/cms/txtlib.py split gcclib.txtlib.dump -o members MEMBER...

Only the members named in `oracle/load.map` are checked in as TEXT decks; the whole TXTLIB is checked in as its DISK DUMP (`oracle/gcclib.txtlib.dump`), for the `ar370` and `ld370` tests.

`members/*.text` and `oracle/gcclib.txtlib.dump` are third-party content: objects of the CMS-370-GCCLIB runtime, taken from the
`GCCLIB TXTLIB` that ships in the VM/370 Community Edition image (Unlicense).

## Result

    ld370 --cms-module -o hello.bin hello.text -L DIR -l gcclib

with `libgcclib.a` an `ar370` archive of the 21 members is identical to the oracle in all four
records (`run.sh`). The members named on the command line in the guest's order give the same
image, header and table order; only `REFLG2 X'04'` (`REFLBT`, "found in the library search")
is missing on 21 entries. The reasons for the member order, the entry address (`END` address
`X'20018'`, not the first TXT address `X'20000'`) and the table order are in
`internals/cms-module-format.md` §7, §8 and §15.2. The `ld370` module ran on the guest and
printed `Hello, world`, with a `MODMAP` identical to the oracle's (`ld370/console.log`).
