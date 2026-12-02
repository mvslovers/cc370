# CMS MODULE oracle fixtures

Measurements of the CMS loader and `GENMOD` on VM/370 R6 Community Edition V1 R1.2
(image `rosspatterson/vm370:1.6.12`, Hercules 3.13+H0782). The format is described in
`internals/cms-module-format.md`; its section "CMS terms for MVS readers" explains the CMS
terms used here (minidisk, `fn ft fm`, `READCARD`, `GENMOD`, `DISK DUMP`, ...).

## Layout

| Path | Content |
|---|---|
| `diskdump.py` | decode a DISK DUMP deck into records, encode records into a deck `DISK LOAD` accepts |
| `run.sh` | `ld370 --cms-module` regression: links the fixtures and compares the MODULE record by record with the guest's (`sh ld370/tests/cms/run.sh`; also run by CI) |
| `txtlib.py` | take member TEXT decks out of the DISK DUMP of a CMS TXTLIB (`list`, `split`, `check`); fixture tooling and the reference for the `ar370` reader (`common/src/txtlib.c`), which is the implementation |
| `vmarc.py` | read and write VMARC archives (method STORE): `list`, `recs`, `check`, `model`, `build`, `fromdump`, `todeck`, `ldenv`, `selftest`; independent of `ld370`, the test tooling for `-vmarc` |
| `mkprobes.py` | builds the control-card probe decks in `fixtures/probes/` |
| `fixtures/rc12/` | `LA 15,12` / `BR 14`; console `Ready(00012);` |
| `fixtures/adcon/` | two decks with an A-constant and a V-constant across the boundary; console `Ready(00007);` |
| `fixtures/hello/` | `hello.c` with 21 GCCLIB members: oracle MODULE, LOAD MAP, console log, and the `ld370` run (see its README) |
| `fixtures/entry/`, `gap/`, `big/` | decks for the entry-point, gap and large-image probes |
| `fixtures/{dup,cm,pr,sub,org,lib,trans}/` | decks of the #975 cases: duplicates, common, pseudo-registers/Q/CXD, subtraction, CSECTs not at origin 0, several TXTLIBs, transient area |
| `fixtures/probes/{dup,cm,pr,sub,org,lib,genmod-flags,genmod-trans,genmod-opts}/` | the guest's MODULE (`*.module.recs`), LOAD MAP and log for each of those cases; `run.sh` compares `ld370` with them |
| `guest.py`, `probe.py` | drive a throwaway guest (`vm370-target`): one command, `READCARD`, `DISK DUMP`; one LOAD/GENMOD probe with the oracle files kept |
| `fixtures/probes/pc/` | CSECTs with unnamed PCs and the two MODULEs (PC table entries, symbol counter) |
| `fixtures/vmarc/` | the archives the guest's `VMARC PACK` wrote (STORE; also LZW and S2 for the refusals), the records that went in, the punch decks, the console logs, the file-name measurement |
| `fixtures/probes/` | guest logs and DISK DUMP decks of the individual probes |

Each fixture directory has the assembler source (`.s`), the as370 TEXT deck (`.text`), the
listing (`.lst`) and `oracle/`: `*.module.dump` (DISK DUMP of the MODULE), `*.module.recs`
(decoded records), `*.text.dump`, `load.map` and `console.log`.

## Procedure on the guest

The container, the card reader (device 00C, `devinit` and the port) and the punch (device
00D) are set up as `internals/vm-cms.md` describes ("Spool, reader, punch, printer, console"
and "Build and test from the host"). The steps that belong to these fixtures:

1. Send `ID MAINT`, then the 80-byte EBCDIC cards of the deck, to the reader; on the guest
   `READCARD fn TEXT A`.
