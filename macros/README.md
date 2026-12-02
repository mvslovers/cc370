# macros/ — the compiler's own assembler macros

Every `.s` cc370 writes starts with `COPY PDPTOP` and wraps each function in
`PDPPRLG` / `PDPEPIL` (`cc370/gcc/config/i370/i370.c`). Those three members are
the compiler's calling convention, so they ship with the compiler (#688), once
per target (#970):

    macros/mvs/   MVS 3.8j, the default target
    macros/cms/   VM/370 CMS (cc370 -mcms)

`make install` puts them into `<prefix>/cc370/macros/mvs` and
`<prefix>/cc370/macros/cms`. as370 searches `macros/mvs` by default, so an MVS
build needs no option. `macros/cms` is for `-mcms` (the driver passes it).

## mvs/

They came from libc370's `maclib/` (public domain, Chris Langford and Dave
Jones, 2006). `pdptop.copy` is unchanged. `PDPPRLG` and `PDPEPIL` used to call
the IBM macros `SAVE (14,12),,name` and `RETURN (14,12),RC=(15)`; they now
write out the instructions those generate, so cc370 ships no IBM macro.
`make test-macros` (`tests/check.sh`) assembles every source that uses the
members once with libc370's originals and once with these, and requires the
same deck.

The members are de facto public — hand-written assembler in libc370, rexx370
and nsf370 uses them — so their expansion is an interface: change it only
together with #689.

## cms/

`macros/cms/` holds `pdptop.copy`, `pdpprlg.macro` and `pdpepil.macro` as
CMS-370-GCCLIB ships them, byte for byte (Unlicense, the members themselves
say public domain):

    source   https://github.com/RossPatterson/CMS-370-GCCLIB
    branch   develop
    commit   8babe4674df8206e8666af3a991b8c0a166fe32a
    sha256   f6ba5707b5d8d1674532515c68a56ecec78ddd6b2755e354e72eb084161efcf8  pdptop.copy
             cd14dae792759cc34e3d54f4c2fcc4ea8510366394434280acfe5d2489f30311  pdpprlg.macro
             5e5bcf3aa7ffa419a080980328c3463699b5eed68575121ed6af77c652294203  pdpepil.macro

They are the CMS side of the same calling convention: `PDPPRLG` calls
`@DSTAKIN` and `PDPEPIL` calls `@DSTAKOT` through a V-constant, so the library
(GCCLIB's `dynstk.assemble`) does the stack handling. They use no CMS system
macro (DMSFREE, FSREAD, ...). `cc370 -mcms` runs `as370 -mcms`, which reads
`<prefix>/cc370/macros/cms` (these) and `<prefix>/cc370/maclib370/cms/macros`
(the CMS system macros, #974) and never `macros/mvs` (#973). Do not edit them:
a change belongs upstream, and the checksums above say what was taken.
