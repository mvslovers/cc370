# VM/370 CMS for readers who know MVS 3.8j

A primer on the parts of VM/370 CP and CMS that the CC/370 (cc370) toolchain
would meet if it ever targeted CMS: what each CMS facility is called, what it
corresponds to on MVS 3.8j, and what it did when it was run. It is written for
someone who knows MVS 3.8j, JCL, PDS members, IEWL and IFOX00 and has never
seen CMS.

Sections 0 to 8 are a record of observations: what was run on CMS and what it
printed. Section 9 reports measurements of the TCP/IP instruction X'75' when
CMS runs as a guest under CP, and section 10 is a design, made from reading
sources, for building and testing from the host; nothing of it was built.
Nothing here changes the compiler, `as370`, `ld370` or the macros. The last
two sections, "What this means for cc370" and "Open questions", are
observations and open questions only.

## 0. How the runs were made, and how to read the excerpts

**System.** VM/370 Community Edition, CMS V1 R1.2 (`q cmslevel` prints
`VM/370 CMS Community Edition Version 1 Release 1.2`; the logon banner reads
`VM Community Edition V1 R1.2`). Where this document says "CMS" without a
level, it means this one. It was run under Hercules in a throw-away
container made from the public image `rosspatterson/vm370`, tag `1.6.12`, and
removed afterwards. All runs in sections 1 to 8 are from one day (2026-12-01).
The user is `MAINTC`, a CMS user with a 50-cylinder 3350 minidisk at 191
(filemode A, read/write). The image was used as it came; nothing on the
system minidisks was changed.

**Excerpts.** Every code block labelled *Run* is a trimmed copy of the
console log.

- Lines that start with `>` were typed; every other line is the system's reply.
  Omitted lines are marked `...`. The emulator's console takes commands behind a
  prefix character; it is left out here.
- The `Ready; T=0.01/0.01 hh:mm:ss` line that ends every command is left out
  unless it carries a return code, as in `Ready(00012);`, because the code is
  the point (see section 5).
- The console was driven programmatically and the capture strips **leading
  blanks from every line**. Source text and listings therefore appear
  left-aligned in the excerpts; the files themselves are intact. Column
  positions in the excerpts are not reliable.
- Commands from different points of one session are sometimes shown one
  after the other, in the order they were typed; commands in between are
  left out.
- The raw logs of sections 1 to 8 are not part of this repository.

**Manuals.** Page numbers are the printed ones in the April 1981 (PLC 17)
copies of:

| Short | Manual |
|---|---|
| CMR | *VM/370 CMS Command and Macro Reference*, GC20-1818-3 |
| UG  | *VM/370 CMS User's Guide*, GC20-1819-2 |
| CPR | *VM/370 CP Command Reference for General Users*, GC20-1820-4 |

*CMS Program Logic* (SY20-0887), which describes the internals behind SVC 202,
was not available. Where a statement rests on a run and not on a manual, the
text says so.

**Probes.** The programs the runs of sections 1 to 8 used are in
[`measurements/tools/cms/`](measurements/tools/cms/). They are measurement
code: nothing builds or installs them. They contain no CMS macro text, only
calls of macros (`WRTERM`, `SAVE`, `DMSFREE`, ...).

## 1. CP and CMS

| On MVS 3.8j | On VM/370 |
|---|---|
| The machine, with its console | **CP**, the control program, gives each user a *virtual machine*: virtual storage size, virtual devices (console 009, reader 00C, punch 00D, printers 00E/00F, minidisks 190, 191, ...) |
| TSO logon, then a TSO session | `logon maintc maintc` to CP, then `ipl cms` inside the virtual machine |
| TSO command processor / TMP | **CMS**, the single-user operating system that runs inside the virtual machine, and its command processor |
| A job, with steps | Nothing. CMS runs one program at a time; a command *is* a program |
| JES2 spool | CP spool: a reader, printer and punch queue per user. There is no JES |
| Operator command (`V`, `D`, `$`) | CP command; from CMS either `cp <cmd>` or `#cp <cmd>` |
| Several address spaces, one system | Several virtual machines, each with its own storage and its own CMS |

What does not correspond: there is no job, no step, no JCL and no initiator.
A CMS virtual machine is single-user and single-task, so there is nothing to
schedule inside it. The other users on the system (`OPERATOR`, `WAKEUP`,
`CMSBATCH`, `CPWATCH`) are separate virtual machines; during the runs all four
were disconnected.

*Run*

```text
> #cp q userid
MAINTC AT VM370CE
> cp q userid
MAINTC AT VM370CE
> q virtual
STORAGE = 15360K
CHANNELS = SEL
CONS 009 ON CONS 009    TERM START
...
RDR  00C CL A  NOCONT NOHOLD   EOF      READY
PUN  00D CL A  NOCONT NOHOLD COPY 01    READY
...
PRT  00E CL A  NOCONT NOHOLD COPY 01    READY
...
DASD 190 3350 VM50-1 R/O 0061 CYL
DASD 191 3350 GCCBRX R/W 0050 CYL
...
> q names
OPERATOR - DSC, WAKEUP   - DSC, CMSBATCH - DSC, CPWATCH  - DSC
MAINTC   - 009
> cp q term
LINEND  # , LINEDEL    , CHARDEL  @ , ESCAPE  " , TABCHAR ON
LINESIZE 130, ATTN ON , APL OFF, TEXT OFF, MODE VM, HILIGHT OFF
AUTOCR OFF, MORE 050 010, HOLD ON , TIMESTAMP OFF
> q release
RELEASE NOT LOGGED ON
Ready(00045);
> #cp disc
DISCONNECT AT 15:08:06 GMT TUESDAY 12/01/26
> logon maintc maintc
RECONNECTED AT 15:08:07 GMT TUESDAY 12/01/26
CP
> begin
> ipl 190
DMSINI260T VIRTUAL MACHINE SIZE TOO SMALL TO IPL NON-SHARED COPY OF CMS.
CP ENTERED; DISABLED WAIT PSW '00060000 40C9D5C9'
> ipl cms
VM Community Edition V1 R1.2
Y (19E) R/O
U (19D) R/O
Ready;
```

What the run shows:

- **`cp` and `#cp`.** Both reach CP. `cp q userid` is a CMS command that hands
  the rest of the line to CP; `#cp q userid` is the escape that CP itself
  recognises at the start of a console line. `#cp disc` disconnects the terminal
  and leaves the virtual machine running, like a dropped TSO session that can be
  re-attached by a second `logon`. After the reconnect the machine sat in CP
  mode (`CP`) and `begin` resumed CMS.
- **Console 009 is a 3215** in line mode: lines in, lines out, no full-screen
  mode in these runs. `LINESIZE 130` is the line width and `MORE 050 010` is the
  `TERMINAL MORE` setting that governs CP's holding of long output.
- **`ipl cms` and `ipl 190`.** `ipl cms` loads the *saved system* named CMS (a
  shared copy, which is the normal way in). `ipl 190` loads CMS from the system
  minidisk; the message calls that a "non-shared copy". With 15360K of virtual
  storage it failed with `DMSINI260T` and left the machine in a disabled wait.
  `ipl cms` recovered it. The start-up then accessed the extension disks
  (`Y (19E) R/O`, `U (19D) R/O`). *Not explained:* why 15360K is too small for
  a non-shared copy. The message is in none of the manuals listed above nor in
  the system messages manual (GC20-1808-11, PLC 17), and no run used another
  storage size.
- **Two views of the same disk.** `q virtual` is CP's view and `q disk`
  (section 2) is CMS's. CP lists each virtual disk with the volume serial of
  the real pack it lies on and the size of the minidisk in cylinders (`GCCBRX`,
  0050 CYL for 191; `VM50-1`, 0061 CYL for 190; CPR `QUERY` p. 116). CMS lists
  a label and a cylinder count of its own (`MNT191`, 50 for 191; `CMSDSK`, 59
  for 190). `FORMAT` writes a six-character label into the virtual disk and
  makes available the number of cylinders it was given, which can be fewer than
  the minidisk has (CMR `FORMAT` p. 97). So two labels for one disk are not a
  contradiction: one names the pack, the other the CMS disk. The manual calls
  the CMS label "the label assigned to the disk when it was formatted" in its
  description of `QUERY SEARCH` (CMR p. 150), and the `q search` lines of the
  run in section 2 show the same labels as the `Label` column of `q disk`. The
  manual's `QUERY DISK` response has no label column; the one on this system
  does. *Not explained:* why 190 shows 59 cylinders against 61: no run looked
  at how that disk was formatted.
- **A trap for readers used to TSO.** CMS `QUERY` passes an operand it does not
  know on to CP, and CP then reads the word as a userid: `q release` replies
  `RELEASE NOT LOGGED ON` with return code 45. A reply of the form *`word` NOT
  LOGGED ON* means "that is not a CMS query".

*Manual:* CPR, `#CP` p. 43, `BEGIN` p. 48, `IPL` p. 88, `LOGON` p. 99,
`QUERY` p. 109, `TERMINAL` p. 157; UG Sections 1 and 2.

## 2. Minidisks and `fn ft fm`

| On MVS 3.8j | On CMS |
|---|---|
| Volume, UCB | **Minidisk**: a virtual disk at an address (`191`, `19E`), formatted in 800-byte blocks here (`Blksize 800` in `q disk`) |
| Data set name `A.B.C`, PDS member | **File identifier** `fn ft fm`: filename (8), filetype (8), filemode (2). One flat directory per disk, no hierarchy |
| Last DSN qualifier / member naming convention | **Filetype.** It names the kind of file (`ASSEMBLE`, `TEXT`, `MACLIB`, `MODULE`, `EXEC`) and the commands pick defaults from it |
| DCB (RECFM, LRECL) in the data set label or JCL | RECFM (`F` or `V`) and LRECL are properties of each *file*, shown by `listfile ( label` |
| DD allocation, STEPLIB/concatenation | `access cuu letter`: attach a minidisk to a **filemode letter**; the order of the letters (`q search`) plays the part of a concatenation |
| Catalog | None. Names are looked up by letter, in search order |

The filemode has two parts. The **letter** (A, S, T, Y, ...) names the accessed
disk; files with mode `*` are looked up on the letters in `q search` order. The
**number** that follows is a file category: `1` is the default, `0` is private,
`2` is for files shared from a common disk, `3` is erased after being read, `4`
is an OS-simulated data set and `5` is a logical grouping (UG pp. 54.1-55). In
the runs `S2` and `Y2` are system files, and `LOAD MAP A5` is written by `LOAD`
itself.

A read-only disk shows `R/O`. A disk accessed as `mode/S` (the `U/S` and `Y/S`
rows) is a read-only extension of the disk accessed at `S`: its files are found
as if they were on S (CMR, `ACCESS` p. 16).

*Run*

```text
> q disk
Label  CUU M  Stat  Cyl Type Blksize   Files  Blks Used-(%) Blks Left  Blk Total
MNT191 191 A   R/W   50 3350  800         11       1337-05      27163      28500
CMSDSK 190 S   R/O   59 3350  800        172      19537-58      14093      33630
MNT19C 19C T   R/W   50 3350  800         42        280-01      28220      28500
MNT29D 19D U/S R/O   30 3350  800        407       6242-37      10858      17100
MNT19E 19E Y/S R/O   70 3350  800        710      28263-71      11637      39900
> q search
MNT191  191  A    R/W
CMSDSK  190  S    R/O
MNT19C  19C  T    R/W
MNT29D  19D  U/S  R/O
MNT19E  19E  Y/S  R/O
> listfile * * a ( label
Filename Filetype Fm  Format    Recs Blocks     Date    Time   Label
BREXX    MAP      A5  F   100    561     71  07/11/22   11:34  MNT191
BREXX    TEXT     A1  F    80   4471    448  07/11/22   11:34  MNT191
GCCLIB   TXTLIB   A1  F    80   2741    275  07/05/22   11:48  MNT191
...
PROFILE  EXEC     A1  V    26     11      1  07/05/22   11:44  MNT191
> type profile exec a
& CONTROL OFF NOMSG
CP SPOOL CONSOLE * START
* TOOLS DISK
ACCESS 19C T
...
> copyfile profile exec a tmp exec a
> listfile tmp exec a ( label
TMP      EXEC     A1  V    26     11      1  12/01/26   15:00  MNT191
> erase tmp exec a
> state tmp exec a
File 'TMP EXEC A' not found.
Ready(00028);
> copyfile profile exec a tmp exec s
DISK 'S1' IS READ/ONLY.
Ready(00036);
> copyfile hello assemble a hello copy b
DISK 'B' NOT ACCESSED.
Ready(00036);
> access 19d v
V (19D) R/O
19D ALSO = U-DISK
> access 19d b
B (19D) R/O
19D ALSO = U-DISK
19D ALSO = V-DISK
> q search
MNT191  191  A    R/W
MNT29D  19D  B    R/O
CMSDSK  190  S    R/O
MNT19C  19C  T    R/W
MNT29D  19D  U/S  R/O
MNT29D  19D  V    R/O
MNT19E  19E  Y/S  R/O
> release b
```

