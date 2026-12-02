# CMS MODULE-File Format (VM/370 R6) — Reference for a host-native MODULE writer

**Target product:** VM/370 **Release 6 Community Edition V1 R1.2** CMS (`query cmslevel` → `VM/370 CMS Community Edition Version 1 Release 1.2`), S/370, 24-bit. CMS is the single-user operating system that runs in a VM/370 virtual machine. The file this document describes is a CMS file of type `MODULE`: a program saved in executable form, CMS's counterpart of an MVS load module (a member of a load library). `GENMOD` (`DMSMOD`) writes it from a storage image that the CMS loader (`LOAD`, `DMSLDR`) built from TEXT decks, the object decks of CMS (the same ESD, TXT, RLD and END card images as an MVS object module). `LOADMOD` (`DMSMOD`) reads it back into storage, and `MODMAP` (`DMSMDP`) prints the table of names and addresses that the file carries. The terms that MVS does not have are explained in "CMS terms for MVS readers" below, and each of them again where it first matters.

**Authority rule:** the CMS source is authoritative: the assembler source modules `DMSMOD`, `DMSLDR`, `DMSLIO`, `DMSLSB`, `DMSDSK`, `DMSMDP` (CMS's modules are named `DMSxxx`) and the macros `NUCON`, `LDRST`, `FSTB`, `FVS` that map CMS's data areas (§2). Every claim that can be measured was measured on a running guest (§14). The public manuals (GC20-1818, SY20-0887) are cross-reference only; where they differ the source wins (§17). Every field below is cited to a source sequence number as `module:seq`, with `seq` the eight-digit sequence field in columns 73-80 of the assembler source (not a file line number; the update files insert lines between existing sequence numbers). Where a rule is only read from source and was not measured, the text says "source only". Where a rule was measured on the guest, it names the fixture or probe log under `ld370/tests/cms/fixtures/`.

**What the file is not:** there is no object/loader record format (no ESD/TXT/RLD/END cards) in a MODULE. A MODULE is a header, a flat memory image, and an optional table of the loader's symbol entries. Relocation is not stored (§9). An MVS load module, by contrast, is a stream of CESD, control, text, RLD and IDR records that program fetch relocates when it loads the module (`internals/load-module-format.md`).

## How to read this document

| You want to | Read |
|---|---|
| change or review the writer (`ld370 --cms-module`) | §15 (writer rules) and §17 (divergences). Both name the rules of §5 to §9 they rest on by section number and are meant to be read without the rest |
| check a rule against its evidence | §5 to §9 (file layout, with the source citation and the measurement for each rule), then §10 to §13 and §18 for the loader input, the address rules, the transient form, the DISK DUMP card format and the text library |
| find a fixture or a probe | §14 |
| see what is not known | §16 |

*Brief* in §9 and §17 is the task description of the CMS spike, which assumed the things that §17 corrects. *Oracle* is a file that CMS itself wrote on the guest (`fixtures/*/oracle/`); the output of `ld370` is compared with it.

## CMS terms for MVS readers

| Term | What it is | Nearest MVS counterpart |
|---|---|---|
| guest | the running VM/370 system (under the Hercules emulator, in a container) on which everything here was measured | none |
| minidisk | a virtual disk of a VM/370 user; here it is formatted in 800-byte blocks | a volume, but private to one user |
| `fn ft fm` | file identifier: filename, filetype, filemode (disk letter and a digit). `name MODULE A1` is the file `name` of type `MODULE` on the disk accessed as `A`. The type says what the file is (`TEXT`, `MODULE`, `TXTLIB`); there is no hierarchy and no catalog | a data set name, with the filetype in the place of the last qualifier |
| TEXT deck | a file of 80-byte object-deck cards (`fn TEXT`), the output of `as370` | an object module (`SYSLIN` input) |
| `READCARD` | CMS command that reads a card deck from the virtual card reader into a file (`READCARD fn TEXT A`) | the JES2 reader, which reads a deck into a job stream and not into a data set |
| `LOAD`, `INCLUDE` | read TEXT decks, resolve the references between them and put the program into storage; they also build the loader table (below). The program is not saved; only the load map file is written (§7) | the Loader (`IEWLDRGO`, link and go): it resolves the references and places the program in storage without writing a load module; the linkage editor plus program fetch in one step |
| `GENMOD` | saves the loaded storage image as a `MODULE` file | the `SYSLMOD` output of a link-edit step |
| `LOADMOD` | reads a `MODULE` file back into storage, at the address in its header (§9). A module is run by typing its name as a command (§8) | program fetch |
| `MODMAP` | types the loader table of a `MODULE` | the module map of a link-edit listing |
| image | the bytes of the program in storage, from its first to its last address; the body of a `MODULE` | the text of a load module |
| loader table | the loader's table of names (sections, entries, external references) with flags and addresses; `GENMOD` saves it as the last record of the `MODULE` (§7) | the CESD of a load module |
| user area, `X'20000'` | the part of storage where CMS puts user programs; it starts at `X'20000'` in this build (§11). A `MODULE` always runs at the address it was generated at | the private area a job step runs in, but at a fixed address |
| `NUCON`, nucleus | the nucleus is the resident core of CMS; `NUCON` is the macro that maps its fixed fields (the nucleus constants). The loader keeps its state there, and the header of a `MODULE` is a copy of 80 bytes of it (§5) | the fixed system fields of MVS (PSA, CVT) |
| `TXTLIB` | a library file of TEXT members. After `LOAD` has read its decks, it searches the libraries named by `GLOBAL TXTLIB` for the names still undefined (the "library phase", §15.2, §18) | a `SYSLIB` object library used for the linkage editor's automatic call |
| FST | file status table: the directory entry of a file on a minidisk (§13.2) | a DSCB |
| V records, 800-byte blocks | a `V` file holds variable-length records, each stored with a 2-byte length in front, in blocks of 800 bytes (§3, §13.3). The length does not count itself | RECFM=V, whose 4-byte RDW does count itself |
| `DISK DUMP`, `DISK LOAD` | `DISK DUMP` writes a CMS file as 80-byte cards (to the virtual punch), with the file's attributes in an end card; `DISK LOAD` reads such a deck from the reader and recreates the file. This is how a file leaves and enters the guest (§13) | an unloaded data set (IEBCOPY unload, TRANSMIT) |

---

## 1. Environment and procedure used for the measurements

| Item | Value |
|---|---|
| Docker image | `rosspatterson/vm370:1.6.12` (image ID `6b6794532b30`) |
| System | VM/370 R6 Community Edition V1 R1.2 |
| Emulator | Hercules 3.13+H0782 |
| CMS user | `MAINT`; minidisk A (work), H = MAINT 393 `MNT393` (source), E1 = MAINT 193 and K1 = MAINT 093 (update files) |
| Terminal | 3270 scripted with `s3270` |
| Container | removed after the measurements |

A measurement run has four steps. The set-up of the devices (the container, the card reader 00C and the punch 00D, how a deck is sent) is described in `internals/vm-cms.md` ("Spool, reader, punch, printer, console" and "Build and test from the host"). The commands of these runs are in `ld370/tests/cms/README.md`, "Procedure on the guest".

1. Cards in: the TEXT deck goes to the guest's card reader as 80-byte EBCDIC cards behind a header card (`ID MAINT`). On the guest, `READCARD fn TEXT A` stores it as a file.
2. Run: `LOAD fn … (CLEAR MAP` (CMS options follow a `(`; `CLEAR` zeroes the user area before the load, so gaps stay zero, §6.3), `GENMOD name`, run the module by name (the console shows `Ready(rrrrr);`, the return code), `MODMAP name`.
3. Cards out: `DISK DUMP fn MODULE A` punches the file as cards. The punch writes them raw (binary-safe in both directions) to a file in the container, which is copied to the host.
4. `ld370/tests/cms/diskdump.py` decodes the card file into records (§13).

The spool punch adds four banner cards and a `USERID` card in front of the DISK DUMP deck and a blank card after it. These are not part of the DISK DUMP format (`diskdump.py` keeps them as `pre`/`post`).

---

## 2. Source modules (fn ft fm, minidisk, user)

All under user `MAINT`, minidisk 393 (label `MNT393`, accessed as mode H) unless noted. Read `DMSMOD ASSEMBLE H1` as: the file `DMSMOD` of type `ASSEMBLE` (assembler source) on the disk accessed as `H`, filemode number 1; the type `MACRO` is a macro source. The cited sequence numbers come from the listing after the update files are applied (`<fn> UPDATES H1` names the applied updates; `<fn> UPDLOG H1` is the apply log).

| fn ft fm | Role | Applied updates (disk) |
|---|---|---|
| `DMSMOD ASSEMBLE H1` | `GENMOD` (writes MODULE), `LOADMOD` (reads it) | R09142DS, R13683DS, R14823DS (E1 = MAINT 193) |
| `DMSLDR ASSEMBLE H1` | loader proper: reads TEXT-deck cards, builds the image, the loader table, start address; terminate | R08891DS … R14133DS (14, E1), HRC006DS, HRC309DS (K1 = MAINT 093) |
| `DMSLSB ASSEMBLE H1` | `LOAD`/`INCLUDE` option parsing (`CONSPAR`), `RESET`, `ORIGIN` | E1/K1 updates exist, not read in detail |
| `DMSLIO ASSEMBLE H1` | loader I/O: LOAD MAP lines and messages (`ENTPNT`, `INVTXT`) | E1/K1 updates exist, not read in detail |
| `DMSLGT ASSEMBLE H1`, `DMSLOA ASSEMBLE H1` | loader helpers (text-library access, option parsing glue) | E1/K1 updates exist, not read in detail |
| `DMSDSK ASSEMBLE H1` | `DISK DUMP` / `DISK LOAD` | R10475DS (E1) |
| `DMSMDP ASSEMBLE H1` | `MODMAP` (types the loader table of a MODULE) | none |
| `DMSLSY ASSEMBLE H1` | private-code symbol generator (`Z000001`…); no effect on the file apart from header bytes +44…+67 (§5) | none |
| `NUCON MACRO H1` | nucleus constants: loader fields that form the header (§5) | |
| `LDRST MACRO H1`, `FSTB MACRO H1`, `FVS MACRO H1` | loader work area/flag equates, FST layout, file-variable section | |

Not found on the guest: no RLDSAVE option in any of these sources (§9).

---

## 3. File attributes

| Attribute | Value | Source |
|---|---|---|
| fn ft fm | `name MODULE A1` by default; name from the command, or (no name given) the name of the first defined loader-table entry (§6); mode `A1` unless a mode is given | `DMSMOD:00158000-00202000`, `DMSMOD:00330000` (`AONE`) |
| ft | must be `MODULE` if a type is given, else `INVALID FILETYPE` | `DMSMOD:00185000-00186000` |
| Record format | **V** (variable) by default; **F** only for a transient system module (§12) | `DMSMOD:00662000` (`DSKFV DC CL2'V'`), `DMSMOD:00287000` |
| Written by | `WRBUF` calls, one record per call: header (80 bytes), image chunks, table | `DMSMOD:00289000-00322000` |
| Maximum image record | 65535 bytes (`F65535`); a longer image is split | `DMSMOD:00300000-00311000` |
| LRECL as shown by `LISTFILE (FORMAT` (the CMS command that lists files with their record format and length) | the longest record: 80, or 100 (table of 5 entries), or 65535 for large images | measured: `rc12` V 80, `adcon` V 100, `huge` V 65535 |
| Existing file | an existing `name MODULE` is erased first (`GENMOD` replaces it) | `DMSMOD:00265000-00269000` |
| Read-only disk | `DISK 'MODE' IS READ/ONLY` (037E) | `DMSMOD:00326000-00327000` |
| Disk blocks | 800-byte blocks; V file records are stored back to back with a 2-byte length prefix (§13) | `FSTB` / measured |

---

## 4. Record order

A non-transient MODULE has **two or three** records, in this order:

| # | Record | Length | Present | Source |
|---|---|---|---|---|
| 1 | header | exactly 80 | always | `DMSMOD:00289000-00299000` |
| 2 | image `FROM..TO` | `TO-FROM`, split in records of at most 65535 | always (TO > FROM, else error 84) | `DMSMOD:00300000-00311000` |
| 3 | loader table | `TBENT × 20` | only if `TBENT ≠ 0` (not for `NOMAP`) | `DMSMOD:00312000-00322000` |

The first record is read into a buffer first; its fields decide how many bytes the image and table records contain (§5). A reader must therefore walk records by the header, not by count: `LOADMOD` reads `LASTLOC-FRSTLOC` bytes in chunks of at most 65535, then `TBENT × 20` bytes (`DMSMOD:00443000-00466000`).

Measured record lengths: `rc12` 80/8/60; `adcon` 80/56/100; `big` 80/4008/60; `huge` 80/65535/4473/60 (the image is split in two records). `NOMAP`: 80/56 (`probes/genmod-opts/g3`). Records of one file are stored in this order and nothing else follows: the last record is the table (or the image).

---

## 5. Header record (80 bytes)

The header is a verbatim copy of 80 bytes of the CMS nucleus constant area (the fixed fields of the resident nucleus, mapped by the macro `NUCON`; the loader keeps its state there) starting at `STRTADDR`, with `TBENT` replaced by the count from the register: `MVC 0(80,R9),STRTADDR` (`DMSMOD:00293000`), `STH R8,TBENT-STRTADDR(R9)` (`DMSMOD:00294000`), written as 80 bytes (`DMSMOD:00295000`). `LOADMOD` copies only some of the fields back (last column); everything else is ignored on read.

| off | len | field | content (measured) | read by `LOADMOD` | source |
|---|---|---|---|---|---|
| +0 | 4 | `STRTADDR` | start/entry address (§8) | yes → `STRTADDR` | `NUCON:00252100`; `DMSMOD:00375000`, `00430000` |
| +4 | 4 | `FRSTLOC` | address of the first image byte | yes (load address) | `NUCON:00252200`; `DMSMOD:00376000`, `00442000` |
| +8 | 4 | `LASTLOC` | address after the last image byte (exclusive) | yes | `NUCON:00252300`; `DMSMOD:00376000`, `00442000` |
| +12 | 4 | `LOCCNT` | loader location counter, the end of the loaded area (doubleword aligned) | yes → `LOCCNT` | `NUCON:00252400`; `DMSMOD:00431000` |
| +16 | 4 | `LDRADDR` | stale loader return address; constant `00F82774` in every file of this build | no | `NUCON:00252500` |
| +20 | 4 | `LDRRTCD` | loader return code; `0` in all measured files | no | `NUCON:00252600` |
| +24 | 8 | `PSW` | `0000000000000161` in all measured files; `EXEC2` stores R0 into `PSW+4` (+28..+31), so the value is a stale R0 from the `START (NO` call | no | `NUCON:00252700`; `DMSLDR:00262000` |
| +32 | 1 | `FLAG1` | see below | bit `X'01'` (`SYSTEM`) tested | `LDRST:00010000-00018100`; `DMSMOD:00479000` |
| +33 | 1 | `FLAG2` | see below | bit `X'80'` (`STRINITC`) tested | `LDRST:00020000-00029000`; `DMSMOD:00467000` |
| +34 | 2 | `TBLCT` | loader-table count during the load (3 for one deck: `NUCON`, `SYSREF`, the CSECT); equals `TBENT` unless `NOMAP` | no | `DMSLDR:01382000`, `NUCON:00252800` |
| +36 | 2 | `PRHOLD` | cumulative length of the pseudo-registers (`X'0018'` for `pr/r1`, §7); `0` without PR | no | `NUCON:00252900`; `DMSLDR:01402000` |
| +40 | 2 | `TBENT` | number of 20-byte entries in record 3; `0` with `NOMAP` or transient | yes | `NUCON:00262000`; `DMSMOD:00294000`, `00432000` |
| +42 | 1 | `UNRES` | `X'80'` if undefined names remained at the end of the load; `0` otherwise | no | `NUCON:00263050`; `DMSLDR:01413000` |
| +43 | 1 | `MODFLGS` | see below | yes (DOS/OS check) | `NUCON:00263150-00263450`; `DMSMOD:00629000-00631000` |
| +44 | 4 | `GET1` | stale; `02C5E2C4` (`X'02' 'ESD'`, the last card type seen) in every measured file | no | `NUCON:00264000` |
| +48 | 8 | `DSYM` | private-code symbol work area; `000000000000020C` | no | `NUCON:00265000` |
| +56 | 4 | `JSYM` | `00000014` | no | `NUCON:00266000` |
| +60 | 8 | `NXTSYM` | next unique symbol, `Z000002 ` (`E9F0F0F0F0F0F240`) | no | `NUCON:00267000` |
| +68 | 4 | `ALIASENT` | `0` | no | `NUCON:00269000` |
| +72 | 4 | `DYNAEND` | `0` | no | `NUCON:00269100` |
| +76 | 4 | `OSMODLDW` | `0` | no | `NUCON:00271100` |

Bytes +16..+39 and +44..+79 were bit-identical in all 28 measured MODULE files (`fixtures/**/*.module.dump`), apart from the fields in the table that vary by design (`+0..+15`, `FLAG1/2`, `TBLCT`, `TBENT`, `MODFLGS`). A writer that needs byte-identity with this guest emits them as constants (§15.1).

**`FLAG1`** (`LDRST:00010000-00018100`; written from the loader at the end of the load, `DMSLDR:01380000-01381000`):

| bit | name | meaning | observed |
|---|---|---|---|
| `X'80'` | `ABSOLUTE` | absolute load | never set |
| `X'40'` | `FSTXTADR` | first text address saved (set at the first TXT card, `DMSLDR:01092000-01095000`) | set in every file |
| `X'20'` | `COMMONEX` | common entries exist | never |
| `X'10'` | `PREXIST` | private-code entries exist | never |
| `X'08'` | `ENDCDADR` | an END-card address or `RESET` fixed the entry (§8) | set for `END E4` and `RESET` (`FLAG1 = 4C`) |
| `X'04'` | `NOERASE` | do not erase the LOAD MAP | set (`FLAG1 = 44`), set by `LOADMOD` for the running state too (`DMSMOD:00441000`) |
| `X'02'` | `WORKFILE` | work file exists | never |
| `X'01'` | `NODUP` | no message 202W; **GENMOD `(SYSTEM` sets this same bit** (`OI LDRFLAGS,SYSTEM`, `SYSTEM EQU X'01'`) | `FLAG1 = 45` with `SYSTEM` |

**`FLAG2`** (`LDRST:00020000-00029000`): `X'80'` `STRINITC` call `STRINIT` at `LOADMOD` time; `X'40'` `NOMAP`; `X'20'` `APRILB`; `X'10'` `NOAUTO`; `X'08'` `TYPE`; `X'04'` `NOREP`; `X'02'` `NOINV`; `X'01'` `NOLIBE`. Measured: `X'80'` when the image starts at the user area (`FROM` not given, or the first entry is at `X'20000'`), `X'00'` otherwise (§6). The options of `LOAD` set their bits (`probes/lib/f1..f6`, `w2..w4`, `genmod-flags/l1`): `TYPE` `X'08'`, `NOREP` `X'04'`, `NOINV` `X'02'`, `NOMAP` `X'40'`, `NOAUTO` `X'10'`, `NOLIBE` `X'01'`; `NOCLEAR` leaves it alone; `LOAD … (NOMAP` sets `X'40'` and still writes a table (it is `GENMOD (NOMAP` that drops the table). `GENMOD (NOSTR` clears `X'80'` only (`g5`: `X'00'`), `STR` sets it (`n2`). A combination is the OR of its bits (`f6`: `X'DF'`).

**`MODFLGS`** (`NUCON:00263200-00263450`): `X'80'` `NOMAP`, `X'40'` `CLEAR` option, `X'20'` module generated with `DOS`, `X'10'` generated with `ALL`, `X'08'` `SYSLOAD`, `X'04'` call from `DMSMDP`. GENMOD sets the byte to `0` and then applies `NOMAP`/`MAP`/`DOS`/`OS`/`ALL` (`DMSMOD:00169000`, `00680000-00695000`). Measured: `NOMAP` → `X'80'`, `ALL` → `X'10'`, `DOS` → `X'20'`, `OS`, `STR`, `NOSTR`, `MAP` → `X'00'`; the bits add (`ALL DOS` `X'30'`, `SYSTEM DOS ALL NOMAP NOSTR` `X'B0'`, `probes/genmod-flags`). `GENMOD (SYSTEM` sets `FLAG1` `X'01'` (`X'45'`), also with `NOMAP`; on a transient module see §12.

Example, `rc12` (`fixtures/rc12/oracle/rc12.module.recs`, record 1, 80 bytes):

```
00020000 00020000 00020008 00020008   STRTADDR FRSTLOC LASTLOC LOCCNT
00F82774 00000000 00000000 00000161   LDRADDR LDRRTCD PSW
44 80 0003 00000000                    FLAG1 FLAG2 TBLCT PRHOLD
0003 00 00 02C5E2C4                    TBENT UNRES MODFLGS GET1
000000000000020C 00000014 E9F0F0F0F0F0F240  DSYM JSYM NXTSYM
00000000 00000000 00000000             ALIASENT DYNAEND OSMODLDW
```

---

## 6. Image records: `FROM`..`TO`, gaps

The image is the storage content from `FRSTLOC` up to, not including, `LASTLOC`. The `GENMOD` options `FROM name` and `TO name` choose the part of the loaded storage that is saved. It is copied from storage at the address, not rebuilt from the TEXT decks, so it contains what the loader and the earlier storage state left in it.

### 6.1 `FROM` and `TO`

| Rule | Source |
|---|---|
| `FROM` and `TO` take **loader-table entry names**, not addresses. A hex address gives `ENTRY POINT … NOT FOUND` (RC 40). | `DMSMOD:00224000-00238000`, `00563000` |
| `TO` default is `LOCCNT` (end of the loaded area) | `DMSMOD:00204000` |
| `FROM` default: if no `FROM`, **the entry whose name equals the module name**, if there is one; else the **third entry from the top of the loader table** (`ALDRTBLS-60`), the first *defined* entry (entries 1 and 2 are `NUCON` and `SYSREF`). With no module name given, the module name becomes that entry's name. | `DMSMOD:00242000-00259000` |
| `TO ≤ FROM` → `INVALID USE OF FROM AND TO OPTIONS` (RC 24) | `DMSMOD:00261000-00264000`, `00581000` |
| nothing loaded (table count ≤ 2) or location counter not moved → `NO FILES LOADED` (RC 40) | `DMSMOD:00162000-00166000` |
| image length > 65535 → several records of 65535, last one the remainder | `DMSMOD:00300000-00311000` |
| `FROM`/`TO` use the entry's address value, high byte cleared | `DMSMOD:00230000-00231000`, `00236000-00237000` |

Measured (`probes/genmod-opts`, `genmod-name`, `genmod-entry`; `adcon` image 0x38 bytes at `X'20000'`: ADMAIN 20000, ADSUB 20028, ADDAT 20030):

| Variant | `FRSTLOC` | `LASTLOC` | `FLAG2` | records |
|---|---|---|---|---|
| default | 20000 | 20038 | `80` | 80/56/100 |
| `FROM ADSUB` | 20028 | 20038 | `00` | 80/16/100 |
| `FROM ADSUB TO ADDAT` | 20028 | 20030 | `00` | 80/8/100 |
| `FROM ADDAT` | 20030 | 20038 | `00` | 80/8/100 |
| `TO ADDAT` | 20000 | 20030 | `80` | 80/48/100 |
| `FROM ADDAT TO ADDAT` | error: `INVALID USE OF FROM AND TO OPTIONS` | | | |
| `FROM ADDAT TO ADSUB` | same error | | | |
| `FROM NOSUCH` | error: `ENTRY POINT NOSUCH NOT FOUND` | | | |
| module `E2` (CSECTs E1 E2 E3 at 20000/20008/20010), no `FROM` | 20008 | 20018 | `00` | 80/16/100 |
| module `ZZ` (no entry of that name) | 20000 | 20018 | `80` | 80/24/100 |

`STRTADDR` is independent of `FROM` (always the entry address, §8): `FROM ADSUB` writes `STRTADDR = 20000` with an image that starts at 20028 and does not contain it. `LOADMOD` copies the header values verbatim, so such a file loads but its start address lies outside the image (the run was not tested; see §16).

**Pitfall — entry created early by `RESET`.** `(RESET name)` creates the entry in the loader table at option time, before the first ESD. It becomes the first defined entry, hence the default `FROM`. Measured: `load e1 e2 e3 (reset e3` then `genmod x3` → `FRSTLOC 20010`, image 8 bytes, `STRTADDR 20010`; `reset e2` → `FRSTLOC 20008`. `MODMAP` of the first file prints `E2 E1 E3 SYSREF NUCON`: the table is in reverse definition order (§7). Do not assume the default `FROM` is the lowest address.

### 6.2 `STRINIT` flag

If `FROM` is the start of the user area (`AUSRAREA`) and `NOSTR` was not given, GENMOD sets `FLAG2 X'80'`; with an explicit `STR` it is set regardless (`DMSMOD:00270000-00277000`; `AUSRAREA` is the nucleus constant `V(INITSUB)`, `NUCON:00232000`). `LOADMOD` then runs `STRINIT` unless the SUBSET flag is on (`DMSMOD:00467000-00469000`). Measured: default `80`; `STR` `80`; `NOSTR` `00`; `ORIGIN 30000` `00`; any `FROM` ≠ user area `00`.

### 6.3 Gaps and padding

The loader writes only TXT data and aligns each CSECT start to a doubleword (`DMSLDR:00729000-00732000`); the location counter is rounded to a doubleword at `START (NO)` (`DMSLDR:00263000-00266000`). Bytes the TEXT decks do not write are **whatever was in storage**:

- Alignment padding inside a CSECT is written by TXT (assembler zeros) and is zero.
- A gap between CSECTs and the tail up to `LOCCNT` are not written by the loader. With `LOAD (CLEAR` (sets `MODFLGS X'40'`, `DMSLSB:00668300`; after option parsing `CLRCOR` releases and clears storage from the location counter up to `FREELOWE`, `DMSLSB:00577400-00590500`) they are zero. With `NOCLEAR` they hold the previous contents.

Measured (`probes/genmod-gap/i0`): after a deck that fills storage with `X'FF'`, a `NOCLEAR` load of `adcon` leaves the CSECT-internal pad zero but the inter-CSECT gap (offsets 0x24-0x27) and the tail (0x34-0x37) read `FFFFFFFF` in the MODULE. With `CLEAR` they are zero. A writer produces zeros (equivalent to `CLEAR`).

### 6.4 `ORIGIN`

`LOAD (ORIGIN addr` places the first CSECT at `addr` (hex, `DMSLSB:00603000-00618000`); the loader table, `STRTADDR`, `FRSTLOC`, `LASTLOC`, `LOCCNT` and all absolute adcons follow. Measured (`probes/genmod-origin/h0`, `origin 30000`): header `30000/30000/30038/30038`, `FLAG2 00` (not the user area), image identical to the 20000 one except for the adcons (`ACON 00030030`, `VCON 00030028`). `ORIGIN TRANS` places the module at `X'E000'` (§12).

---

## 7. Loader table (record 3)

The loader table is the nearest thing a MODULE has to the CESD of an MVS load module (`internals/load-module-format.md`): one entry per name, with flags and an address. It holds `TBENT` entries of 20 bytes, written from the **lowest address** of the loader table up to the top (`DMSMOD:00312000-00322000`): `LDR TBL BOTTOM = ALDRTBLS − TBENT×20`. Entries are added downwards as they are defined, so the file holds them in **reverse definition order**; the last two entries are always `SYSREF` (`000600`) and `NUCON` (`000000`), and the first user entry is the third from the end. `LOADMOD` reads the record back to the same place (`DMSMOD:00455000-00466000`); `MODMAP` types the entries (`DMSMDP:00103000-00112000`, `LOADMOD` call with `MDPCALL`).

| off | len | field | meaning | source |
|---|---|---|---|---|
| +0 | 8 | name | EBCDIC, blank padded | `LDRST:00085050` `REFNAME` |
| +8 | 1 | `REFLG1` | flag: `00` defined; `X'80'` undefined (source only; in the MODULE file an undefined name is an all-zero entry, see below); `81` CXD; `82` common; `83` weak extern; `7C..7F` private code (alignment); bit `X'10'` non-obligatory (LIBE) | `LDRST:00085060-00085150` |
| +9 | 3 | `REFINFO` | relocation factor (SD), or length (common/PR) | `LDRST:00085170` |
| +12 | 4 | value | absolute address (3 significant bytes; high byte 0) | `LDRST:00085180` (`REFVAL EQU 13`) |
| +16 | 1 | `REFLG2` | flag byte two: `REFCSD` (CSECT entry), `REFICS` (ICS waiting for a match), `REFNEG` (negative relocation factor), `REFLBT` (found in the library search). Bit values are not in the macro copies read; measured: `X'02'` for CSECT entries, `0` for others, so `REFCSD = X'02'`; `X'04'` is `REFLBT` (hello: the entry of the name the library phase looked up, once per pulled member; a CSECT found that way is `X'06'`) | `LDRST:00085190`; `DMSLDR:00727500-00727800`, `00879000`, `01414000` (equates not located) |
| +17 | 3 | `REFADDR` | ICS length while an ICS request waits; else `0` | `DMSLDR:00727200` |

Measured (`adcon`, 100 bytes = 5 entries, table order):

```
ADSUB    00 020028  00020028  02 000000     (SD, relocation 020028, value 020028)
ADDAT    00 000000  00020030  00 000000     (LD defined in ADSUB, not a CSECT)
ADMAIN   00 020000  00020000  02 000000
SYSREF   00 000600  00000600  00 000000
NUCON    00 000000  00000000  00 000000
```

`MODMAP ADMAIN` prints `ADSUB 020028`, `ADDAT 020030`, `ADMAIN 020000`, `SYSREF 000600`, `NUCON 000000` (the same order). Entries for `EXTRN` names exist from the ESD card that mentions them (`ADDAT` and `ADSUB` were created while `ADMAIN`'s ESD was read), so the definition order is the order of first mention.

**`REFINFO` and `REFNEG` of a section.** `REFINFO` of an SD is the relocation factor: load address minus the address the assembler gave the section, modulo 2^24; `REFLG2 X'01'` (`REFNEG`) is set when the factor is negative (`probes/org/p1..p4`: `O1 START 4096` loaded at `X'20000'` has `REFINFO 01F000`; `O3 START X'30000'` has `FFA000` with `REFNEG`). The value word is the load address.

**Common (`COM`).** A common area is allocated after all CSECTs of the load, in the order of first mention, doubleword aligned; its table entry has `REFLG1 00`, `REFINFO` = its length, value = its address, `REFLG2 0`; a later definition of the same name with a greater length enlarges it, a shorter one changes nothing (`probes/cm/m1..m3`; the map has a `COMMON:` list).

**Pseudo-registers (`DXD`, Q-constants, `CXD`).** A PR (ESD type 6) is entered once, by the first ESD item that names it, as an entry with a **zero name**, `REFLG1 00`, `REFINFO` = its length and value = its offset in the PR area; the offsets are assigned in the order of first mention, each rounded to the alignment of the PR (the ESD item's alignment byte). `CXD` gets an entry, also zero named, after the ESD items of the object whose RLD items first carry a `CXD`; its value is the length of the whole area, and `PRHOLD` (header +36) is the same cumulative length. A Q-constant is the PR's offset (not an address) and a `CXD` constant the cumulative length; both are written into the image as such, with no table lookup (`probes/pr/r1..r3`). A `PR` named in two decks keeps the larger length (`PRB`: `2D` and `D`, 16 bytes; `r2`, `r3`); `ld370` follows the measured layout of that one pair of decks, no other overlap of PR lengths was measured.

**Duplicate definitions.** A section or entry defined a second time is ignored: the first definition stays, the later section takes **no space** and the references of its deck resolve to the first (`probes/dup/u1`, `u3`); `LOAD` writes `DUPLICATE IDENTIFIER 'name'.` and ends with RC 4. `LOAD … (NODUP` suppresses the message and the return code and changes nothing else (`u2`).

**Weak external (`WX`).** A `WX` makes a table entry like an `ER` and resolves like one when a section or entry of that name is loaded: from an explicit deck, in place; from the library never (a weak name is not searched for, `probes/lib/w1`, `w5`). Left undefined it is an all-zero entry with a work-area value word and **does not** set `UNRES` and gives RC 0 (`w4`, `w5`). When a strong `ER` of the same name arrives after it, the entry of the `WX` is voided (all zero, value 0) and the `ER` gets an entry of its own at its first mention (`w7`, `w9`; `wb` has the `ER` first and then no `WX` entry at all).

**Undefined names in the file** (measured, `fixtures/adcon/oracle/admain-unres.module.*`: `ADMAIN` alone, `ADDAT` and `ADSUB` undefined; `LOAD` ends with RC 4 and `THE FOLLOWING NAMES ARE UNDEFINED`, `GENMOD` writes the module): the header has `UNRES = X'80'` and `TBENT = TBLCT = 5`; the table has the two undefined names as entries in the first-mention positions, but **all 20 bytes are zero except the value word**, which holds `0001F488` and `0001F490` (an address in the loader's work area, 8 apart; not a program address). The names are not in the file; `MODMAP` prints the two values with a blank name. The image is the same as for a defined link: the A-constant `ACON DC A(ADDAT)` stays zero. The value is the next free doubleword of the loader's work area, so it depends on the options of the `LOAD` (`0001F430` with `NOMAP NOAUTO …`, `probes/lib/f6`); `ld370` writes 0 and the tests mask `0001F4xx`.

The table is also the LOAD MAP source. `LOAD` writes the map to the file `LOAD MAP A` (F 100), not to the terminal unless `TYPE` is set (`TYPE load map a` shows it):

```
 ADMAIN   SD 020000
 ADSUB    SD 020028
 ADDAT       020030
```

**Private code.** A PC item (ESD type 4) is loaded like a CSECT. Its table entry has the generated name `.NNNNNN` (a period and the loader's symbol counter, six digits), `REFLG1 00`, `REFINFO` = load address, value = its address, `REFLG2 X'02'`, and its line in the map reads `.NNNNNN  SD address`. Measured with `hello` (`.000003`, the unnamed PC of `hello.text`) and `probes/pc` (`pca`, `pcb`, `pcc`, `mid`). The counter starts at 2 on a fresh system and is not reset by `LOAD`: it carries over within a guest session (`pcm1` got `.000004` and `.000005`, `pcm2` `.000006` to `.000008`). The three header words that hold the symbol state follow it: `DSYM` (+52) = counter × 256 + `X'0C'`, `JSYM` (+56) = counter × 10, `NXTSYM` (+60) = `Z` and the counter in six digits, blank. The `rc12` value (`020C`, `X'14'`, `Z000002`) is the counter 2.

Format: a blank, the 8-byte name, ` SD ` for a section definition or four blanks for other entries, then the 6-hex-digit address (`DMSLIO:00151000-00160000`, `ENTPNT`). Invalid cards appear in the map as ` INVALID CARD - <card>` (`DMSLIO:00388000-00389000`). Undefined names are reported at the end: `THE FOLLOWING NAMES ARE UNDEFINED:` (§8).

Table size: `LOADMOD` refuses a table larger than the loader-table pages (`DMSMOD:00436000-00440000`, `LOADER TABLE OVERFLOW`, message 116S).

`NOMAP` (`GENMOD (NOMAP`, or `LOAD … (NOMAP`) writes no record 3, `TBENT = 0`, `MODFLGS X'80'`; `MODMAP` then answers `NO LOAD MAP AVAILABLE` (`DMSMOD:00370000-00373000`).

---

## 8. Start / entry

`START` runs the program that `LOAD` put into storage; `START (NO` only finishes the load without running it. `STRTADDR` (header +0) is set when the load terminates (`DMSLDR:01376000-01379000`), from the working variable `BRAD`. `GENMOD` itself first issues `START (NO` to finish the load (`DMSMOD:00171000-00173000`), so `STRTADDR` is the value the loader would branch to. What sets `BRAD`, in the order the loader sees it:

| Rule | Effect | Source | Measured |
|---|---|---|---|
| first TXT card address (`FSTXTADR`) | default entry: the address of the first TXT data, **not** the first CSECT | `DMSLDR:01092000-01095000` | `ICS` probe: `RESV` (16-byte ICS reserve, no text) at 20000, `RC12` at 20010; `START` ran `RC12` (RC 12) |
| END card with an address (`END name`), first one only | sets `BRAD`, then `ENDCDADR` blocks further END addresses | `DMSLDR:01295000-01316000` | `load e1 e4 e3`: `STRTADDR 20008` (E4's END), RC 4 |
| `LDT name` card (only if a name is given) | sets `BRAD` unconditionally | `DMSLDR:01327000-01333000` | `LDT E3` in a TEXT file: RC 3 |
| `ENTRY name` card (plain card, scanned by `DMSSCN`) | remembered in `ENTADR`; at terminate `BRAD` = that entry's address, overriding all of the above | `DMSLDR:01843000-01863000`, `01361000-01375000` | `ENTRY E3` file: RC 3 (either position) |
| `LOAD … (RESET name` / `RESET *` | clears `STRTADDR`/`BRAD`/`ENDCDADR`/`FSTXTADR`, sets the entry name, sets `ENDCDADR+FSTXTADR` so END addresses and the first TXT address no longer apply; plain `ENTRY` cards are ignored while `RESET` is on | `DMSLSB:00640000-00657000`, `DMSLDR:01860000-01861000` | `reset e3` → RC 3; `reset e2` → RC 2 |
| entry that carries the signature `CMS"XEQ"` at +4 | the module's own initializer is entered, the real start address is stored at +12 | `DMSLDR:01367000-01375000`, `00248000-00254000` | source only |
| none of the above, `BRAD = 0` | the third loader-table entry (first program loaded) | `DMSLDR:00239000-00241000`, `00368000-00370000` | source only |

`START name` selects another entry after the load: `START` looks the name up in the loader table (`DMSLDR:00229000-00246000`, `C6AD3`); `START *` and `START` are the default. `START (NO` (used by `GENMOD`) skips execution. Measured on the `ICS` probe: `START` with no name ran `RC12` (RC 12) although the first CSECT, `RESV`, comes first; the `RESV` reservation carries no text, so the first TXT card is `RC12`'s.

**Execution of a MODULE:** `LOADMOD` copies `STRTADDR` from the header; the module is run by the name `name` typed as a command. The start address is checked: if the first halfword there is `X'0000'` `START` fails with `ENTRY POINT NOT DEFINED` (455E; `DMSLDR:00255000-00258000`, `00275000`). On entry `R15` holds the entry address: the `adcon` fixture builds its base register with `LR 12,15` and ran correctly. Other registers were not measured.

**Undefined names and the return code:** at terminate, undefined entries are listed under `THE FOLLOWING NAMES ARE UNDEFINED:`, `UNRES` is set and the load return code is 4; `START` is still allowed for RC ≤ 4 and refused above (`DMSLDR:01405000-01447000`). Measured: `(RESET E9` (an undefined entry name) → RC 4, `NO ENTRY POINT DEFINED.` (RC 40) on the following `START`.

---

## 9. Relocation (no RLDSAVE)

**A MODULE contains no relocation information.** The loader applies all relocation at load time and the module is loaded at exactly the address stored in the header:

- Every address constant is resolved to an **absolute address at the load address** while `LOAD` runs (relocation factor = load address of the CSECT − assembled address of the ESD item, `DMSLDR:00855000-00880000`, `RLD` pass `DMSLDR:01176000-01258000`). For a V-constant the value of the entry; for an A-constant of an external, the entry address; an unresolved reference stays zero (**measured**: `ADMAIN` loaded without `ADSUB`, `fixtures/adcon/oracle/admain-unres.module.recs`, image record identical to the linked one except that the adcon words are zero; the earlier `RESET E9` probe measured only RC 4, not the adcon value).
- `LOADMOD` stores the image back at `FRSTLOC` unchanged (`DMSMOD:00442000-00454000`); there is no relocation step and no way to load a MODULE elsewhere.
- **R6 has no `RLDSAVE`**: GENMOD rejects it (`INVALID OPTION RLDSAVE`, RC 24, measured; the option table `DMSMOD:00676000-00695000` has `FROM TO NOMAP MAP STR NOSTR SYSTEM OS DOS ALL` only). The brief's "relocation without RLDSAVE" is therefore the only mode. This is a divergence from later CMS releases (§17).

`adcon` fixture (two decks: `ADMAIN` with an A-constant `ACON DC A(ADDAT)` and a V-constant `VCON DC V(ADSUB)`; `ADSUB` with `ENTRY ADDAT` and `ADDAT DC F'7'`; `ADMAIN` calls `ADSUB` through the V-constant, `ADSUB` loads `ADDAT` through the A-constant and returns RC 7):

| addr | content | meaning |
|---|---|---|
| 20000 | `ADMAIN` code | |
| 20020 | `00020030` | `ACON` = absolute address of `ADDAT` |
| 20024 | `00020028` | `VCON` = absolute address of `ADSUB` |
| 20028 | `ADSUB` code | |
| 20030 | `00000007` | `ADDAT` |

The deck's own ESD/TXT/RLD cards are in `fixtures/adcon/admain.text` and `adsub.text`; the console log `fixtures/adcon/oracle/console.log` shows `Ready(00007);`.

**Placement.** The loader puts each section on the next doubleword in the order of the ESD items of the decks as they are read, regardless of the address the assembler gave it (`probes/org/p1..p4`: `O1 O1B O2` in that order for `load O1 O2`, `O2 O1 O1B` for `load O2 O1`; `O3 START X'30000'` goes to `20000` when it comes first). The adcon of a section or entry is the address of the loaded place plus the distance from the section's assembled origin; an A-constant of a name in a section that is not at 0 is therefore the load address of the section plus the offset in it, not the assembled address.

**Subtracted adcons.** An RLD item with the sign bit subtracts the relocated address of the name it refers to instead of adding it; nothing else is needed (no flag in the table entry). `A(L1-EXT1)` with `L1` at 0 of `S1` (loaded at `X'20000'`) and `EXT1` at `X'20020'` is `X'FFFFFFE0'` (`+20000 −20020`), `A(EXT1-L1)` is `X'00000020'` (`probes/sub/b1`, `b2`: the same in both load orders).

To produce such a file a linker must lay out the CSECTs from `20000` upwards (each starting on a doubleword), apply all RLD items to the image, and write header, image and (optionally) table.

---

## 10. Loader input: TEXT deck cards

The loader reads 80-byte records of a `TEXT` file. `ESD`, `TXT`, `RLD` and `END` are the cards of an MVS object deck as well (`internals/object-module-format.md`). The other types are loader control cards: they patch storage (`REP`), set the location counter (`SLC`, `SPB`), reserve a named area (`ICS`), or end a library member and, with a name, set the entry (`LDT`). A loader card has `X'02'` in column 1 and a three-letter type in columns 2-4; the type constants are compared as four-byte words (`DMSLDR:01706000-01726150`). The dispatch order in the card loop is SLC, ICS, ESD, TXT, REP, RLD, END, LDT, SPB, then anything else (`CTLCRD1`).

| Card (cols 1-4) | Accepted? | Effect | Source | Measured |
|---|---|---|---|---|
| `X'02' ESD` | yes | CSECT/LD/ER/CM/PR items; types 0 `SD`, 1 `LD`, 2 `ER`, 4 `PC` (treated as CSECT), 5 `CM`, 6 `PR`; 3 and 7 are invalid cards; X'0A' weak extern | `DMSLDR:00757000-00945000`, table `01800000-01808000` | all fixtures |
| `X'02' TXT` | yes | data bytes loaded at `ESID relocation + address`; count in cols 11-12, ESID cols 15-16, data cols 17-72 | `DMSLDR:01041000-01100000` | all fixtures |
| `X'02' RLD` | yes | queued in free storage, applied at END (§9) | `DMSLDR:01160000-01175000`, `01176000-01258000` | `adcon` |
| `X'02' END` | yes | applies the queued RLDs; an address (cols 6-12) sets the entry if none was set by an earlier END (§8); a length updates the location counter (`DMSLDR:01297000-01303000`) | `DMSLDR:01295000-01316000` | `load e1 e4 e3` |
| `X'02' ICS` | yes | include control section: reserves `length` bytes under a name (name cols 17-24, hex length cols 25-28); a comma in col 16 starts a new CSECT, otherwise it waits for a matching CSECT | `DMSLDR:00714000-00749000`, `00727300-00727800` | `probes/ctl-ics`: map `RESV SD 020000`, `RC12 SD 020010` |
| `X'02' REP` | yes | patches storage: address cols 7-12, ESID cols 15-16, then hex data from col 17 with `,` between halfwords; the card is echoed unless `NOREP` | `DMSLDR:01109000-01148000` | `probes/crep.text`: `LA 15,12` patched to `LA 15,13`, run RC 13 |
| `X'02' SLC` | yes | set location counter to the address in cols 7-12 | `DMSLDR:00660000-00705000`, `00670000` | `SLC 030000` → `E2 SD 030000` |
| `X'02' SPB` | yes | set location counter to the next 4K boundary | `DMSLDR:01455000-01460000` | `E2 SD 021000` after `SPB` |
| `X'02' LDT` | yes | `LDT name` (name from col 17) sets the start; in a TEXT file the card is otherwise ignored (no library search, since the file type is TEXT) | `DMSLDR:01327000-01336000` | `LDT E3` → RC 3 |
| `X'02' SYM` | **no** | falls to `CTLCRD1` → ` INVALID CARD -  SYM` in the map; the load continues (RC 0) | `DMSLDR:01832000-01851000` | `probes/ctl-sym.log` |
| `X'02' ZZZ` (any unknown type) | **no** | same as `SYM` | same | `probes/ctl-zzz.log` |
| plain `ENTRY name` (no X'02') | yes | see §8 | `DMSLDR:01843000-01875000` | `entry-ctlcard.log` |
| plain `LIBRARY …` | yes | handled in `CTLLIB` (text-library list), not exercised | `DMSLDR:01845000-01846000` | not measured |
| any other plain card | no | ` INVALID CARD - <card text>` in the map unless `NOINV` | `DMSLDR:01847000-01851000` | `ctl-plain.log` |

An SPB before a CSECT moves it to the next page; SLC and ORIGIN move it to an address (§6.4). The loader ignores everything after `END` of the current deck (the ESID table is cleared, `DMSLDR:01317000-01319000`), so several decks follow each other without separators.

LOAD/GENMOD options (parsed in `DMSLSB:00660000-00695000`, `DMSMOD:00676000-00695000`):

| Command | Options |
|---|---|
| `LOAD` / `INCLUDE` | `RESET [name|*]`, `NOAUTO`, `AUTO`, `NOCLEAR`, `CLEAR`, `START`, `NOMAP`, `MAP`, `ORIGIN addr|TRANS`, `LIBE`/`NOLIBE`, `TYPE`/`NOTYPE`, `NOINV`/`INV`, `NOREP`/`REP`, `DUP`/`NODUP`. `NOSTART` is invalid (measured). |
| `GENMOD` | `FROM name`, `TO name`, `NOMAP`, `MAP`, `STR`, `NOSTR`, `SYSTEM`, `OS`, `DOS`, `ALL`. No `RLDSAVE`. |

Duplicate-CSECT and undefined-name diagnostics (`202W`, `THE FOLLOWING NAMES ARE UNDEFINED`) are loader messages; only the map file and the return code reflect them.

---

## 11. User area and addresses

| Item | Value | Source |
|---|---|---|
| Start of the user area (`AUSRAREA`) | `X'20000'` in this build (`V(INITSUB)`, a CMS nucleus symbol) | `NUCON:00232000`; measured: first CSECT of every `LOAD` at `020000` |
| TXT below the user area | allowed only inside the transient area; anything else is a fatal loader overlay error (`DMSLDR:01085000-01091000`); TXT must also stay below `FREELOWE` (`DMSLDR:01072000-01084000`) | `DMSLDR:01085000-01091000` |
| Upper limit | `LASTLOC` must not reach the free-storage low extent (`FREELOWE`), else `STORAGE EXCEEDED` (error 109) | `DMSMOD:00426000-00427000`, `DMSLDR:01072000-01084000` |
| SUBSET mode | with the SUBSET flag on, `LOADMOD` refuses a module whose `FRSTLOC` is not below the user area (`WOULD OVERLAY VALID TEXT`) | `DMSMOD:00375000-00383000` |
| Transient area | `X'E000'` start (`ADTRANS`), end `X'10000'` | `DMSLSB:00698100-00698200`, `DMSMOD:00653000` |

---

## 12. Transient and `SYSTEM` modules (F format)

A module whose first location is the transient area (`FRSTLOC = X'E000'`, `LOAD (ORIGIN TRANS`) is treated specially (`DMSMOD:00278000-00288000`): `TBENT := 0` (no table). With `SYSTEM` and without `STR`, the module is written as an **F-format single record with no header** (`DMSMOD:00282000-00288000`, `FV = F`), at most 8192 bytes; `LOADMOD` recognises such a file by `FV = F`, one record, ≤ 8192 bytes (`DMSMOD:00396500-00424000`) and reads it to `X'E000'`.

Measured (`probes/genmod-trans`, `load rc12 (clear map origin trans`, GENMOD directly after LOAD — other commands such as `TYPE` overwrite the transient area):

| Command | File | Header | Records |
|---|---|---|---|
| `genmod t1 (system` | `F`, LRECL 8 | none | `41F0000C07FE0000` (8 bytes: `LA 15,12 / BR 14`), run RC 12 |
| `genmod t2` | `V` | `E000/E000/E008/E008`, `FLAG1 44`, `FLAG2 00`, `TBENT 0`, `TBLCT 3` | 80 + 8 |
| `genmod t3 (system str` | `V` | same, `FLAG1 45`, `FLAG2 80` | 80 + 8 |

More measured (`probes/genmod-flags` `t4..t9`, `probes/genmod-trans` `t10..t13`): `ORIGIN TRANS` is `X'E000'`; with `NOMAP` the V form has no table record and `MODFLGS X'80'` (`TBLCT` stays); the F form comes with `SYSTEM` alone, also with `ALL`, `DOS` or `NOMAP` (the flags are not stored then: no header), and `SYSTEM STR` (and `SYSTEM STR NOMAP`) is the V form with `FLAG1 X'45'`, `FLAG2 X'80'`. The F record is the image: LRECL is its length (8 for `rc12`, `X'2000'` for `trans/tr1`). An image above `X'2000'` bytes cannot be loaded: `LOAD (ORIGIN TRANS` fails with `DMSLIO109S` (`trans/tr2`, `t12`, `t13`).

A host linker for user programs (`ORIGIN` = user area) produces the V form of §4-§7. `ld370 --load-address trans` writes the transient forms (§15.2).

---

## 13. DISK DUMP card format

`DISK DUMP fn ft fm` punches the file as a stream of 80-byte cards, with the file's attributes in an end card, much as an MVS unload (IEBCOPY unload, TRANSMIT) does for a data set; `DISK LOAD` reads them back (`DMSDSK:00228000-00320000` and `00343000-00408000`; the format is documented in the module at `DMSDSK:00614000-00629000`).

### 13.1 Data card

| col | len | field | content | source |
|---|---|---|---|---|
| 1 | 1 | | `X'02'` | `DMSDSK:00618000` |
| 2-4 | 3 | | `CMS` (EBCDIC) | `DMSDSK:00619000` |
| 5 | 1 | type | blank for data cards; `N` for the end card | `DMSDSK:00288000`, `00316000` |
| 6-55 | 50 | data | 50 bytes of the file (one 1/16 block) | `DMSDSK:00620000`, `00296000` |
| 56-57 | 2 | block no. | binary, the 1-based physical block number of this data (a null block is skipped, its number is not reused) | `DMSDSK:00621100`, `00294250-00294300` |
| 58-76 | 19 | file id | `fn` (8), `ft` (8), mode letter, mode digit, one blank pad | `DMSDSK:00622000` |
| 77-80 | 4 | sequence | EBCDIC digits, `0001`… counter kept as a packed halfword, so it **wraps modulo 1000** (`0001 … 0999 0000 0001 …`); `DISK LOAD` does not check it | `DMSDSK:00286000-00302000` |

`DISK LOAD` checks only `X'02' CMS` (four bytes, `DMSDSK:00365000-00366000`) and the type byte. Anything else is `INVALID CARD` (message 78E); an end of file before the end card is 77E; an empty reader 205W.

### 13.2 End card

Col 5 = `N`; the 50 data bytes are the FST bytes (the FST, file status table, is the directory entry of a file) at FST offsets 20-39 (20 bytes) followed by blanks (30 bytes) (`DMSDSK:00261000`, `00315000-00316000`); `diskdump.py` writes the block number of the last data card (as measured). The FST bytes are the file's attributes; `DISK LOAD` restores 18 of them (offsets 20-37, all but the year) to the new directory entry (`DMSDSK:00398000`).

| FST off | len | field | `rc12 MODULE` example (hex) | source |
|---|---|---|---|---|
| 20 | 2 | `FSTWP` write pointer | `0004` | `FSTB` |
| 22 | 2 | `FSTRP` read pointer | `0001` | |
| 24 | 2 | `FSTM` mode | `D7F1` (`P1`, the work-file mode) | |
| 26 | 2 | `FSTIC` item count = number of records (V) or items (F) | `0003` | |
| 28 | 2 | `FSTFCL` first chain link | `0019` (disk address, not reproducible) | |
| 30 | 1 | `FSTFV` | `E5` = `V` (`C6` = `F`) | |
| 31 | 1 | `FSTFB` | `00` | |
| 32 | 4 | `FSTIL` item length | `00000050` (80 = LRECL of the longest, V) | |
| 36 | 2 | `FSTDBC` data blocks | `0001` | |
| 38 | 2 | `FSTYR` year | `F2F6` ("26"; not restored by `DISK LOAD`) | |

### 13.3 Data layout

| File type | Blocks | Data cards |
|---|---|---|
| V | the file is whole 800-byte blocks (`FSTDBC`), 16 cards per block; records are stored one after the other, each preceded by a 2-byte big-endian length (the length counts the record only, not the prefix), the rest of the last block is padding, kept verbatim by `diskdump.py` | `DMSDSK:00268000-00270000`, `00291000-00306000` |
| F | `floor(bytes/800)` full blocks of 16 cards, then a remainder of `ceil(rest/50)` cards | `DMSDSK:00271000-00281000`, `00307000-00310000` |

`DISK DUMP` of a V file forces the FST so that the blocks are read as 800-byte fixed items (`DMSDSK:00262000-00285300`), so the dump contains the raw blocks. `DISK LOAD` writes the blocks back as a work file and then rewrites the directory entry from the end card (`DMSDSK:00388000-00408000`).

### 13.4 `ld370/tests/cms/diskdump.py`

`diskdump.py` decodes a deck into the fileid, FST bytes and records (with their record lengths) and encodes records into a deck that `DISK LOAD` accepts. Round trips were checked byte for byte:

- decode → encode of every measured deck (F-80 `*.text.dump` and V `*.module.dump`, 35 cases, including synthetic ones for the sequence wrap and for multi-record images),
- a DISK LOAD of the re-encoded `rc12`, `big` (4008-byte image, 6 blocks) and `huge` (65535-byte record, 88 blocks, 1408 data cards) decks on the guest, each of which then ran with the original return code.

Usage: `diskdump.py decode DECK [-o RECS]`, `encode RECS -o DECK`, `roundtrip DECK…`, `selftest`, and for a V-record stream such as `ld370 --cms-module` writes (§15.2): `encode --bin OUT [--fileid FN FT FM] -o DECK` and `recs --bin OUT [--fileid FN FT FM]` (`ld370/tests/cms/README.md`).

---

## 14. Fixtures and measurements

All under `ld370/tests/cms/fixtures/`. Each fixture directory has the assembler source, the as370 TEXT deck, the assembler listing, and `oracle/` with the DISK DUMP of the MODULE and of each TEXT deck, the decoded MODULE records (`*.module.recs`), the load map (`load.map`) and the console log (`console.log`).

| Fixture | Content | Result |
|---|---|---|
| `rc12` | `LA 15,12 / BR 14` | console `Ready(00012);`; MODULE 80/8/60 |
| `adcon` | `ADMAIN` (A-constant `ADDAT`, V-constant `ADSUB`) + `ADSUB` (`ENTRY ADDAT`, returns 7) | console `Ready(00007);`; LOAD MAP `ADMAIN SD 020000 / ADSUB SD 020028 / ADDAT 020030`; MODULE 80/56/100 |
| `admain-unres` (in `adcon/oracle/`) | `ADMAIN` alone, `ADDAT`/`ADSUB` undefined; dump, decoded records and console log | `LOAD` RC 4; MODULE 80/40/100, undefined entries zero but for the value word (§7) |
| `probes/genmod-entry/x1`, `x2` | `load e1 e4 e3` (END E4) and `load e1 e2 e3`, then `GENMOD` | full MODULEs with 3 CSECTs: table order, `FLAG1 4C`/`44`, entry (§8); also oracles for `ld370 --cms-module` |
| `rc12/ld370/`, `adcon/ld370/` | console logs of the `ld370 --cms-module` modules on the guest: `DISK LOAD`, `MODMAP`, run (§15.2) | `Ready(00012);` and `Ready(00007);` |
| `hello` | `hello.c` TEXT (`cc370 -mcms`, `as370 -I macros/cms`) plus the 21 GCCLIB members the loader pulls, split on the host from the DISK DUMP of the guest TXTLIB (`txtlib.py`, §18); oracle MODULE (4 records: header, 2 image records, 223 table entries), LOAD MAP (221 lines), console log; `hello/ld370/console.log` is the run of the `ld370` module | `Hello, world`; `ld370 --cms-module -l gcclib` and `... GCCLIB.txtlib` identical to the oracle (§15.2, §18) |
| `probes/pc/` | `pca`, `pcb`, `pcc`, `mid`: CSECTs with unnamed PCs; `pcm1`, `pcm2` MODULEs | PC table entry and symbol counter (§7) |
| `entry/` | `e1..e4`: four 8-byte CSECTs returning 1..4 | entry rules (§8) |
| `gap/junk` | deck that fills storage with `X'FF'` | gap rules (§6.3) |
| `big/` | `BIG` (4008-byte image), `HUGE` (70008-byte image) | multi-block and split-record cases |
| `dup/`, `cm/`, `pr/`, `sub/`, `org/`, `lib/`, `trans/` | sources and TEXT decks of the probes for duplicates, common, PR/Q/CXD, subtraction adcons, sections not at origin 0, libraries and WX, and the transient area | §7, §9, §12, §15.2 |
| `probes/dup`, `cm`, `pr`, `sub`, `org`, `lib` (`u1..u3`, `m1..m3`, `r1..r3`, `b1`, `b2`, `p1..p4`, `ab`, `ba`, `w1..wc`, `f1..f6`) | LOAD/GENMOD on the guest: console log, DISK DUMP, decoded records, LOAD MAP, MODMAP | oracles of `run.sh` |
| `probes/genmod-flags`, `genmod-trans`, `genmod-opts` | `GENMOD` and `LOAD` options, transient forms | oracles of `run.sh` |
| `probes/` | control-card, option, entry, transient, origin, gap, size and module-name probes; each with the guest log and, for GENMOD probes, the dumps | §6, §8, §10, §12 |

`ld370/tests/cms/mkprobes.py` creates the control-card probe decks from the `rc12` deck.

---

## 15. Writer rules (`ld370 --cms-module`)

`ld370 --cms-module -o OUT OBJ…` (`ld370/src/ld370.c`, `write_cms_module`) writes the MODULE that `LOAD OBJ…` followed by `GENMOD` write on the guest, for the object decks given in command-line order. This section and §17 are what the author of the writer needs; the evidence for the rules is in §5 to §9 and §14, and each rule below names the section it rests on. §15.1 lists what no host writer can reproduce. §15.2 is what the writer does and why; each deviation from CMS is named there and listed in §17. The *MVS path* is the other mode of `ld370`, the one that writes MVS load modules.

### 15.1 Non-reproducible state

Things a host writer cannot derive from the sources of the load and does not need to for correctness:

| Item | Why | Handling |
|---|---|---|
| Header +16 `LDRADDR` (`00F82774`) | stale loader return address of this nucleus build | emit this constant; not read by `LOADMOD` |
| Header +24..+31 `PSW` (`...0161`) | `R0` at the `START (NO)` call | emit this constant; not read |
| Header +44..+79 (`GET1`, `DSYM`, `JSYM`, `NXTSYM`, …) | symbol-generator state left over from `DMSLSY` and the last card type; `DSYM`, `JSYM`, `NXTSYM` follow the loader's symbol counter, which only PC items advance (§7) | `GET1`, `ALIASENT`, `DYNAEND`, `OSMODLDW` are constants of this build; `DSYM`, `JSYM`, `NXTSYM` are computed from the counter (2 + number of PC items) |
| `FSTFCL`, `FSTYR`, disk block numbers | disk addresses and dates of the dumping system | not part of the MODULE; the deck's end card carries them (`diskdump.py` takes them from the input) |
| Gap and tail bytes of the image | content of storage before the load | zero (as with `CLEAR`) |
| LOAD MAP | a separate file, not in the MODULE | n/a |

### 15.2 What `ld370 --cms-module` writes

**Output form.** `OUT` is a record stream: per record a 2-byte big-endian length and the data, nothing before or after (no file label, no DISK DUMP cards, no 800-byte block padding). `diskdump.py encode --bin OUT --fileid FN FT FM -o DECK` makes the DISK LOAD deck from it, `diskdump.py recs --bin OUT` the `.recs` text form. Records: the 80-byte header, the image (one record per 65535 bytes), the loader table (written unless `--genmod nomap` is given or the load address is the transient area, §12). The transient `SYSTEM` module without `STR` (`--load-address trans --genmod system`) is the one record of the image with no header and no table: the stream is the same container with one record, and its `RECFM F`, LRECL = image length, is not in the stream: `diskdump.py recs --bin OUT --recfm F` (and `encode --bin … --recfm F`) say so.

**With `-vmarc` (`internals/vmarc-format.md`).** The archive member is the V-record MODULE as written above, so `--genmod`/`--cms-load` combine with `-vmarc`: the member holds exactly the records of the stream, `--genmod nomap` included (header and image, no table record; the member's records equal the guest's NOMAP module, `probes/genmod-opts/g3`, and a case in `run.sh` compares them). The headerless F form (transient `SYSTEM` without `STR`) is **refused with RC 2** (`-vmarc` does not apply to it), before any file is opened: the `ld370` archive writer makes only the member `FN MODULE A1`, `RECFM V` (`internals/vmarc-format.md`; F members exist only in the model writer of `vmarc.py`), and the F form is a `RECFM F` file. Add `--genmod str` (V form) or drop `-vmarc`; `run.sh` checks the refusal and that no output file is left.

**Options of `LOAD` and `GENMOD`.** `--cms-load LIST` takes `nomap noauto nolibe type norep noinv nodup` (and the `map auto libe notype rep inv dup` opposites), `--genmod LIST` takes `map nomap str nostr system os dos all`, both comma separated, and both are refused (RC 2) without `--cms-module`; `CLEAR` and `NOCLEAR` are accepted and have no effect (the image is always zero-filled, like `CLEAR`; **divergence** for `NOCLEAR`, whose gaps keep the old storage on the guest); anything else, `FROM`/`TO` and `RLDSAVE` included, is refused with RC 2. The options only set the header flags (§5), except `NOLIBE` (stops the library search, §7 and "Libraries"), `NODUP` (no warning) and `NOMAP` of `GENMOD`/`SYSTEM`/transient (the records above).

**Header fields.**

| Field | Rule | Kind |
|---|---|---|
| +0 `STRTADDR` | the entry rule below | computed |
| +4 `FRSTLOC` | the load address | computed |
| +8 `LASTLOC`, +12 `LOCCNT` | load address + image length; the image ends at the end of the last CSECT rounded up to a doubleword | computed |
| +16 `LDRADDR` | `00F82774` | constant of this build (§15.1) |
| +20 `LDRRTCD` | `0` | constant |
| +24 `PSW` | `0000000000000161` | constant of this build (§15.1) |
| +32 `FLAG1` | `X'44'`; `X'4C'` if the entry came from an END-card address or from `--entry` (the loader's `ENDCDADR`; `--entry` is the analogue of `RESET`, which measured `4C`); `X'01'` more with `--genmod system` | computed |
| +33 `FLAG2` | `X'80'` if the load address is `X'20000'`, else `X'00'` (§5, §6); `--genmod str` sets, `nostr` clears that bit; OR the bits of `--cms-load` (`nomap` `40`, `noauto` `10`, `type` `08`, `norep` `04`, `noinv` `02`, `nolibe` `01`) | computed |
| +34 `TBLCT`, +40 `TBENT` | number of table entries, including `SYSREF` and `NUCON` | computed |
| +36 `PRHOLD` | the cumulative length of the pseudo-registers, `0` without any (§7) | computed |
| +42 `UNRES` | `X'80'` if a name stayed undefined (`--allow-unresolved`; a `WX` left undefined does not count), else `0` | computed |
| +43 `MODFLGS` | `X'80'` `--genmod nomap`, `X'20'` `dos`, `X'10'` `all` (§5) | computed |
| +44 `GET1` | `02C5E2C4` | constant of this build (§15.1) |
| +52 `DSYM`, +56 `JSYM`, +60 `NXTSYM` | with the symbol counter *c* = 2 + number of PC items: `c`×256 + `X'0C'`, `c`×10, `Z` + *c* in six digits + blank (`c` = 2 gives `…020C`, `00000014`, `E9F0F0F0F0F0F240`) | computed (§7) |
| +64..+79 (`ALIASENT`, `DYNAEND`, `OSMODLDW`) | zeros | constants of this build |

`LOADMOD` does not read the constants and symbol words (§5): a writer that does not need byte identity with this guest may zero them. `ld370` writes them so that the output is record-for-record the oracle.

**Load address and image.** Default `X'20000'` (§11); `--load-address HEX` accepts a multiple of 8 from `X'20000'` to `X'FFFFFF'`, and `--load-address trans` is `LOAD (ORIGIN TRANS`: `X'E000'`, an image of at most `X'2000'` bytes (a larger one is refused, RC 1, as the CMS loader does with `DMSLIO109S`). The image is checked against 24-bit addressing and nothing more (the free-storage limit of the target guest is not known to the linker). The sections are laid out in the order of the ESD items of the decks as given, each on a doubleword, wherever the assembler put them (a section assembled at `START 4096` or `START X'30000'` is placed like any other, with its `REFINFO` and `REFNEG`, §7, §9); a section defined a second time takes no space, a common area follows the last section, and the pseudo-register area is not in the image (§7). Gaps and the tail are zero (like `CLEAR`, §6.3, §15.1). Every address constant is resolved to the absolute address at the load address (§9), Q-constants to the offset in the PR area and `CXD` to its length; the module has no relocation data.

**Loader table (§7).** One entry per ESD item (SD, LD, ER, PC) in the order the names are first mentioned over all decks (the order of the ESD cards), written **in reverse**, then `SYSREF` (`000600`, value `X'600'`) and `NUCON` as the last two entries.

| Item | Entry |
|---|---|
| SD | `REFLG1 00`, `REFINFO` = load address of the CSECT − assembled address mod 2^24 (`probes/org`), value = its address, `REFLG2 X'02'`, plus `X'01'` (`REFNEG`) if that difference is negative |
| CM | `REFINFO` = length (largest of the decks), value = its address, `REFLG2 0` (§7) |
| PR, CXD | zero name; PR: `REFINFO` its length, value its offset; CXD: value the length of the area (§7) |
| PC | like SD, with the generated name `.NNNNNN` (§7); the counter starts at 2 for each link, as on a fresh system. **Divergence:** on the guest it continues across `LOAD`s of one session, so a second link there has higher numbers (the `pcm1`/`pcm2` cases are compared with the counter shifted) |
| LD | `REFLG1 00`, `REFINFO 0`, value = its address, `REFLG2 0` |
| ER left undefined, WX left undefined | all zero (§7); CMS also puts a loader work-area address in the value word, which a host writer cannot know: **divergence**, value `0` |
| ER or WX defined by a later CSECT or LD | the entry of the item that defines it, at the position of the first mention |
| WX, then a strong ER of the name | the WX's entry stays, all zero with value 0; the name has a new entry at the ER's first mention (§7) |
| duplicate SD or LD | no entry of its own: the first definition's |
| name pulled from a library | the entry gets `REFLG2 \|= X'04'` (`REFLBT`) for the name the library phase looked up, once per pulled member (§15.2, "Libraries") |

**Entry rule (§8), in this order:** (1) `--entry NAME` / `-e`; (2) the address of the first END card that carries one, in command-line order; (3) the address of the first TXT card of the load, i.e. of the first deck that has text (the loader's `FSTXTADR`; the first CSECT only if it has text, §17). `LDT`, `ENTRY` and `RESET` cards are not written (an object deck of this toolchain has none). With a `hello` whose entry is set by an END address, that address wins over the first TXT address; a later END address never overrides it.

**What the writer refuses (RC 1, no file written; each message names the item):** a link with no text or no entry; more than 3276 loader table entries (the record would exceed 65535 bytes); an image beyond `X'FFFFFF'`; a transient image above `X'2000'` bytes. A CSECT or LD defined twice is a **warning** (`duplicate identifier 'NAME'`, the first definition is kept); `ld370` exits 0 for it, CMS with RC 4 (**divergence**, §17). Options of the MVS output are refused with RC 2 (`--map` etc. as below; `--genmod` and `--cms-load` need `--cms-module`): `--map`, `--xref`, `-xmit`, `-iebcopy`, `--alias`, `--dsn`, `--name`, `--blocksize`, `--ac`, `--rent`, `--norent`, `--reus`, `--noreus`, `--refr`, `--sparse-text`, `--pack`; `--load-address` without `--cms-module` is refused.

**Undefined references.** An unresolved name is an error (RC 1) unless `--allow-unresolved` is given; then the A-constant stays zero, `UNRES` is `X'80'` and the entry is zero. **Divergence from CMS:** CMS loads such a module with RC 4 and allows the run; `ld370` fails by default, as it does for an MVS module (a V-constant to a missing routine is a branch to zero).

**Libraries.** `-l`, `-L` and `--include` work as for an MVS link (a library is an `ar370` archive of object decks; its CMS counterpart is a `TXTLIB`, §18), with one change in `--cms-module` mode (measured with `hello` only): after a member has been pulled in, the search restarts at the first unresolved name in table (first-mention) order and pulls that name's definer. The order comes from this rule, not from the order of the archive: archives of the same 21 members in the order of the LOAD MAP, in reverse order and in name order all give the oracle MODULE (`run.sh`). This reproduces the guest's order of the 21 members that its library phase (`GLOBAL TXTLIB GCCLIB`, `LOAD hello`) pulls for `hello`, and the 21 names it looked them up by (the `REFLBT` flags). The MVS path keeps its single sweep. With the members in an `ar370` archive of the 21 (`-l gcclib`), `ld370` writes a MODULE byte-identical to the oracle. With the same 21 members named on the command line in the guest's order, image, header and table order are identical and only `REFLBT` is missing on those 21 entries, because the loader sets it only for library hits: **divergence**, accepted for explicit members (§17). The restart rule is a model that explains the measured cases (`hello`, and the small decks of `probes/lib`). Measured since: with several TXTLIBs (`GLOBAL TXTLIB LIBA LIBB`) a name is taken from the first library in `GLOBAL` order that has it (`probes/lib/ab`, `ba`); `ld370` takes `-l` in command-line order the same way. `NOAUTO` only sets `FLAG2 X'10'`: the search happens all the same (`w2`); `LIBE` changes nothing in the module (`w3`); `NOLIBE` (`--cms-load nolibe`) ends the search, so a name left undefined stays undefined (`w4`, `f6`). A `WX` is never searched for (`w1`, `w5`); a strong reference from another deck to the same name does search for it (`w7`, `wc`). The AUTO search of a disk's `TXTLIB`s (`LIBRARY`/`GLOBAL`, `AUTO` off) has no `ld370` counterpart: the libraries are those named to `ld370`. A TXTLIB is read by `ar370` and named to `ld370` as `*.txtlib` (layout and reader in §18).

**Registers at entry.** Only `R15` = entry address is evidenced (§8). The writer relies on nothing else.

**Checked against the guest (`ld370/tests/cms/run.sh`).** Every case of `probes/dup`, `cm`, `pr`, `sub`, `org`, `lib`, `genmod-flags`, `genmod-trans` (the F form too, with `--recfm F`) and `genmod-opts` that this writer produces is record-for-record identical to the oracle, with the loader work-area words masked (`0001F4xx`); the cases and their options are listed in `run.sh`. Earlier: Record for record identical to the oracle (the `# fst` line, DISK DUMP metadata, is not compared): `rc12`, `adcon`, `probes/genmod-entry/x1` and `x2` (three CSECTs, END address and none), `big` (4008-byte image) and `huge` (65535-byte record plus one more; the LOAD options are in `probes/genmod-big.log`), and `hello` (`ld370 --cms-module hello.text -l gcclib`, a 108184-byte image in two records and 223 table entries, the PC `.000003` and 21 library members). `admain-unres` is identical except for the two loader work-area addresses. `probes/pc` `pcm1` and `pcm2` are identical with the symbol counter shifted back to the oracle's session state. Modules written by `ld370` were DISK LOADed and run on the guest: `rc12` `Ready(00012);`, `adcon` `Ready(00007);`, `hello` `Hello, world` with a `MODMAP` identical to the oracle's (`fixtures/*/ld370/console.log`).


---

## 16. Open

| # | Question | Why open |
|---|---|---|
| 1 | `hello` fixture | **closed**: oracle MODULE, LOAD MAP and console log in `fixtures/hello/`; `ld370` output identical (§15.2), ran on the guest. The library members are also read straight from the guest TXTLIB by `ar370` / `ld370` (§18) |
| 2 | ESD/TXT/RLD card column layouts are documented from `DMSLDR` only (§10); only `rc12`/`adcon` decks were measured | the as370 decks are the oracle for these cards (`internals/object-module-format.md`) |
| 3 | `ICS` without a comma (match-waiting mode) | not measured; logic read in `DMSLDR:00727300-00727500` |
| 4 | `LDT` in a non-TEXT file, `LIBRARY`; `AUTO` off in a library search of a disk | not measured. **Closed** (§15.2): `NOAUTO`, `LIBE`, `NOLIBE`, several TXTLIBs, a WX in a search |
| 5 | `LOADMOD` of a header whose `STRTADDR` lies outside the image (`FROM ADSUB`) | produced (`g1`), not executed |
| 6 | F-format non-transient module | not producible with `GENMOD` (the F form is only for transient `SYSTEM`) |
| 7 | Precedence between `LDT name` and an END-card address in the same load | source only (`LDT` writes `BRAD` unconditionally, END only if `ENDCDADR` is clear) |
| 8 | `REFLG2` bit values other than `X'02'` and `X'04'` (`REFICS`) | **`REFNEG` = `X'01'` measured** (`probes/org/p3`); `REFICS` has no producer here |
| 9 | `DMSLIO`/`DMSLSB`/`DMSLOA`/`DMSLGT` update texts were not read in detail | only the sections that define the MODULE content were needed |
| 10 | Behaviour when the module is run from a different user area (SUBSET) | `DMSMOD:00375000-00383000`, not measured |
| 11 | Duplicate CSECT or entry names across decks | **closed** (§7, `probes/dup`): first kept, later takes no space, warning and RC 4, `NODUP` silences it; `ld370` warns and exits 0 |
| 12 | Library member order for link shapes beyond `hello` and the `probes/lib` decks (a pulled member that needs a name looked up before) | the restart rule (§15.2) explains the measured cases. **Closed**: CSECTs not at origin 0 (`REFINFO`, `probes/org`) |
| 13 | `GENMOD FROM`/`TO` (and `FROM`/`TO` names that are not CSECTs), `RLDSAVE`; a TXTLIB writer | not written by `ld370` (`TODO.md`, "CMS MODULE output"). **Closed**: MAP/NOMAP/ALL/SYSTEM/DOS and the transient F form (§12, §15.2) |
| 14 | The value word of an undefined table entry (`0001F488` …) | a loader work-area address that depends on the `LOAD` options; written as `0`; no consumer known (`MODMAP` prints it) |
| 15 | `GENMOD (NOSTR` after `LOAD (NOMAP`, a duplicate `LD` of a section that is not a duplicate, an unresolved PR/Q-con, DXD alignment above 8 | not measured; `NOSTR` clears `FLAG2 X'80'` only, taken from `g5` |

---

## 17. Divergences (from the brief, from the manuals, from later CMS)

Where the measurements differ from what the spike's task description (the brief) assumed, from the manuals, or from later CMS releases, and what the writer does about it. The last column is that action, or the section that has the detail. §17 and §15 are what the author of the writer reads.

| Topic | Brief / manual | This source | Action |
|---|---|---|---|
| `RLDSAVE` | the brief names it as a variant | **absent in R6**: `INVALID OPTION RLDSAVE` (RC 24); no relocation data in the MODULE | emit absolute images only (§9) |
| Default start | "first CSECT" | **first TXT address** (`FSTXTADR`), overridden by END address / LDT / ENTRY / RESET (§8) | emit `STRTADDR` explicitly |
| `GENMOD FROM`/`TO` | addresses | **entry names** only; hex addresses are `ENTRY POINT … NOT FOUND` | use names, or no options |
| Default `FROM` | lowest address | **third loader-table entry**, or the entry named like the module (§6.1) | a module whose name matches a later CSECT starts there |
| `GENMOD SYSTEM` | own flag | sets `FLAG1 X'01'`, the same bit as `NODUP` | emit as observed |
| LOAD MAP | console | a file `LOAD MAP A` (F 100), typed only with `TYPE` | n/a |
| `SYM` card | accepted | **invalid card**, reported in the map, ignored | do not emit `SYM` cards |
| Sequence number in DISK DUMP | monotonic | **modulo 1000**, four digits | `diskdump.py` wraps |
| Undefined names (`ld370 --cms-module`) | CMS loads with RC 4 and allows the run | `ld370` fails (RC 1) unless `--allow-unresolved`; the undefined table entry is all zero, CMS adds a loader work-area address in the value word | §15.2 |
| Duplicate definitions | message 202W, `LOAD` RC 4 | `ld370` prints a warning and exits 0 (the module is identical) | §7, §15.2 |
| Undefined table entry, value word | a loader work-area address (`0001F4xx`) | `0`; the tests mask `0001F4xx` | §7, §15.2 |
| `LOAD (NOCLEAR` | gaps keep the old storage | the image is zero-filled; the option is accepted | §15.2 |
| Pseudo-register lengths of one name in several decks | the loader's own rule | the layout measured for one pair (`PRB` `2D`/`D`), no other overlap measured | §7 |
| `AUTO` library search of the disks | `GLOBAL TXTLIB`/`LIBRARY` searches | the libraries are those of `-l`, in order | §15.2 |
| Transient `SYSTEM` module without `STR` | `RECFM F` file, one record, no header | the same container with one record; the `RECFM` is given to `diskdump.py --recfm F` | §12, §15.2 |
| PC symbol counter | continues across `LOAD`s of a guest session | `ld370` numbers from 2 for each link | §7, §15.2 |
| Library members named on the command line | the loader sets `REFLBT` (`X'04'`) on the looked-up name only for library hits | no `REFLBT` on explicit members; image, header and table order identical | §15.2 |
| `-vmarc` with the headerless F form | a `VMARC` of an F file works for any file | `ld370 -vmarc` refuses it (RC 2, no output): the member is always `FN MODULE A1 V` | §15.2 |
| MODULE form | a CMS file with DISK DUMP framing | `ld370` writes the V-record stream only; `diskdump.py` frames it | §15.2 |
| Entry when the first CSECT has no text | "first CSECT" | first TXT address of the load | §8, §15.2 |

---

## 18. TXTLIB layout

Measured on the GCCLIB TXTLIB (`GCCLIB TXTLIB A1`, F 80, 2741 records, 26 members, 251 directory entries) of the guest, taken as a DISK DUMP and read by `ld370/tests/cms/txtlib.py` (`list`, `split`, `check`; `check` verifies the assumptions below on the whole file). The DISK DUMP records concatenated have `sha256 5decc99d...070c93` (`fixtures/hello/oracle/gcclib.txtlib.sha256`; `gcclib.txtlib.list` is the directory listing). Only the layout that this file shows is stated; the writer below rests on further `GEN`/`ADD` runs.

| Part | Content |
|---|---|
| record 1 | `DMSLIB` and 74 bytes: `+6` halfword = number of the first directory record (2700 here); `+8` word `X'00000BC4'` = 251 × 12; `+12` word `X'0000002A'` = the number of directory records (42); `+16` word `X'000001F8'` = 42 × 12. The three words fit the directory size; which of them `DMSLIO`/`DMSLIB` reads was not checked |
| members | records 2 up to the directory: each member is its ESD/TXT/RLD cards (`X'02'` in column 1) up to and including the END card, then an `LDT` card, then a record `X'61FFFF61'` and a second `LDT` card; the next member follows at once. The members tile the records without a gap (`check`) |
| directory | from the record named in the header to the last record: 12-byte entries (8-byte EBCDIC name, halfword record number of the member's first card, halfword `X'0080'`), 6 per record, the last 8 bytes of a record repeat the first name of the next record; unused entries are zero. Entries are in member order: the member's SD name first, then its entry names (for `CMSRUNT@`: `@@CSTART MORESTAK LESSSTAK`) |

`txtlib.py split` writes a member as its cards ESD up to END (the `LDT` card and the `X'61FFFF61'` record belong to the library, not to the member); 21 of the 26 are the `hello` members under `fixtures/hello/members/`, which `ld370` links.

**Library phase (what the order of the `hello` members shows).** `GLOBAL TXTLIB GCCLIB` then `LOAD hello` loads the deck, then pulls members for the names still undefined at the end of the file. After each pulled member the search starts again at the first undefined name in table order (§15.2). The entry names of a member are what `AUTO` looks up in the directory; a name found that way gets `REFLBT` in the table (§7). Measured with `hello` only.

**What this means for `ar370`.** An `ar370` archive (what `ld370 -l` reads) and a TXTLIB have the same job, name to member, in different containers.

**Reader (`common/src/txtlib.c`).** `ar370 t LIB.txtlib` lists the members (name = SD name, size of the cards ESD..END) and the directory entries with their member; `ar370 x LIB.txtlib [-o DIR] [MEMBER...]` writes each member as `MEMBER.text`, byte for byte what `txtlib.py split` writes. `ld370 --cms-module` takes a file named `*.txtlib` (any case) as a library: the TXTLIB is turned into the same in-memory archive as an `ar370` archive, with the directory's names as its symbol table (the names the loader looks up) and the SD name as the member name, so `-l`, `--include` and the library-phase order (§15.2) work unchanged. `hello` linked against the GCCLIB TXTLIB (`run.sh`) is identical to the oracle, `REFLBT` included, and byte for byte the module linked against the `ar370` archive of the extracted members. The reader is strict: it accepts exactly the layout above and refuses everything else with the reason, both in `ar370` and in `ld370` (`ar370 t` of a file with a bad directory flag, a damaged trailer, a truncated tail or a wrong header count is rc 1 and lists nothing). A TXTLIB is not a library for the MVS link: `ld370` without `--cms-module` refuses one (rc 2).

**Other TXTLIBs on the same image.** The reader was also run on 16 other TXTLIB files of the Community Edition image. Seven more fit the layout and `ar370 x` gives the same members as `txtlib.py split` (COB360R, FORTLIB, GCCRES on two disks, PASMATH, PDPCLIB, XMSOURCE). Nine do not, and are refused: directory flag `X'0000'` instead of `X'0080'` (EREPLIB, ERPTFLIB, PL360LIB, SNOBOL4; PL360LIB also has members of several decks), records that are not cards (PLILIB, TSOLIB, WATLIB, CMSLIB: a member carries PTF comment records), and SORTLIB, which has no `DMSLIB` header at all. What `DMSLIB` does with those variants was not measured, so the reader does not guess at it.

**Writer (`txtlib_build` in `common/src/txtlib.c`, `ar370 rc LIB.txtlib DECK...`).** `TXTLIB GEN` and `TXTLIB ADD` were run on a VM/370 CE guest on the 26 GCCLIB members and on 16 edge decks (`ar370/tests/fixtures/txtlib-write/`: common, DXD, ER, WX, LD named like its SD, several SDs, five entries, entries out of alphabetical order, an unnamed PC before a named one, duplicate names, one deck added to a library). What they showed, and what `ar370` writes:

- A pure function of the decks: the cards are copied verbatim, in file order, and nothing else is in the file (no date, no user, no library name). `GEN` of N decks equals `GEN` of the first and `ADD` of the other N-1, byte for byte. `ADD` appends and never replaces; a member of an existing name is a second member.
- Record 1: `DMSLIB`, the halfword first directory record (members' records + 2), the word 12 × entries, the word number of directory records, the word 12 × that, then `X'40'`.
- Per deck: its cards (ESD up to END), a record `X'02' 'LDT'` padded with `X'40'`, a record `X'61FFFF61' X'02' 'LDT'` padded with `X'40'`. The directory entry's record number is the 1-based record of the deck's first card.
- Directory entries: the SD and LD items of the ESD cards, in ESD order, one per item; the name is copied as the card has it (a duplicate is kept). ER, WX, CM, PC and XD items are not entered. In the last 8 bytes of a record the first name of the next record's first entry; the last record has zeros there and its unused entries are zero.
- `GEN` refuses a deck with no SD or LD name (a DSECT only, an unnamed PC only; "CONTAINS INVALID ESD RECORD FORMATS", RC 32). A deck file that holds several decks (several END cards) is taken by the guest as one member, and the library it writes is not one that the reader above takes (the first END is not followed by the `LDT` card).
- No field differs from the guest's output. The only difference found between what a library of `ar370` and one of the guest give is the session counter of `LOAD` (the number of an unnamed PC, §7), which advances with every `LOAD` of the session.

`ar370` writes only what was measured: one deck per member, ESD/TXT/RLD cards and one END card, at least one SD or LD name, at most 255 names (`HELP TXTLIB`: 255 per member) and at most 1000 members (the same help text); the header and the members take at most 65534 records, as the header's first-directory-record halfword (1-based, so at most 65535) has to hold; a deck of ESD and END cards only (no TXT card: an empty CSECT, a CSECT of `DS` only) is taken, because the guest's `TXTLIB GEN` and `TXTLIB ADD` took such decks with RC 0 and `ar370` writes the library byte for byte as the guest did (`ar370/tests/fixtures/txtlib-write/oracle/esdend`, `dsonly`, `ldsd-add-esdend`; cc370#1001). The limits of `HELP TXTLIB` were not run on the guest. Control cards in or after a deck (`NAME`, `ALIAS`, `ENTRY`, `SETSSI`, `REP`, ...) were not measured and are refused. Checked on the guest with a TXTLIB of `ar370` (the 26 GCCLIB members): `DISK LOAD`, `TXTLIB MAP` (the `MAP` file is identical to the one of the guest-built library), `GLOBAL TXTLIB` + `LOAD hello` + `GENMOD` (the module prints `Hello, world`; the `LOAD MAP` and the module are identical to those of the guest-built library apart from the session counter), and `TXTLIB ADD` of four decks (identical to `ADD` on the guest-built library, and to what `ar370` writes for all 30 decks).

The library-phase order of `ld370` (§15.2) is independent of the container.

---

### Source files cited

On the guest (`MAINT` 393 `MNT393`, mode H; updates MAINT 193 `E1` and MAINT 093 `K1`):

- `DMSMOD ASSEMBLE H1` — `GENMOD` `:00158000-00330000`, `LOADMOD` `:00334000-00504000`, option table `:00676000-00697000`, error texts `:00538000-00622000`, DOS/OS check `:00619000-00652000`.
- `DMSLDR ASSEMBLE H1` — START/EXEC `:00229000-00276000`, SLC `:00660000-00705000`, ICS `:00714000-00749000`, ESD `:00757000-00945000`, TXT `:01041000-01100000`, REP `:01109000-01148000`, RLD `:01160000-01258000`, END `:01295000-01316000`, LDT `:01327000-01336000`, terminate `:01359000-01447000`, SPB `:01455000-01460000`, `REFADR` `:01549000-01563000`, `CTLCRD1`/`CTLENT` `:01832000-01875000`, card constants `:01706000-01726150`, ESD dispatch `:01800000-01808000`.
- `DMSLSB ASSEMBLE H1` — `CONSPAR` `:00660000-00695000`, `ORIGIN`/`TRANS` `:00603000-00622000`, `RESET1` `:00640000-00657000`, transient area `:00698100-00698200`.
- `DMSLIO ASSEMBLE H1` — `ENTPNT` `:00151000-00160000`, `INVTXT` `:00389000`.
- `DMSDSK ASSEMBLE H1` — `DKDUMP` `:00228000-00320000`, `DKLOAD` `:00343000-00408000`, card format `:00614000-00629000`.
- `DMSMDP ASSEMBLE H1` — `MODMAP` `:00103000-00148000`.
- `NUCON MACRO H1` `:00232000`, `:00252000-00271100`; `LDRST MACRO H1` `:00010000-00085190`; `FSTB MACRO H1`; `FVS MACRO H1`.

In this repository:

- `ld370/tests/cms/diskdump.py` — DISK DUMP decoder/encoder; `ld370/tests/cms/mkprobes.py` — probe decks; `ld370/tests/cms/README.md` — procedure.
- `ld370/tests/cms/fixtures/**` — the decks, listings, oracle MODULE dumps, load maps and console logs.
- `internals/load-module-format.md` — the MVS load-module reference this document parallels.