2. `LOAD fn ... (CLEAR MAP`, `GENMOD name`, run `name`, `MODMAP name`.
3. Punch: `devinit 00d io/<tag>.ebc ebcdic` (fresh file per capture), `CP SPOOL PUN CLASS x`,
   `DISK DUMP fn MODULE A`, `CP CLOSE PUN`, then `devinit 00d io/null.ebc ebcdic` to flush.
   The spool adds banner cards before and a blank card after the deck; `diskdump.py` keeps
   them apart from the format.

   The punch device writes only the files of the class the operator started it for, so `x`
   must be that class. A file in another class stays in the punch queue after `CP CLOSE PUN`
   and no card file is written (`fixtures/adcon/oracle/admain-unres.console.log`: the class P
   file `MAINTC 1213 P PUN` stays, and the dump is repeated with `cp spool pun class a`).
   Two operator starts were used:

   | Operator (logged on as `OPERATOR`) | `CP SPOOL PUN` | Captures |
   |---|---|---|
   | `START D` (no class; a fresh instance shows `PUN 00D DRAINED SYSTEM CLASS = P`) | `CLASS P` | `rc12`, `adcon` (`oracle/console.log`, the `admain` dumps), `probes/genmod-*` |
   | `START D CLASS A` | `CLASS A` | `hello`, `probes/pc`, `adcon/oracle/admain-unres.*` |

   The operator console of the class P runs was not logged. The banner of every dump
   (`USERID ... CLASS P NAME ...`) names the class of the punched file, and a file is
   punched only in the class the device was started for, so each dump shows which row of
   the table produced it.

## diskdump.py

    diskdump.py decode DECK [-o RECS]    summary and records
    diskdump.py encode RECS -o DECK      records to a DISK LOAD deck
    diskdump.py encode --bin OUT [--fileid FN FT FM] -o DECK
                                         ld370 --cms-module output (2-byte length + record,
                                         nothing else) to a DISK LOAD deck
    diskdump.py recs --bin OUT [--fileid FN FT FM]
                                         the same stream as .recs text
    diskdump.py encode|recs --bin OUT --recfm F
                                         a MODULE of the F form (transient area, `SYSTEM` without
                                         `STR`): one record, `RECFM F`; V is the default
    diskdump.py raw DECK -o FILE         the records of an F file, one after the other (a TXTLIB)
    diskdump.py unraw FILE --fileid FN FT FM -o DECK
                                         the inverse of raw: a file of 80-byte records
                                         (a TXTLIB ar370 wrote) to a DISK LOAD deck
    diskdump.py roundtrip DECK...        decode and encode, must be byte-identical
    diskdump.py selftest                 every *.dump under fixtures/ plus synthetic cases

## Running an ld370 module on the guest

    ld370 --cms-module -o OUT OBJ...
    diskdump.py encode --bin OUT --fileid FN MODULE A1 -o DECK

Send DECK to the guest reader like a TEXT deck (first card `USERID  MAINTC`), then on the
guest `DISK LOAD`, `MODMAP fn`, and run `fn`. The logs of the two runs are
`fixtures/rc12/ld370/console.log` (`Ready(00012);`) and `fixtures/adcon/ld370/console.log`
(`Ready(00007);`); `fixtures/hello/ld370/console.log` is the `hello` run (`Hello, world`).

## VMARC archives

The format and the measurements: `internals/vmarc-format.md`. `ld370 --cms-module -vmarc` writes
`OUT.vmarc`; the guest's `VMARC UNPACK` turns it into the file `FN MODULE A1`.

    ld370 --cms-module -vmarc [--name FN] -o OUT OBJ...
    vmarc.py todeck OUT.vmarc FN -o DECK     the archive as the F 80 file FN VMARC A1, a DISK LOAD deck