What the run shows:

- The *Format* column of `listfile ( label` is RECFM and LRECL: `F 80` is a
  fixed-80 file; `V 26` is variable with a longest record of 26. `Recs` is the
  record count and `Blocks` the number of 800-byte blocks. The 17-line source
  file `HELLO ASSEMBLE` is `F 80`, 17 records, 2 blocks.
- `listfile`, `type`, `copyfile`, `erase` and `state` are the everyday
  commands. `state` only tests that a file exists and returns 0, or 28 for not
  found.
- Return codes are visible in the ready message: `Ready(00028);` after a failed
  `state`, `Ready(00036);` after a write to a read-only or not-accessed disk.
- A disk can be accessed under a second letter at the same time
  (`19D ALSO = U-DISK`, then also `V-DISK`), and the one physical disk then
  shows up once per letter in `q search`.
- `PROFILE EXEC` on the A disk is CMS's logon exit: its lines `CP SPOOL CONSOLE
  * START` and `ACCESS 19C T` ran before the first prompt. A second file on the
  A disk, `PROFILE EE`, holds `FTDEFAULTS ASSEMBLE F 80 M 72`-style lines
  (editor defaults per filetype); the editor was not exercised.

*Manual:* UG Section 4 (pp. 43-57); CMR `ACCESS` p. 16, `COPYFILE` p. 35,
`ERASE` p. 81, `LISTFILE` p. 114, `RELEASE` p. 158, `TYPE` p. 199;
UG pp. 54.1-55 for the filemode numbers.

## 3. ASSEMBLE to TEXT

| On MVS 3.8j | On CMS |
|---|---|
| `//ASM EXEC PGM=IFOX00`, `SYSIN`, `SYSLIB=SYS1.MACLIB`, `SYSLIN`, `SYSPRINT` | `assemble fn` |
| Object deck on `SYSLIN` | `fn TEXT A`, 80-column card images |
| `SYSPRINT` listing | `fn LISTING A`, 121 columns |
| Macro library concatenation on `SYSLIB` | `global maclib a b c` set beforehand |

`assemble hello` reads `HELLO ASSEMBLE`, looks for macros in the libraries named
by the last `GLOBAL MACLIB`, and writes `HELLO TEXT` and `HELLO LISTING`. The
message it prints is `ASSEMBLER (XF) DONE`. The assembler is of the IFOX family:
the system disk holds `IFOX00` to `IFOX62` modules, which `ASSEMBLE` runs; the
listing pages are stamped `ASM 0201`, and the `END` card of the deck carries
`15741SC103` and `0201` in its identification columns.

The listing excerpt in the run below is the listing of our own test program,
`hello.assemble`, and the lines of the `WRTERM` expansion in it come from the
`CMSLIB` macro library of the VM/370 Community Edition image.

*Run*

```text
> global maclib cmslib osmacro
> q maclib
MACLIB   = CMSLIB   OSMACRO
> assemble hello
ASSEMBLER (XF) DONE
NO STATEMENTS FLAGGED IN THIS ASSEMBLY
> listfile hello * a ( label
Filename Filetype Fm  Format    Recs Blocks     Date    Time   Label
HELLO    ASSEMBLE A1  F    80     17      2  12/01/26   15:10  MNT191
HELLO    LISTING  A1  F   121     63     10  12/01/26   15:10  MNT191
HELLO    TEXT     A1  F    80      7      1  12/01/26   15:10  MNT191
> type hello listing a
HELLO          EXTERNAL SYMBOL DICTIONARY                       PAGE    1
SYMBOL   TYPE  ID   ADDR  LENGTH LDID                  ASM 0201 15.10 12/01/26
HELLO     SD  0001 000000 0000A9
...
000020 4510 C034      00034          17+         BAL   1,DMS0002E ...
000024 E3E8D7D3C9D54040              18+DMS0002A     DC   CL8'TYPLIN' ...
00002C 01000094                      19+DMS0002B     DC   X'01',AL3(MSG) ...
000030 C2000015                      20+DMS0002C     DC   C'B',X'00',AL2(MSGLEN) ...
000034                               21+DMS0002E     DS   0H ...
000034 0ACA                          22+         SVC   202 ...
000036 0000003A                      23+         DC    AL4(*+4) ...
...
HELLO          RELOCATION DICTIONARY                            PAGE    3
POS.ID   REL.ID   FLAGS   ADDRESS
0001     0001      08     00002D
0001     0001      0C     000036
...
TOTAL RECORDS READ FROM SYSTEM INPUT         17
TOTAL RECORDS READ FROM SYSTEM LIBRARY      696
TOTAL RECORDS PUNCHED                         7
TOTAL RECORDS PRINTED                        63
```

The test program is [`hello.assemble`](measurements/tools/cms/hello.assemble):
`SAVE (14,12),,*`, a `WRTERM MSG,MSGLEN`, and `RETURN (14,12),RC=(15)` around a
save area and a message. The 696 records read from the system library are the
macro definitions the assembler fetched from the two libraries named by
`GLOBAL`.

What `WRTERM MSG,MSGLEN` left in the object code is visible in the listing
without reading any macro text: an inline parameter list of three items and an
`SVC 202`.

| Offset | Bytes | Meaning |
|---|---|---|
| `20` | `4510 C034` | `BAL 1` over the list, so R1 points to it |
| `24` | `E3E8D7D3C9D54040` | the name `TYPLIN`, 8 bytes |
| `2C` | `01 000094` | flag `01` and the 3-byte address of `MSG` |
| `30` | `C2 00 0015` | flag `B`, 0, and the length of `MSG` |
| `34` | `0ACA` | `SVC 202` |
| `36` | `0000003A` | the 4-byte address to continue at on error (here, the next instruction) |

That is the CMS calling sequence of section 7, and the 3-byte and 4-byte
address constants are the two relocation entries in the listing (`08` at `2D`,
`0C` at `36`).

**The TEXT file is an OS/360 object deck.** To check, the `TEXT` file was
fetched to the host (section 8, `punch`, with the emulated punch set to write
raw bytes, as the procedure there describes) and compared with the deck
`as370` makes from the same program. `as370` has no CMS macro library, so the
program was written out from the object code above:
[`hellox.assemble`](measurements/tools/cms/hellox.assemble) has the same
statements with the three macro calls replaced by the instructions the listing
shows.

```text
$ as370 -o hellox.obj hellox.assemble
$ file370 hello.text hellox.obj
hello.text: OS/360 object deck -- 1 section(s) (first HELLO), 169B text, 1 RLD card(s)
hellox.obj: OS/360 object deck -- 1 section(s) (first HELLO), 169B text, 1 RLD card(s)
$ cmp -l hellox.obj hello.text | wc -l
12
```

Both files are 560 bytes: 7 cards of 80, in the order `ESD`, `TXT` x4, `RLD`,
`END`. Cards 1 to 6 are **byte-identical**. All 12 differing bytes are on card
7, columns 33 to 47, the translator identification of the `END` card:

| | cols 33-42 | cols 44-47 | cols 48-52 (date) |
|---|---|---|---|
| CMS (`IFOX` family) | `15741SC103` | `0201` | `26335` |
| `as370` | `ASM370` | `0100` | `26335` |

That is the only deviation. The field holds the identification of the program
that wrote the deck, and `as370` writes its own (`ASM370`, `0100`). The date is
the day of assembly (year 26, day 335) in both; the two agree only because both
were made on the same day.

*Manual:* CMR `ASSEMBLE` p. 23.

*Not tested:* loading the `hellox` deck on CMS. A different `as370` deck, the
one `cc370 -mcms` and `as370` make from a C `hello`, was loaded and run: it went
through the reader with the option `EBCDIC`, `LOAD` accepted it and the `MODULE`
printed `Hello, world` (section 8). The reader as the image configures it
(`ASCII`) translates every byte and cannot carry binary cards.

## 4. MACLIB and TXTLIB, with GLOBAL

| On MVS 3.8j | On CMS |
|---|---|
| `SYS1.MACLIB`, `SYSLIB DD` concatenation | A **MACLIB** file (`CMSLIB MACLIB S2`); the list in force is set with `global maclib ...` |
| `SYSLIB DD` of the link-edit step, for the linkage editor's automatic call | A **TXTLIB** file; `global txtlib ...` |
| IEBUPDTE / IEBCOPY into a library | `maclib gen`, `maclib add`, `maclib del`, `maclib comp`, `txtlib gen`, `txtlib add` |
| Member list | `maclib map`, `txtlib map`; `q maclib`, `q txtlib` show the active list |

`GLOBAL` is a **per-session list**, the way a `SYSLIB` concatenation is
per-step. It is searched left to right. A `GLOBAL` with no operand clears the
list.

*Run: the libraries the image has, in `q search` order*

```text
> listfile * maclib * ( label
Filename Filetype Fm  Format    Recs Blocks     Date    Time   Label
CMSHRC   MACLIB   S2  F    80   3389    339  04/12/21   19:57  CMSDSK
CMSLIB   MACLIB   S2  F    80   5907    591  03/11/18   19:40  CMSDSK
DMKHRC   MACLIB   S2  F    80   5867    587  06/11/18    7:48  CMSDSK
DMKMAC   MACLIB   S2  F    80  12004   1201  02/08/06   14:55  CMSDSK
DMMMAC   MACLIB   S2  F    80    308     32  03/11/03   18:07  CMSDSK
DMSGPI   MACLIB   S2  F    80   5956    596  02/07/21   10:13  CMSDSK
DMSLCL   MACLIB   S2  F    80      4      1  04/12/21   13:57  CMSDSK
DOSMACRO MACLIB   S2  F    80   4105    412  03/11/03   18:07  CMSDSK
OSMACRO  MACLIB   S2  F    80  13227   1323  06/06/09   16:37  CMSDSK
OSMACRO1 MACLIB   S2  F    80  14496   1451  03/11/03   18:08  CMSDSK
TSOMAC   MACLIB   S2  F    80   8158    817  03/11/03   18:08  CMSDSK
OS360    MACLIB   Y2  F    80   5736    574  10/12/03   14:07  MNT19E
XMACRO   MACLIB   Y2  F    80   1354    136  12/31/21    2:57  MNT19E
XMSOURCE MACLIB   Y2  F    80    792     80  12/31/21    2:57  MNT19E
> listfile * txtlib * ( label
GCCLIB   TXTLIB   A1  F    80   2741    275  07/05/22   11:48  MNT191
GCCRES   TXTLIB   A1  F    80    209     21  07/05/22   11:48  MNT191
PDPCLIB  TXTLIB   A1  F    80   1902    191  07/05/22   14:48  MNT191
CMSLIB   TXTLIB   S2  F    80    131     15  03/11/03   18:07  CMSDSK
...
GCCLIB   TXTLIB   Y2  F    80   2741    275  07/05/22   11:48  MNT19E
...
```

