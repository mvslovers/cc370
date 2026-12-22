#import "../bookmaster/bookmaster.typ": *

= Installing the Toolchain <ug-install>

#idx("installation")
The toolchain is installed in three parts: CC/370 itself, which is the
compiler, the assembler, the linkage editor and the utilities\; LIBC/370, the
C library\; and maclib370, the system macros #cmd("SYS1.MACLIB") and
#cmd("SYS1.AMODGEN") of MVS 3.8j. The last two are installed into the
directory tree of CC/370. This chapter shows the ways to install all three,
what the installed tree contains, and how to check that it works.

== Choosing a Way to Install <ug-install-choose>

#idx("installation", "methods")
There are two ways to obtain the toolchain:

- *Install a release.* Every release of CC/370 publishes prebuilt toolchains
  for macOS and Linux, and every release of LIBC/370 and of maclib370
  publishes its part ready to install. This is the quickest way, and the right one unless you
  intend to change the toolchain.
- *Build from source.* You clone the repositories and build both parts on
  your workstation, and install maclib370 from its release. This takes a few
  minutes, and gives you the current development level.

Both ways give the same directory tree, described in @ug-install-tree.

== Installing a Release <ug-install-release>

#idx("install.sh")
The installation script of the latest release installs CC/370 and, beside
it, the latest release of maclib370 and the newest release of LIBC/370 that
declares itself compatible with that CC/370:

```
curl -fsSL https://github.com/mvslovers/cc370/releases/latest/download/install.sh | sh
```

The script installs under #cmd("~/.local") unless the environment variable
#cmd("PREFIX") names another directory, and checks each download against the
checksums published with its release. When no LIBC/370 release fits, it
installs CC/370 and maclib370 alone and says so. #cmd("NO_MACLIB370=1")
leaves maclib370 out. Over an older LIBC/370 it first removes the macro
files the new release no longer ships, as that release lists them. At the end it reminds you to add
#cmd("$PREFIX/bin") to your #cmd("PATH") if it is not there yet.

The releases also come in other forms:

#deflist(width: 1.1in,
  [Tarball], [#cmd("cc370-")#var("version")#cmd("-")#var("os")#cmd("-")#var("arch")#cmd(".tar.gz")
    holds the whole installed tree. Unpack it anywhere and use its
    #cmd("bin") directory\; the tree finds its own parts. Unpack the LIBC/370
    tarball, #cmd("libc370-")#var("version")#cmd("-sysroot.tar.gz"), into
    the tree's #cmd("cc370") directory, and the maclib370 tarball,
    #cmd("maclib370-")#var("version")#cmd(".tar.gz"), into
    #cmd("cc370/maclib370"). Over an older LIBC/370, first delete from
    #cmd("cc370/macros") the files named in the new tarball's
    #cmd("share/libc370/sysmac-removed.txt"): an older copy left there is
    found before the member of maclib370. On macOS, a tarball downloaded with
    a web browser is marked as quarantined: remove the mark with
    #cmd("xattr -d com.apple.quarantine") on the unpacked tree.],
  [Homebrew], [#cmd("brew trust mvslovers/tap"), then
    #cmd("brew install mvslovers/tap/cc370"), which installs LIBC/370 and
    maclib370 with it. If the installation stops with #cmd("Broken pipe") on
    Linux, set #cmd("HOMEBREW_GITHUB_API_TOKEN") to a GitHub token with read
    access, or run it again.],
  [Linux packages], [#cmd(".deb") and #cmd(".rpm") packages install the tree
    under #cmd("/usr/lib/cc370"), with links in #cmd("/usr/bin"). CC/370 and
    LIBC/370 depend on each other, so install the two packages together.
    CC/370 also depends on the package #cmd("maclib370"), which installs into
    #cmd("/usr/lib/cc370/cc370/maclib370").],
)

== Building from Source <ug-install-build>

#idx("installation", "from source")
To build the toolchain you need, on the workstation:

- a C compiler, used as #cmd("cc"): clang on macOS, gcc or clang on Linux\;
- #cmd("make")\;
- #cmd("pod2man"), which comes with Perl, for the manual pages\;
- Python 3, for the build of LIBC/370\;
- #cmd("git"), to obtain the sources.

Build CC/370 first: LIBC/370 is compiled with it.

+ Obtain the source of CC/370:
  ```
  git clone https://github.com/mvslovers/cc370.git
  cd cc370
  ```
+ Build and install it. #cmd("make install") builds whatever has not been
  built yet and installs it under #cmd("~/.local"). To install elsewhere,
  give the directory as #cmd("PREFIX"), for example
  #cmd("make install PREFIX=/opt/cc370").
  ```
  make install
  ```
  The build of the compiler takes the most time, a minute or two on a
  current workstation\; the other tools are built in seconds. The command
  ends with the lines in @ug-install-make-fig.
+ Make sure that #cmd("$PREFIX/bin") is in your #cmd("PATH"), so that the
  shell finds #cmd("cc370") and the other commands. LIBC/370 is built with
  the #cmd("cc370") it finds there.
+ Obtain the source of LIBC/370, build it and install it:
  ```
  git clone https://github.com/mvslovers/libc370.git
  cd libc370
  make install
  ```
  LIBC/370 needs no #cmd("PREFIX"): it asks the #cmd("cc370") on your
  #cmd("PATH") where its tree is, and installs there. The output ends as in
  @ug-install-libc-fig.
+ Install maclib370 from its release: download
  #cmd("maclib370-")#var("version")#cmd(".tar.gz") from
  #cmd("https://github.com/mvslovers/maclib370/releases") and unpack it into
  the tree, for example:
  ```
  mkdir -p ~/.local/cc370/maclib370
  tar -C ~/.local/cc370/maclib370 -xzf maclib370-2.0.0.tar.gz
  ```

#fig(caption: [The end of #cmd("make install") for cc370. The installation
  prefix is shown as #cmd("$PREFIX"), and the long lines are broken.])[
  #screen(raw(read("../ex/ug-install/install.txt")))
] <ug-install-make-fig>

