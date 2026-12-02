#import "../bookmaster/bookmaster.typ": *

= The ar370 Command <ar370>

#idx("ar370")
#idx("object library")
The ar370 command collects object modules into an object library: a single
file, by convention with the extension #cmd(".a"), that holds the object
modules together with an index of the external symbols they define. It is
the workstation counterpart of an automatic call library on MVS, the
partitioned data set that the linkage editor searches through its
#cmd("SYSLIB") DD statement.

An object library is used by ld370. When a program refers to a symbol that
none of its own object modules defines, ld370 looks the symbol up in the
index of each library it was given and includes the object module that
defines it. This is the automatic library call\; @ar370-autocall summarizes
it, and @ld370 describes it in full. The C library of the toolchain,
#cmd("libc.a"), is an ar370 library.

With a library name that ends in #cmd(".txtlib"), ar370 writes the library
format of CMS instead (@ar370-txtlib).

The object modules that go into a library are those written by as370 (see
@asm) or by cc370 with #cmd("-c") (see @cc). ar370 does not translate or
change them; it stores each one byte for byte.

== Invoking ar370 <ar370-invoke>

#idx("ar370", "syntax")
#syntax(read("../syntax/ar370-main.txt"))

#syntax(title: "Extract from a CMS TXTLIB:", read("../syntax/ar370-x.txt"))

#syntax(read("../syntax/ar370-info.txt"))

=== Operands