`GCCLIB TXTLIB`, `GCCRES TXTLIB` and `PDPCLIB TXTLIB` exist twice, on A1 and on
Y2, with the same sizes and dates; the A1 copy comes first in search order. No
`GCCLIB MACLIB` exists on the image.

*Run: what is in the libraries.* `maclib map` writes `fn MAP A`; `type` shows
it. The excerpt is cut to the macros this document names. `INDEX` and `SIZE`
are in records.

```text
> maclib map cmslib
> type cmslib map *
MACRO    INDEX  SIZE
ANCHTAB      2    35
WRTERM      38   132
...
REGEQU     812    57
RDTERM     870    68
...
FSERASE   2366    59
FSCLOSE   2439    58
...
PUNCHC    1035    30
PRINTL    1066    58
...
NUCON     1233   557
LINEDIT   1791    19
...
DMSFRET   3707    17
DMSFREE   3769    35
...
FSOPEN    5340   121
FSREAD    5563   119
FSSTATE   5683    87
FSWRITE   5771   119
> maclib map osmacro
> type osmacro map *
MACRO    INDEX  SIZE
DCB          2  1169
...
GET       5749     9
...
PUT       6729     9
RETURN    6769    45
SAVE      6815    84
...
CLOSE     9504   169
OPEN      9674   211
...
GETMAIN  12791   413
> maclib map dmsgpi
> type dmsgpi map *
...
EPLIST    5211    26
...
USERSAVE  5908    30
```

`CMSLIB` has 102 members, `DMSGPI` 104, `OSMACRO` 111, `CMSHRC` 18, `TSOMAC`
75. `DMSGPI` has exactly the members of `CMSLIB` plus `EPLIST` and `USERSAVE`.
`CMSHRC` is a different, smaller set; it also holds `EPLIST` and `USERSAVE`.

Which library holds the macros this work needed (read from the maps, not from
the text of the libraries):

| Macro | `CMSLIB` | `DMSGPI` | `CMSHRC` | `OSMACRO` |
|---|---|---|---|---|
| `DMSFREE`, `DMSFRET` | x | x | | |
| `FSOPEN`, `FSREAD`, `FSWRITE`, `FSCLOSE`, `FSSTATE`, `FSERASE` | x | x | | |
| `WRTERM`, `LINEDIT`, `REGEQU`, `PRINTL`, `PUNCHC` | x | x | | |
| `RDTERM`, `NUCON` | x | x | x | |
| `EPLIST`, `USERSAVE` | | x | x | |
| `SAVE`, `RETURN`, `OPEN`, `CLOSE`, `GET`, `PUT`, `DCB`, `GETMAIN`, `FREEMAIN` | | | | x |
| `WAITRD` | in none of the 14 MACLIBs on the image | | | |

The CMS macros are in the CMS libraries, and the OS macros an OS-style program
uses (`SAVE`, `RETURN`, `OPEN`, `GET`, `PUT`, `DCB`, `GETMAIN`) are in
`OSMACRO`, not in `CMSLIB`. A program that mixes both needs both on the
`GLOBAL` line.

*Run: a private macro library, then a TXTLIB.*
[`greet.macro`](measurements/tools/cms/greet.macro) is a small macro that
calls `WRTERM`; [`hello2.assemble`](measurements/tools/cms/hello2.assemble)
calls it. [`greetsub.assemble`](measurements/tools/cms/greetsub.assemble) is a
subroutine and [`hello3.assemble`](measurements/tools/cms/hello3.assemble)
calls it through a `V`-type address constant.

```text
> maclib gen mymacs greet
> maclib map mymacs ( term
MACRO    INDEX  SIZE
GREET        2     4
> global maclib mymacs cmslib osmacro
> q maclib
MACLIB   = MYMACS   CMSLIB   OSMACRO
> assemble hello2
ASSEMBLER (XF) DONE
NO STATEMENTS FLAGGED IN THIS ASSEMBLY
> maclib add mymacs greet
> maclib map mymacs ( term
MACRO    INDEX  SIZE
GREET        2     4
GREET        7     4
> maclib del mymacs greet
> maclib map mymacs ( term
MACRO    INDEX  SIZE
GREET        7     4
> assemble greetsub
> assemble hello3
> txtlib gen mytxt greetsub
> txtlib map mytxt ( term
ENTRY  INDEX
GREETSUB      2
1 ENTRIES IN LIBRARY
> maclib comp mymacs
> maclib map mymacs ( term
MACRO    INDEX  SIZE
GREET        2     4
> erase greetsub text a
> global txtlib
> q txtlib
TXTLIB   = NONE
> load hello3 (clear
THE FOLLOWING NAMES ARE UNDEFINED:
GREETSUB
Ready(00004);
> start
Execution begins...
DMSITP141T OPERATION EXCEPTION OCCURRED AT 000002 IN ROUTINE USER PGM.
> global txtlib mytxt
> load hello3 (clear
> start
Execution begins...
GREETSUB WAS FOUND IN MYTXT TXTLIB
> type load map a
HELLO3   SD 020000
GREETSUB SD 020088
```

(The text `GREETSUB WAS FOUND IN MYTXT TXTLIB` is the message the probe program
prints; it is not a CMS message and does not by itself show where `LOAD` found
the subroutine. The undefined-name list before it does.)

What the run shows:

- `maclib add` of a member that is already there **adds a second copy**;
  `maclib del` removes the first entry from the directory and leaves its
  records in the file until `maclib comp` compresses it. This is IEBCOPY's
  compress in miniature.
- Without the library, `LOAD` reports the unresolved name and **ends with
  RC 4**; `START` on that program runs into the unresolved address and takes an
  operation exception at X'000002' (`DMSITP141T`). The loader does not stop
  the program.
- With `global txtlib mytxt` the same `LOAD` resolves `GREETSUB` from the
  library; the load map shows both csects.
- `LOAD` has a second way to find a name. In an earlier run, while
  `GREETSUB TEXT A` still existed and no TXTLIB was set, the same `LOAD` also
  resolved `GREETSUB`. The `AUTO` option (the default) searches the accessed
  disks for a `TEXT` file named like the unresolved reference, and `NOAUTO`
  suppresses it (CMR `LOAD`, option descriptions on p. 121). That is why the
  negative run above erased the `TEXT` file first.

*Run: GCCLIB's own GLOBAL line.* GCCLIB's `tools/gccasm.exec` and
`tools/gccsrch.exec` issue `GLOBAL MACLIB GCCLIB CMSHRC CMSLIB OSMACRO TSOMAC`
and `GLOBAL MACLIB GCCLIB DMSGPI CMSHRC CMSLIB OSMACRO TSOMAC`. One GCCLIB
source (`cmssys.assemble`, which wraps CMS services for its C library) was
assembled with the five system libraries of the second line and without GCCLIB's
own:

```text
> global maclib dmsgpi cmshrc cmslib osmacro tsomac
> q maclib
MACLIB   = DMSGPI   CMSHRC   CMSLIB   OSMACRO  TSOMAC
> assemble cmssys
ASSEMBLER (XF) DONE
44          USING CMSCRAB,R13    map the save area
IFO188 CMSCRAB IS AN UNDEFINED SYMBOL
...
143 @@ATTN   PDPPRLG CINDEX=0,FRAME=CMSSVALN,BASER=12,ENTRY=YES
IFO078 UNDEFINED OP CODE
...
175          PDPEPIL
IFO078 UNDEFINED OP CODE
...
1484          CMSCRAB
IFO078 UNDEFINED OP CODE
...
NUMBER OF STATEMENTS FLAGGED IN THIS ASSEMBLY =    44
Ready(00012);
```

The only undefined operation codes are `PDPPRLG`, `PDPEPIL` and `CMSCRAB`, which
are GCCLIB's own macros. The other flagged statements are undefined symbols
(`CMSCRAB`, `MAINSTK`, the `@@...` entry labels, `ZONE2`) and one relocatability
error (`IFO217`) on the `USING CMSCRAB,R13` line, all of which follow from the
missing macros. No statement that calls a CMS system macro was flagged.

*Manual:* CMR `GLOBAL` p. 104, `MACLIB` p. 130, `TXTLIB` pp. 197-198,
`LOAD` pp. 120-128; UG p. 243 (introduces `CMSLIB MACLIB`).

## 5. LOAD, INCLUDE, START, GENMOD, MODULE

| On MVS 3.8j | On CMS |
|---|---|
| IEWL / linkage editor, `SYSLIN` -> `SYSLMOD` | `load fn (clear`, `include fn`: object decks into storage; no separate load-module file needed to run |
| Program fetch, `EXEC PGM=`, `ATTACH`/`LINK` | `start`: run what is loaded. Or save it with `genmod` and call it by name |
| A load module member in a PDS | `fn MODULE`: a file, called as a command |
| Condition code of a step | `Ready(nnnnn);` after the command |

`load hello (clear` reads `HELLO TEXT`, resolves references (section 4) and
puts the program into virtual storage at the start of the user program area,
X'20000'. `START` runs it. `genmod hello` writes the storage image as
`HELLO MODULE A`; typing `hello` then loads and runs that image. A MODULE is
**not relocatable**: it is generated at the address it was loaded at and begins
execution there. Without `origin` that is X'20000'; section 7 loads a caller
with `origin 30000` and generates it with `genmod` from that address
(UG p. 242).

*Run: Hello World as a MODULE, including the load map.*

```text
> load hello (clear
> type load map a
HELLO    SD 020000
> start
Execution begins...
HELLO, WORLD FROM CMS
> genmod hello
> listfile hello module a ( label
Filename Filetype Fm  Format    Recs Blocks     Date    Time   Label
HELLO    MODULE   A1  V   176      3      1  12/01/26   15:16  MNT191
> hello
HELLO, WORLD FROM CMS
> load hellorc (clear
> genmod hellorc
> hellorc
ABOUT TO RETURN RC=12
Ready(00012);
> load hello3 (clear noauto
THE FOLLOWING NAMES ARE UNDEFINED:
GREETSUB
Ready(00004);
> include greetsub
> type load map a
HELLO3   SD 020000
THE FOLLOWING NAMES ARE UNDEFINED:
GREETSUB
GREETSUB SD 020088
> start
Execution begins...
GREETSUB WAS FOUND IN MYTXT TXTLIB
```

What the run shows:

- The **load map** is a file, `LOAD MAP A5`, rewritten by every `LOAD`. It has
  one line per csect (name, `SD`, address) and lists unresolved names. It is
  the CMS counterpart of the linkage editor's module map.
- `START` prints `Execution begins...`. The first program is at X'20000'; the
  subroutine added by `include` is at X'020088'.
- The **return code** is whatever the program leaves in register 15.
  [`hellorc.assemble`](measurements/tools/cms/hellorc.assemble) sets 12 and CMS
  prints it in the ready message: `Ready(00012);`. A program that returns 0
  prints just `Ready;`. A program that does not set R15 can show a meaningless
  value there; the manual says so (UG p. 240).
- `include` adds another TEXT file after a `load` with the `NOAUTO` option. The
  `UNDEFINED` lines from the first `LOAD` stay in the map file as a record of
  what was missing at that time.
- The `MODULE` file is `V` with LRECL 176 and 3 records for a 169-byte program
  (`PLSHOW MODULE`: LRECL 648; `SVC202 MODULE`: 456). What the records hold was
  not analysed.
- A module on the S or Y disk is found like any other command:
  `listfile * module *` shows `ASSEMBLE MODULE S2`, `COPYFILE MODULE S2`,
  `FILEDEF MODULE S2`, `LISTFILE MODULE S2` and many more. Many CMS commands are
  MODULE files on the system disk.

*Manual:* CMR `LOAD` pp. 120-128, `INCLUDE` p. 106, `START` p. 175,
`GENMOD` p. 101, `LOADMOD` p. 129; UG pp. 239-243.

## 6. FILEDEF

