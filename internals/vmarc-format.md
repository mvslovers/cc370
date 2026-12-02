# VMARC archive format (VM/370 R6, method STORE) — reference for `ld370 --cms-module -vmarc`

**Target product:** VM/370 **Release 6 Community Edition V1 R1.2**, the `VMARC` command of its CMS. VMARC is the archive tool of the VM world: one archive file (`fn VMARC`) holds one or more CMS files, each with its file identifier, record format and date. `VMARC PACK` makes an archive, `VMARC UNPACK` takes the files out, `VMARC LIST` names them. The terms that MVS does not have (minidisk, `fn ft fm`, `DISK DUMP`, `DISK LOAD`) are explained in `internals/cms-module-format.md`, "CMS terms for MVS readers".

**Why `ld370` writes it:** the MODULE that `ld370 --cms-module` writes is a V file, and its records must reach the guest as they are. A VMARC archive carries the records and the attributes (name, type, record format, date) inside it as plain bytes, and the guest's own `VMARC UNPACK` rebuilds the file from them, so the host needs no knowledge of the minidisk's file system and the archive can travel by any file transfer that keeps 80-byte records.

**Authority rule:** everything here was measured on the guest (section 9) and every archive layout rule is checked against archives that the guest's own `VMARC PACK ... (STORE` wrote (the fixtures, section 10). The VMARC program's source was not used; nothing here is read from source. Where a rule rests on one measurement only, the text says so.

## 1. Scope

| In | Out |
|---|---|
| the archive as a raw byte stream, written by `ld370` and read by the test tooling | LZW and S2 members (methods that compress; sections 5 and 11) |
| method **STORE**, one or more members | other methods, written or read |
| `ld370` writes `FN MODULE A1` (V) and `FN TEXT A1` (F 80) members, from a link or from files (`--pack`, section 7) | other file types and record formats (refused by `ld370`; the model writer in the tests writes any F or V file) |

## 2. The archive file