Send DECK to the reader (first card `USERID  MAINTC`), then on the guest:

    DISK LOAD
    VMARC LIST FN VMARC A
    VMARC UNPACK FN VMARC A
    LISTFILE FN MODULE A (LABEL
    FN                                 (the program runs: Ready(rrrrr);)

`ld370 --cms-module --pack -vmarc -o OUT FN.FT=FILE...` packs existing files (`MODULE`: a
`--cms-module` output; `TEXT`: an F 80 file such as an as370 deck) into `OUT.vmarc` without a
link. To compare it with the guest, put the same files on the guest and pack them there:

1. the TEXT: send the cards of the deck behind a `USERID  MAINTC` card, `READCARD fn TEXT A`;
   the MODULE: `diskdump.py encode --bin OUT --fileid FN MODULE A1 -o DECK`, send it the same
   way, `DISK LOAD`.
2. `VMARC PACK fn TEXT A pk VMARC A (STORE`, then `VMARC PACK fn MODULE A pk VMARC A (STORE APPEND`
   (the first pack of an archive has no `APPEND`: it would add to an archive that is not there).
3. `DISK DUMP pk VMARC A` into the punch (step 3 above, `CP SPOOL PUN CLASS A` after `START D CLASS A`),
   `vmarc.py fromdump pk.dump -o pk.vmarc`.
4. `env $(vmarc.py ldenv pk.vmarc) ld370 --cms-module --pack -vmarc -o pk FN.TEXT=... FN.MODULE=...`
   and `cmp pk.vmarc` with the guest's. The guest stamps all members of one session with the
   same minute and the seconds `00`; if a pack crosses a minute, repeat it.
5. Round trip: `vmarc.py todeck pk.vmarc LDPACK -o DECK`, send it, `DISK LOAD`, `VMARC LIST LDPACK
   VMARC A`, `VMARC UNPACK LDPACK VMARC A`, run the unpacked MODULE, `LOAD fn (CLEAR`, `GENMOD x`
   and run the TEXT's module. `fixtures/vmarc/pack.log` and `roundtrip-pack.log` are the console
   logs of the fixtures `pktext` and `pkmix`; the sends to the reader are Hercules console lines
   and are not in them.

To make a guest archive for a fixture (and to measure something): `diskdump.py encode RECS -o DECK`
puts a file on the guest (an F or V file, whatever `.recs` says), `VMARC PACK fn ft A fn VMARC A (STORE`
packs it (`(APPEND` adds a member; `(LZW` and `(S2` compress, for the refusal fixtures), and
`DISK DUMP fn VMARC A` punches it, captured as under "Procedure on the guest", step 3.
`vmarc.py fromdump DUMP -o ARCHIVE` takes the archive bytes out of the punch deck. Keep the
`.recs`, the `.dump`, the `.vmarc` and the console log together under `fixtures/vmarc/`.
`vmarc.py ldenv ARCHIVE` prints the `LDDATE` and `LDTIME` that make `ld370` stamp the date of
that archive's member; `run.sh` uses it to compare `ld370 -vmarc` with each guest archive byte
for byte, and the model writer in `vmarc.py` to compare the others. Logs of the round trip of
the archives `ld370` wrote: `fixtures/vmarc/roundtrip-*.log` (`rc12` ends with `Ready(00012);`); `roundtrip-seconds.log` is the one with a non-zero seconds field in the member date.

## hello

    txtlib.py split gcclib.txtlib.dump -o members MEMBER...   members named in oracle/load.map
    ar370 rc libgcclib.a members/*.text                       archive in the guest's pull order
    ld370 --cms-module -o hello.bin hello.text -L DIR -l gcclib

`run.sh` does the last two steps from the checked-in members and compares the result with
`fixtures/hello/oracle/hello.module.recs`. It also links against the TXTLIB itself, without
unpacking it:

    diskdump.py raw fixtures/hello/oracle/gcclib.txtlib.dump -o GCCLIB.txtlib
    ld370 --cms-module -o hello.bin hello.text GCCLIB.txtlib

and checks that the module is the oracle and the same bytes as the link above. The `ar370`
side (`t`: 251 entries; `x`: the members `txtlib.py split` writes; refusals of damaged
TXTLIBs) is in `ar370/tests/run.sh`.

## The #975 cases in run.sh

`ocase NAME ORACLE "opts" objs` links `objs` with `ld370 --cms-module` (always with
`--allow-unresolved`, as `LOAD` does) and compares the records with `ORACLE`, the decoded
MODULE the guest wrote. The value word of an unresolved table entry is a loader work-area
address (`0001F4xx`); it depends on the `LOAD` options, `ld370` writes 0, and the comparison
masks it on the oracle side (`internals/cms-module-format.md` §17). To make a new oracle,
bring up `vm370-target`, run `probe.py`'s `run_probe` with the decks and options, and keep
`NAME.module.recs`, `NAME.map` and `NAME.log` under `fixtures/probes/`; take the guest down
afterwards.