#deflist(width: 1.6in,
  [#cmd("rc") #var("archive") #var("object")...], [creates the library
    #var("archive") from the object modules named, in the order given, and
    builds its symbol index. *A library that already exists is replaced, not
    updated*: #cmd("ar370 r lib.a new.o") leaves #cmd("lib.a") holding
    #cmd("new.o") alone. With no #var("object"), ar370 writes an empty
    library. With a trailing #cmd("v"), as in #cmd("rcv"), ar370 also writes
    one line #cmd("a - ")#var("member") to standard output for each member it
    stores, as GNU #cmd("ar") does.
    #v(0.3em)
    Each member is named after the base name of its file\; the directory
    part is dropped. Every #var("object") must be an object module: a whole
    number of 80-byte card images, each of which begins with
    #cmd("X'02'"), among them an END record. A source file or an archive
    is refused with a message and return code 1. ar370 reads and checks every
    #var("object") before it opens #var("archive"), so when one of them is
    refused or cannot be read, the library is neither written nor changed.],
  [#cmd("rc") #var("lib.txtlib") #var("deck")...], [when the name of the library
    ends in #cmd(".txtlib"), in any case, writes a CMS TXTLIB instead of an
    archive. See @ar370-txtlib.],
  [#cmd("t") #var("archive")], [lists the library: under #cmd("members:")
    each member with its length in bytes, then under #cmd("symbol table:")
    each symbol of the index with the member that defines it, in index
    order (see @ar370-session). For a CMS TXTLIB, #cmd("t") lists its members
    and its directory (@ar370-txtlib).],
  [#cmd("x") #var("lib.txtlib")
    [#cmd("-o") #var("directory")] [#var("member")...]], [writes the members
    of a CMS TXTLIB, or only those named, as files. See @ar370-txtlib.],
  [#cmd("--help"), #cmd("-h")], [writes the usage summary to standard output
    and ends with return code 0.],
  [#cmd("--version"), #cmd("-V")], [displays the toolchain version and the
    commit from which ar370 was built, for example
    #cmd("ar370 1.4.0 (2821ebb)"), and ends.],
)

#idx("ar370", "operations")
The operation is one of #cmd("r"), #cmd("c"), #cmd("rc") or #cmd("cr"), all
of which create the library, #cmd("t"), which lists it, or #cmd("x"), which
extracts from a TXTLIB\; it may be
written with a leading #cmd("-"), as in #cmd("-rc"). A create or extract
operation may end in #cmd("v") (#cmd("rv"), #cmd("cv"), #cmd("rcv"),
#cmd("crv"), #cmd("xv")) to
name each member as it is written\; #cmd("t") takes no #cmd("v"). Any other
operation, such as #cmd("crs"), #cmd("tv") or #cmd("vrc"), is
rejected with the message
#cmd("ar370: unknown operation '")#var("op")#cmd("' (r, c, rc, cr, t or x)")
and return code 2. #cmd("--help"), #cmd("-h"), #cmd("--version") and
#cmd("-V") are recognized as the first operand whatever follows them\; as in
every tool of the toolchain, #cmd("-v") never means the version, and
#cmd("ar370 -v") alone is too few operands. Called with no operands, or with
too few, ar370 writes its usage summary to standard error and ends with
return code 2.

== The Symbol Index <ar370-index>

#idx("symbol index")
#idx("external symbol dictionary", "in an object library")
For each object module it stores, ar370 reads the external symbol dictionary
(the ESD records) and enters into the index every symbol that the module
defines:

- the name of each control section (SD) and common section (CM)\;
- the name of each entry point (LD), such as a name declared by
  #cmd("ENTRY") in assembler language.

External references (ER) and weak external references (WX) are not entered,
nor is unnamed private code (PC), since it has no name, nor are external
dummy sections (XD). The names are
translated from EBCDIC and the trailing blanks removed. They appear in the
index in member order, and within a member in ESD order.

A symbol defined by more than one member is entered once for each member
that defines it. The index of a library built from two copies of the same
object module therefore lists each of its symbols twice. Which of several
definitions ld370 then uses is described in @ld370.

== How ld370 Uses a Library <ar370-autocall>

#idx("automatic library call")
#idx("ld370", "object libraries")
ld370 is given a library in one of two ways: as an operand whose name ends
in #cmd(".a"), or by #cmd("-l")#var("name"), which ld370 resolves to the
file #cmd("lib")#var("name")#cmd(".a") in the directories named by
#cmd("-L") and then in the current directory. The command

```
ld370 -o main.lm main.o -L . -l demo
```

links #cmd("main.o") and resolves its external references from
#cmd("./libdemo.a").

After it has read the object modules named on the command, ld370 looks up
each unresolved external reference in the indexes of the libraries and
includes the member that defines it. A member brought in this way can refer
to further symbols, so the search is repeated until no reference is left
that a library can resolve. Three consequences follow:

- ld370 searches the index only. A symbol that a member defines but the
  index does not list, for instance because the library was built with an
  archiver other than ar370, is not found.
- A member is always included whole. If a program refers to #cmd("ADD1"),
  and #cmd("ADD1") and #cmd("ADD2") are defined by the same member, the
  module receives both, as @ar370-session shows.
- A weak external reference (#cmd("WXTRN")) does not cause a member to be
  included. It is resolved only when the member that defines the symbol is
  included for some other reason.

== Library Format <ar370-format>

#idx("object library", "format")
#idx("ar archive")
An ar370 library is an archive in the common Unix #cmd("ar") format, so the
#cmd("ar") command of the workstation can list its members. It begins with
the seven characters #cmd("!<arch>") followed by a newline, and each member follows
as a 60-byte header and the member's bytes, padded to an even length.

The first member is the symbol index. Its name is #cmd("/"), and its
contents have the layout used by GNU #cmd("ar"): a four-byte count of
symbols, then for each symbol the four-byte offset of the header of the
member that defines it, and then the symbol names, each ended by a zero
byte. All numbers are big-endian. The object modules follow in the order
they were named. A name of up to 15 characters is stored in the member's own
header, followed by #cmd("/"), as GNU #cmd("ar") writes short names. A longer
name is stored, as GNU #cmd("ar") does, in a second special member named
#cmd("//") that follows the index, and the member's header holds
#cmd("/")#var("n"), the offset of the name in it. The #cmd("ranlib") command of the
workstation cannot build this index, because it does not understand OS/360
object modules.

The date, owner and group fields of every header are zero and the mode is
#cmd("100644"), so the same object modules named in the same order always
produce an identical library.

== CMS TXTLIBs <ar370-txtlib>

#idx("TXTLIB")#idx("CMS", "ar370")
CMS, the operating system of a VM/370 virtual machine, has its own library
format, the #emph[TXTLIB]: a file of type #cmd("TXTLIB") that holds object
decks (CMS calls them TEXT decks) and a directory of the names they define.
The CMS loader searches the TXTLIBs it is told to use, with the CMS command
#cmd("GLOBAL TXTLIB"), for the names that a program leaves undefined, as the
linkage editor searches an automatic call library on MVS. The CMS command
#cmd("TXTLIB GEN") makes one. ar370 writes the same thing on the
workstation, so a library for CMS can be built where the program is built,
and ld370 reads one (@ld370-cms).

*Creating.* When the name of the library ends in #cmd(".txtlib"), in
any case, #cmd("rc") writes a TXTLIB. Each #var("deck") is one object module,
written by as370 or by cc370 with #cmd("-c") and #cmd("-mcms"), and becomes
one member, in the order given. The result is what #cmd("TXTLIB GEN") writes
for the first deck and #cmd("TXTLIB ADD") for the others. The members are not
rearranged, deduplicated or replaced: two decks with one name are two
members. A library that already exists is replaced. The directory holds
the SD and LD names of each deck, in ESD order, and a member is known by its
first SD name. With a trailing #cmd("v"), each deck is named on standard
output as it is added, #cmd("a - ")#var("file").

A deck must consist of ESD, TXT and RLD cards only, followed by one
#cmd("END") card, and must define at least one SD or LD name, and at most 255
names\; #cmd("TXTLIB GEN") refuses a deck without a name. A deck without a
TXT card, an empty section for example, is taken: #cmd("TXTLIB GEN") and
#cmd("TXTLIB ADD") store such a deck with return code 0, and #cmd("ar370 rc")
writes the same library. At most 1000 decks go into a
library, the limits that #cmd("HELP TXTLIB") gives for the CMS command, and
the header record and the members (each deck with the two records that
close it) together take at most 65534 records, because the header gives the
record where the directory starts as a halfword and the directory follows
the members. Anything else is refused with the reason and
return code 1, and nothing is written. A deck with any other kind of card is
refused with a message such as
#cmd("ar370: bad.o: card 1 is 02C1C1C1, not an ESD, TXT, RLD or END card").

*Listing.* #cmd("ar370 t") on a TXTLIB lists the members, each with the size
of its cards, then #cmd("directory:") and the number of entries, then every
name of the directory with its member: the names the CMS loader looks up. A
file is taken as a TXTLIB when it begins with the header record #cmd("DMSLIB"),
whatever its name is.

*Extracting.* #cmd("ar370 x") writes the members, or only the ones named, as
#var("member")#cmd(".text") in the current directory, or in
#var("directory") with #cmd("-o") (the directory must exist). The file holds
the cards of the member from its first ESD card up to and including the END
card, which is the TEXT deck that CMS reads, byte for byte. A member is
named by its SD name. With a trailing #cmd("v"), each member is named on
standard output as it is written, #cmd("x - ")#var("member"). Two members
with one name would be written to one file, and a member name that cannot be a
file name, such as #cmd("../"), cannot be written: #cmd("x") refuses both with
return code 1 and writes nothing\; #cmd("t") lists them.

#fig(caption: [Building, listing and extracting a TXTLIB])[
  #screen(raw(read("../ex/ar370/txtlib-session.txt")))
] <ar370-txtlib-session>

@ar370-txtlib-session builds a TXTLIB of the two decks of a C program for
CMS, lists it, and extracts the decks again. The member of #cmd("main.o") is
named #cmd("@@MAIN"), and the directory also lists #cmd("MAIN") for it.

#cmd("t") and #cmd("x") accept only a TXTLIB with the layout that was measured
on the VM/370 Community Edition. Any other, for example one with a directory
entry that has another flag, a member that is not a run of cards, a
truncated file, header counts that do not match or a file without the
header, is refused with the reason and return code 1, and nothing is listed or
written. A TXTLIB among the objects of an #cmd("rc") is refused as
#cmd("ar370: ")#var("file")#cmd(" is not an object deck (a card does not begin X'02')"),
and ld370 refuses one that is named without #cmd("--cms-module") with
#cmd("ld370: ")#var("file")#cmd(" is a CMS TXTLIB; it is a library for --cms-module").

== Limits <ar370-limits>

#idx("ar370", "limits")
@ar370-limits-tab lists the limits of ar370.

#tab(caption: [ar370 limits])[
  #table(columns: (1.6in, 1fr),
    [Limit], [Behavior when exceeded],
    [63 characters in a member name], [ar370 ends with the message
      #var("file")#cmd(": member name longer than 63 characters") and return
      code 1, and writes no library. A longer name could not be given to
      #cmd("ld370 --include").],
    [9,999,999,999 bytes in one member], [The size field of a header has ten
      digits. ar370 ends with the message #cmd("ar370: member is") #var("n")
      #cmd("bytes; an ar header's size field holds 10 digits and cannot express it") and return code 1.],
  )
] <ar370-limits-tab>

There is no limit on the number of object modules in an archive or of
symbols in its index.

== Return Codes <ar370-rc>

#idx("ar370", "return codes")
#tab(caption: [ar370 return codes])[
  #table(columns: (0.9in, 1fr),
    [Code], [Meaning],
    [0], [The library was written, or listed.],
    [1], [A file could not be read or written: an #var("object"), or the
      #var("archive") to be listed, does not exist\; an #var("object") is not
      an object module or is itself an archive\; a member name is longer
      than 63 characters\; the file to be listed is not an archive
      (#cmd("ar370: ")#var("file")#cmd(": not an archive"))\; a TXTLIB with a
      deck or a layout that ar370 refuses (@ar370-txtlib)\; or the library
      cannot be created. A message naming the file is written to standard
      error.],
    [2], [The command was not understood: too few operands, or an unknown
      operation.],
  )
] <ar370-rc-tab>

== Example <ar370-example>

The object module in @ar370-add1 defines the control section #cmd("ADD1")
and, with #cmd("ENTRY"), the entry point #cmd("ADD2"). A second module,
#cmd("sub1.asm"), defines the control section #cmd("SUB1"), and the program
#cmd("main.asm") calls #cmd("ADD1") through #cmd("=V(ADD1)").

#fig(caption: [ADD1, a module with two entry points])[
  #code(read("../ex/ar370/add1.asm"), numbers: true)
] <ar370-add1>

@ar370-session assembles the two modules, builds the library
#cmd("libdemo.a") from them and lists it, then links #cmd("main.o") against
the library. The map that #cmd("--map -") writes to standard output shows
that ld370 took #cmd("ADD1") from the member #cmd("add1.o"), marked
#cmd("autocall"), and that #cmd("ADD2") came with it. Nothing refers to
#cmd("SUB1"), and it is not included.

#fig(caption: [Building and using an object library])[
  #screen(raw(read("../ex/ar370/ar-session.txt")))
] <ar370-session>