| On MVS 3.8j | On CMS |
|---|---|
| `//INDD DD DSN=A.B.C,DISP=SHR` | `filedef indd disk fn ft fm (recfm f lrecl 80` |
| `//OUTDD DD SYSOUT=A` | `filedef outdd printer` |
| `//SYSIN DD *` | `filedef indd reader` |
| `//SYSPRINT DD SYSOUT=A` / terminal in TSO | `filedef outdd terminal` |
| DD name connects a DCB to a data set | The ddname in the DCB connects it to the `FILEDEF` |
| End of step frees the DDs | `filedef * clear`, or `filedef indd clear`; a definition lasts until it is changed or cleared; CMS also clears them when a language processor (such as the assembler) is invoked, unless `PERM` was given, and when a program abends (CMR p. 93, usage note 3) |

FILEDEF is how a program written with OS macros (`DCB`, `OPEN`, `GET`, `PUT`,
`CLOSE`) runs on CMS: CMS simulates the OS access methods on its own files, and
the ddname in the `DCB` is what `FILEDEF` supplies the data set for.
[`fdemo.assemble`](measurements/tools/cms/fdemo.assemble) copies `INDD` to
`OUTDD` with `OPEN`, `GET`, `PUT`, `CLOSE` and `RECFM=FB,LRECL=80` on both DCBs.

*Run*

```text
> assemble fdemo
> load fdemo (clear
> q filedef
DMSQRY324I No user defined FILEDEF's in effect.
> start
Execution begins...
DMSSCT120S INPUT ERROR 001 ON INDD.
DMSABN148T SYSTEM ABEND 001 CALLED FROM F94A24.
> filedef indd disk hello assemble a (recfm f lrecl 80
> filedef outdd terminal
> q filedef
INDD     DISK     HELLO    ASSEMBLE
OUTDD    TERMINAL
> load fdemo (clear
> start
Execution begins...
HELLO    TITLE 'HELLO WORLD ON CMS'
HELLO    CSECT
USING HELLO,12
...
END
> filedef outdd disk fdemo copy a (recfm f lrecl 80
> start
Execution begins...
> listfile fdemo copy a ( label
FDEMO    COPY     A1  F    80     17      2  12/01/26   15:18  MNT191
> filedef indd clear
> q filedef
OUTDD    DISK     FDEMO    COPY
> filedef * clear
> q filedef
DMSQRY324I No user defined FILEDEF's in effect.
> filedef indd disk nosuch file a (recfm f lrecl 80
> start
Execution begins...
> filedef * clear
```

A second run took its input from the reader and sent its output to the printer.
Two lines of text had been sent to the reader beforehand (section 8):

```text
> cp spool prt *
> cp spool pun *
> filedef indd reader (recfm f lrecl 80
> filedef outdd printer (recfm f lrecl 80
> q filedef
INDD     RDR
OUTDD    PRT
> load fdemo (clear
> start
Execution begins...
PRT FILE 1235  TO  MAINTC   COPY 01 NOHOLD
> cp close prt
> readcard viaprt text a
RECORD LENGTH IS '132' BYTES.
> type viaprt text a
GREETINGS FROM THE HOST
SECOND CARD
> listfile viaprt text a ( label
VIAPRT   TEXT     A1  F   132      2      1  12/01/26   15:46  MNT191
```

What the run shows:

- With **no FILEDEF**, CMS makes up the default `FILEDEF ddname DISK FILE
  ddname A1` (CMR p. 93, usage note 1). `INDD` then names a disk file `FILE
  INDD A1`, which does not exist, and the run **abended** (`DMSSCT120S`,
  `DMSABN148T`), like a missing DD or an open failure on MVS. The manual adds
  that `FILEDEF` supplies no default LRECL or BLKSIZE (usage note 4): the DCB
  or the `FILEDEF` must carry them.
- A ddname can point at a disk file, the terminal, the reader or the printer,
  and a definition is replaced by issuing `filedef` again. Output sent through
  the printer arrived in the user's own reader queue as a spool file of 132-byte
  records (a printer record is 132 bytes), and `readcard` turned it into a
  file of format `F 132`.
- **RECFM and LRECL** are given on `FILEDEF` as options after `(`; the DCB in
  the program has them too.
- **Left unexplained:** with `INDD` pointing at `NOSUCH FILE A`, a file that
  does not exist, the program ran to the end with no message, whereas no
  `FILEDEF` at all abended. What CMS does for a missing *disk* input file under
  an explicit FILEDEF was not tested further.

*Limit of the simulation as seen here:* only `GET`/`PUT` on a sequential data
set with `RECFM=FB` was run. BSAM, BDAM, partitioned data sets and OS catalog
functions were not tried.

*Manual:* CMR `FILEDEF` pp. 89-96 (in particular pp. 93-94); UG Section 8
(pp. 127-149).

## 7. SVC 202, PLIST and EPLIST

| On MVS 3.8j | On CMS |
|---|---|
| `LINK`/`ATTACH`/`XCTL` with a parameter list in R1 | `SVC 202`, parameter list in R1 |
| A parameter list of addresses | A **PLIST**: successive 8-byte tokens |
| Parameter list end marked by the high bit of the last address | End marked by 8 bytes of `X'FF'` (the *fence*) |
| R15 = return code | R15 = return code, and an error return address in the four bytes after the `SVC` |

The CMS command scanner turns a command line into a PLIST: one 8-byte,
blank-padded token per word, with `(` as a token by itself, ended by `X'FF' x
8`. A word over 8 characters is cut to 8 without an error. `SVC 202` runs the
program named in the first token. Calling a CMS command from a program is the
same: build the same list and issue the `SVC` (UG pp. 239-241).

The four bytes after the `SVC 202` are an **error address**. If R15 is non-zero
on return, control goes to that address; otherwise it goes to the instruction
after the four bytes. `DC AL4(*+4)` as the address means "go on whatever
happens" (UG p. 242).

[`plshow.assemble`](measurements/tools/cms/plshow.assemble) is a command (a
MODULE) that prints R0, R1, the four words at R0, the argument text and every
token up to the fence.
[`svc202.assemble`](measurements/tools/cms/svc202.assemble) calls it, and
`ERASE`, through `SVC 202`.

*Run: as a command, typed at the terminal*

```text
> plshow abc defghijklmnopq (opt
R0=00000E08 R1=0B000848
W0=000007A0 W1=000007A7 W2=000007BE W3=00000000
ARGS |abc defghijklmnopq (opt                                     |
TOKEN  PLSHOW  |
TOKEN  ABC     |
TOKEN  DEFGHIJK|
TOKEN  (       |
TOKEN  OPT     |
FENCE X'FF' REACHED
```

*Run: called from a program, with `LA 0,EPL` and `LA 1,PLIST1` before the `SVC`*

```text
> load svc202 (clear origin 30000
> genmod svc202
> svc202
R0=0003016C R1=0003011C
W0=0003017C W1=00030183 W2=00030194 W3=00000000
ARGS |HELLO FROM SVC202                                           |
TOKEN  PLSHOW  |
TOKEN  HELLO   |
TOKEN  FROM    |
TOKEN  SVC202  |
FENCE X'FF' REACHED
ERASE RETURNED NORMALLY
ERASE TOOK THE ERROR RETURN
Ready(00028);
```

What the run shows:

- **R1** points to the PLIST of 8-byte tokens ending in `X'FF'`.
  `DEFGHIJKLMNOPQ` arrived as `DEFGHIJK`, and the tokens are upper case.
- **R0** points to a second structure, the **EPLIST**. Reading the four words
  back, **W0** is the address of the command name, **W1** the start and **W2**
  the end of the argument text, and **W3** is zero. In the first run W2-W1 =
  X'17' = 23, the length of `abc defghijklmnopq (opt`; in the second X'11' = 17,
  the length of `HELLO FROM SVC202`. The EPLIST text keeps the case the user
  typed; the PLIST tokens do not. This layout is read off the runs; it is not
  described in the manuals available for this work.
- In the second run the program built both lists itself and CMS ran `PLSHOW`
  with them, so the EPLIST layout above is the one the callee reads.
- `ERASE FDEMO COPY A` through `SVC 202` returned normally; the same call
  again found the file gone and took the **error return**, with R15 = 28, the
  same code `state` gave in section 2. The probe passes R15 on, and CMS printed
  `Ready(00028);`.
- The calling program is loaded with `origin 30000`. The called module
  (`PLSHOW`) is a MODULE that starts at X'20000', and a caller loaded at the
  same address would be overwritten; the manual says to load the caller higher
  (UG p. 243). The first attempt without `origin` did not return to `Ready;`:
  the probe run timed out, the console stopped answering, and the virtual
  machine had to be logged on again.
- R0 = X'00000E08' and the high byte X'0B' of R1 on a command typed at the
  terminal are not explained by the manuals available for this work. They are
  what the CMS command scanner supplied in these runs.

**The macro family.** The CMS macros are macros because they wrap this kind of
call: `WRTERM` made a `TYPLIN` parameter list (section 3), and `DMSFREE` and
`DMSFRET` get and return free storage.
[`dmsfree.assemble`](measurements/tools/cms/dmsfree.assemble) calls `DMSFREE
DWORDS=4,ERR=NOSTOR`, which returned the address of 32 bytes in R1, copies a
text into the block and hands it back with `DMSFRET DWORDS=4,LOC=(1)`:

```text
> global maclib cmslib osmacro
> assemble dmsfree
> load dmsfree (clear start
Execution begins...
BLOCK AT 0001FF80
COPIED INTO A DMSFREE BLOCK
DMSFRET RETURNED THE BLOCK
```

The block address was X'1FF80', just below X'20000'.

*Manual:* UG Section 13, "Program Linkage" to "Executing Program Modules",
pp. 239-243. The macros `DMSFREE`, `DMSFRET` and the `EPLIST` structure are not
described in CMR or UG; that is a gap in the manuals available for this work,
and *CMS Program Logic* would be the place.

## 8. Spool, reader, punch, printer, console

| On MVS 3.8j | On VM/370 |
|---|---|
| JES2 input reader (`SYSIN` in), JES2 SYSOUT queue | CP spool files in the user's reader, printer, punch queues |
| `//SYSOUT=A`, `$P`, an external writer | `cp spool prt ...`, `cp close prt`, the real printer (00E) that an *operator* has to start |
| Input stream with `/*` cards | A deck of card images sent to the reader (00C), with a CP header card |
| `IEBGENER` from a data set to a `SYSOUT` DD | `punch`/`readcard`: a file goes out as cards, and comes in as a reader file |
| Console stack / `TGET` | The **console stack** (`&STACK`, `&READ`) |

A CMS user's `punch`, `print` and `type` write to **virtual devices**: 00D,
00E, 009. `cp spool pun *` sends what 00D punches to the user's *own reader*;
`cp spool prt *` does the same for the printer. A spool file that arrives in
the reader queue can be read back with `readcard`.

*Run: punch to reader and back*

```text
> cp q v d
PUN  00D CL A  NOCONT NOHOLD COPY 01    READY
00D FOR MAINTC   DIST MAINTC
> cp spool pun *
> cp q v d
PUN  00D CL A  NOCONT NOHOLD COPY 01    READY
00D TO  MAINTC   DIST MAINTC
> punch hello assemble a
PUN FILE 1229  TO  MAINTC   COPY 01 NOHOLD
> cp close pun
> cp q rdr all
ORIGINID FILE CLASS RECDS  CPY HOLD DATE  TIME     NAME        TYPE     DIST
MAINTC   1229 A PUN 000018  01 NONE 12/01 15:31:36 HELLO       ASSEMBLE MAINTC
> erase hello assemble a
> readcard * *
:READ HELLO ASSEMBLE A1 MNT191 12/01/26 15:10.
> listfile hello assemble a ( label
HELLO    ASSEMBLE A1  F    80     17      2  12/01/26   15:31  MNT191
```

`punch` adds a `:READ fn ft ...` header card (18 records: header and 17
lines); `readcard * *` takes the file name from the header, which is why `*`
and `*` are given (UG p. 117). `punch ... (noheader` omits the card. `readcard`
with no operand reads the file but reports `NO FILEID SPECIFIED` (RC 24) and
leaves it in the reader queue.

