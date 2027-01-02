#import "../bookmaster/bookmaster.typ": *

= Migrating from Other Compilers <ug-migrate>

#idx("migration")
This appendix is for programmers who bring existing C programs to CC/370:
from c2asm370 and its C library crent370, the predecessors of CC/370 and
LIBC/370, from an earlier release of CC/370, and from the other C compilers
for MVS 3.8j. It lists what has to change in the sources and in the build.
The changes of the C library are described in more detail in the _LIBC/370
Programmer's Guide_.

== From c2asm370 and crent370 <ug-migrate-c2asm370>

#idx("c2asm370")#idx("crent370")
CC/370 is the successor of c2asm370, and LIBC/370 the successor of crent370,
from which it was developed. c2asm370 was based on GCC 3.2.3\; CC/370 is a
fork of GCC 3.4.6, the last GCC that carried the System/370 machine
description. c2asm370 is no longer developed: its last release, 1.x, is
kept unchanged so that existing builds keep working.

=== The Build

#idx("migration", "build")
The largest change is where the work is done. With c2asm370, the compiler
wrote assembler source on the workstation, and the source was uploaded to
MVS, assembled there by the MVS assembler and link-edited by IEWL. With
CC/370 all of it happens on the workstation:

#tab(caption: [Where each step runs])[
  #table(columns: (1.1in, 1.4in, 1fr),
    [Step], [c2asm370], [CC/370],
    [Compile], [workstation], [workstation: cc370],
    [Assemble], [MVS: IFOX00], [workstation: as370, run by cc370],
    [Link], [MVS: IEWL], [workstation: ld370, run by cc370],
    [Install], [—], [MVS: RECEIVE of the TRANSMIT file],
  )
] <ug-migrate-steps-tab>

So the assembly and link-edit jobs of a c2asm370 build are no longer
needed. In their place comes one transfer and one #cmd("RECEIVE"), as
described in @ug-transfer. What used to be IEWL control statements are ld370
options:

#tab(caption: [IEWL control statements and ld370 options])[
  #table(columns: (1.4in, 1fr),
    [IEWL], [ld370],
    [#cmd("INCLUDE")], [the object module or library on the command line,
      or #cmd("--include") #var("name")],
    [#cmd("ENTRY") #var("name")], [#cmd("--entry") #var("name")],
    [#cmd("ALIAS") #var("name")], [#cmd("--alias") #var("name")],
    [#cmd("NAME") #var("member")], [#cmd("--name") #var("member"), or the
      name of the #cmd("-o") file],
    [#cmd("SETCODE AC(1)")], [#cmd("--ac 1")],
    [#cmd("PARM='RENT'")], [#cmd("--rent --reus")],
    [#cmd("SYSLIB")], [#cmd("-L") and #cmd("-l"), searched by the automatic
      library call],
  )
] <ug-migrate-iewl-tab>

The differences between ld370 and IEWL are listed in the _CC/370 Command
Reference_, Chapter 3, “The ld370 Command”.

=== The Compiler

#idx("migration", "compiler")
- The driver is called #cmd("cc370"). Its options are those of GCC 3.4.6\;
  @ug-compile describes the ones that matter on MVS.
- The optimization level that is validated is #cmd("-O1"). #cmd("-Os") is
  experimental, #cmd("-O2") and #cmd("-O3") are not supported. A build that
  used another level should move to #cmd("-O1").
- The default C dialect is #cmd("gnu89"). Give #cmd("-std=gnu99") for C99
  features such as declarations in a #cmd("for") statement.
- Character constants and string literals are translated to EBCDIC code
  page 037, and #cmd("'\\n'") is #cmd("X'15'"), the newline of the C
  library. A program that compares characters with numeric codes instead of
  character constants must be corrected.
- The external name of a C function is made by cutting the name to
  eight characters, in upper case, with #cmd("@") for the underscore.
  #cmd("#pragma map") has no effect (the compiler warns)\; use an #cmd("asm") label
  (@ug-asm-asmfromc).
- The macro #cmd("__CC370__") gives the version of the compiler as a number,
  for example #cmd("10400") for 1.4.0. Use it to keep a source that must
  also compile with another compiler:
  ```
  #ifdef __CC370__
  ...
  #endif
  ```

=== Assembler Sources

#idx("migration", "assembler")
- Assembler source that the old compiler generated, recognizable by
  #cmd("COPY PDPMAIN"), is not kept: regenerate it from the C source with
  cc370. The macros #cmd("PDPMAIN"), #cmd("PDP370"), #cmd("PDP380"),
  #cmd("PDP390") and #cmd("PDPORIG") are no longer installed with the C
  library.
- Hand-written assembler that uses #cmd("PDPPRLG") and #cmd("PDPEPIL")
  assembles unchanged. The macros now come with CC/370 and generate the same
  instructions as before, without calling #cmd("SAVE") and #cmd("RETURN").
- as370 accepts the language of the MVS assembler, IFOX00, and writes the
  same object module, so other assembler sources assemble unchanged. The
  macros they use must be found on the workstation (@ug-asm-maclib).

=== The C Library

#idx("migration", "C library")
#idx("libc370", "headers")
LIBC/370 2.0 rearranged the headers of LIBC/370 1.x, such as
#cmd("clibwto.h"), into a tree, and a program that includes the MVS headers of the library has to
change its #cmd("#include") lines. The names of the functions and what they
do are, with few exceptions, unchanged. @ug-migrate-headers-tab lists the
headers most often included.

#tab(caption: [Headers of LIBC/370 1.x and 2.x (selection)])[
  #table(columns: (1.6in, 1fr),
    [1.x], [2.x],
    [#cmd("clibwto.h")], [#cmd("mvs/wto.h")],
    [#cmd("clibary.h")], [#cmd("ext/array.h")],
    [#cmd("clibcrt.h"), #cmd("clibgrt.h"), #cmd("clibppa.h")], [#cmd("mvs/crt.h")],
    [#cmd("clibecb.h")], [#cmd("mvs/ecb.h")],
    [#cmd("clibtry.h"), #cmd("clibstae.h")], [#cmd("mvs/recovery.h")],
    [#cmd("clibthrd.h")], [#cmd("mvs/thread.h")],
    [#cmd("clibenv.h")], [#cmd("mvs/env.h")],
    [#cmd("clibjes2.h")], [#cmd("mvs/jes2.h")],
    [#cmd("svc99.h")], [#cmd("mvs/dynalloc.h")],
    [#cmd("racf.h")], [#cmd("mvs/racf.h")],
    [#cmd("time64.h")], [#cmd("ext/time64.h")],
    [#cmd("clibos.h"), #cmd("clibio.h"), #cmd("clibstr.h"), #cmd("socket.h")],
      [divided among several headers: include the ones that declare the names
      the source uses],
    [#cmd("clibb64.h")], [removed: base64, SHA-256 and Blowfish are in the
      separate library crypto370],
  )
] <ug-migrate-headers-tab>

The libc370 repository holds the complete map of the old headers and names
to the new ones, and the procedure to convert a source file by file.

When you link with ld370 yourself rather than through cc370, name the
compiler's run-time library #cmd("-lcc370rt") before #cmd("-lc"), as in
@ug-link-manual. The routines the compiler calls for 64-bit arithmetic were
moved there from the C library.

== From an Earlier Release of CC/370 <ug-migrate-cc370>

#idx("migration", "from earlier cc370")
- *Module attributes.* Up to CC/370 1.1, ld370 marked every module reentrant
  and reusable unless told otherwise. Since 1.2 it marks a module with
  neither, as IEWL does. A module that needs the attributes must now ask for
  them with #cmd("--rent") and #cmd("--reus"), and a module that should not
  have had them no longer gets them (@ug-link-attr).
- *Duplicate control sections.* Since 1.2, when two object modules define
  the same control section, ld370 keeps the first and drops the later one,
  as IEWL does. Earlier releases kept the last.
- *Run-time library.* Since 1.1, the routines the compiler calls are in
  #cmd("libcc370rt.a"), which cc370 links by itself. A build that runs ld370
  directly adds #cmd("-lcc370rt") ahead of #cmd("-lc").
- *Matching C library.* CC/370 1.1 and later need LIBC/370 2.1 or later, and
  the LIBC/370 headers stop the compile with #cmd("#error") when the compiler
  is older than they require. CC/370 1.4 needs LIBC/370 2.3 or later, and
  LIBC/370 2.4 needs CC/370 1.4.0 or later (@ug-install-versions). Update
  both together.
- *No start-up object.* Up to CC/370 1.3, every link began with the start-up
  object #cmd("crt0.o"), so #cmd("@@CRT0") was at offset 0 of every C
  program. Since 1.4 the driver links no start-up object: #cmd("@@CRT0") is
  taken from #cmd("libc.a") by automatic library call and lies after the
  object modules of the program, and the directory entry points to it
  (@ug-link-map). Anything that assumed the entry point at offset 0, such
  as a calculation of offsets from an abend (@ug-diag-abend), must take the
  offset from the load map. A build that runs ld370 itself no longer needs
  to name #cmd("crt0.o"), and from LIBC/370 2.4 on cannot: LIBC/370 2.4 no
  longer installs #cmd("crt0.o") and #cmd("crt1.o"), only #cmd("crtm.o").
  #cmd("-nostartfiles") has no effect any more.
- *Packing a library.* Since 1.5, #cmd("ld370 --pack") refuses, with
  return code 2, any input file named before #cmd("--pack") (a member as
  well as an object module or library), and #cmd("-l") or #cmd("-L")
  anywhere on the command. Earlier releases left an input file named before
  #cmd("--pack") out of the library without a message and ended with return
  code 0, and searched #cmd("-l") libraries for nothing. Move
  #cmd("--pack") in front of the members.
- *Member name from -o.* Since 1.5, the member name ld370 checks is the one
  it writes, the base name up to its first period: #cmd("-o app.v1.lm")
  gives #cmd("APP"). Earlier releases refused that name, with return code
  2, when they wrote a transport file or a load map.
- *Reentrant modules.* Since 1.5, #cmd("-mrent") makes the compiler report
  every writable variable the sources compiled with it define
  (@ug-link-attr)\; library code taken by automatic library call is not
  checked. Nothing changes without the option.
- *System macros.* Since 1.6, #cmd("SYS1.MACLIB") and #cmd("SYS1.AMODGEN")
  of MVS 3.8j are installed with the toolchain, as the package maclib370,
  and as370 searches them after the macros of LIBC/370 (@ug-asm). A
  program that uses a system macro such as #cmd("TIME") assembles with no
  #cmd("-I"). A copy of #cmd("SYS1.MACLIB") you named with #cmd("-I") or
  #cmd("AS370_MACLIB") is still searched first.
- *strstr and strpbrk.* Up to 1.5, at #cmd("-O1"), #cmd("strstr(s, \"}\")")
  and #cmd("strpbrk(s, \"}\")") with a one-character literal searched for
  the ASCII value of the character, not its EBCDIC value. Rebuild a program
  that uses this pattern with 1.6.
- *Four code generation errors.* Up to 1.6.4, the compiler generated
  wrong code for four kinds of expression. The first three are fixed in
  1.6.4, the fourth in 1.6.5. Rebuild a program, or a library of your own,
  that contains one of them with 1.6.5 or later.
  - A compare of a byte wrote to its operands (cc370\#1019). A signed
    compare of bytes, #cmd("!=") and #cmd("==") included, sign-extended its
    operands in place before it compared them. When one side was a cast to
    #cmd("signed char") or #cmd("unsigned char") of a wider variable, that
    variable was changed for the rest of the function:
    #cmd("for (i = 0; i < n; i++) if (b[i] != (unsigned char)i)") never
    ended for #cmd("n") above 128, because #cmd("i") stopped at 127. This
    happened in a loop like that one at #cmd("-O1"), #cmd("-O2") and
    #cmd("-Os"), and in a compare with a constant, such as
    #cmd("(signed char)x < 5") with #cmd("x") used afterwards, at every
    level. Compares of #cmd("short") values were not affected.
  - A #cmd("short") result was compared as an #cmd("int") (cc370\#960). The
    sum, difference, negation, absolute value and decrement of #cmd("short")
    values left the full 32-bit result in the register, and the compare read
    all of it: #cmd("(short)(a + b) < 0") with #cmd("a") and #cmd("b") both
    20000 was false, though the sum is -25536 as a #cmd("short"). This
    happened at #cmd("-O0") and at #cmd("-O1").
  - A test after an addition or subtraction was left out (cc370\#951). At
    #cmd("-O1") and higher, the compiler used the condition code of the
    addition, subtraction, negation or absolute value of integers for a
    following test against zero and left out the #cmd("LTR") instruction.
    When the arithmetic overflows, that condition code says nothing about the
    wrapped result: #cmd("((a - b) & 0x80000000u) != 0") was false for
    #cmd("a - b") equal to #cmd("0x80000000"), as were
    #cmd("(int)(a - b) < 0") and, for a sum that wraps to zero,
    #cmd("a + b == 0"). Floating-point arithmetic was not affected.
  - A compare of a word with zero read the sign (cc370\#1031). GCC splits a
    compare of #cmd("long long") or #cmd("unsigned long long") values into
    compares of their words, and a word compared with the constant zero was
    tested with #cmd("LTR"), which sets the condition code by the sign of the
    word. The unsigned branches that follow, #cmd("BH"), #cmd("BNH"),
    #cmd("BL") and #cmd("BNL"), then read a word with its top bit set as low.
    #cmd("x <= 0xFFFFFFFF") was true for every #cmd("unsigned long long x")
    from 2^63 up\; at #cmd("-O1"), where GCC folds
    #cmd("c >= INT32_MIN && c <= INT32_MAX") into one unsigned compare, every
    #cmd("long long c") below -2^31 passed the range check\; and
    #cmd("(long long)0x80000000 > 0") was false, because the low word of a
    signed compare is read the same way. This happened in 1.6.3 and 1.6.4 at
    #cmd("-O0"), #cmd("-O1") and #cmd("-Os"). Since 1.6.5, a word compared
    with zero ahead of an unsigned branch is tested with #cmd("CL") against
    zero\; ahead of #cmd("BE"), #cmd("BNE") and the signed branches it is
    still tested with #cmd("LTR"), so an ordinary #cmd("if (x)") is
    unchanged.
- *Sections missing from a load module.* Up to 1.6.5, ld370 could leave a
  control section out of a load module, write it twice, or write a text
  record of length 0, and still end with return code 0 (cc370\#1052). It took
  an empty control section, such as the private code that an #cmd("EQU") in
  front of the first #cmd("CSECT") of an assembler source makes. On MVS such
  a module can end with S106-0F when it is loaded, or the program abends with
  S0C1 or works with wrong data when it first uses the missing section.
  *Link every module again that was linked with 1.6.5 or older.* A module
  that did not have one of these faults is written as before, byte for byte,
  with one exception. With #cmd("--sparse-text"), 1.6.5 could record the text
  of a CSECT under the ID of the empty section. ld370 now records it under
  the CSECT, so the new module differs although the text of the old one was
  complete.
- *Missing text is an error.* Since 1.6.6, ld370 checks its text records
  before it writes anything. It ends with return code 1 and writes no module
  when a section is not completely in them, when text is in two records or
  when a record has length 0.
- *A module with no text.* Since 1.6.6, a link whose control sections are all
  empty or common ends with #cmd("ld370: no text") and return code 1, and
  writes no module. IEWL reports #cmd("IEW0143 NO TEXT") for such a link.
  Earlier releases wrote a module with an empty text record, or with none at
  all, and ended with return code 0.
- *A test that was dropped* (cc370\#1062). Up to 1.6.6, cc370 could take the
  result of a test such as #cmd("flags & 0x10") to be zero in every case, so
  that #cmd("!(flags & 0x10)") was always true. The load and the #cmd("AND")
  were missing from the code, the program gave a wrong result, and the compiler
  reported nothing. It was seen with #cmd("-Os") and #cmd("-O2"). Rebuild with
  1.6.7 or later a program, or a library of your own, that was compiled with one
  of these options. The step of the compiler that was at fault also runs at
  #cmd("-O1"), where the fault has not been seen\; rebuild such a program too if
  you want to be sure.
- *Code that depended on the workstation* (cc370\#1064). Up to 1.6.6, the order
  of the operands of some sums, and of the bit tests of some #cmd("switch")
  statements, depended on the C library the compiler was built with. Both
  results were correct, but the compiler of a Linux tarball and one built from
  the sources could write different code for the same source. Since 1.6.7 the
  order no longer depends on that library.
- *Other code for unchanged sources.* Because of these two fixes, 1.6.7 can
  write other code than 1.6.6 for a function that had neither fault, at
  #cmd("-O1") too: the use of registers and the order of operands can differ.

== Notes for GCCMVS Users <ug-migrate-gccmvs>

#idx("GCCMVS")
CC/370 descends from the GCC port for MVS known as GCCMVS, by way of the
i370-gcc line of that compiler. The code it generates is of the same family:

- Every function begins with #cmd("PDPPRLG") and ends with #cmd("PDPEPIL"),
  and every source with #cmd("COPY PDPTOP"). The stack is addressed through
  the next available byte at offset 76 of the save area, and arguments are
  passed by value in a parameter list addressed by R1 (@ug-asm-linkage).

What differs is everything around the compiler:

- The C library is LIBC/370, not the library of GCCMVS. Its start-up,
  #cmd("@@CRT0"), its headers and its MVS functions are its own\; check each
  call against the _LIBC/370 Library Reference_.
- cc370 translates characters to EBCDIC as it writes its output, with
  #cmd("'\\n'") as #cmd("X'15'")\; a numeric escape such as #cmd("\\x25")
  stands for that byte unchanged.
- The assembler source is not meant to be assembled on MVS, though it can be:
  CC/370 assembles and links on the workstation, and the toolchain ships the
  macros the generated code needs.

== Notes for JCC Users <ug-migrate-jcc>

#idx("JCC")
JCC is a separate C compiler with its own library, and nothing of either is
shared with CC/370. Moving a program means rebuilding it with cc370 against
LIBC/370:

- Replace the build. JCC jobs or scripts that compile and link
  are replaced by cc370 on the workstation and a #cmd("RECEIVE") on MVS
  (@ug-transfer).
- Check every library call that is not standard C against the _LIBC/370
  Library Reference_. The standard C functions behave as the C standard
  describes them\; MVS-specific services have their own names and headers in
  libc370.
- The pragmas of other MVS compilers, #cmd("#pragma map"),
  #cmd("#pragma linkage"), #cmd("#pragma checkout"),
  #cmd("#pragma nomargins") and #cmd("#pragma nosequence"), have no effect\;
  #cmd("#pragma map") and #cmd("#pragma linkage") draw a warning.
  External names come from the C names (@ug-asm-asmfromc) or from
  #cmd("asm") labels.
- Characters are EBCDIC code page 037 and #cmd("'\\n'") is #cmd("X'15'"):
  test a program's character handling, and anything that writes records,
  before you rely on it.
