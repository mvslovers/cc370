#import "../bookmaster/bookmaster.typ": *

= Building Programs for CMS <ug-cms>

#idx("CMS")
#idx("VM/370")
CC/370 builds programs for a second system besides MVS 3.8j: CMS, the
single-user operating system of VM/370. The compiler and the assembler are
the same, and so is the code they generate\; what changes is the environment
around it: the headers and macros a program is built against, the form of the
output, and the way the output reaches the system and runs. This chapter builds
a program for CMS, carries it to a CMS system, runs it there, and then builds
a library of your own.

It is for readers who know MVS and have not used CMS. @ug-cms-terms explains
the CMS terms this book uses, each by its nearest counterpart on MVS.
The target is VM/370 Release 6, Community Edition, on which every example in
this chapter was run.

== CMS for MVS Readers <ug-cms-terms>

#idx("CMS", "terms")
On VM/370 the control program, CP, gives each user a virtual machine, and
CMS is the operating system that runs inside it. A virtual machine holds
one user and runs one program at a time: there is no job, no step, no JCL and
no initiator, and a command #emph[is] a program. @ug-cms-terms-tab lists what
this chapter needs.

#tab(caption: [CMS terms and their nearest MVS counterparts])[
  #table(columns: (1.3in, 1fr, 1.5in),
    [Term], [What it is], [On MVS],
    [CP, CMS], [CP is the control program that creates the virtual machines\;
      CMS is the operating system a user runs in one], [the operating system
      and a TSO session],
    [minidisk], [a virtual disk that belongs to one user], [a volume],
    [#cmd("fn ft fm")], [the identifier of a file: file name, file type and
      file mode (the letter of the disk, and a digit). #cmd("HELLO MODULE A1")
      is the file #cmd("HELLO") of type #cmd("MODULE") on the disk accessed as
      #cmd("A"). The type says what the file is. There is no hierarchy and no
      catalog], [a data set name, with the file type where the last
      qualifier is],
    [#cmd("TEXT")], [a file of 80-byte object-deck cards], [an object module],
    [#cmd("MODULE")], [a program saved in executable form. You run it by
      typing its name], [a load module member],
    [#cmd("TXTLIB")], [a library of #cmd("TEXT") members. After #cmd("LOAD")
      has read the decks you name, it searches the libraries named by
      #cmd("GLOBAL TXTLIB") for the names still undefined], [an object library
      used for automatic library call],
    [#cmd("LOAD")], [reads #cmd("TEXT") decks, resolves the references between
      them and puts the program into storage. The program is not saved],
      [the Loader (link and go)],
    [#cmd("GENMOD")], [saves the program that #cmd("LOAD") built as a
      #cmd("MODULE")], [the #cmd("SYSLMOD") output of a link-edit step],
    [#cmd("VMARC")], [a command and a file type for archives of CMS files. The
      archive is a file of 80-byte records], [a transmit file (#cmd("XMIT"))],
    [reader, punch], [the virtual card reader and card punch of a virtual
      machine. A deck of 80-byte cards sent to the reader arrives in the spool
      of the user\; #cmd("READCARD") turns it into a file],
      [the JES2 reader and the spool],
  )
] <ug-cms-terms-tab>

On a workstation, cc370 plays the part of the compiler, the assembler,
#cmd("LOAD") and #cmd("GENMOD"): you give it the C source, it links the C
library of CMS, and it writes the #cmd("MODULE") that #cmd("GENMOD") would have
written. CMS only has to unpack and run it.

== What You Need <ug-cms-setup>

#idx("CMS", "installation")
Besides the toolchain of @ug-install, building for CMS needs three things.

- #cmd("maclib370") 2.0.0 or later. It holds the macros of CMS in
  #cmd("cc370/maclib370/cms/macros"), which as370 reads under
  #cmd("-mcms")\; it never reads the macros of MVS then.
- The run-time support library for CMS,
  #cmd("cc370/cms/lib/libcc370rt.a"). It comes with cc370, and
  @ug-install shows where it is installed.
- LIBC/370 3.0.0 or later, built for CMS. On MVS the C library is LIBC/370,
  and on CMS it is the same source, built a second time with
  #cmd("cc370 -mcms"). The build installs its headers, files such as
  #cmd("stdio.h"), into #cmd("cc370/cms/include") and its library into
  #cmd("cc370/cms/lib/libc.a"). Install the toolchain as @ug-install
  describes, and then run #cmd("make install-cms") in the source tree of
  LIBC/370: it builds the CMS library with the #cmd("cc370") on your
  #cmd("PATH") and installs it into the tree of that #cmd("cc370"). Nothing
  is copied from a CMS system, and no file of one is needed on the
  workstation.

#cmd("cc370/cms/include") replaces #cmd("cc370/include"): under #cmd("-mcms")
the compiler searches the one and not the other. Likewise
#cmd("cc370/macros/cms") replaces #cmd("cc370/macros/mvs"), and
#cmd("cc370/cms/lib/libc.a") stands in for #cmd("cc370/lib/libc.a").

== Building a Program for CMS <ug-cms-build>

#idx("CMS", "building")
The program is the same as on MVS, apart from its message\; create it as
#cmd("hello.c"):

#fig(caption: [HELLO for CMS])[
  #code(read("../ex/ug-cms/hello.c"), numbers: true)
] <ug-cms-hello>

Build it with one command:

```
cc370 -mcms -Wall -O1 -o hello hello.c -Wl,-vmarc
```

#deflist(width: 1.6in,
  [#cmd("-mcms")], [builds for CMS. The compiler predefines #cmd("__CMS__")
    in place of #cmd("__MVS__"), and #cmd("#if #system(cms)") is true. The
    headers come from #cmd("cc370/cms/include"), and as370 and ld370 are told
    to work for CMS. The link takes the C library from
    #cmd("cc370/cms/lib/libc.a"), as it takes #cmd("cc370/lib/libc.a") for
    MVS.],
  [#cmd("-o hello")], [names the output #cmd("hello"), which is a CMS
    #cmd("MODULE") and not a load module member. The name of the archive is
    made from it: #cmd("hello.vmarc"), whose member is #cmd("HELLO MODULE A1").],
  [#cmd("-Wl,-vmarc")], [passes #cmd("-vmarc") to ld370, which then writes the
    VMARC archive #cmd("hello.vmarc") as well. The next section explains why.],
)

@ug-cms-build-fig shows the build and the files it leaves.

#fig(caption: [Building HELLO for CMS])[
  #screen(raw(read("../ex/ug-cms/build.txt")))
] <ug-cms-build-fig>

The build is silent when it succeeds. Of the two files, #cmd("hello") is the
#cmd("MODULE"): the program as a storage image, with a table of its names. It
is linked for a fixed address, which is the one CMS loads it at, and it holds
no relocation information. The file #cmd("hello.vmarc") holds the same module
in an archive, in the form in which CMS can receive it.

The link line is the one for MVS: the run-time support library, the C library,
and the run-time support library again, each by its path in
#cmd("cc370/cms/lib"). Unlike a link for MVS, it names no entry point: the
entry point of the module is the address on the first #cmd("END") card that has
one, or else the first text card. The compiler writes that card into the
object of #cmd("main"): it names #cmd("@@MAIN"), which branches to the
start-up routine of the C program, #cmd("@@CRT0"). That routine is a member of
#cmd("libc.a"), and the library search pulls it into the module.

If a name is defined nowhere, the link fails, as @ug-cms-undef and @ug-cms-unres show for a
function #cmd("missing") that the program calls. ld370 refuses to write a
module that CMS would load with unresolved references, because the address of
each would be zero.

#fig(caption: [UNDEF, a program that calls a function that is defined nowhere])[
  #code(read("../ex/ug-cms/undef.c"), numbers: true)
] <ug-cms-undef>

#fig(caption: [A link with an undefined name])[
  #screen(raw(read("../ex/ug-cms/unres.txt")))
] <ug-cms-unres>