*Run: printer*

```text
> cp spool prt *
> print hello assemble a
PRT FILE 1230  TO  MAINTC   COPY 01 NOHOLD
> cp close prt
> cp q rdr all
MAINTC   1230 A PRT 000018  01 NONE 12/01 15:31:53 HELLO       ASSEMBLE MAINTC
> readcard hello print a
RECORD LENGTH IS '132' BYTES.
> listfile hello print a ( label
HELLO    PRINT    A1  F   132     18      3  12/01/26   15:31  MNT191
> type hello print a 1 5
FILE: HELLO    ASSEMBLE A                    CONVERSATIONAL MONITOR SYSTEM                         PAGE 001
HELLO    TITLE 'HELLO WORLD ON CMS'
HELLO    CSECT
USING HELLO,12
SAVE  (14,12),,*
```

`print` makes 132-byte records with a heading line `FILE: fn ft fm` and a page
number; the file came out `F 132` with 18 records, one more than the 17 of the
source.

With `cp spool prt to system` the file is not sent to the user's own reader but
queued for the real printer (00E), and it only left the queue once the operator
(the `OPERATOR` virtual machine) had run `cp start e`. Before that the printer
was *drained*:

```text
> logon operator operator
> cp q 00e
PRT  00E DRAINED   SYSTEM   CLASS = A      SEP
> cp start e
PRT  00E STARTED   SYSTEM   CLASS = A      SEP
```

The file then arrived on the host as a text file: a separator page (location,
user id, origin, distribution code, spool file name, creation date, spool file
id and record count, with the user id in large block letters), a form feed, the
`FILE:` heading and the listing. `SEP` in the `q` reply says separators are on.
The punch behaved the same way: the operator had to start it for the spool
class of the file (`cp start d class a` in the first run, class P in the run
below), and the emulated punch has to be set to write raw bytes. A punch that
converts to ASCII destroys binary cards. The raw punch file for `HELLO TEXT`
(`punch hello text a (noheader`) was 13 cards: four banner cards, a `USERID`
card, the 7 cards of the deck, and a blank card; the 7 cards are the 560 bytes
compared in section 3.

*Run: a binary file from the guest to the host through the punch.* The punch
00D is a Hercules device with a file behind it, and the image sets that file up
to write ASCII text. For binary cards the device is bound to a new file with
`EBCDIC`, again by `devinit` at the Hercules console. The procedure has five
steps. Each capture gets a fresh file name; the name is relative to the working
directory of the emulator in the container.

1. As `OPERATOR`, start the punch for one spool class: `cp start d class p`.
   After the IPL the punch is drained, with class P as its class.
2. At the Hercules console, bind the punch to the capture file:
   `devinit 00d io/hello.ebc ebcdic`.
3. In the guest, spool the punch to the same class, punch the file, and close
   the spool file: `cp spool pun class p`, `punch hello text a (noheader`,
   `cp close pun`.
4. At the Hercules console, bind the punch to another file:
   `devinit 00d io/null.ebc ebcdic`. This ends the capture; nothing more is
   written to the capture file.
5. Copy the capture file out of the container (`docker cp`).

```text
> devinit 00d io/hello.ebc ebcdic
HHCPN098I Device 0:000D initialized
> cp spool pun class p
> cp q 00d
PUN  00D CL P  NOCONT NOHOLD COPY 01    READY
00D FOR MAINTC   DIST MAINTC
> punch hello text a (noheader
> cp close pun
> devinit 00d io/null.ebc ebcdic
HHCPN098I Device 0:000D initialized
```

The first and the last command were typed at the Hercules console, the others
at the guest's console. The capture file `io/hello.ebc` had 1040 bytes, 13
cards of 80 bytes: four banner cards that carry the user id, the `USERID`
card with the spool class and the file name, the `ESD`, four `TXT`, `RLD` and
`END` cards of the `HELLO` deck, and a blank card. The cards are EBCDIC: the
`ESD` card starts with `X'02C5E2C4'`. Further captures taken in the same way
had the same size. In the first two the file already had all 1040 bytes before
the second `devinit`; whether a longer deck needs that step to be complete on
the host was not measured. The step stays in the procedure because it ends the
capture.

Two ways to get nothing useful were run. With the file spooled to class A while
the punch was started for class P, the guest's `q pun all` kept listing the
file (`HELLO TEXT`, 7 records) and no capture file was written. With the device
bound by `devinit 00d io/asc.txt ascii`, the same file came out as 893 bytes
of text, not as cards.

*Run: a file from the host through the reader.* The reader (00C) is a socket
device. As the image configures it (`SOCKDEV ASCII`) it takes ASCII text,
translates it to EBCDIC, truncates lines to 80 columns and treats the end of
the connection as the end of the file. GCCLIB's `cmsbuild.sh` uses the same
device: a `USERID` card, a `:READ` card, then the file. For this run the host
sent:

```text
$ { printf 'USERID  MAINTC\n'; printf ':READ  HELLO    ASSEMBLE\n'; cat hello.assemble; } \
    | nc <reader-host> <reader-port>
```

```text
> cp q rdr all
ORIGINID FILE CLASS RECDS  CPY HOLD DATE  TIME     NAME        TYPE     DIST
MAINTC   1210 A RDR 000018  01 NONE 12/01 15:10:05
> readcard * *
:READ HELLO ASSEMBLE A.
> listfile hello assemble a ( label
HELLO    ASSEMBLE A1  F    80     17      2  12/01/26   15:10  MNT191
> type hello assemble a 1 3
HELLO    TITLE 'HELLO WORLD ON CMS'
HELLO    CSECT
USING HELLO,12
```

The `USERID` card is consumed by CP: it names the virtual machine to spool the
file to and is not part of the file. The `:READ` card is part of the file as far
as CP is concerned (18 records), and `readcard * *` uses it as the file name.
Reading with a fixed name (`readcard hello assemble a`) stores the `:READ` card
as the first line of the file, as the manual says it will (UG p. 117); that is
why `* *` is used. The reader device of this image is bound to the container's
loopback interface only, so the host side of the pipe has to run inside the
container.

*Run: a binary TEXT deck through an EBCDIC reader.* The default reader cannot
carry a binary deck. The option list of the device can be changed while the
guest runs: `devinit` is a command of the Hercules console, not of CP, and
here it binds the same device 000C again, with `EBCDIC` instead of `ASCII`. It
is not a second reader and `hercules.conf` is not changed. The reader had been
started before, as `OPERATOR` (`start c`; section 10 writes `start 00C`). The
deck was made on the host: `hello.o`, from a C `hello` through `cc370 -mcms`
and `as370`, 640 bytes, 8 cards. In front of it went one `USERID` card for
`MAINTC`, written in EBCDIC and padded with blanks to 80 bytes, because
nothing is translated any more. There is no `:READ` card. The host side of the
pipe ran inside the container, as above, and sent the cards in one connection:

```text
> devinit 00c localhost:3505 sockdev ebcdic eof
...
HHCSD007I Device 000C unbound from socket localhost:3505
HHCSD004I Device 000C bound to socket localhost:3505
HHCPN098I Device 0:000C initialized
...
> logon maintc maintc
FILES: 001 RDR,  NO PRT,  NO PUN
LOGON AT 15:15:35 GMT TUESDAY 12/01/26
$ netcat -q 0 localhost 3505 < deck.bin
HHCSD018I Client localhost (127.0.0.1) connected to device 000C (localhost:3505)
HHCRD012I 127.0.0.1 (localhost) disconnected from device 000C (localhost:3505)
> q rdr all
RDR FILE 1210 HAS BEEN READ
ORIGINID FILE CLASS RECDS  CPY HOLD DATE  TIME     NAME        TYPE     DIST
MAINTC   1202 T CON 000021  01 NONE 09/20 23:23:35                      MAINTC
MAINTC   1210 A RDR 000008  01 NONE 12/01 15:15:40
> readcard hello text a
> listfile hello text a (date
Filename Filetype Fm  Format    Recs Blocks     Date    Time
HELLO    TEXT     A1  F    80      8      1  12/01/26   15:15
> global txtlib gcclib
> load hello (clear
> genmod hello
> hello
Hello, world
Ready; T=0.01/0.01 15:15:45
```

The first command was typed at the Hercules console, the others at the guest's
console. The `$` line is the host side. The `HHCSD018I` and `HHCRD012I` lines
stand in the same place in the log of the first run, after the `Ready;` of the
command before, without a marker for the send. The spool file has 8 records: CP
consumes the `USERID` card, as in the run above, and the 8 cards of the deck
remain. `readcard hello text a`
with a fixed name stored them as `HELLO TEXT A1`, `F 80`, 8 records. The
`Ready;` line is kept for the last command: it has no number in brackets, so
the return code was 0. The other commands ended the same way. `LOAD` resolved
the deck's external references (`@@CRT0`, `@DSTAKIN`, `@DSTAKOT`, `PUTS`) from
the `GCCLIB` TXTLIB, where all four are entries. The repeat by a second person
ran another deck of this kind without the `GLOBAL`; `LOAD` then listed
`@DSTAKIN`, `@DSTAKOT` and `@@CRT0` among the undefined names and ended with
`Ready(00004);`.

That `READCARD` gave the cards back unchanged was not compared card by card.
The evidence is that `LOAD` took ESD, TXT, RLD and END cards and that the
`MODULE` made from them printed its text. A second person repeated the run from
the recipe with the same output, and with a 30-card deck that opens a CMS file,
writes three lines to it and reads them back. This also answers the question
whether CMS `LOAD` accepts a deck that `as370` made: it does, for these two
decks.

The console log of the run (from the logon of `OPERATOR` to the `TXTLIB MAP` of
`GCCLIB`, including the `FILEIO` run) is kept with the records of the spike, not
in this repository.

*Run: the console stack.* The stack is a queue of lines CMS takes as terminal
input before it asks the terminal (EXEC `&STACK`, `&READ`).
[`stkread.exec`](measurements/tools/cms/stkread.exec) stacks two lines, reads
both back in an EXEC, and prints them:

```text
> stkread
GOT BETA THEN ALPHA
```

`&STACK FIFO ALPHA` and `&STACK LIFO BETA` were issued in that order; `&READ`
returned `BETA` first, so `LIFO` puts a line at the front of the queue.
[`stkdemo.exec`](measurements/tools/cms/stkdemo.exec) leaves two lines on the
stack and ends. CMS then took them as commands, as if typed:

```text
> stkdemo
STACK FILLED
Invalid mode 'ON'.
Ready(00024);
Invalid mode 'TW'.
Ready(00024);
```

The two stacked lines were `TYPE STACKED LINE ONE` and `TYPE STACKED LINE TWO`;
the `TYPE` command read `STACKED LINE` as file name and type and the first two
characters of `ONE` / `TWO` as the filemode, which is invalid. The lines ran
only after the EXEC had ended.