#fig(caption: [#cmd("make install") for libc370. The installation prefix is shown as #cmd("$PREFIX") and the source directory as #cmd(".../libc370").])[
  #screen(raw(read("../ex/ug-install/libc.txt")))
] <ug-install-libc-fig>

#idx("make tools")
#cmd("make tools") builds only the eight standalone tools, as370 to
idrdump370, and not the compiler. It takes seconds, and is useful when you
need a tool, for example file370, on a workstation where you do not compile
C.

The version of the toolchain comes from the file #cmd("VERSION") of the
source tree: the figures in this chapter show the release 1.4.0. A build
between two releases carries a version such as #cmd("1.2.1-dev").

== The Installed Tree <ug-install-tree>

#idx("installation", "directory tree")
@ug-install-tree-fig shows the tree that #cmd("make install") and the
release tarballs leave under the installation prefix. Only the commands are
in #cmd("bin")\; everything else that belongs to the target is in one
directory, #cmd("cc370").

#fig(caption: [The installed tree])[
  #code(
"$PREFIX/
  bin/
    cc370                   the compiler driver
    as370 ld370 ar370 ...   links to ../cc370/bin
  cc370/                    the sysroot
    bin/                    the tools: as370 ld370 ar370 file370 xmit370
                              dasm370 cmplmd370 idrdump370
    include/                the headers of LIBC/370
    lib/                    libc.a, libcc370rt.a
    macros/                 the assembler macros
      mvs/                  the prologue macros of CC/370 for MVS
      cms/                  the same, for a CMS guest
    maclib370/
      mvs/macros/           SYS1.MACLIB and SYS1.AMODGEN
      cms/macros/           the macros of the CMS MACLIBs
    cms/
      lib/                  libc.a (LIBC/370), libcc370rt.a, for CMS
      include/              the headers of LIBC/370, for CMS
  libexec/cc370/version/
    cc1                     the compiler proper
    as ld ar                links to ../../../cc370/bin
  lib/cc370/version/        empty, but required
  share/man/man1/           the manual pages")
] <ug-install-tree-fig>