== Carrying the Program to CMS <ug-cms-transfer>

#idx("CMS", "transfer")
#idx("VMARC")
A #cmd("MODULE") is a file of variable-length records, and a deck of cards holds
80-byte records only. That is why ld370 writes #cmd("hello.vmarc"): it is a
#cmd("VMARC") archive, a file of 80-byte records that the command
#cmd("VMARC") of VM/370 Community Edition unpacks. The archive travels as a deck
of cards, and #cmd("VMARC UNPACK") on the CMS system then recreates the
#cmd("MODULE") with its record format.

To send the archive, give it to the card reader of your virtual machine as
80-byte records, behind a header card that names the receiving user: the
characters #cmd("USERID"), two blanks and the user ID, in EBCDIC. The archive
itself is sent as it is, without translation, because it is a binary file. How a file reaches the
reader depends on the installation: a real card reader, an emulated one, or a
file transfer program of your own. On the CMS system:

+ #cmd("READCARD HELLO VMARC A") turns the deck in the reader into the file
  #cmd("HELLO VMARC A")\;
+ #cmd("VMARC UNPACK HELLO VMARC A") unpacks it and creates
  #cmd("HELLO MODULE A")\;
+ #cmd("HELLO") runs it.

@ug-cms-hello-session shows the three steps.