*Console as spool.* This system's `PROFILE EXEC` runs `CP SPOOL CONSOLE *
START`, so the terminal session is written to a spool file for the user's own
reader. `cp q rdr all` therefore lists `T CON` files (here `1202`, 21 records,
dated 09/20, and `1207`, 288729 records, dated at the start of the working
session). What the larger one holds was not examined. The nearest MVS
counterpart is a SYSLOG or job-log SYSOUT.

*Manual:* CPR `SPOOL` p. 141, `CLOSE` p. 53, `QUERY` p. 109; CMR `PUNCH`
p. 144, `PRINT` p. 139, `READCARD` p. 155; UG Section 7 (pp. 113-123),
Section 6 (EXEC, `&STACK` p. 107) and Section 14 (stack, pp. 289-294). For
`devinit` and the `sockdev`, `ascii`, `ebcdic`, `trunc` and `eof` options of the
card reader: the Hercules documentation (not in the table of section 0).

## 9. Sockets under CP

This section answers one question: can a program in a CMS virtual machine
use the TCP/IP instruction X'75' (`TCPIP`) that libc370 uses for its
sockets, when CMS runs as a guest under CP?

Everything here was measured in throwaway containers on one day. Each
measurement is named M1 to M6 and names the log it comes from (`log-m1` to
`log-m6`, kept with the records of the spike, not in this repository). M2,
M3 and M4 were afterwards repeated by a second person from the recipe. M2
and M3 gave the same host interrupt and the same guest `PROG 0001`, and M4
gave the same console output. M1, M5 and M6 were not repeated.

### The answer

X'75' runs from a CMS virtual machine under CP. It runs only on SDL
Hyperion, and only when both facilities `HERC_TCPIP_EXTENSION` and
`HERC_TCPIP_PROB_STATE` are enabled **before the IPL**. CP does not
intercept the instruction: in M4 the host's program-interrupt trace shows
no interrupt at X'75', and the repeat by a second person, with the trace
on around the start, shows none either. Spinhawk, the emulator in the
VM/370 CE container image (it reports Hercules version 3.13+H0782), does
not have the opcode.

In M4 a probe program on CMS opened a socket, connected to the HTTP server
of the emulator itself (127.0.0.1, port 8038 in the container), sent
`GET / HTTP/1.0` and read the answer: INIT returned R15=0, SOCKET returned
socket 1, CONNECT returned 0, SEND returned 18, RECV returned 256 bytes
starting with `HTTP/1.0 200 OK`, CLOSE returned 0. The probe printed
`RESULT: HTTP OK`.

The reason, as far as it was measured: a CMS virtual machine runs in real
problem state under CP. With the facilities enabled the host executes the
instruction directly. CP sees nothing. (That CP does not look at the
instruction is the reading of the measurements. CP source was not
available.)

### What was measured

| Measurement | Environment | Facilities | Result (from the log) |
|---|---|---|---|
| M1 (`log-m1`) | Spinhawk, image `rosspatterson/vm370:1.6.12`, unchanged | there is no `facility` command | Host: Operation exception, code 0001. CMS: `DMSITP141T OPERATION EXCEPTION`, `PROG 0001` |
| M2 (`log-m2`) | Hyperion 4.10.0.11783-SDL-DEV-ga7423980 | none | Host program interrupt 0001. CMS: `DMSITP141T`, `PROG 0001` |
| M3 (`log-m3`) | same Hyperion | `HERC_TCPIP_EXTENSION` only | Host program interrupt **0002** (privileged-operation exception). CP reflects it to CMS as **0001** (`DMSITP141T`) |
| M4 (`log-m4`) | same Hyperion | both | Works, see above |
| M5 (`log-m5`) | same Hyperion | both | RECV of 400 bytes across a page boundary is correct, see finding 4 |
| M6 (`log-m6`) | same Hyperion | both | Socket numbers are global to the emulator and survive LOGOFF, see finding 3 |

The Hyperion banner of M2 to M6 reads
`Hercules version 4.10.0.11783-SDL-DEV-ga7423980`. After the start,
`facility query` reports both facilities as `Disabled for S/370`.

The facility messages in M3 and M4 show the switch (M4):

```text
HHC01603I facility enable HERC_TCPIP_EXTENSION
HHC00898W Facility( HERC_TCPIP_EXTENSION ) *Enabled for S/370
HHC01603I facility enable HERC_TCPIP_PROB_STATE
HHC00898W Facility( HERC_TCPIP_PROB_STATE ) *Enabled for S/370
```

What CMS prints when the instruction fails (M2; the console line and,
after `#CP TRACE PROG` has stopped the machine and `BEGIN` continues it, the
CMS message):

```text
*** 0203AE PROG  0001 ==> 005000
DMSITP141T OPERATION EXCEPTION OCCURRED AT 0203AE IN ROUTINE USER PGM.
```

The host shows `PSW=07ED2000000203AA INST=75005000 TCPIP 0,0(0,5)`. The
program-old PSW points behind the 4-byte instruction: 0203AE minus 4 is
0203AA, the address of the X'75'. In M2 and M3 CP's own display after the
stop is the same: `PSW = 00040000 00005000`, location 28 `FFE40001`,
location 2C `A00203AE`.

M3 deserves a second look. The expectation was that the privileged
instruction gives CMS a privileged-operation exception (0C2). Measured: the
host raises 0002, the CMS machine sees 0001. The step between the two is
CP's. It is derived from the measurement, not seen.

The M4 console, in full:

```text
Execution begins...
X75PROBE START
CALLING INIT
INIT     R15=00000000 R4=00000000 R0=00000001 R1=00000000 R14=00000000
CALLING SOCKET
SOCKET   R15=00000000 R4=00000001 R0=00000001 R1=00000000 R14=00000000
CALLING CONNECT
CONNECT  R15=00000000 R4=FFFFFFFE R0=00000001 R1=00000000 R14=00000000
CALLING CONNECT
CONNECT  R15=00000000 R4=00000000 R0=00000001 R1=00000000 R14=00000000
CALLING SEND
SEND     R15=00000000 R4=00000012 R0=00000001 R1=00000000 R14=00000000
CALLING RECV
RECV     R15=00000000 R4=00000100 R0=00000001 R1=00000000 R14=00000000
RECV DATA:  485454502F312E3020323030204F4B0A
CALLING CLOSE
CLOSE    R15=00000000 R4=00000000 R0=00000001 R1=00000000 R14=00000000
RESULT: HTTP OK
Ready(31072); T=1.06/1.08 14:26:02
```