#deflist(width: 1.55in,
  [#cmd("bin")], [the commands you type. Put this directory in your
    #cmd("PATH"). Apart from #cmd("cc370"), its entries are links to the
    real programs in #cmd("cc370/bin").],
  [#cmd("cc370/include")], [the headers of the C library. The compiler
    searches this directory without #cmd("-I").],
  [#cmd("cc370/lib")], [the C library #cmd("libc.a"), which comes from
    LIBC/370 and holds the start-up routine #cmd("@@CRT0") as well, and the
    run-time support library #cmd("libcc370rt.a"), which comes with cc370.
    Every link searches this directory without #cmd("-L").],
  [#cmd("cc370/macros")], [the assembler macros. The subdirectory
    #cmd("mvs") holds #cmd("PDPTOP"), #cmd("PDPPRLG") and #cmd("PDPEPIL"),
    which every module compiled by cc370 uses and which come with CC/370\;
    the subdirectory #cmd("cms") holds the same three for a CMS guest. The
    directory itself holds the macros of LIBC/370, which are its own and not
    members of #cmd("SYS1.MACLIB"). as370 searches #cmd("macros/mvs") and
    then #cmd("macros") without #cmd("-I")\; with #cmd("-mcms") it searches
    #cmd("macros/cms") instead and #cmd("macros") not at all.],
  [#cmd("cc370/maclib370")], [maclib370: the members of #cmd("SYS1.MACLIB")
    and #cmd("SYS1.AMODGEN") of MVS 3.8j in #cmd("mvs/macros"), one file per
    member. as370 searches #cmd("mvs/macros") without #cmd("-I"), after
    #cmd("cc370/macros/mvs") and #cmd("cc370/macros"), so a macro of LIBC/370 or
    of CC/370 would win over an IBM member of the same name. The directory
    #cmd("macros") of the 1.x layout is searched after it, as a fallback: with
    maclib370 1.x installed, as370 still finds the members there. The directory
    #cmd("cms/macros") holds the macros of the CMS libraries\; as370 searches
    it with #cmd("-mcms"), after #cmd("cc370/macros/cms").],
  [#cmd("cc370/cms")], [what #cmd("cc370 -mcms") needs besides the above.
    #cmd("lib/libcc370rt.a") is the run-time support library for CMS, which
    comes with cc370. #cmd("lib/libc.a") is LIBC/370 built for CMS, and
    #cmd("include") holds its headers\; the compiler searches it in place of
    #cmd("cc370/include"). LIBC/370 puts both there when you run
    #cmd("make install-cms") in its source tree (@ug-cms-setup).],
  [#cmd("libexec/cc370")], [the compiler proper, #cmd("cc1"), which only the
    driver runs, and the links #cmd("as"), #cmd("ld") and #cmd("ar") by
    which the driver finds as370, ld370 and ar370. The directory is named
    after the version, so that two versions can be installed under one
    prefix.],
  [#cmd("lib/cc370")], [an empty directory, named after the version. The
    driver finds the sysroot through a path relative to it.],
)

#note[Do not remove the empty directory #cmd("lib/cc370/")#var("version").
Without it the compiler finds neither the headers nor the C library, and
every link fails with #cmd("cannot find -lc").]

#idx("sysroot", "second")
A LIBC/370 that is kept in a directory tree of its own, as Homebrew keeps
it, can be linked into the tree as #cmd("cc370/libc370"). Its
#cmd("include"), #cmd("lib") and #cmd("macros") directories are then
searched after those of #cmd("cc370").

=== Matching Versions of CC/370 and LIBC/370 <ug-install-versions>

#idx("libc370", "version")
CC/370 and LIBC/370 are released separately, and each states the versions of
the other it works with, as @ug-install-versions-tab shows. Every header of
LIBC/370 checks the version of the compiler: compiled with a CC/370 that is
too old, it stops with an error such as
#cmd("libc370 needs cc370 1.4.0 or later"). CC/370 1.4 in turn needs
LIBC/370 2.3.0 or later: since that release the start-up routine
#cmd("@@CRT0") is a member of #cmd("libc.a"), and CC/370 1.4 no longer links
a start-up object of its own, so with an older LIBC/370 a program with a
#cmd("main") does not link. The packages of CC/370 1.4 require LIBC/370
2.3.0.

#tab(caption: [Matching versions of CC/370 and LIBC/370])[
  #table(columns: (1fr, 1fr),
    [CC/370], [LIBC/370],
    [1.1 to 1.3], [2.1.0 to 2.3.x],
    [1.4], [2.3.0 or later],
  )
] <ug-install-versions-tab>

The installation script and the packages choose matching versions for
you\; when you build from source, build both from their current sources.
The figures of this book show CC/370 1.4.0 with LIBC/370 2.4.0.

== Checking the Installation <ug-install-check>

#idx("installation", "checking")
Check a new installation with the commands in @ug-install-check-fig:

+ #cmd("cc370 --version") shows, on one line, the version of the compiler
  and the commit it was built from. Every tool answers #cmd("--version"), or
  #cmd("-V"), with the same version and commit.
+ #cmd("cc370 -print-file-name=libc.a") shows where the driver finds the C
  library. If it prints only #cmd("libc.a"), without a directory, LIBC/370
  is not installed in this tree.
+ Compile and link a program. Any short program does\; the one used here
  is HELLO, shown in @ug-first-hello. The build must end with return code
  0 and write the load module and the TRANSMIT file.
+ #cmd("file370") identifies the TRANSMIT file and names the member in it.

#fig(caption: [Checking the installation])[
  #screen(raw(read("../ex/ug-install/check.txt")))
] <ug-install-check-fig>

#idx("stdio.h", "not found")
When LIBC/370 is missing, the compiler cannot find even #cmd("<stdio.h>"),
and says so in a message that does not mention LIBC/370:

#screen(raw(read("../ex/ug-install/nolibc.txt")))

Install LIBC/370 as described in @ug-install-build or @ug-install-release,
into the tree of the #cmd("cc370") on your #cmd("PATH").

#idx("manual pages")
The manual pages are installed in #cmd("share/man/man1"). If
#cmd("man cc370") does not find them, add #cmd("$PREFIX/share/man") to the
#cmd("MANPATH") environment variable.

#idx("uninstalling")
To remove a toolchain built from source, run #cmd("make uninstall") in its
source tree, with the same #cmd("PREFIX") as for the installation. It
removes the files of CC/370, but not those of LIBC/370 in #cmd("cc370/include")
and #cmd("cc370/lib"), nor maclib370 in #cmd("cc370/maclib370").
