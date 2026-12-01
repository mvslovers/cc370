# CMS MODULE oracle fixtures

Measurements of the CMS loader and `GENMOD` on VM/370 R6 Community Edition V1 R1.2
(image `rosspatterson/vm370:1.6.12`, Hercules 3.13+H0782). The format is described in
`internals/cms-module-format.md`.

## Layout

| Path | Content |
|---|---|
| `diskdump.py` | decode a DISK DUMP deck into records, encode records into a deck `DISK LOAD` accepts |
| `mkprobes.py` | builds the control-card probe decks in `fixtures/probes/` |
| `fixtures/rc12/` | `LA 15,12` / `BR 14`; console `Ready(00012);` |
| `fixtures/adcon/` | two decks with an A-constant and a V-constant across the boundary; console `Ready(00007);` |
| `fixtures/hello/` | open, see its README |
| `fixtures/entry/`, `gap/`, `big/` | decks for the entry-point, gap and large-image probes |
| `fixtures/probes/` | guest logs and DISK DUMP decks of the individual probes |

Each fixture directory has the assembler source (`.s`), the as370 TEXT deck (`.text`), the
listing (`.lst`) and `oracle/`: `*.module.dump` (DISK DUMP of the MODULE), `*.module.recs`
(decoded records), `*.text.dump`, `load.map` and `console.log`.

## Procedure on the guest

1. Reader: `devinit 00c localhost:3505 sockdev ebcdic eof` and `CP START 00C` inside the
   container (the port is not reachable from outside). Send `ID MAINT`, then the 80-byte
   EBCDIC cards of the deck; on the guest `READCARD fn TEXT A`.
2. `LOAD fn ... (CLEAR MAP`, `GENMOD name`, run `name`, `MODMAP name`.
3. Punch: `devinit 00d io/<tag>.ebc ebcdic` (fresh file per capture), `CP SPOOL PUN CLASS P`,
   `DISK DUMP fn MODULE A`, `CP CLOSE PUN`, then `devinit 00d io/null.ebc ebcdic` to flush.
   The spool adds banner cards before and a blank card after the deck; `diskdump.py` keeps
   them apart from the format.

## diskdump.py

    diskdump.py decode DECK [-o RECS]    summary and records
    diskdump.py encode RECS -o DECK      records to a DISK LOAD deck
    diskdump.py roundtrip DECK...        decode and encode, must be byte-identical
    diskdump.py selftest                 every *.dump under fixtures/ plus synthetic cases