`R4=FFFFFFFE` is -2: "not yet, call again". The probe waits and repeats.
RECV returns 256 bytes because the probe asks for 256 and libc370 caps a
send or receive at 256 bytes per call (libc370 #154 and #160).
`Ready(31072);` is an artefact of the probe: the `LM 14,12` at its end
reloads R15 from the save area.

### The probe

The probe is an assembler program written for this measurement. Its full
source is not part of this repository. It repeats
the register protocol of `libc370/src/net/dyn75/@@75.c`: a parameter list
in R0 to R9 as in `x75.h`, and a two-step call. R3=0 sends the request,
R3=1 fetches the result, and R4=-2 means wait and repeat.

```
X75CALL  DS 0H
         LM 0,9,PL75
         LA 3,0
         SLR 0,0
         DC X'75005000'       ; R3=0: send the request
         LTR 15,15
         BNZ X75ERR
         LA 3,1
         SLR 0,0
         DC X'75006000'       ; R3=1: fetch the result
X75ERR   DS 0H
         STM 0,15,PL75
         BR 10
```

The sequence of calls is INIT (function 1), SOCKET (5), CONNECT (7), SEND
(10), RECV (11), CLOSE (12). The probe is assembled on CMS with `ASSEMBLE`
after `GLOBAL MACLIB CMSLIB OSMACRO`; without the macro library `WRTERM` is
undefined. Two variants exist. `x75pf` is M5: RECV of 400 bytes into
X'7FFF00', the second page left untouched. `x75leak` is M6: the same as the
probe, without CLOSE.

### The recipe in short

Only what decides the result. The full script belongs to the Hyperion
variant of the VM/370 container script (`vm370-target`), not here.

- The emulator is Hyperion, not Spinhawk. In the measurements it came from
  the `ghcr.io/mvslovers/mvsce:latest` image (4.10.0.11783-SDL-DEV-ga7423980),
  started as `hercules -f hercules.conf -r x75.rc -d` with the DASD files
  copied out of `rosspatterson/vm370:1.6.12`.
- The `-r` file runs before the IPL and holds the two lines:

  ```text
  facility enable HERC_TCPIP_EXTENSION
  facility enable HERC_TCPIP_PROB_STATE
  ```

  They must have run before `ipl`. `HERC_TCPIP_PROB_STATE` needs
  `HERC_TCPIP_EXTENSION` (message `HHC00890E` otherwise). Enabling after the
  IPL was not measured.
- Hyperion does not know the `HTTPPORT` statement of the image's
  `hercules.conf`. The measurements replaced it with `HTTP ROOT <path>`,
  `HTTP PORT 8038` and `HTTP START`.
- In the Spinhawk image the Hercules output goes to /dev/null. What is
  visible is the syslog ring buffer of the web console, about 64 KB, which
  overflows. M1 saved the syslog right after the run. The measurements
  trace program interrupts (`pgmtrace +1`, `+2`) only for the seconds
  around `START`, because `+2` floods the log: CMS produces many
  privileged-operation exceptions that CP simulates. On Spinhawk the first
  attempt overwrote the buffer, and M1 was run again in full.

### Why the instruction does not get through (M2, M3)

Hercules 4.10.0.11783-SDL-DEV-ga7423980. **The line numbers come from copies
of the source made at the time of the measurements. The copies are not tied
to the commit, and a comparison with the upstream repository at that commit
has not been made. The restart part of `x75.c` in the copy is the version
before the upstream fix (Hyperion issues #884 and #885); the binary
contains the fix.**

- `opcode.c:3772`: the table entry for opcode 75, `TCPIP`, is registered
  for S/370, ESA/390 and z/Architecture.
- `facility.c:828-829` and `1268-1269`: the two facilities
  `HERC_TCPIP_EXTENSION` and `HERC_TCPIP_PROB_STATE`. Both are `Disabled for
  S/370` after the start (M2 to M4).
- `facility.c:4487-4491`, `BEG_DIS_FAC_INS_FUNC( herctcp )` with
  `DIS_FAC_INS( 75, ... )`, and the macro at `facility.c:3087-3120`: while
  `HERC_TCPIP_EXTENSION` is off, opcode 75 is replaced by an immediate
  program check. That is the **operation exception 0001** of M1 and M2.
  Under CP it reaches the guest as `PROG 0001`.
- `facility.c:2929-2955`, `modtcp`: `HERC_TCPIP_PROB_STATE` requires
  `HERC_TCPIP_EXTENSION` (`HHC00890E` otherwise).
- `x75.c:73`, `DEF_INST( tcpip )`, and `x75.c:90`:
  `if (!FACILITY_ENABLED( HERC_TCPIP_PROB_STATE, regs )) PRIV_CHECK(regs);`.
  With only `HERC_TCPIP_EXTENSION` the instruction ends here in the
  **privileged-operation exception 0002** of M3. With both facilities it
  runs in problem state.
- `x75.c:92-`: the restart rule, a request is sent only when R0 is 0.
  `x75.c:108-126`: the copy in segments with `vfetchc` and `vstorec`
  (`x75.c:111`, `x75.c:114`), R1 is decremented per segment, `lar_tcpip` at
  `x75.c:124`.
- `tcpip.c:73-86`, `tcpip_init`: runs once per Hercules process. It takes a
  lock, sets `CerrGen = 0` and resets `Cerr[]`, `Ccom_han[]` and
  `Ccom_opn[]`. `tcpip.c:257-260`: INITAPI is a pure no-op and resets
  nothing. `tcpip.c:269` and `274`: GETERRORS and GETERROR return `Cerr[s]`
  and `CerrGen`, both global. `tcpip.c:306-337`: SOCKET takes the first free
  entry of `Ccom_opn[]`, across the whole process. `tcpip.c:1006-1032`: for
  R3=1 the result comes from the slot `map32[R14]`, or the slot is freed.
  All of this state belongs to the process. In the file as read there is no
  path that closes a socket when a VM user logs off (M6 measures exactly
  that).

### Findings for an HTTPD on VM

What libc370 sees under CP that it does not see under MVS.

1. **Both facilities before the IPL.** Spinhawk does not have the
   instruction (M1) and has no `facility` command. A VM system with the
   libc370 socket path needs Hyperion with the two `facility enable` lines
   before `ipl`.
2. **How it fails when they are missing.** CMS gets a program interrupt
   (`PROG 0001`, message `DMSITP141T`), not an error code in R15. A server
   on VM dies at its first `socket()` call instead of receiving a return
   code. A friendly check would need a pre-test. Suggestion, not tested: a
   single INITAPI call under `STXIT PC`.
3. **One socket namespace for everybody.** The socket table is global per
   Hercules process (M6). INITAPI does nothing, `Cerr[]` and `CerrGen` are
   shared, and nothing is cleaned up at LOGOFF. A server task under MVS has
   the same shape. On VM there are several CMS users, and they see each
   other's socket numbers and error state. A leak by one user survives
   LOGOFF until the emulator ends. This is a finding, not a defect to fix.
   M6: `x75leak` opens a socket (number 1) and does not close it. After
   LOGOFF and a new LOGON the unchanged probe gets socket **2** (in `log-m6`,
   twice). Two CMS users logged on at the same time were not measured.
4. **The restart path.** Under CP the host copies through CP's shadow page
   tables. M5 let RECV deliver 400 bytes to X'7FFF00' with the second page
   (X'800000') untouched. The host shows a page-translation exception 0011
   at `INST=75006000` on `V:00800000` with `GR00=00000001 GR01=00000090`,
   so 0x90 bytes were still to copy: the instruction was interrupted after
   the first segment and restarted. The data at +256
   (`ED EE EF F0 ... FA 00 01`) and at +384 (`72 73 74 ...`) are correct,
   and R4 is 0x190 (400). This holds for this build only. With libc370's
   cap of 256 bytes per call the restart does not matter in practice.
5. **Polling.** R4=-2 means "wait, try again". The probe waits in a busy
   loop on STCK. `STIMER` or `WAIT` on CMS was not tested. A real HTTPD has
   to settle this so that it does not burn the guest's CPU and CP's
   scheduler.
6. **Blocking host calls.** If `connect()` or `recv()` block on the host,
   the emulated CPU stops, and with it every virtual machine. Nothing
   blocked in the probe (R4=-2 is the non-blocking answer). **Not
   measured.**
7. **Card reader.** Files reach CMS with `READCARD`, not `RECEIVE`. See
   sections 8 and 10.

### Open points

- One of about eight M3 runs ended with `DMSFRE161T` and `ABEND 0F8`
  instead of `DMSITP141T`. The log of that run was lost. The abort did
  not recur in the repeats (m3b, m3c, m3x, m3y, m3z and the clean M3 all
  show `DMSITP141T`). It is not counted as a measurement. The logs of m3b to
  m3z are not part of the records, only their extracts.
- The CP mechanism that turns the host's 0002 into the guest's 0001 (M3) is
  derived, not seen.
- Two CMS users at the same time: not measured.
- `STIMER` or `WAIT` on CMS instead of the STCK busy loop: not tested.
- Whether a blocking host call stops all virtual machines: not measured.
- That Spinhawk lacks opcode 75 is measured (M1). Why, namely a hypothesis
  about its opcode table, was not checked against Spinhawk source.
- The Hyperion line numbers above come from copies of the source (see the
  note at "Why the instruction does not get through").

## 10. Build and test from the host

The goal: a project builds its TEXT decks or modules on the host with
cc370 and as370 (later ld370), brings them to a VM/370 CE guest, runs a
command there, and decides from the console output whether it worked. This
section describes how a future mbt plugin would do it, and what mbt's
plugin interface allows today.

This is a design from reading sources. Nothing of it has been built. The
state of mbt is main at commit 2f2267a (`docs/books/guide/ug-extend.typ`,
`internal/ext/ctx.go`, `ext.go`, `tasks.go`, `internal/plugins/plugins.go`,
`internal/console/console.go`). The constraint is that mbt is not changed:
the plugin stays inside the plugin interface (`plugin.toml` with `api = 1`,
`init.lua`, `ctx`). What does not work without a change in mbt is listed as
a finding, not as a proposal.

It is the counterpart of what `mbt test --mvs` does over mvsMF (submit a
job, fetch the output, read the return code). VM/370 has no mvsMF, and the
console is the only way back.

### The path

1. **Cards in.** The container's card reader, device 000C, listens on TCP
   port 3505 (`SOCKDEV`). The file goes in as 80-column cards. On CMS it
   lands in the reader queue of the user the first card names.
2. **A command on the console.** A line goes to the guest console (device
   0009, a 3215) through the Hercules web console, for example `/HELLO`.
3. **Wait for a pattern.** Read the console output after the command until
   a pattern appears (`^Ready;`, `^Ready\(\d+\);`, a message `DMS...`) or a
   time limit runs out.
4. **The return code** comes from the last line: `Ready;` is RC 0,
   `Ready(nnnnn);` is RC nnnnn. A program abend (`DMSITP14nT ... exception
   ...`, `DMSABN...`) is an error without RC. After that the patterns of
   the test are checked.

Details. The reader, `READCARD`, the ready line and the CMS message were
seen in the socket measurements of section 9, which delivered
the probe source this way and ran commands on the console. The console
forms and the marker method are from reading the sources of mbt and
`herccontrol`.

- **Reader.** In the Ross Patterson container the reader is
  `000C 3505 localhost:3505 SOCKDEV ASCII TRUNC EOF` (`hercules.conf`). It
  has to be started on the guest: as OPERATOR, `start 00C` after the IPL.
  Otherwise it stays `DRAINED`. The stream of the socket measurements was
  a card `USERID MAINTC` followed by the cards of the file, 80 columns each,
  read with `READCARD <fn> <ft>`. Section 8 sent a `:READ <fn> <ft>` card
  after `USERID` (as the GCCLIB script `cmsbuild.sh` does) and read with
  `readcard * *`. Read with a fixed name, the `:READ` card becomes the first
  line of the file (section 8).
- **Binary decks.** With `ASCII` the reader translates every byte, which
  destroys a TEXT deck (X'02' in column 1, binary address and data fields).
  Measured: `devinit 00c localhost:3505 sockdev ebcdic eof` at the Hercules
  console, on the running device, is enough. `READCARD` then reads the raw
  80-byte cards (the `MODULE` made from them ran, section 8). A second reader, a
  change to `hercules.conf` and the `yata` detour of GCCLIB's `cmsbuild.sh` (an
  ASCII archive unpacked on CMS with `yata -x -f READER`) were not needed. For
  the helper this means that it needs the Hercules console (HTTP) for the
  `devinit`, not only the reader port. In the measured run the `USERID` card was
  written in EBCDIC and there was no `:READ` card.
- **On CMS: `READCARD <fn> <ft>`**, for example `READCARD X75PROBE
  ASSEMBLE`. It is not `RECEIVE`: `RECEIVE` expects spool files in SENDFILE
  format.
- **Console.** A command for the guest begins with `/`. A command for
  Hercules does not. The Hyperion web console answers on
  `/cgi-bin/api/v1/syslog?command=...&msgcount=N` (JSON, used by mbt today)
  and on `/cgi-bin/tasks/syslog` (HTML, used by PyHercControl's
  `herccontrol`). Spinhawk has the second only, **no `api/v1`**.
- **Markers.** To read only what a command printed, put a comment such as
  `* MaRkEr_<time>#<n>` into the syslog before the command (the method of
  `herccontrol`) and evaluate only the lines after it. Poll every 200 ms.
  The time limit starts again whenever new lines arrive.
- **The ready line.** Seen: `Ready; T=0.12/0.26 14:39:00` for RC 0 (`log-m6`)
  and `Ready(31072); T=1.06/1.08 14:26:02` for a nonzero RC (`log-m4`). CMS
  writes `Ready;` for RC 0 and `Ready(nnnnn);` otherwise, five digits in
  the one example, and the `T=` times follow after the semicolon. The
  design ignores them.
- **A program interrupt on CMS** appears as `DMSITP141T OPERATION EXCEPTION
  OCCURRED AT 0203AE IN ROUTINE USER PGM.` (the `141` is the operation
  exception, `DMSITP14nT` is the family of messages). The design classes
  this as abend. In `log-m1` to `log-m3` the line after `DMSITP141T` is
  `CMS`, not a `Ready` line, also after an empty input. This was seen only
  with the machine stopped by `TRACE PROG` and continued with `BEGIN`.
  Waiting for `^Ready` alone would therefore last until the time limit, so
  the class `abend` has to be recognised from `DMSITP14nT`.

### What a plugin can do today

Taken from `ctx.go` and `ext.go` (mbt main 2f2267a), held against what the
path needs.

| Need | `ctx` today | Consequence |
|---|---|---|
| TCP to port 3505 (cards) | Not available. Lua has no `os`, no `io`, no network. | A program has to do it, through `ctx.exec`. |
| HTTP to the Hercules console | `ctx.console(cmd)` knows the Hercules channel (`console.go`, `Hercules.Send`), but only in the channel list of a target, and `ctx.console` wants an MVS target (`ctx.go:116`, "no MVS target in this command"; `ctx.target` likewise, `ctx.go:98`). | Not usable without a `[target.X.mvsmf]`. Also through `ctx.exec`. |
| Wait for a pattern with a time limit | `Hercules.Send` reads the syslog until the answer has "settled". There is no pattern and no RC. | Own logic. |
| Read the output of a program | `ctx.exec` returns `(out, rc)`, **but only in hooks**. Under `mbt run` the stream mode is on (`ext.go:572`, `:585`), stdout and stderr go to the terminal, and `out` is empty (`ctx.go:319-320`, `:342`). Only the exit code arrives. | Data goes from the program to Lua through a file in the project (`ctx.fs.read`), not through stdout. |
| Give input to a program | `ctx.exec` has no stdin field and no shell. In stream mode stdin is the terminal (`ctx.go:320`). | Data goes to the program through a file in the project (`ctx.fs.write`), not through stdin or `<`. |
| Read and write project files | `ctx.fs.read`, `write`, `exists`, `mkdir`, `remove`, `list`, inside the project only (`ctx.go:128-200`). | Enough for card files and result files. `ctx.fs.write` creates no directories (`ctx.go:152`). |
| Start programs | `ctx.exec{argv}`, only the base names listed in `plugin.toml` under `exec` (`ctx.go:270-279`), with `check=false` and `env={}`. | The lever for the network. |
| Get a tool | `ctx.tool(name)` from the project's `[tools]` (release asset, checksum). | How a helper program reaches the host. |
| Log | `ctx.log`, `ctx.warn`, `ctx.dry_run`. | Enough. |

The result: the plugin is a thin Lua shell around **one** helper program
that does the two network paths (TCP 3505, HTTP 8038). `ctx.exec` runs in
the project directory (`ctx.go:316`), and `ctx` knows no path to the
installed plugin. A plugin cannot bring scripts of its own. The helper
therefore comes through `[tools]`, or, in a prototype, lies as a script in
the project.

Lua and helper exchange data through files under a work directory, by
default `build/cms/`. Lua writes the card files. The helper writes console
lines and the RC. The decision (wanted RC, patterns) is made in Lua, so
that it stays readable in the project. The console lines also appear on
the terminal under `mbt run`, because the helper writes them to stdout too.

Under `--dry-run`, `ctx.exec` does not run and returns `("", 0)`
(`ctx.go:309-310`), and `ctx.fs.write` writes nothing (`ctx.go:148-151`).
The Lua must therefore not read a result file in a dry run. It logs what it
would do.

### The helper

A small Go program, one per platform as a release asset, with four
operations. Inputs and results go through files, and the exit code names
only the class of the result.

| Operation | What it does |
|---|---|
| punch | Opens TCP to the reader and sends a card file (80 bytes per card) for a user, under a file name and file type. |
| console | Sends one line to the console. No waiting. |
| expect | Sends an optional command, then reads the console until a regular expression matches, within a time limit. Writes the result file. |
| ready | Like expect with the pattern `^Ready`. It sends a CMS command and puts the `/` in front itself. Writes the result file. |

A prototype can do with two Python scripts. The Go program is the later
form. In the sketch the helper's working name is `vmctl`.

**Result file.** The first line is a head, `CLASS=ok|timeout|abend
RC=nnnnn`. Then every console line between the marker and `Ready`,
unchanged, one per line. Hercules messages (`HHC...`) get a `#` in front.
The same lines go to stdout.

| Console | Head |
|---|---|
| `Ready;` | `CLASS=ok RC=0` |
| `Ready(nnnnn);` | `CLASS=ok RC=nnnnn` |
| `DMSITP14nT` or `DMSABN...` | `CLASS=abend`, no RC |
| time limit | `CLASS=timeout` |

**Exit code, class only.** 0 means `Ready` was seen, whatever the CMS RC.
2 is the time limit. 3 is an abend in the guest. 1 is an error of the
program itself (network, file, arguments). The CMS RC is not in the exit
code: a process exit is 8 bits, `Ready(nnnnn);` has up to five digits, and
RC 2 or 3 could not be told from a time limit or an abend. Lua calls the
helper with `check = false`, reads the exit code for the class, and the
head of the file for the RC.

Why not `herccontrol` and `netcat`: `plugin.toml` names base names under
`exec`. `herccontrol` needs Python 3 on the host. `netcat` exists in two
incompatible variants (`-q 0` only in netcat-traditional). Both expect
data on stdin, and `ctx.exec` has none.

### Files under `build/cms/`

All work files lie under the work directory, `build/cms/` by default:

| File | Content |
|---|---|
| `<NAME>.cards` | The card file for a deck: the `USERID` card and the data, as in the socket measurements (see the open points for the `:READ` card). Text lines are padded with blanks to 80 columns. A line over 80 characters is an error. |
| `deploy-<NAME>.out` | Result file of the `READCARD` on the guest. |
| `<test>-setup-<N>.out` | Result file of each `setup` command. The RC is logged, not checked. |
| `<test>.out` | Result file of the test command. |

`build/` is not checked in, and `mbt clean` removes `build/` and `dist/`
(`cmd/mbt/main.go:1150-1160`), so the work files go with it. The `.out`
files stay after a run. They are the evidence. The Lua creates `build/cms/`
once before the first write (`ctx.fs.mkdir`, idempotent), because
`ctx.fs.write` does not and `build/` is missing after `mbt clean`.

### A test run

The sketch shows a project's `mbt/init.lua`: the guest's addresses (web
console URL, reader address, CMS user, work directory), the decks to bring
over, and tests, each with a command, patterns the output must match, and
the wanted RC. The commands, patterns and RC live in the project, not in
the plugin. The plugin knows the protocol only.

`mbt run cms-test -- hello` then does this, all paths under `build/cms/`:

1. **Bring the decks over.** For each deck: read it (`ctx.fs.read`), build
   the card file, write it (`ctx.fs.write`), punch it to the reader, then
   run `READCARD <fn> <ft>` on the guest through `ready`. A deck replaces
   one of the same name on the A disk. An `ERASE` in `setup` is the
   project's choice.
2. **`setup`.** Each line through `ready`. The RC is logged, not checked.
3. **`command`.** `ready` with `check = false` and a time limit. Exit 2 is
   an error "time limit", exit 3 an error "abend", both with the lines of
   the file. Exit 1 is an error from the helper, with the exit code and the
   call but no file. Otherwise Lua reads the file: head gives the RC, the
   rest is the program's output.
4. **`expect`.** Every pattern (Lua `string.find`, Lua pattern syntax) must
   match at least one output line. If one does not, the error carries the
   whole output.
5. **`rc`.** Wanted against actual from the head. A difference is an error
   with the output.
6. **`after`.** Like `setup`, log only.
7. **Result.** One line per test, for example `hello: RC 0, 1 line, ok`,
   and at the end the number of tests and of failures. The command ends
   with `error(...)` when a test failed, so `mbt run` exits nonzero.

The registration. The plugin registers the deploy step as an `mbt.task`
and the test and command steps as `mbt.command`. A command cannot put a
task in front of itself: `before` is allowed only for `build, test,
package, dist, deploy, release` (`ext.go:47`, check at `tasks.go:68-73`).
So the test command calls the deploy function itself before the first test.
Under `mbt run` there is no up-to-date check (`tasks.go:108`, only when not
streaming), so every `mbt run` brings the decks over again. That is wanted:
the guest is a throwaway container.

Hooks. `ctx.kind` is `host`, `mvs` or `tso`. There is no `vm`. The plugin
therefore does not hook into `mbt test` and stays with `mbt run`. It
offers an optional `after_build` deploy, default off: bringing decks over
is a network action and belongs to `mbt run`.

### Limits that stay in the plugin

- **No password in Lua.** The console of the throwaway container has no
  authentication. The CMS logon is done by the container script. For a guest
  with a console password the user's `~/.mbt/init.lua` would set the
  credentials, never the project's Lua, as with mvsMF.
- **One user per run.** The reader queue and the console belong to one CMS
  user. Parallel tests need parallel guests (containers), not parallel
  users on one guest.
- **No files back.** Results come over the console. A way back through the
  punch (000D, a file in the container) or VMARC is not part of the sketch.
  For byte comparisons the file is read in the container (`docker cp`),
  which is the container script's business.
- **The container's life** belongs to the container script
  (`vm370-target`), as `mvsce-target` does not belong to mbt. So does
  `hercules.conf`.
- **Console scraping is fragile.** Lines can wrap (the 3215 writes 130
  characters, a figure of the sketch, not measured), and Hercules messages
  (`HHC...`) mix with guest lines. The helper does not filter `HHC` lines
  away but marks them with `#`. Test patterns must be chosen to hit program
  output.

### What does not work without a change in mbt

Findings, not a recommendation.

1. **A target `vm` in `targets.toml`.** `target.go:364` requires
   `[target.X.mvsmf]` ("mbt works through mvsMF"). The guest therefore
   cannot be `--target`, `ctx.target()` and `ctx.console` do not reach it
   (`ctx.go:98`, `:116`), and `mbt target ping` does not know it. The plugin
   carries the addresses itself.
2. **`mbt test --mvs` for CMS.** `mbt test` knows `host`, `mvs` and `tso`.
   A run whose way back is the console would need a fourth kind or a
   console runner behind `mvs`. Until then: `mbt run cms-test`.
3. **The output of `ctx.exec` under `mbt run`.** In stream mode nothing
   comes back (`ctx.go:319-320`). A plugin that wants to evaluate program
   output goes through files. No obstacle, a detour.
4. **`ci-info` and a toolchain pin for the target** are not needed as long
   as the build runs on the host and only the helper comes through
   `[tools]`.

### Open points

- **Spinhawk has no `api/v1`** (see the console above). A helper must
  speak both web-console forms and tell them apart by the answer.
- **Line length of the 3215 and wrapping in the syslog:** to measure with a
  200-character output.
- **Time per `ready`:** not measured. Ross Patterson's runs wait 120 to 240
  seconds per step (GCC on the guest). For decks that the guest only loads
  and runs, seconds are expected.
- **The `:READ` card.** Three forms have been seen: `USERID` and text data,
  read with `READCARD <fn> <ft>` (section 9); `USERID`, `:READ` and text data,
  read with `readcard * *` (section 8); and `USERID` and binary cards through
  the `EBCDIC` reader, read with `READCARD <fn> <ft> A` (section 8). Section 8
  also saw that a read with a fixed name keeps the `:READ` card as the first
  line of the file. The card file above therefore has no `:READ` card, and the
  deck is read with a fixed name.

## What this means for cc370

Observations from sections 1 to 8 only. No design decisions.

1. **The CMS `TEXT` file is the OS/360 object deck the toolchain already
   writes.** Cards 1 to 6 (ESD, four TXT, RLD) of an `as370` deck and a CMS
   `ASSEMBLE` deck for the same program were byte-identical. Only the translator
   identification on the END card differs. A deck made on the host
   (`cc370 -mcms`, `as370`) was loaded: `LOAD` accepted it and the `MODULE` ran
   (section 8).
2. **A CMS program is entered with the OS-style register conventions.** The
   manual gives R1 = PLIST, R13 = save area, R14 = return address, R12 = entry
   point (UG p. 239); the register dumps of the `SVC 202` probe (section 7)
   show R0 and R1 set on entry; R12 and R15 on entry were not recorded. The
   return code leaves in R15. `SAVE`/`RETURN` are `OSMACRO` macros; CMS
   library calls (`WRTERM`, `DMSFREE`, `FS*`) are `CMSLIB`/`DMSGPI` macros that
   expand to `SVC 202` (or another SVC) with an inline parameter list and an
   error address.
3. **There is no load module and no linkage editor on CMS for this path.** A
   `MODULE` is a storage image at the fixed address it was loaded at (X'20000'
   by default, `origin` changes it) made by `GENMOD`; the `LOAD` map is the
   module map. The MVS load module that `ld370` writes is a different format,
   and the `MODULE` record layout was not analysed.
4. **A TXTLIB is the CMS equivalent of an automatic-call library**, and `LOAD`
   resolves from it in `GLOBAL TXTLIB` order, and from `TEXT` files on the
   accessed disks. The libraries GCCLIB uses (`GCCLIB`, `GCCRES` and `PDPCLIB`
   TXTLIBs) are already on the image.
5. **The macros come from CMS's own MACLIBs.** All CMS macros the work needed
   are in `CMSLIB` and `DMSGPI`; `EPLIST` only in `DMSGPI` and `CMSHRC`; the OS
   macros are in `OSMACRO`. The only operation codes left undefined when a
   GCCLIB source was assembled without GCCLIB's own macros were GCCLIB's own.
   The macro libraries are not part of this repository, and what to do about
   them is outside this document.
6. **Host to CMS is 80-column cards, text or binary.** With the reader as the
   image configures it (`ASCII`) the path translates ASCII to EBCDIC and
   truncates at 80, so it carries source. After `devinit 00c ... ebcdic` at the
   Hercules console the reader carries raw 80-byte cards (measured, section 8).
   CMS to host can carry binary if the emulated punch is set to write raw bytes.
7. **File names and case.** `fn ft fm` is 8+8+2 characters and the command
   line is upper-cased into the PLIST (the EPLIST text keeps case). A name used
   in a `FILEDEF`, `LOAD` or `INCLUDE` is an eight-character CMS name, not a
   dotted data set name.
8. **`FILEDEF` is the DD statement, minus the job.** A program built on OS
   macros needs a `FILEDEF` per ddname before `START`, or CMS makes up a disk
   file `FILE ddname A1` (and abended in the one run without any).

## Open questions

1. What does a `MODULE` file contain? `HELLO MODULE` is 3 records of LRECL 176
   for a 169-byte program; `PLSHOW MODULE` (LRECL 648) and `SVC202 MODULE`
   (456) are larger. Not analysed.
2. What is the meaning of R0 = X'00000E08' and the high byte X'0B' of R1 on a
   command typed at the terminal? Neither the manuals available for this work
   nor the runs say. *CMS Program Logic* (SY20-0887) was not available.
3. `WAITRD` is in none of the 14 MACLIBs on the image, although `WAITT` and
   `WAITD` are. Is it from another CMS release, or a different name?
4. Of the macros listed in section 4, only `WRTERM`, `DMSFREE`, `DMSFRET`,
   `SAVE`, `RETURN`, `OPEN`, `GET`, `PUT`, `CLOSE` and `DCB` were run. `FSOPEN`,
   `FSREAD`, `FSWRITE`, `FSCLOSE`, `FSSTATE`, `FSERASE`, `RDTERM`, `LINEDIT`,
   `PRINTL`, `PUNCHC`, `NUCON` and `REGEQU` are known only from the maps.
5. What does `OPEN` for input do when an explicit `FILEDEF` names a disk file
   that does not exist? One run ended silently; another, with no `FILEDEF` at
   all, abended.
6. `FILEDEF` to the punch, and the `PERM` option, were not run. BSAM, BDAM and
   partitioned data sets under the OS simulation were not run.
7. Search order for a duplicate name across A, S and the `/S` extension disks
   was seen only in `listfile` output, not by running a `LOAD` or `ASSEMBLE`
   against a deliberately duplicated name.
8. Provenance of the CMS macro libraries. Section 3 quotes the listing lines of
   one macro, `WRTERM`, from the listing of our test program, and names the
   `CMSLIB` of the Community Edition image as the source. This document does
   not state the terms of the CMS macro libraries and does not trace where each
   macro in `CMSLIB` and `OSMACRO` came from. The terms are clarified in
   mvslovers/maclib370#10.