#fig(caption: [HELLO on CMS])[
  #screen(raw(read("../ex/ug-cms/guest-hello.txt")))
] <ug-cms-hello-session>

#cmd("VMARC UNPACK") reports the file it made, #cmd("HELLO MODULE A1"), and the
number of bytes it read and wrote. #cmd("LISTFILE") shows both files. A
#cmd("MODULE") runs when you type its name, just as a command does. The line
#cmd("Ready; T=0.01/0.01 09:31:02") ends each command: it is the prompt of
CMS, followed by the processor times of the command and the time of day.

== Return Codes <ug-cms-rc>

#idx("CMS", "return code")
There is no job step on CMS, so the value returned by #cmd("main") does not
become a condition code in a job log. CMS shows it in the prompt: when a command
ends with a return code other than zero, the prompt reads
#cmd("Ready(")#var("nnnnn")#cmd(");"), with the code in five digits. In the
next section the program #cmd("main") returns 3, and the prompt after it reads
#cmd("Ready(00003);").

== A Library of Your Own <ug-cms-lib>

#idx("CMS", "libraries")
#idx("TXTLIB")
A library for CMS is a #cmd("TXTLIB"), and ar370 writes one. If the name of
the library given to #cmd("ar370 rc") ends in #cmd(".txtlib"), in any
case, ar370 writes a #cmd("TXTLIB") and not an archive: each object module is a
member, and the file is the one that the CMS command #cmd("TXTLIB GEN") writes
from the same decks.

Take the function in @ug-cms-twice and the program that calls it in
@ug-cms-main.

#fig(caption: [TWICE, a function to put into a library])[
  #code(read("../ex/ug-cms/twice.c"), numbers: true)
] <ug-cms-twice>

#fig(caption: [MAIN, a program that returns 3])[
  #code(read("../ex/ug-cms/main.c"), numbers: true)
] <ug-cms-main>

@ug-cms-lib-build shows how to compile both, put #cmd("twice.o") into the
library #cmd("mylib.txtlib"), list the library, and link the program with it.
#cmd("ar370 t") lists the members of a #cmd("TXTLIB") with their sizes, and
then its directory: each name that the loader can look up, with the member
that defines it.

#fig(caption: [Building a program with a library of your own])[
  #screen(raw(read("../ex/ug-cms/lib.txt")))
] <ug-cms-lib-build>

Linked on the workstation, the program needs only the one #cmd("twice.vmarc")
to be carried and unpacked, as in @ug-cms-twice-session. The module returns 3,
and the prompt shows it.

#fig(caption: [The module TWICE on CMS])[
  #screen(raw(read("../ex/ug-cms/guest-twice.txt")))
] <ug-cms-twice-session>

The link takes place on the workstation, and the module that CMS receives is
complete: it holds the members of the C library that it needs. That link needs
no #cmd("TXTLIB"). ld370 reads #cmd("cc370/cms/lib/libc.a"), an archive of
ar370, and a #cmd("TXTLIB") such as #cmd("mylib.txtlib") above alike.

