/* Definitions of target machine for GNU compiler.  System/370 version.
   Copyright (C) 1989, 1993, 1995, 1996, 1997 Free Software Foundation, Inc.
   Contributed by Jan Stein (jan@cd.chalmers.se).
   Modified for OS/390 LanguageEnvironment C by Dave Pitts (dpitts@cozx.com)

This file is part of GNU CC.

GNU CC is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2, or (at your option)
any later version.

GNU CC is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with GNU CC; see the file COPYING.  If not, write to
the Free Software Foundation, 59 Temple Place - Suite 330,
Boston, MA 02111-1307, USA.  */

#define TARGET_VERSION fprintf (stderr, " (370/MVS PDPMAC)");

/* Specify that we're generating code for MVS.  */

#define TARGET_MVS 1
#define TARGET_HLASM 1
#define TARGET_EBCDIC 1

/* Use the PDPCLIB-style macro prolog/epilog (PDPPRLG / PDPEPIL), as
   expected by the crent370 runtime.  The i370 back end emits these for
   TARGET_PDPMAC.  */

#define TARGET_PDPMAC 1

/* Implicit library calls -- a block move or clear GCC does not expand inline --
   use memcpy/memset/memcmp, which libc370 has, not bcopy/bzero/bcmp, which it
   does not.  The definition in i370.h sits under TARGET_ELF_ABI and never
   reached this target, so a trampoline's template copy called BCOPY
   (cc370#686).  No ecosystem object references BCOPY, BZERO or BCMP today
   (1,286 built objects scanned), so nothing else is reached.  */
#define TARGET_MEM_FUNCTIONS

/* One-shot link (cc370 foo.c -o foo.lm): the driver invokes ld370 (the target
   `ld`) with the entry @@CRT0.  No startfile: since libc370 2.3.0 the startup
   is a member of libc.a (libc370#159), and main's stub references @@CRT0
   hard (EXTRN + =V), so automatic library call pulls it -- wherever it lands,
   the directory entry points there, and ld370 --pack reads a bare member's
   entry from its CESD (#850).  An older libc370 has no such member, hence the
   packages' libc370 minimum of 2.3.0.

   The compiler-support routines are libcc370rt.a (#687), cc370's libgcc, in the
   same directory.  The link line becomes -lcc370rt -lc -lcc370rt: LIBGCC_SPEC
   is emitted on both sides of LIB_SPEC.  ld370 resolves iteratively, so order
   decides only which copy of a name defined twice wins, and the first archive
   does -- the compiler's runtime, ahead of the copies libc370 2.0 still
   carries (measured on #687).  */
#define STARTFILE_SPEC ""
#undef  LIBGCC_SPEC
/* -mcms (#973): the CMS build of the runtime, <sysroot>/cms/lib/libcc370rt.a
   (assembled with the CMS macros), by path -- a -l would also find the MVS
   one in <sysroot>/lib.  A missing one is reported before ld370 runs.  */
#define LIBGCC_SPEC "%{mcms:%:cms-require(../cms/lib/libcc370rt.a%s cms/lib/libcc370rt.a) ../cms/lib/libcc370rt.a%s;:-lcc370rt}"
/* Under -mcms the C library is libc370's CMS build, <sysroot>/cms/lib/libc.a
   (libc370 3.0.0, #1017), by path as the runtime is: a -lc would also find the
   MVS libc.a in <sysroot>/lib.  The link line is the MVS one: the compiler's
   runtime, libc, the runtime again.  @@MAIN stays the entry and pulls the
   startup @@CRT0 out of the library by automatic library call.  A missing one
   is reported before ld370 runs.  */
#undef  LINK_GCC_C_SEQUENCE_SPEC
#define LINK_GCC_C_SEQUENCE_SPEC "%G %{mcms:%:cms-require(../cms/lib/libc.a%s cms/lib/libc.a) ../cms/lib/libc.a%s %G;:%L %G}"
#undef  LINK_SPEC
/* -mcms has no xmit/iebcopy wrapper (ld370 --cms-module writes a CMS MODULE, and
   -Wl,-vmarc a VMARC beside it), so a request for one is refused rather than
   dropped.  Not a link (-c, -S, -E): nothing to refuse.  %e runs to the
   newline.  The driver runs a command as soon as the spec reaches the next one,
   so the refusal sits in the first spec of each kind of input: CC1_SPEC (a C
   source or .S, ahead of cc1/cpp), ASM_SPEC (a .s, ahead of as370) and
   LINK_SPEC (objects only, ahead of ld370).  */
#define CMS_NO_TRANSPORT_SPEC "%{!c:%{!S:%{!E:%{!M:%{!MM:%{flinker-output=xmit|flinker-output=iebcopy:%e-mcms does not support -flinker-output=xmit or -flinker-output=iebcopy, use -Wl,-vmarc to write a VMARC transport file\n}}}}}}"
/* -flinker-output=TYPE picks the MVS transport wrapper ld370 ALSO emits beside the
   load-module member: xmit (TSO TRANSMIT/NETDATA) -> OUT.xmit, iebcopy (unloaded
   PDS) -> OUT.iebcopy.  Default (no flag) = just the member. */
#define LINK_SPEC "%{!mcms:--entry @@CRT0 %{flinker-output=xmit:-xmit} %{flinker-output=iebcopy:-iebcopy}} %{mcms:" CMS_NO_TRANSPORT_SPEC "--cms-module}"

