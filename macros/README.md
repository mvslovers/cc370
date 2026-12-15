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

`macros/cms/` holds the same three members for `cc370 -mcms` (#1017), so there is
one calling convention for both targets and the code the compiler generates is
the same: `PDPPRLG` takes its frame from the next available byte in `76(13)` and
`PDPEPIL` gives it back, with no run-time stub. `pdpprlg.macro` and
`pdpepil.macro` are the ones in `macros/mvs`, byte for byte; `pdptop.copy` is
`macros/mvs/pdptop.copy` with `&OS SETC 'CMS'`. The C stack is one block the
CMS start-up of libc370 gets with `DMSFREE`.

Before #1017 the members were the ones of CMS-370-GCCLIB, whose `PDPPRLG`
called `@DSTAKIN` and `PDPEPIL` `@DSTAKOT` for a dynamic stack. They are gone;
the GCCLIB runtime remains only as test fixtures (`ld370/tests/cms/fixtures/`).

`cc370 -mcms` runs `as370 -mcms`, which reads `<prefix>/cc370/macros/cms` (these)
and `<prefix>/cc370/maclib370/cms/macros` (the CMS system macros, #974) and never
`macros/mvs` (#973). `macros/cms/tests/` holds two C programs that exercise the
target (`hello.c`, `fileio.c`).
