# Fixtures for `ar370 rc LIB.txtlib` (cc370#977)

`*.text` are TEXT decks (`as370` output of the `*.s` next to them), `oracle/*.txtlib` the
TXTLIB files a VM/370 Community Edition V1 R1.2 guest wrote from the same decks with
`TXTLIB GEN` (and `TXTLIB ADD`), taken as DISK DUMP and unpacked with
`ld370/tests/cms/diskdump.py raw`. `ar370 rc` must write them byte for byte (`ar370/tests/run.sh`, section 10).

| Oracle | Decks |
|---|---|
| `com.txtlib` | `com` (a CSECT with an entry and a common area) |
| `dxd.txtlib` | `dxd` (a CSECT and a DXD) |
| `ersd.txtlib` | `ersd` (a CSECT with an ER, V-type constant) |
| `ext.txtlib` | `ext` (an entry, an ER and a WXTRN) |
| `lc.txtlib` | `lc` (five entries) |
| `ldsd.txtlib` | `ldsd` (a CSECT and two entries) |
| `ldsd2.txtlib` | `ldsd2` (`ldsd` with one byte of the LD name changed, so that the LD is named like the SD) |
| `multi.txtlib` | `multi` (two CSECTs in one deck) |
| `noent.txtlib` | `noent` (no entry) |
| `ord.txtlib` | `ord` (entries not in alphabetical order) |
| `unn.txtlib` | `unn` (an unnamed PC before a named CSECT) |
| `dup1-dup2.txtlib` | `dup1`, `dup2` (two decks with the same SD name) |
| `dup1-dup2-dup1.txtlib` | the same three decks |
| `dup1-add-com-ldsd-dup2.txtlib` | `GEN dup1`, then `ADD com ldsd dup2` |
| `esdend.txtlib` | `esdend` (an empty CSECT: ESD and END cards, no TXT card; `TXTLIB GEN` RC 0) |
| `dsonly.txtlib` | `dsonly` (a CSECT of one `DS`: ESD and END cards, no TXT card; `TXTLIB GEN` RC 0) |
| `ldsd-add-esdend.txtlib` | `GEN ldsd`, then `ADD esdend` (RC 0) |

`dsect`, `pcnone` (no SD or LD name: the guest answers RC 32) and `two` (two decks in one
file) are refused by `ar370`. `ldsd2.text` and `two.text` have no `.s`: they were made from other decks.
The GCCLIB TXTLIB itself is `ld370/tests/cms/fixtures/hello/oracle/gcclib.txtlib.dump`.