#undef  CC1_SPEC
#define CC1_SPEC "%{mcms:" CMS_NO_TRANSPORT_SPEC "}"

/* -mcms (#973): as370 assembles for CMS, and the CMS macro directories it
   searches (#974) must exist; the driver says so before it runs as370.  */
#undef  ASM_SPEC
#define ASM_SPEC "%{mcms:" CMS_NO_TRANSPORT_SPEC "-mcms %:cms-require(../macros/cms%s macros/cms) %:cms-require(../maclib370/cms/macros%s maclib370/cms/macros)}"

/* Specify that we're using macro prolog/epilog.  */

#define TARGET_MACROS 1

/* Emit fixed-column, blank-delimited assembler text instead of the back
   end's tab-separated layout.  The crent370 / MVS 3.8j tool chain assembles
   the output with IFOX00 (Assembler XF), which does not treat the horizontal
   tab as a field separator, so tab-separated output fails with "IFO053 OP
   CODE NOT FOUND" on every statement.  The implementation lives in
   config/i370/i370.c, fenced by this same macro.  Remove this define once the
   tool chain emits object code (or feeds an assembler that accepts tabs) and
   the column text is no longer needed.  */

#define I370_IFOX_COLUMNS 1

/* Do not materialise string constants via store_by_pieces / move-by-pieces
   immediates.  The generic builtin expanders (memcpy / mempcpy / strncpy of a
   string literal in config/../builtins.c) can copy the literal's bytes
   straight into immediate operands (e.g. MVC 0(4,r),=F'<word>').  Those bytes
   are the host (ASCII) representation of the string, whereas the constant pool
   is assembled by IFOX00 from C'...' text and is therefore EBCDIC.  Inlining
   thus emits e.g. "ARRY" as ASCII 0x41525259 while every comparison against
   the pooled C'ARRY' sees EBCDIC 0xC1D9D9E8, so the two never match.

   Defining this macro fences off those store_by_pieces paths so the copy falls
   back to emit_block_move / a library call, which reads the in-memory (EBCDIC)
   literal -- matching the gccmvs 3.2.3 (c2asm370) behaviour the crent370
   runtime was built and validated against.  Fenced by this same macro in
   config/i370/builtins paths; defined only here (mvspdp).  */

#define I370_NO_INLINE_STRING_CONST 1

/* Options for the preprocessor for this target machine.  */

#define CPP_SPEC "-trigraphs"
/* ...and kept on under any -std: see c_common_post_options (#832).  */
#define TARGET_FORCE_TRIGRAPHS 1

/* Target OS preprocessor built-ins.  Match the predefines of the c2asm370
   (gccmvs 3.2.3) compiler, which crent370 and the other runtimes key on:
   originally CPP_PREDEFINES "-D__GCC__ -D__MVS__ -Asystem=mvs -Acpu=i370
   -Amachine=i370".  In particular crent370's headers gate size_t and much
   else on __MVS__.

   cpu=i370 / machine=i370 are CPU (not OS) attributes and are already asserted
   by TARGET_CPU_CPP_BUILTINS() in i370.h; asserting them again here made cpp
   warn "cpu/machine re-asserted" on every compile, so only system=mvs lives
   here.  */
/* __CC370__ is cc370's own version as one number, MAJOR*10000 + MINOR*100 +
   PATCH (1.1.0 -> 10100), so a library can require a minimum compiler with
   `#if !defined(__CC370__) || __CC370__ < 10100' (#704, libc370#315).  The
   __GNUC__ family names the GCC base, which never moves, and __VERSION__ is a
   string the preprocessor cannot compare.  The numbers come from VERSION and
   reach only c-cppbuiltin.o (gcc/Makefile.in, CC370_VERSION_DEFINES), the one
   file that expands this macro.  1.0.0 shipped without it.  */
#ifdef CC370_VERSION_MAJOR
#if CC370_VERSION_MINOR > 99 || CC370_VERSION_PATCH > 99
#error "VERSION: MINOR and PATCH must stay below 100 for __CC370__"
#endif
#define CC370_CPP_VERSION_BUILTINS()                                         \
    do {                                                                     \
       builtin_define_with_int_value ("__CC370__", CC370_VERSION_MAJOR * 10000 \
                                      + CC370_VERSION_MINOR * 100            \
                                      + CC370_VERSION_PATCH);                \
       builtin_define_with_int_value ("__CC370_MAJOR__", CC370_VERSION_MAJOR); \
       builtin_define_with_int_value ("__CC370_MINOR__", CC370_VERSION_MINOR); \
       builtin_define_with_int_value ("__CC370_PATCH__", CC370_VERSION_PATCH); \
    } while (0)
#else
#define CC370_CPP_VERSION_BUILTINS() do { } while (0)
#endif

#define TARGET_OS_CPP_BUILTINS()               \
    do {                                       \
       builtin_define ("__GCC__");             \
       if (TARGET_CMS)                         \
         builtin_define ("__CMS__");           \
       else                                    \
         builtin_define ("__MVS__");           \
       /* __attribute__((weak)) on a reference is a WXTRN: a feature    \
          macro, so a library can switch from its inline-asm WXTRN       \
          without naming a version (libc370#10).  */                     \
       builtin_define ("__CC370_WEAK__");      \
       if (TARGET_CMS)                         \
         builtin_assert ("system=cms");        \
       else                                    \
         builtin_assert ("system=mvs");        \
       CC370_CPP_VERSION_BUILTINS ();          \
    } while (0)