An archive is a CMS file `fn VMARC`, RECFM F, LRECL 80, and its content is **a plain stream of bytes**: the 80-byte records, one after another, are the stream. There is no archive header, no trailer, no member directory and no length field in front of a member. `ld370` writes `OUT.vmarc` as that stream. To get it onto the guest as the file `fn VMARC A1` it is wrapped as an F 80 file with `diskdump.py` and read with `DISK LOAD` (section 9). `VMARC PACK` into a punch file and `DISK DUMP` give the same bytes back (the reader's `fromdump`).

## 3. A member (STORE)

A member is a head of 38 bytes, then the records of the original file, then an end marker, then padding.

| Bytes | Content |
|---|---|
| 0-3 | `7A C3 C6 C6` (`:CFF` in EBCDIC) |
| 4-7 | `40 40 40 40` |
| 8 | `01` |
| 9 | method: `01` STORE. `00` for the compressing methods (LZW and S2 give `00`; the two cannot be told apart from the head) |
| 10-17 | file name, EBCDIC, blank padded to 8 |
| 18-25 | file type, EBCDIC, blank padded to 8 |
| 26-27 | file mode, EBCDIC (`A1`) |
| 28-29 | LRECL, big-endian. For a V file this is the **longest record**, not the declared LRECL; for an F file the record length |
| 30-35 | date and time, six bytes of two packed decimal digits each: year (two digits), month, day, hour, minute, second |
| 36 | record format, EBCDIC `F` or `V` |
| 37 | `60` |

Then each record is written as a **2-byte big-endian length followed by the data**. The length does not count itself. Then `00 00`, and zeros up to the next multiple of 80 bytes from the start of the member. A member whose data and end marker end exactly on a multiple of 80 gets no padding and no extra record (`v38rec`: 38 + 2 + 38 + 2 = 80 bytes), and one byte more gives a whole further 80 (`v39rec`: 160 bytes). A member that is not the first starts at a multiple of 80 for that reason.

The next member follows at once, with its own head.

The records written are the same bytes that `ld370 --cms-module` writes to the MODULE: the 2-byte length plus the record, as `cms_put_rec` writes it. The archive member is therefore the MODULE's own stream (the 80-byte header record, the image in records of at most 65535 bytes, the loader table record) between the 38-byte head and the end marker; `ld370` writes the same bytes to both files, so the two cannot drift apart. The record sizes are those of `internals/cms-module-format.md` (the image split at 65535, §7).

**Record limits.** A record is 1 to 65535 bytes. 65535 is the largest length two bytes hold. The guest does not archive an empty record: `VMARC PACK` of a file with one ends with `Unexpected error during output. RC=6.` and writes no archive (`fixtures/vmarc/emptyrec.log`). A zero length would also be the end marker, so the format cannot hold one either. The archive writers (`ld370 -vmarc` and the model writer in `vmarc.py`) refuse it. The records `ld370` builds for a MODULE are never empty (header 80 bytes, image chunks, table), so the MODULE path has no such check.

## 4. The date

The six date bytes carry the time stamp of the **guest file** that was packed (minute resolution, so the seconds are `00`; the `listfile` lines in the fixtures' logs show the same minute). `VMARC UNPACK` gives the file it creates that date again, not the time of the unpacking (`fixtures/vmarc/roundtrip-rc12.log`: the archive was read in at 09:04, the unpacked `RC12 MODULE` is listed at 8:59, the minute of the member). `ld370` has no file to take it from and stamps the time of the link: the host clock, or `LDDATE` (`YYDDD`) and `LDTIME` (`HHMMSS`) when they are set, the same two variables and resolution as the transmission date of `-xmit` and the IDR (`ld_clock` in `ld370/src/ld370.c`; the year has no century, 2000 is the epoch). `LDDATE=26366` (day 366 in a common year) is accepted and written as `26/12/31`: this is the deliberate clamp in `ddd_to_md` (`ld370/src/ld370.c`), the same as in `-xmit`. With both pinned an archive is reproducible, and the tests pin them to the guest's time to compare byte for byte. A year after 1999 is stored as two digits, as the guest does (`26`).

The seconds are the one field the guest's own archives never fill (they carry `00`). `ld370` writes the real seconds of its clock, so this was measured separately: an archive stamped `26/12/02 09:05:23` (`LDDATE=26336 LDTIME=090523`, `fixtures/vmarc/seconds-23.vmarc`) and one stamped with the host clock of the run (not kept, the clock is not reproducible) were both read in with `DISK LOAD`, listed by `VMARC LIST` and unpacked by `VMARC UNPACK` without a message other than the byte counts; the unpacked `MODULE` is listed at the minute of the member (`9:05` for the first), the module runs and ends with `Ready(00012);` (`fixtures/vmarc/roundtrip-seconds.log`). The guest takes the field and drops the seconds.

## 5. The methods and what the reader does with them

Byte 9 selects the method. For STORE the member is as section 3 says. A compressed member (LZW, S2) has its records compressed **from byte 10 on**, and its head has no length. A reader that only knows STORE therefore cannot skip such a member to find the next one: it cannot tell where the member ends. The reader in the tests (`vmarc.py`) stops at the first member that is not STORE with a message that names the member and its byte, and does not guess:

    vmarc: member 2 at byte 160: method byte (byte 9) is X'00', not X'01' (STORE); only STORE members are read

The fixtures `same-lzw.vmarc`, `same-s2.vmarc` (one compressed member each) and `mixed.vmarc` (a STORE member, then an LZW member) are the guest's own archives for this case. Note that the guest's `VMARC LIST` can name every member of such an archive; only a STORE-only reader cannot.

## 6. File names

A CMS file name is 1 to 8 characters. The set `ld370` accepts, **measured on the guest** (`fixtures/vmarc/names.log`, `names-use.log`; 41 candidates, each as the name of a one-record member, unpacked with `VMARC UNPACK`, listed with `LISTFILE`, and found by name with `STATE`):

| | Characters |
|---|---|
| accepted | letters (written upper case), digits (a leading digit is accepted, `1ABC`), and `$ + - : _` |
| refused although the guest's UNPACK takes them | `#` and `@` |
| refused, the guest refuses them too (`Invalid character 'x' in fileID ... RC=20`) | `. * % = ( ) ! & / , ' " ? < > ; | ~ ` \ { } [ ] ^` and the blank (for `[ ] ^` the guest names the character as a blank) |

`#` and `@` are accepted by UNPACK, but on the console of CMS they are the line-end and the character-delete characters, so a file with one of them in its name cannot be named at the console (`names-use.log`: `state A#B module a` gives `Incomplete fileID specified.`, `state A@B module a` gives `File 'B MODULE A' not found.`). This is a conservative rule and it is reversible (one `strchr` in `cms_valid_name`). Lowercase EBCDIC letters are accepted by UNPACK, and `ld370` writes upper case, as CMS does for a name typed at the console. The default name is the output file's name up to the first period, in upper case (`-o hello.bin` gives `HELLO`), the same rule as the member name of `-xmit`; `--name FN` sets it. A name that is empty or outside the set is an error (RC 2).

## 7. What `ld370` writes

    ld370 --cms-module -vmarc -o OUT OBJ...      OUT (the MODULE) and OUT.vmarc
    ld370 --cms-module -vmarc --name FN -o OUT OBJ...
    ld370 --cms-module --pack -vmarc -o OUT FN.FT=FILE...   OUT.vmarc only, no link, no MODULE

| Rule | |
|---|---|
| `-vmarc` needs `--cms-module` | otherwise RC 2 |
| `-vmarc` is additive | `OUT`, the MODULE, is written as before and is the same file with or without it; `OUT.vmarc` is the suffix appended, like `OUT.xmit` |
| member | `FN MODULE A1`, RECFM V, LRECL = the longest record of the MODULE, STORE |
| `--name FN` | allowed under `--cms-module` only with `-vmarc`; `--dsn` stays refused |
| the archive cannot be opened | RC 1, and the MODULE is not written either |
| a write error | RC 1, the message names the file that failed |
| an invalid `LDDATE`/`LDTIME` | RC 2, found before any file is opened: no `OUT` and no `OUT.vmarc` is left behind |

`--pack` (with `--cms-module -vmarc`; without `-vmarc` it stays refused, RC 2):

| Rule | |
|---|---|
| operand | `FN.FT=FILE`; FN and FT are folded to upper case, FN as for `--name`; the file mode is always `A1` |
| `FT` | `MODULE` or `TEXT`; any other type is refused (RC 2) |
| `MODULE` file | a `--cms-module` output (2-byte length + record, nothing else), copied record by record into a V member, LRECL = its longest record; refused (RC 2) when it is not one: a record that runs past the end of the file, an empty record (the guest's `VMARC PACK` fails on it, `emptyrec.log`), a first record that is not 80 bytes, fewer than 2 records (a header and an image, no loader table, is a MODULE: `--genmod nomap`; the guest packs V files of two records, `v2rec`) |
| `TEXT` file | an F 80 member of `size / 80` records; refused (RC 2) when its size is 0 or not a multiple of 80 |
| order and names | the members go in the order of the operands; the same `FN FT` twice is refused (RC 2) |
| date | one clock for all members (`LDDATE`, `LDTIME`, else the host clock) |
| output | `OUT.vmarc` only; `OUT` is not written. `--name`, `--entry`, `--include`, `--load-address` and `--allow-unresolved` are refused (RC 2) |
| checks first | every file is read and checked before the archive is opened; a refused operand leaves no archive (RC 2), an unreadable file likewise (RC 1), a write error removes the half-written archive (RC 1) |

## 8. Equivalence with the guest

For each of `rc12`, `admain` (two decks, an A- and a V-constant), `big` (4008-byte image) and `huge` (70008-byte image, the image record split at 65535) the archive that `ld370` writes is **byte-identical** to the one the guest's `VMARC PACK` writes from the MODULE that the guest's `LOAD` and `GENMOD` wrote (`ld370/tests/cms/run.sh`). Eight further guest archives (F files of 1, 3, 21 and 200 records, V files of 2 and 3 records and the two card boundaries) and one two-member archive are matched by the independent model writer in `vmarc.py`, which is not `ld370` code.

`ld370 --cms-module --pack -vmarc` is **byte-identical** to the guest as well: `RC12.TEXT` (an F 80 member, `pktext`), `RC12.TEXT` followed by `RC12.MODULE` (two members, `pkmix`: `VMARC PACK ... (STORE`, then `(APPEND`), and the single MODULE members `rc12`, `admain`, `big` and `huge` of above. Two MODULEs in one archive are matched by the model writer. The guest unpacked the archive `ld370` wrote for `pkmix`: `RC12 TEXT` is back as the F 80 file of the same three cards (the dump of it equals the TEXT that went in), a module made of it with `LOAD` and `GENMOD` ends with `Ready(00012);`, and so does the unpacked `RC12 MODULE` (`fixtures/vmarc/roundtrip-pack.log`).

On the guest the round trip was done for all four: `DISK LOAD` of the archive that `ld370` wrote, `VMARC UNPACK`, `listfile` shows `V`, the records and the blocks, the MODULE is identical to the one `ld370` wrote, and `rc12` run by name ends with `Ready(00012);` (`fixtures/vmarc/roundtrip-*.log`). A member date with non-zero seconds, which is what `ld370` writes whenever `LDTIME` is not set, was round-tripped separately (section 4).

## 9. Procedure on the guest

The container, the card reader (device 00C) and the punch (device 00D) are set up as `internals/vm-cms.md` describes. The steps that belong to the archives:

1. A file goes in as a DISK LOAD deck, which restores the file with its attributes: `diskdump.py encode RECS -o DECK` for a file given as records, and `vmarc.py todeck OUT.vmarc FN -o DECK` for an archive, which becomes the F 80 file `FN VMARC A1` (its cards are the 80-byte records of the stream). The deck goes to the reader behind a first card `USERID  MAINTC` (`ld370/tests/cms/README.md`); on the guest `DISK LOAD`.
2. `VMARC UNPACK fn VMARC A` unpacks, `VMARC LIST fn VMARC A` lists; `VMARC PACK fn ft A out VMARC A (STORE` packs with the method STORE, `(LZW` or `(S2` the others; `(APPEND` adds a member to an existing archive.
3. The archive comes out with `DISK DUMP out VMARC A` into the punch, captured as for any file (`ld370/tests/cms/README.md`); `vmarc.py fromdump` takes the archive bytes out of the deck.

The member date of an archive made on the guest is the time the file was created there (the `DISK LOAD` of the source). `vmarc.py ldenv ARCHIVE` prints the `LDDATE`/`LDTIME` that make `ld370` stamp the same minute; the tests use it.

## 10. Fixtures

All in `ld370/tests/cms/fixtures/vmarc/`, each name with up to four files: `NAME.recs` (the records that went in), `NAME.dump` (the punch deck of the guest's archive), `NAME.vmarc` (the archive bytes taken from it) and `NAME.log` (the console log of the run).

| Name | Content |
|---|---|
| `f1rec`, `f3rec`, `f21rec`, `f200rec` | F 80 files of 1, 3, 21 and 200 records |
| `v3rec`, `v2rec` | V files: records of 7, 10 and 300 bytes (LRECL 300), and of 7 and 1000 bytes (LRECL 1000, longer than a 800-byte block) |
| `v38rec`, `v39rec` | V files whose member data ends on the 80-byte boundary (38 + 2 + 38 + 2 = 80) and one byte past it |
| `rc12`, `admain`, `big`, `huge` | the MODULEs of `ld370 --cms-module` (no `.recs` here: their records are the oracle `*.module.recs` of `fixtures/rc12`, `fixtures/adcon` and `fixtures/probes/genmod-big`) and their guest archives |
| `two` | two members: `f1rec`, `v3rec` (`VMARC PACK ... (APPEND`) |
| `same-lzw`, `same-s2`, `mixed` | the guest's LZW and S2 archives and a STORE+LZW one (section 5); `same.recs` (a compressible F 80 file of 40 records) and `same.log` are the input and the log of their packing |
| `emptyrec` | the V file of three records (4, 0 and 4 bytes) and the guest's refusal to pack it (`RC=6`); no archive |
| `names`, `names-use` | the measurement of section 6, `.log` only |
| `pktext`, `pkmix` | the guest's archives of `RC12 TEXT` (F 80, from `fixtures/rc12/rc12.text`) and of `RC12 TEXT` + `RC12 MODULE`; `pktext.recs` is the TEXT as records, `pack.log` the guest log of the packing and the punch |
| `roundtrip-pack.log` | the guest round trip of `ld370 --pack`'s `pkmix` archive: `VMARC LIST`, `VMARC UNPACK`, both members run as `Ready(00012);`, the unpacked TEXT dumped |
| `roundtrip-NAME.log` | the guest round trip of the archive that `ld370` wrote |
| `seconds-23.vmarc`, `roundtrip-seconds.log` | an archive that `ld370` wrote with the date `26/12/02 09:05:23`, and the guest log of its round trip and of one stamped with the host clock (section 4) |

The reader and the model writer are `ld370/tests/cms/vmarc.py`; the tests are the `-vmarc` and `--pack` sections of `ld370/tests/cms/run.sh`.

## 11. Open

- **LZW and S2** are not written, and not read (section 5). A reader for them would need the compression's definition, which is not measured.
- **Other file types** for `--pack` (EXEC, DATA, text files with records of their own length) are refused; the format holds for them, but how a host file maps to records (lines, trailing blanks, empty lines, which the guest cannot pack) has to be decided first.
- **TEXT members of other record lengths** than 80 are not written: a TEXT deck is F 80.