#idx("TXTLIB", "LIBC/370")
LIBC/370 for CMS installs its library a second time, as a #cmd("TXTLIB"):
#cmd("cc370/cms/lib/libc.txtlib"), which is #cmd("LIBC TXTLIB") on the guest.
The CMS commands #cmd("LOAD") and #cmd("RESLIB LOAD") search it when
#cmd("GLOBAL TXTLIB") names it, and #cmd("GENMOD") then writes the
#cmd("MODULE") from what #cmd("LOAD") resolved. So a program that you link on
the CMS system, from a #cmd("TEXT") deck, needs no copy of the C library in its
deck.

The run-time support library is not in it, because its members belong to cc370
and not to LIBC/370. cc370 installs #cmd("cc370/cms/lib/libcc370rt.a") only as
an archive. A build of cc370 from source leaves the object decks of its members in
#cmd("build/runtime-cms"), and a #cmd("TXTLIB") of them is written by
#cmd("ar370 rc cc370rt.txtlib build/runtime-cms/*.o"). Carry that file to the
guest beside #cmd("LIBC TXTLIB"). The linking on the guest, from the
#cmd("GLOBAL TXTLIB") to the #cmd("MODULE"), is described in the section
"Linking on the CMS System" of the chapter "Programs for CMS" of the
_LIBC/370 Programmer's Guide_.

== When the Build Fails <ug-cms-diag>

#idx("CMS", "messages")
Three conditions are particular to CMS.

- *The headers of LIBC/370 for CMS are missing.* There is no
  #cmd("cc370/cms/include") to search, because LIBC/370 was installed for MVS
  only. The message is the preprocessor's, not the driver's.

  #screen(raw(read("../ex/ug-cms/noinc.txt")))
- *A directory or a library of the toolchain is missing.* Here
  #cmd("cc370/cms/lib/libc.a") is not installed. The driver stops before
  it starts any program, and returns 1. It makes the same check for
  #cmd("cc370/cms/lib/libcc370rt.a"), #cmd("cc370/macros/cms") and
  #cmd("cc370/maclib370/cms/macros"), and the message names what is missing.
  The libraries are needed only for a link: compiling with #cmd("-c") or
  #cmd("-S") does not ask for them.

  #screen(raw(read("../ex/ug-cms/nolib.txt")))
- *A name is undefined.* @ug-cms-unres showed it: a program that calls a
  function that no object and no library defines has an unresolved reference,
  and no module is written.

== Differences from MVS <ug-cms-diff>

#idx("CMS", "differences from MVS")
Besides what the chapter has shown, a program for CMS differs from one for MVS
in these ways:

- #cmd("-flinker-output=xmit") and #cmd("-flinker-output=iebcopy") are refused
  under #cmd("-mcms"): cc370 prints a message that names both options, ends with
  return code 1 and runs no tool. Use #cmd("-Wl,-vmarc") for the transport file.
- A wide literal such as #cmd("L\"x\"") has the compiler's type #cmd("int"), as
  it does on MVS, and so has #cmd("wchar_t") in the headers for CMS.
- The link takes #cmd("cc370/cms/lib/libc.a") and not #cmd("cc370/lib/libc.a"),
  and there is no #cmd("crt0.o"): the start-up routine #cmd("@@CRT0") is a member
  of the library, as it is on MVS.
- A file that the program opens with #cmd("fopen") is named by a CMS file
  identifier: the file name, the file type and, optionally, the file mode, the
  record format #cmd("F") or #cmd("V") and the record length, as in
  #cmd("\"data text a1 f 80\""). The words are separated by blanks, and the
  name #cmd("CONSOLE") is the terminal.
- #cmd("as370") returns code 8 for an error under #cmd("-mcms"), as it does on
  MVS\; its message for a name that collides says "CMS name" where it says "MVS
  name" on MVS.

The options of the three tools are described in the _CC/370 Command Reference_:
#cmd("-mcms") under cc370, #cmd("--cms-module") and #cmd("-vmarc") under ld370,
and the writing of a #cmd("TXTLIB") under ar370.
