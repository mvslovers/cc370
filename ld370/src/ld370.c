/* ld370 - host-native MVS linkage editor (prototype).
 *
 * Reads one or more OS/360 object decks (as produced by as370 / IFOX00) and
 * emits an MVS load-module member RECORD STREAM, byte-identical to IEWL
 * (F-level) over the deterministic records. ld emits its own linkage-editor
 * IDR identity; translator IDRs are not emitted. Identity records are a
 * documented carve-out (see ld/tests/lmdiff.py). Byte-exact target:
 *     CESD + SPZAP-IDR(251B zeros) + LKED-IDR + control + text + RLD
 *
 * Scope: multiple single-CSECT objects (the cc370/as370 case). Builds a
 * composite ESD, resolves ER->SD by name across objects, stacks section
 * origins, relocates address constants, and remaps RLDs to global ESDIDs /
 * module-relative addresses. Validated against the ld/tests/fixtures oracles.
 *
 * Automatic library call: -L DIR / -l NAME autocall unresolved ERs against an
 * ar370 archive (libNAME.a).  When a wanted symbol has several definers (e.g.
 * @@CRT0 by @@crt0/@@crt1/@@crtm), the one that does NOT also re-define an
 * already-resolved section is preferred, so a "bundle" member cannot drag a
 * duplicate startup into the link.  --include/-i NAME force-includes a member
 * (by basename or a symbol it defines) BEFORE autocall -- the IEWL INCLUDE
 * equivalent for pinning a specific runtime variant (e.g. --include @@CRT1).
 * Another member of the pick's own archive defining the same name is reported;
 * a definer in a later archive only with --warn-shadow (cc370#8).
 * --entry/-e NAME sets the load-module entry point.
 * --alias NAME (repeatable) adds an alias directory entry, IEWL ALIAS style.
 *
 * Build:  gcc -O2 -Wall -Wextra -Werror -o ld/ld370 ld/ld370.c
 * Usage:  ld370 [--verbose] -o OUT.bin OBJ1.obj [OBJ2.obj ...]
 *               [-L DIR -l NAME] [--include NAME] [--entry NAME]
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <time.h>

#include "mvs370.h"
#include "obj370.h"
#include "txtlib.h"
#include "cc370-version.h"   /* CC370_VERSION, CC370_COMMIT (common/mkversion.sh) */

/* big-endian access, CP037 and the NETDATA layer come from common/mvs370. */
static long roundup8(long v) { return (v + 7) & ~7L; }

/* ---- verbose trace: narrate the linker's phases (off by default) ---- */
static int verbose = 0;
/* leftover strong (type-02) ERs zero-fill to a NULL adcon -> the module installs
 * clean but S0C4s on the first indirect call.  Fail the link by default; only an
 * explicit --allow-unresolved leaves them for the loader. */
static int allow_unresolved = 0;
/* --cms-module: write a VM/370 CMS MODULE (internals/cms-module-format.md) as a
 * V-record stream instead of an MVS load module.  cms_load is the address the
 * image is linked for; the default is the start of the CMS user area.  */
#define CMS_USER_AREA 0x20000L
#define CMS_SYM_START 2      /* loader symbol counter of a fresh system: the first generated name is .000003 */
static int cms_module = 0, cms_load_given = 0;
static long cms_load = CMS_USER_AREA;
/* The CMS commands' options that reach the file (internals/cms-module-format.md §15):
 * --genmod is the GENMOD option list, --cms-load the LOAD one, --load-address trans
 * is LOAD ORIGIN TRANS (X'E000'). */
#define CMS_TRANS_AREA 0xE000L
static int cms_trans = 0, cms_opt_given = 0;
static int gm_nomap = 0, gm_all = 0, gm_dos = 0, gm_system = 0, gm_str = 0;   /* gm_str: 1 STR, 2 NOSTR */
static int ld_flag2 = 0;                  /* LOAD options that set FLAG2 bits: NOMAP NOAUTO NOLIBE TYPE NOREP NOINV */
static int ld_nolibe = 0, ld_nodup = 0;
/* Automatic library call diagnostics (cc370#8).  Two members of ONE archive
 * defining the symbol autocall resolves are always reported: IEWL cannot meet
 * that case at all -- it finds a member by directory name, and a directory
 * holds each name once (MVSCE-LAB JOB01408, tests TB/BD) -- so the member
 * order in the archive decides it by accident.  A definer in a LATER archive is
 * reported only with --warn-shadow: IEWL is silent there (test TA), and mbt
 * relies on it (a dependency's @@START ahead of libc's). */
static int warn_shadow = 0;
static int nwarn = 0;                 /* warnings issued by this link */
/* the exit value of a link that succeeded with warnings.  IEWL's is 4; ld370's
 * warnings have always left 0, and the cc370 driver and mbt fail on anything
 * else -- moving to the IEWL scale is cc370#518. */
#define LD_WARN_RC 0
/* APF authorization code (SETCODE AC(n)); goes into the PDS2 directory entry's
 * APF section (PDSAPFAC).  Default 0; httpd's HTTPD module needs AC(1). */
static int apfcode = 0;
/* Clear the PDS2ATR1 reentrant/reusable attributes.  --norent clears PDS2RENT
 * (0x80); --noreus clears PDS2REUS (0x40).  The template marked every module
 * RENT+REUS until cc370#100; it now marks neither, IEWL's default, so these
 * change nothing on their own and remain for builds that state both
 * directions (mbt passes rent/reus from project.toml either way). */
static int no_rent = 0, no_reus = 0;
/* Set the attributes -- since cc370#100 the only way a module gets them.
 * --rent sets PDS2RENT, --reus PDS2REUS, --refr PDS2REFR.
 *
 * REFR IS IN PDS2ATR2 (ud[9]) AND NOT PDS2ATR1, and getting that wrong is a
 * silent no-op rather than a visible bug: 0x01 in ATR1 is PDS21BLK, which the
 * template already sets, so a --refr written against the wrong byte would
 * change nothing and still look implemented.  cc370#100's own text and
 * internals/ld370-iewl-divergences.md both said ATR1; file370's decoder has had it
 * right all along ({9, 0x01, "REFR"}).  Named consumer: rexx370 replaces
 * SYS1.LPALIB(IKJEFT01), whose IBM original is linked REFR,RENT, and a module
 * that lands in the PLPA should not differ from the one it replaces.
 *
 * These are ORTHOGONAL set-flags, each doing exactly what it names. RENT
 * implies REUS as an attribute, but --rent does NOT set REUS on the caller's
 * behalf: this linker's business is to write what it was told, and a caller
 * wanting IEWL's RENT should pass --rent --reus. Contradicting a --no* flag is
 * refused rather than resolved by precedence, because either resolution is a
 * guess about what the caller meant. */
static int set_rent = 0, set_reus = 0, set_refr = 0;
static void trace(const char *fmt, ...)
{
    va_list ap;
    if (!verbose) return;
    fputs("[ld370] ", stderr);
    va_start(ap, fmt); vfprintf(stderr, fmt, ap); va_end(ap);
    fputc('\n', stderr);
}
/* build an 8-byte EBCDIC, space-padded member name from an ASCII string */
static void member_name(unsigned char d[8], const char *s)
{
    int i, n = (int)strlen(s);
    for (i = 0; i < 8; i++) {
        char c = (i < n) ? s[i] : ' ';
        if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A');
        d[i] = mvs_a2e(c);
    }
}

/* ---- model ----
 * MAXESD bounds one OBJECT's local ESD (per object, guarded with a silent drop;
 * cc370/as370 objects are far below it).  The whole-link tables -- the object
 * array O[], the composite symbol table G[], the archive symbol/member indexes,
 * the pulled-member list and the command-line lists -- all grow on demand now,
 * so a large runtime closure (hundreds of pulled members, thousands of symbols)
 * has no fixed ceiling. */
#define MAXESD 512

/* Target load-library BLKSIZE.  Default 15040 -- the de-facto LINKLIB blocksize on
 * 3.8j; a member built at 15040 fits ANY LINKLIB with BLKSIZE >= 15040 (15040 and
 * 19069 alike), where the old 19069 only fit a fresh >=19069 library.  --blocksize
 * overrides it (6144 for a small/old device, 19069 for a 3350-full-track lib).  It
 * drives the text-record split limit (maxtext), the unloaded-form BLKSIZE, the
 * COPYR1 UBLKSIZE and the INMR02 INM_BLKSZ -- all must agree, or the IEBCOPY reload /
 * RECEIVE self-alloc mis-sizes the target (the SB37 class of failure). */
static long src_blksize = 15040;
/* Text-record split limit: pack member-data into logical records <= this.  Must be
 * <= the library BLKSIZE so each block fits one PDS block on reload, and <= the
 * unload BLKSIZE so RECVRCPY writes each record in a single unblocked PUT (a record
 * larger than BLKSIZE would span and break the IEBCOPY reload, IEB139I).  Set in
 * main() from src_blksize via pick_maxtext(); 13312 = pick_maxtext(15040). */
static long maxtext = 13312;
/* --sparse-text: omit text records that no TXT card covered.  Off by default:
 * IEWL writes such records (33 of them across the 5,230-member SYS1.AOS*
 * corpus, ISTPATCH's whole text among them), and byte-fidelity to IEWL is the
 * default this linker promises.  See mvslovers/cc370#443. */
static int sparse_text = 0;
#define MAXTEXT            maxtext
#define UNLOAD_SRC_BLKSIZE src_blksize
/* The IEBCOPY-unloaded form's BLKSIZE.  Real IEBCOPY's unload DCB-exit forces
 * BLKSIZE = MINBLK = 12 + 8 + keylen + source-BLKSIZE (IEBLDUL); a load library has
 * keylen=0, so it is src_blksize + 20.  ld370 declares this in the INMCOPY INMR02 so
 * RECVRCPY blocks SYSUT1 wide enough to hold a full member-data record unspanned. */
#define UNLOAD_BLKSIZE     (12 + 8 + 0 + src_blksize)

/* IEWL SYSLMOD text-record-size table (HEWLFINT TXT18K..TXT1K).  IEWL picks TXTSIZE
 * as the largest entry <= the device's max block (DEVMAXBS, e.g. 18432 for a 3350);
 * we drive it by the LIBRARY BLKSIZE instead, so a library deliberately smaller than
 * the device track still yields blocks that fit it.  Keying off the table (not the
 * raw BLKSIZE) keeps maxtext at a standard, loader-tested value strictly < src_blksize
 * for any non-table size (15040 -> 13312), so no member block ever equals BLKSIZE. */
static const int iewl_txtsize[] = { 18432, 13312, 12288, 7680, 6144, 5120, 4096, 3072, 2048, 1024 };
static long pick_maxtext(long blksize)
{
    unsigned k;
    for (k = 0; k < sizeof iewl_txtsize / sizeof iewl_txtsize[0]; k++)
        if (iewl_txtsize[k] <= blksize) return iewl_txtsize[k];
    return 1024;                      /* BLKSIZE < 1K (rejected at parse) -- clamp */
}
enum { T_SD = 0x00, T_LD = 0x01, T_ER = 0x02, T_PC = 0x04, T_CM = 0x05, T_WX = 0x0A };
static int is_sect_type(int t) { return t == T_SD || t == T_PC || t == T_CM; }
/* A section that occupies space INSIDE its object.  A common (CM) section does
 * not: its ESD address is 0 and IEWL allocates it after every object (#837). */
static int is_obj_sect(int t) { return t == T_SD || t == T_PC; }

static void *grow_arr(void *arr, long *cap, long need, size_t elsz);   /* defined below */

/* composite (global) symbol = one CESD entry */
struct gsym { unsigned char name[8]; int type; int is_sect; int gid; long org, len;
              int def_obj; long in_addr;   /* section: defining object + origin within it;
                                           * LR: offset within its owning section */
              int owner;                   /* LR (label/entry): gsym index of the owning section */
              long asm_addr; };            /* section: the address the assembler gave it (--cms-module REFINFO) */
static struct gsym *G; static long Gcap;   /* grow on demand (was G[MAXG]) */
static int nG = 0;

static int g_find(const unsigned char *name)
{
    int i;
    for (i = 0; i < nG; i++)
        if (memcmp(G[i].name, name, 8) == 0) return i;
    return -1;
}
/* a fresh composite symbol, NOT merged by name -- for private code (PC)
 * sections, which are distinct per object even though they share a blank name */
static int g_new(const unsigned char *name)
{
    G = grow_arr(G, &Gcap, nG + 1, sizeof *G);
    memcpy(G[nG].name, name, 8);
    G[nG].type = 0; G[nG].is_sect = 0; G[nG].gid = 0; G[nG].org = 0; G[nG].len = 0;
    G[nG].def_obj = -1; G[nG].in_addr = 0; G[nG].owner = -1; G[nG].asm_addr = 0;
    return nG++;
}
/* A common section is one area per NAME for the whole link, as long as the
 * longest contribution: CBLK of 0x0A and of 0x14 became one CBLK of 0x14
 * (MVSTK5-REF JOB00352, #837).  It belongs to no object; its origin is set
 * after them.
 *
 * A control section of the same name IS that area, whichever comes first:
 * IEWL keeps the SD, its text and its place, and every COM reference binds
 * to it.  A common longer than the SD is IEW0552, "COMMON EXCEEDED SIZE OF
 * CONTROL SECTION WITH IDENTICAL NAME", CC 8, in both orders (MVSTK5-REF
 * JOB00394, #941).  merge_common() used to turn an SD met by a LATER COM
 * back into a common area, and the CSECT's data was gone, rc 0. */
static int ncomerr = 0;                   /* IEW0552 cases: no module is written */
static void common_too_long(int gi, long comlen, long sdlen, const char *where)
{
    fprintf(stderr, "ld370: error: common area %s (%ld bytes) exceeds the control section "
                    "of the same name (%ld bytes); met in %s (IEWL IEW0552)\n",
            mvs_nm(G[gi].name), comlen, sdlen, where);
    ncomerr++;
}
static void merge_common(int gi, long len, const char *where)
{
    if (G[gi].is_sect && G[gi].type == T_SD) {    /* the CSECT stays; check the size */
        if (len > G[gi].len) common_too_long(gi, len, G[gi].len, where);
        return;
    }
    if (!(G[gi].is_sect && G[gi].type == T_CM)) {
        G[gi].is_sect = 1; G[gi].type = T_CM; G[gi].len = 0; G[gi].def_obj = -1; G[gi].in_addr = 0;
    }
    if (len > G[gi].len) G[gi].len = len;
}
static int g_intern(const unsigned char *name, int type)
{
    int i = g_find(name);
    if (i >= 0) {
        /* WX (weak external) matched by anything but another WX becomes a hard
         * ER -- HEWLFESD does this in both directions so the ER's "must resolve"
         * semantics win regardless of the order the objects were parsed in.
         * Without it the composite entry kept the 0x0A the FIRST object set, the
         * unresolved-externals check below (which compares == T_ER exactly) never
         * saw it, and a hard reference nothing defines linked rc 0 with a zero
         * adcon -> S0C4 on first use.  A section/label def overwrites the type
         * again at the call site; only the ER case actually needs this.  The
         * other direction is free: an incoming WX never updates an existing
         * entry, so an ER already interned stays an ER.  WX + WX stays weak. */
        if (G[i].type == T_WX && type != T_WX) G[i].type = T_ER;
        return i;
    }
    i = g_new(name);
    G[i].type = type;
    return i;
}

/* one ESD item as it stands on the card, in card order */
struct esdit { unsigned char name[8]; int type; int id; };   /* id: the local ESDID, 0 for an LD item */

/* per input object (each is single-CSECT in the cc370/as370 case) */
struct lent { int used; unsigned char name[8]; int type; long addr, len;
              int algn;       /* a pseudo-register (PR): the alignment byte, one less than the boundary */
              int dropped;    /* a later duplicate of an SD defined before: IEWL keeps the first (#102) */
              long newaddr;   /* origin within the object once dropped sections are compacted out */
};
struct orld { int R, P, flag; long addr; };
struct ldent { unsigned char name[8]; long addr; int owner_local; };   /* label def (entry) */
struct obj {
    struct lent loc[MAXESD];          /* local ESD by local ESDID */
    int loc_g[MAXESD];                /* composite gsym index for each local ESDID */
    int sect_local;                   /* local id of this object's section */
    unsigned char *text;              /* object text, grown on demand (was a fixed 16384-byte */
    long textcap;                     /*   buffer that SILENTLY dropped text past 16K -> any   */
    long textlen;                     /*   module > 16K truncated to zeros, S0C1 at run time)  */
    /* Which of those bytes a TXT card actually covered.  text[] alone cannot
     * say: a byte no card reached and a byte a card set to zero are both zero
     * once the gap-fill below has run.  The distinction is the object deck's
     * -- a DS gap is the ABSENCE of a TXT card, DC X'00' is a TXT card of
     * zeros -- and --sparse-text needs it to tell them apart. */
    unsigned char *defn;              /* 1 = some TXT card covered this byte */
    /* rld and ld grow on demand.  They were fixed rld[512]/ld[64] arrays with NO
     * bounds check on the write; an object with >512 RLD items (large C cores --
     * rexx370's irx#pars/bcom/bifs/bvm) overflowed rld[] into the adjacent ld[]
     * (RLD cards follow ESD cards, so the LD entries were recorded correctly then
     * CLOBBERED), so exported LD symbols silently vanished -> "unresolved" at a
     * later link.  Same class as the text-buffer bug above. */
    struct orld *rld; long rldcap;
    int nrld;
    struct ldent *ld; long ldcap;     /* label defs (entries) */
    int nld;
    long object_base;                 /* assigned base address of this object's section(s) */
    int has_drop;                     /* one of its sections is a dropped duplicate (#102) */
    int has_entry, entry_id; long entry_off;   /* END-card entry: section local ESDID + offset */
    /* --cms-module: the ESD items in card order (the CMS loader enters them in
     * its table in the order it meets them) and the first TXT card. */
    struct esdit *esq; long esqcap; int nesq;
    int has_txt, txt_id; long txt_addr;
    int autocalled; int ac_ar; long ac_off;    /* pulled by autocall: archive + member offset */
    unsigned char ac_name[8];                  /*   and the name whose lookup pulled it */
    /* Where the object came from, for --map: a path given on the command line,
     * or an archive member pulled by --include or by autocall.  Set after
     * parse_object(), which clears the struct. */
    const char *src_path; int src_kind; int src_ar; long src_off;
};
enum { SRC_EXPLICIT, SRC_INCLUDE, SRC_AUTOCALL };

/* grow a malloc'd array to hold at least `need` elements of `elsz` bytes (NULL/0
 * cap start ok); persists for the program's life like `text` (no explicit free). */
static void *grow_arr(void *arr, long *cap, long need, size_t elsz)
{
    long nc;
    if (need <= *cap) return arr;
    nc = *cap ? *cap : 256;
    while (nc < need) nc *= 2;
    arr = realloc(arr, (size_t)nc * elsz);
    if (!arr) { fprintf(stderr, "ld370: out of memory growing array to %ld\n", nc); exit(1); }
    *cap = nc;
    return arr;
}
/* The module image and its definedness map.  The emit loop indexes both with
 * the same offset, so they are grown together through one capacity and cannot
 * come to differ in length -- which is why this is not two grow_arr calls.
 * They were 16 MB static arrays apiece; a fixed buffer that is merely larger
 * has the same failure mode further out (#449). */
static unsigned char *mod, *moddef;
static long modcap;

/* A text record's load address is written with mvs_put24, and an adcon into
 * the module is reached the same way, so 2**24 is the ceiling for the WHOLE
 * module and not just for one section.  as370 bounds each section, but
 * several individually-legal sections can still sum past this -- two of
 * 9,830,100 bytes did, linking at rc=0 into a 19.6MB member whose records
 * wrapped: record 1261 claimed 0x6D8 after 1260 ended at 0x10006D8, delta
 * exactly 2**24, so the tail loaded over the module's own entry code.  No
 * diagnostic, and file370 read it as well-formed (#455). */
#define MOD_ARCH_MAX (1L << 24)

static void mod_reserve(long need)
{
    long nc;
    if (need > MOD_ARCH_MAX) {
        fprintf(stderr, "ld370: module length %ld exceeds 24-bit addressing (%ld); "
                        "the text records' load addresses would wrap\n",
                need, MOD_ARCH_MAX);
        exit(1);
    }
    if (need <= modcap) return;
    nc = modcap ? modcap : 65536;
    while (nc < need) nc *= 2;
    mod = realloc(mod, (size_t)nc);
    moddef = realloc(moddef, (size_t)nc);
    if (!mod || !moddef) {
        fprintf(stderr, "ld370: out of memory for a %ld-byte module image\n", nc);
        exit(1);
    }
    modcap = nc;
}

static struct obj *O; static long Ocap;   /* grow on demand (was O[MAXOBJ]); cached
                                           * &O[i] are only taken in PASS 2 / emit,
                                           * after all parse/pull grows are done */
static int nO = 0;
static long entry_pt = 0;

/* read a whole file into a malloc'd buffer (caller frees) */
/* ---- PASS 1: object-deck reader (inverse of as370.c) ---- */
static void parse_object(const unsigned char *buf, long len, struct obj *o)
{
    long off;
    memset(o, 0, sizeof *o);
    o->sect_local = -1;
    for (off = 0; off + 80 <= len; off += 80) {
        const unsigned char *c = buf + off;
        if (c[0] != 0x02) continue;
        if (c[1] == 0xC5 && c[2] == 0xE2 && c[3] == 0xC4) {            /* ESD */
            int cnt = mvs_be16(c + 10), first = mvs_be16(c + 14), k, nid = 0;
            for (k = 0; k < cnt / 16; k++) {
                const unsigned char *e = c + 16 + k * 16;
                int ty = e[8] & 0x0f;
                o->esq = grow_arr(o->esq, &o->esqcap, o->nesq + 1, sizeof *o->esq);
                memcpy(o->esq[o->nesq].name, e, 8);
                o->esq[o->nesq].type = ty;
                o->esq[o->nesq].id = ty == T_LD ? 0 : (int)first + nid;
                o->nesq++;
                if (ty == T_LD) {            /* label def (entry): carries no ESDID; record for the composite ESD */
                    o->ld = grow_arr(o->ld, &o->ldcap, o->nld + 1, sizeof *o->ld);
                    memcpy(o->ld[o->nld].name, e, 8);
                    o->ld[o->nld].addr = mvs_be24(e + 9);
                    o->ld[o->nld].owner_local = (int)mvs_be24(e + 13);   /* owning section's local ESDID */
                    o->nld++;
                    continue;
                }
                int id = first + nid; nid++;                 /* non-LD entries are numbered; LD slots are skipped */
                if (id < 1 || id >= MAXESD) continue;
                o->loc[id].used = 1;
                memcpy(o->loc[id].name, e, 8);
                o->loc[id].type = ty;
                o->loc[id].addr = mvs_be24(e + 9);
                o->loc[id].newaddr = o->loc[id].addr;
                o->loc[id].len = mvs_be24(e + 13);
                o->loc[id].algn = e[12];
                if (is_sect_type(ty) && o->sect_local < 0) o->sect_local = id;
                trace("  ESD id=%d  %-8s  %s  len=%06lX", id, mvs_nm(o->loc[id].name),
                      is_sect_type(ty) ? "SD(section)" : ty == T_ER ? "ER(extern ref)" :
                      ty == T_WX ? "WX(weak extern)" : "?",
                      o->loc[id].len);
            }
        } else if (c[1] == 0xE3 && c[2] == 0xE7 && c[3] == 0xE3) {     /* TXT */
            long addr = mvs_be24(c + 5), cnt = mvs_be16(c + 10), need = addr + cnt;
            if (!o->has_txt) { o->has_txt = 1; o->txt_id = mvs_be16(c + 14); o->txt_addr = addr; }
            if (need > o->textcap) {                       /* grow on demand; never silently drop */
                long ncap = o->textcap ? o->textcap : 4096;
                unsigned char *nt;
                while (ncap < need) ncap *= 2;
                nt = realloc(o->text, (size_t)ncap);
                if (!nt) { fprintf(stderr, "ld370: out of memory for object text (%ld bytes)\n", ncap); exit(1); }
                memset(nt + o->textcap, 0, (size_t)(ncap - o->textcap));   /* zero-fill gaps */
                o->text = nt;
                nt = realloc(o->defn, (size_t)ncap);
                if (!nt) { fprintf(stderr, "ld370: out of memory for object text (%ld bytes)\n", ncap); exit(1); }
                memset(nt + o->textcap, 0, (size_t)(ncap - o->textcap));   /* gaps are undefined */
                o->defn = nt; o->textcap = ncap;
            }
            if (cnt > 0) {
                memcpy(o->text + addr, c + 16, cnt);
                memset(o->defn + addr, 1, (size_t)cnt);    /* this card covered these bytes */
                if (need > o->textlen) o->textlen = need;
            }
            trace("  TXT  %ld bytes -> local section id=%d at offset %06lX", cnt, mvs_be16(c + 14), addr);
        } else if (c[1] == 0xD9 && c[2] == 0xD3 && c[3] == 0xC4) {     /* RLD */
            int cnt = mvs_be16(c + 10), p = 16, end = 16 + cnt, R = 0, P = 0, same = 0;
            while (p + 4 <= end && p + 4 <= 80) {
                if (!same) { R = mvs_be16(c + p); P = mvs_be16(c + p + 2); p += 4; }
                if (p + 4 > end) break;
                o->rld = grow_arr(o->rld, &o->rldcap, o->nrld + 1, sizeof *o->rld);
                o->rld[o->nrld].R = R; o->rld[o->nrld].P = P;
                o->rld[o->nrld].flag = c[p]; o->rld[o->nrld].addr = mvs_be24(c + p + 1);
                same = c[p] & 0x01; p += 4; o->nrld++;
            }
        } else if (c[1] == 0xC5 && c[2] == 0xD5 && c[3] == 0xC4) {     /* END */
            if (!(c[5] == 0x40 && c[6] == 0x40 && c[7] == 0x40)) {     /* entry by section ESDID + offset */
                entry_pt = mvs_be24(c + 5);
                o->has_entry = 1; o->entry_id = mvs_be16(c + 14); o->entry_off = mvs_be24(c + 5);
            }
        }
    }
}

/* map a local ESDID in object o to its index in the composite symbol table
 * (the mapping is built in PASS 2; uses loc_g so private blank-named PC
 * sections map to THIS object's section, not the first blank one by name) */
static int local_to_g(struct obj *o, int localid)
{
    if (localid < 1 || localid >= MAXESD || !o->loc[localid].used) return -1;
    return o->loc_g[localid];
}

/* ---- automatic library call (autocall) ----
 * After the explicit objects are read, pull from the archives (.a, ar370
 * format) any member that defines a still-unresolved ER, to a fixpoint:
 * pulling a member may expose new ERs that pull further members.  Members are
 * object decks, so a pulled member is just another parse_object into O[].
 * Runs as a standalone step BEFORE the composite ESD is built, so it does not
 * perturb the ESDID order (appearance order: explicit objects, then pulls). */
#define MAXAR 32
/* sym/mem grow on demand (were fixed sym[16384]/mem[4096] -> ~48 MB static AND a
 * SILENT truncation: an archive with >16384 exported symbols dropped the rest
 * from the index, so autocall would miss them with no diagnostic). */
struct arsym { char name[64]; long off; };
struct archive {
    char *path;
    int txtlib;                                      /* a CMS TXTLIB, held as the ar image of its members */
    unsigned char *data; long size;
    struct arsym *sym; long symcap; int nsym;
    struct arsym *mem; long memcap; int nmem;        /* member basenames, for --include */
};
static struct archive AR[MAXAR];
static int nAR = 0;
struct pulledref { int ar; long off; };
static struct pulledref *pulled; static long pulledcap;   /* grow on demand */
static int npulled = 0;

/* A CMS TXTLIB as the ar image the rest of the linker reads: a "/" symbol table
 * of the directory's names, then each member's cards under its SD name.  The
 * names are the ones the CMS loader looks up, so what autocall can resolve is
 * what the TXTLIB's own directory offers.  Returns the image (and frees d), or
 * NULL after saying why. */
static void ar_header(unsigned char *w, const char *name, long size)
{
    char h[61];
    snprintf(h, sizeof h, "%-16.16s%-12d%-6d%-6d%-8.8s%-10lu`\n", name, 0, 0, 0, "100644",
             (unsigned long)size % 10000000000UL);          /* a TXTLIB is far below 10 digits */
    memcpy(w, h, 60);
}

static unsigned char *txtlib_image(const char *path, unsigned char *d, long n, long *imglen)
{
    struct txtlib t;
    char why[256];
    long *moff, symdata = 4, total, o, len;
    unsigned char *img, *w;
    int i;

    if (txtlib_open(&t, d, n, why, sizeof why)) {
        fprintf(stderr, "ld370: %s: a CMS TXTLIB this linker does not take: %s\n", path, why);
        free(d);
        return NULL;
    }
    moff = malloc((size_t)(t.nmem ? t.nmem : 1) * sizeof *moff);
    if (!moff) { fprintf(stderr, "ld370: out of memory\n"); exit(1); }
    for (i = 0; i < t.nent; i++) symdata += 4 + (long)strlen(t.ent[i].name) + 1;
    total = 8 + 60 + symdata + (symdata & 1);
    for (i = 0; i < t.nmem; i++) { txtlib_cards(&t, i, &len); moff[i] = total; total += 60 + len; }
    img = malloc((size_t)total);
    if (!img) { fprintf(stderr, "ld370: out of memory\n"); exit(1); }
    memcpy(img, "!<arch>\n", 8);
    w = img + 8;
    ar_header(w, "/", symdata); w += 60;
    mvs_put32(w, (unsigned long)t.nent); w += 4;
    for (i = 0; i < t.nent; i++) { mvs_put32(w, (unsigned long)moff[t.ent[i].member]); w += 4; }
    for (i = 0; i < t.nent; i++) { size_t l = strlen(t.ent[i].name) + 1; memcpy(w, t.ent[i].name, l); w += l; }
    if (symdata & 1) *w++ = '\n';
    for (i = 0; i < t.nmem; i++) {
        char nf[18];
        const unsigned char *c = txtlib_cards(&t, i, &len);
        snprintf(nf, sizeof nf, "%.15s/", t.mem[i].name);
        ar_header(w, nf, len); w += 60;
        memcpy(w, c, (size_t)len); w += len;                  /* 80-byte cards: always even */
    }
    o = (long)(w - img);
    txtlib_close(&t);
    free(moff);
    free(d);
    if (o != total) { fprintf(stderr, "ld370: %s: internal error building the TXTLIB image\n", path); free(img); return NULL; }
    *imglen = total;
    return img;
}

/* load an ar370/GNU `ar` archive, or a CMS TXTLIB, and parse its "/" symbol table */
static int load_archive(const char *path)
{
    long n, p; unsigned char *a; struct archive *ar; int is_txtlib;
    if (nAR >= MAXAR) { fprintf(stderr, "ld370: more than %d archives\n", MAXAR); return 2; }   /* the command line alone (#821) */
    a = mvs_read_file(path, &n);
    if (!a) { fprintf(stderr, "ld370: cannot open %s: %s\n", path, strerror(errno)); return 1; }
    is_txtlib = txtlib_is(a, n);
    if (is_txtlib) {
        a = txtlib_image(path, a, n, &n);
        if (!a) return 1;
    } else if (n < 8 || memcmp(a, "!<arch>\n", 8)) {
        fprintf(stderr, "ld370: %s: not an archive or a CMS TXTLIB\n", path); free(a); return 1;
    }
    ar = &AR[nAR]; ar->data = a; ar->size = n; ar->txtlib = is_txtlib;
    ar->path = strdup(path);
    if (!ar->path) { fprintf(stderr, "ld370: out of memory\n"); free(a); return 1; }
    ar->sym = NULL; ar->symcap = 0; ar->nsym = 0;
    ar->mem = NULL; ar->memcap = 0; ar->nmem = 0;
    /* first member must be the "/" symbol table */
    if (n >= 8 + 60 + 4 && a[8] == '/' && a[9] == ' ') {
        long q = 8 + 60;
        unsigned long cnt = ((unsigned long)a[q] << 24) | ((unsigned long)a[q+1] << 16)
                          | ((unsigned long)a[q+2] << 8) | a[q+3], k;
        const char *names, *end = (const char *)a + n;
        if (cnt > (unsigned long)(n - q - 4) / 4) {
            fprintf(stderr, "ld370: %s: symbol table is larger than the archive\n", path);
            free(a); return 1;
        }
        names = (const char *)(a + q + 4 + 4 * cnt);
        for (k = 0; k < cnt; k++) {
            if (names >= end || !memchr(names, 0, (size_t)(end - names))) {
                fprintf(stderr, "ld370: %s: symbol table runs past the end of the archive\n", path);
                free(a); return 1;
            }
            long off = ((long)a[q+4+4*k] << 24) | ((long)a[q+4+4*k+1] << 16)
                     | ((long)a[q+4+4*k+2] << 8) | a[q+4+4*k+3];
            ar->sym = grow_arr(ar->sym, &ar->symcap, ar->nsym + 1, sizeof *ar->sym);
            strncpy(ar->sym[ar->nsym].name, names, 63);
            ar->sym[ar->nsym].name[63] = 0;
            ar->sym[ar->nsym].off = off;
            ar->nsym++;
            names += strlen(names) + 1;
        }
    }
    /* member-name table (for --include by member name): walk every header,
     * resolving GNU short ("name/") and long ("/NNN" -> "//" member) names. */
    {
        long q = 8; const unsigned char *longnames = NULL; long longlen = 0;
        while (q + 60 <= n) {
            char szs[11]; long msize; int k, L = 0; char nmbuf[64];
            memcpy(szs, a + q + 48, 10); szs[10] = 0; msize = atol(szs);
            if (a[q] == '/' && a[q + 1] == '/') {                 /* long-name table */
                longnames = a + q + 60; longlen = msize;
            } else if (a[q] == '/' && (a[q + 1] == ' ' || a[q + 1] == 0x60)) {
                /* "/" symbol table -- skip */
            } else {
                if (a[q] == '/' && a[q + 1] >= '0' && a[q + 1] <= '9' && longnames) {
                    long lo = atol((const char *)(a + q + 1));    /* /NNN -> offset in "//" */
                    while (lo < longlen && longnames[lo] != '/' && longnames[lo] != '\n' && L < 63)
                        nmbuf[L++] = (char)longnames[lo++];
                } else {
                    for (k = 0; k < 16 && a[q + k] != '/' && a[q + k] != ' ' && L < 63; k++)
                        nmbuf[L++] = (char)a[q + k];
                }
                nmbuf[L] = 0;
                ar->mem = grow_arr(ar->mem, &ar->memcap, ar->nmem + 1, sizeof *ar->mem);
                strcpy(ar->mem[ar->nmem].name, nmbuf); ar->mem[ar->nmem].off = q; ar->nmem++;
            }
            q += 60 + msize + (msize & 1);
        }
    }
    (void)p;
    nAR++;
    trace("- archive %s: %d exported symbol(s), %d member(s)", path, ar->nsym, ar->nmem);
    return 0;
}

/* is symbol name (8-byte EBCDIC) defined by any loaded object (SD/PC/CM/LD)? */
static int is_defined(const unsigned char *name8)
{
    int i, j;
    for (i = 0; i < nO; i++) {
        for (j = 1; j < MAXESD; j++)
            if (O[i].loc[j].used && is_sect_type(O[i].loc[j].type)
                && memcmp(O[i].loc[j].name, name8, 8) == 0) return 1;
        for (j = 0; j < O[i].nld; j++)
            if (memcmp(O[i].ld[j].name, name8, 8) == 0) return 1;
    }
    return 0;
}

/* extract the object deck at member-header offset `off` of archive `ai` and
 * parse it into a new O[] slot */
static int pull_member(int ai, long off)
{
    unsigned char *a = AR[ai].data; char szs[11]; long size;
    memcpy(szs, a + off + 48, 10); szs[10] = 0; size = atol(szs);
    O = grow_arr(O, &Ocap, nO + 1, sizeof *O);
    parse_object(a + off + 60, size, &O[nO]);
    O[nO].src_kind = SRC_INCLUDE; O[nO].src_ar = ai; O[nO].src_off = off;   /* autocall() re-marks its own */
    pulled = grow_arr(pulled, &pulledcap, npulled + 1, sizeof *pulled);
    pulled[npulled].ar = ai; pulled[npulled].off = off; npulled++;
    nO++;
    return 0;
}

/* does the archive member at AR[ai] header-offset `off` define a strong symbol
 * (SD/LD/CM) that is ALREADY defined by a loaded object?  Scans its ESD without
 * pulling it.  Used to prefer a NON-conflicting definer during autocall: a
 * symbol like @@EXITA is defined both by the standalone @@exita.o and by the
 * @@crtm.o startup that also re-defines @@CRT0 -- pulling @@crtm.o would drag a
 * duplicate @@CRT0 into the link (and displace the real startup).
 *
 * Order assumption: this only flags a bundle whose colliding symbol is ALREADY
 * resolved.  It works because the colliding section (@@CRT0) is pulled before
 * the bundle's secondary symbol (@@EXITA) is resolved.  If a future closure
 * resolved a bundle's secondary symbol first, the bundle could still win -- pin
 * the wanted variant with --include in that case. */
static int member_conflicts(int ai, long off)
{
    unsigned char *a = AR[ai].data; char szs[11]; long size, i;
    unsigned char *d;
    memcpy(szs, a + off + 48, 10); szs[10] = 0; size = atol(szs);
    d = a + off + 60;
    for (i = 0; i + 80 <= size; i += 80) {
        unsigned char *c = d + i;
        if (!(c[0] == 0x02 && c[1] == 0xC5 && c[2] == 0xE2 && c[3] == 0xC4)) continue;  /* ESD */
        int cnt = (c[10] << 8) | c[11], k;
        for (k = 0; k * 16 < cnt && 16 + (k + 1) * 16 <= 80; k++) {
            unsigned char *e = c + 16 + k * 16;
            int t = e[8] & 0x0f, j, blank = 1;
            if (!(t == T_SD || t == T_LD || t == T_CM)) continue;   /* a section/label def */
            for (j = 0; j < 8; j++) if (e[j] != 0x40) blank = 0;
            if (!blank && is_defined(e)) return 1;                  /* already defined -> conflict */
        }
    }
    return 0;
}

/* the member at header offset `off` of archive `ai`: its name and its bytes */
static const char *member_label(int ai, long off)
{
    int m;
    for (m = 0; m < AR[ai].nmem; m++)
        if (AR[ai].mem[m].off == off) return AR[ai].mem[m].name;
    return "?";
}
static const unsigned char *member_bytes(int ai, long off, long *size)
{
    char szs[11];
    memcpy(szs, AR[ai].data + off + 48, 10); szs[10] = 0; *size = atol(szs);
    return AR[ai].data + off + 60;
}
/* the same object deck?  mbt names libc twice on a test link, so one member
 * reaches the candidate list once per copy of the archive -- that is one
 * definition, not two. */
static int same_member(int a1, long o1, int a2, long o2)
{
    long n1, n2;
    const unsigned char *b1 = member_bytes(a1, o1, &n1), *b2 = member_bytes(a2, o2, &n2);
    return n1 == n2 && memcmp(b1, b2, (size_t)n1) == 0;
}

struct acand { int ar; long off; };
static struct acand *cand; static long candcap;

/* report the definers of `want` that autocall passed over for the pick: those
 * in the pick's own archive always, those in other archives with --warn-shadow.
 * Each distinct deck is named once. */
static void report_definers(const char *want, int pick_ai, long pick_off, int nc)
{
    int pass, k, j;
    for (pass = 0; pass < 2; pass++) {             /* 0: same archive, 1: others */
        int nnamed = 0;
        if (pass == 1 && !warn_shadow) break;
        for (k = 0; k < nc; k++) {
            int dup = 0;
            if ((cand[k].ar == pick_ai) != (pass == 0)) continue;
            if (same_member(cand[k].ar, cand[k].off, pick_ai, pick_off)) continue;
            for (j = 0; j < k && !dup; j++)
                if (((cand[j].ar == pick_ai) == (pass == 0))
                    && same_member(cand[j].ar, cand[j].off, cand[k].ar, cand[k].off)) dup = 1;
            if (dup) continue;
            if (nnamed++ == 0)
                fprintf(stderr, "ld370: warning: '%s' resolved from %s in %s; also defined by",
                        want, member_label(pick_ai, pick_off), AR[pick_ai].path);
            fprintf(stderr, "%s %s", nnamed > 1 ? "," : "", member_label(cand[k].ar, cand[k].off));
            if (pass == 1) fprintf(stderr, " in %s", AR[cand[k].ar].path);
        }
        if (nnamed) {
            fprintf(stderr, pass == 0 ? " in the same archive (ignored)\n"
                                      : " (ignored, searched in archive order)\n");
            nwarn++;
        }
    }
}

/* pull, from the archives, the member that defines `want' -- preferring one
 * that does not re-define an already-resolved strong symbol, and falling back
 * to the first definer only if every candidate conflicts.  All of them are
 * gathered first, so the ones passed over can be named.  Returns 1 when a
 * member was pulled, 0 when no archive defines `want', -1 on error. */
static int pull_definer(const char *want)
{
    int a, s, k, pick_ai = -1, conflicting = 0, fb_ai = -1, nc = 0;
    long pick_off = -1, fb_off = -1;
    unsigned char wname[8];
    for (a = 0; a < nAR; a++)
        for (s = 0; s < AR[a].nsym; s++)
            if (!strcmp(AR[a].sym[s].name, want)) {
                long off = AR[a].sym[s].off; int pk, dup = 0;
                for (pk = 0; pk < npulled; pk++)
                    if (pulled[pk].ar == a && pulled[pk].off == off) { dup = 1; break; }
                if (dup) continue;                 /* this definer already pulled; try others */
                cand = grow_arr(cand, &candcap, nc + 1, sizeof *cand);
                cand[nc].ar = a; cand[nc].off = off; nc++;
            }
    for (k = 0; k < nc; k++) {
        if (fb_off < 0) { fb_ai = cand[k].ar; fb_off = cand[k].off; }
        if (!member_conflicts(cand[k].ar, cand[k].off)) {
            pick_ai = cand[k].ar; pick_off = cand[k].off; break;
        }
    }
    if (pick_off < 0 && fb_off >= 0) { pick_ai = fb_ai; pick_off = fb_off; conflicting = 1; }
    if (pick_off < 0) return 0;
    trace("  autocall: '%s' -> archive %d member @%ld%s", want, pick_ai, pick_off,
          conflicting ? " [no clean definer; took first]" : "");
    report_definers(want, pick_ai, pick_off, nc);
    member_name(wname, want);                  /* want may be a mvs_nm() buffer the pull overwrites */
    if (pull_member(pick_ai, pick_off)) return -1;
    O[nO - 1].autocalled = 1;
    O[nO - 1].ac_ar = pick_ai; O[nO - 1].ac_off = pick_off;
    memcpy(O[nO - 1].ac_name, wname, 8);
    O[nO - 1].src_kind = SRC_AUTOCALL;
    return 1;
}

/* resolve unresolved ERs from the archives, to a fixpoint.  --cms-module: after
 * every member pulled, start again at the first unresolved name of the load
 * (the order of the CMS library phase, internals/cms-module-format.md, "Library
 * phase"); otherwise one sweep over the objects pulls a definer for each name. */
static int autocall(void)
{
    int changed = 1;
    while (changed) {
        int i, j, cur = nO;
        changed = 0;
        for (i = 0; i < cur; i++) {
            for (j = 1; j < MAXESD; j++) {
                int r;
                if (!O[i].loc[j].used || O[i].loc[j].type != T_ER) continue;
                if (is_defined(O[i].loc[j].name)) continue;       /* already satisfied */
                r = pull_definer(mvs_nm(O[i].loc[j].name));
                if (r < 0) return 1;
                if (r > 0) {
                    changed = 1;
                    if (cms_module) { cur = nO; i = -1; break; }
                }
            }
        }
    }
    return 0;
}

/* case-insensitive ASCII string equality (member names are lower-case .o files;
 * --include args follow the IEWL/NCALIB upper-case member convention) */
static int ci_eq(const char *a, const char *b)
{
    for (; *a && *b; a++, b++) {
        int ca = (*a >= 'a' && *a <= 'z') ? *a - 32 : *a;
        int cb = (*b >= 'a' && *b <= 'z') ? *b - 32 : *b;
        if (ca != cb) return 0;
    }
    return *a == *b;
}

/* locate the archive member an --include NAME refers to: first by member
 * basename (a trailing ".o" ignored, case-insensitive -- so @@CRT1 finds
 * @@crt1.o), then by a strong symbol it defines (preferring a non-conflicting
 * definer). Returns 1 and sets ai/off, else 0. */
static int find_include(const char *name, int *ai, long *off)
{
    int a, m, s, fa = -1; long fo = -1;
    for (a = 0; a < nAR; a++)
        for (m = 0; m < AR[a].nmem; m++) {
            const char *mn = AR[a].mem[m].name; size_t L = strlen(mn); char base[64];
            if (L >= 2 && mn[L - 2] == '.' && (mn[L - 1] == 'o' || mn[L - 1] == 'O')) L -= 2;
            if (L > 63) L = 63;
            memcpy(base, mn, L); base[L] = 0;
            if (ci_eq(base, name)) { *ai = a; *off = AR[a].mem[m].off; return 1; }
        }
    for (a = 0; a < nAR; a++)
        for (s = 0; s < AR[a].nsym; s++)
            if (ci_eq(AR[a].sym[s].name, name)) {
                long o = AR[a].sym[s].off;
                if (!member_conflicts(a, o)) { *ai = a; *off = o; return 1; }
                if (fo < 0) { fa = a; fo = o; }
            }
    if (fo >= 0) { *ai = fa; *off = fo; return 1; }
    return 0;
}

/* force-include the members named by --include (IEWL INCLUDE) BEFORE autocall,
 * so the chosen runtime variant (e.g. @@CRT1) is the one linked and autocall
 * does not pull a conflicting one. */
static int do_includes(const char **incspec, int ninc)
{
    int n, ai, pk, dup; long off;
    for (n = 0; n < ninc; n++) {
        if (!find_include(incspec[n], &ai, &off)) {
            fprintf(stderr, "ld370: --include '%s' not found in any archive\n", incspec[n]);
            return 1;
        }
        for (pk = 0, dup = 0; pk < npulled; pk++)
            if (pulled[pk].ar == ai && pulled[pk].off == off) { dup = 1; break; }
        if (dup) continue;
        trace("  include: '%s' -> archive %d member @%ld", incspec[n], ai, off);
        if (pull_member(ai, off)) return 1;
    }
    return 0;
}

/* ---- emitter ---- */
/* load-module emit buffer -- grows on demand.  A single linked module can exceed
 * any fixed size (the old 4 MB static would SIGBUS on a large link); grow_arr
 * doubles as needed. */
static unsigned char *out = NULL;
static long olen = 0, ocap = 0;
static void emit(const unsigned char *b, long n) { out = grow_arr(out, &ocap, olen + n, 1); memcpy(out + olen, b, n); olen += n; }
static void emitb(int b) { out = grow_arr(out, &ocap, olen + 1, 1); out[olen++] = (unsigned char)b; }

/*
 * ld370 linkage-editor identification record.
 *
 *   80 15 02  product(10)  VV MM  YYDDDF  0HHMMSSF
 *
 * LDDATE=YYDDD and LDTIME=HHMMSS override the host clock for reproducible
 * tests.  Example: LDDATE=26223 LDTIME=220517.
 */
#define LD370_IDR_PROD "LD370"
/* The LKED IDR's version and modification level are the toolchain's own, from
 * VERSION -- they were a fixed 01 / 00, which a 1.2 tool still claimed (#807). */
static int idr_vv(void) { int v = 0; sscanf(CC370_VERSION, "%d", &v); return v % 100; }
static int idr_mm(void)
{
    int v = 0;
    int m = 0;
    sscanf(CC370_VERSION, "%d.%d", &v, &m);
    return m % 100;
}

static int decfield(const char *s, int n)
{
    int i, v = 0;
    for (i = 0; i < n; i++) {
        if (s[i] < '0' || s[i] > '9') return -1;
        v = v * 10 + (s[i] - '0');
    }
    return v;
}

/* LDDATE=YYDDD -> yy (2-digit) + ddd (day of year); 1 if the variable is set.
 * Malformed values are fatal rather than ignored: a test that believes it pinned
 * the clock and silently did not is worse than no pin at all. */
static int ld_lddate(int *yy, int *ddd)
{
    const char *ed = getenv("LDDATE");
    int v;
    if (!ed || !*ed) return 0;
    if (strlen(ed) != 5 || (v = decfield(ed, 5)) < 0 ||
        v % 1000 < 1 || v % 1000 > 366) {
        fprintf(stderr, "ld370: LDDATE must be YYDDD (e.g. 26223)\n");
        exit(2);
    }
    *yy = v / 1000; *ddd = v % 1000;
    return 1;
}
/* LDTIME=HHMMSS -> hh, mm, ss; 1 if the variable is set. */
static int ld_ldtime(int *hh, int *mm, int *ss)
{
    const char *et = getenv("LDTIME");
    int v;
    if (!et || !*et) return 0;
    if (strlen(et) != 6 || (v = decfield(et, 6)) < 0 ||
        v / 10000 > 23 || (v / 100) % 100 > 59 || v % 100 > 59) {
        fprintf(stderr, "ld370: LDTIME must be HHMMSS (e.g. 220517)\n");
        exit(2);
    }
    *hh = v / 10000; *mm = (v / 100) % 100; *ss = v % 100;
    return 1;
}

static void emit_lked_idr(void)
{
    unsigned char r[22];
    time_t now = time(NULL);
    struct tm *lt = localtime(&now);
    int yy, ddd, hh, mm, ss, i;
    size_t prodlen = strlen(LD370_IDR_PROD);

    if (!lt) {
        fprintf(stderr, "ld370: cannot obtain local time for LKED IDR\n");
        exit(2);
    }
    yy = (lt->tm_year + 1900) % 100;
    ddd = lt->tm_yday + 1;
    hh = lt->tm_hour; mm = lt->tm_min; ss = lt->tm_sec;

    ld_lddate(&yy, &ddd);
    ld_ldtime(&hh, &mm, &ss);

    memset(r, 0, sizeof r);
    r[0] = 0x80;
    r[1] = 0x15;
    r[2] = 0x82;   /* IDR, len-1, LKED|LASTIDR */
    for (i = 0; i < 10; i++) {
      r[3 + i] = (i < (int)prodlen) ? mvs_a2e(LD370_IDR_PROD[i]) : 0x40;
    }
    r[13] = (unsigned char)(((idr_vv() / 10) << 4) | (idr_vv() % 10));
    r[14] = (unsigned char)(((idr_mm() / 10) << 4) | (idr_mm() % 10));
    r[15] = (unsigned char)(((yy / 10) << 4) | (yy % 10));
    r[16] = (unsigned char)(((ddd / 100) << 4) | ((ddd / 10) % 10));
    r[17] = (unsigned char)(((ddd % 10) << 4) | 0x0f);
    r[18] = (unsigned char)(hh / 10);
    r[19] = (unsigned char)(((hh % 10) << 4) | (mm / 10));
    r[20] = (unsigned char)(((mm % 10) << 4) | (ss / 10));
    r[21] = (unsigned char)(((ss % 10) << 4) | 0x0f);
    emit(r, sizeof r);
    trace("  LKED-IDR:        22 bytes (%.10s V%02d M%02d, %02d%03d %02d:%02d:%02d)",
      LD370_IDR_PROD,
      idr_vv(), idr_mm(),
      yy, ddd, hh, mm, ss);
}

/* ============================================================================
 * IEBCOPY unloaded-PDS emitter
 *
 * Wraps the load-module member record stream into the sequential format an
 * IEBCOPY UNLOAD produces -- the transport for host->MVS install: a byte
 * stream IEBCOPY LOADs back into a real load library (mvsMF cannot write
 * RECFM=U PDS members directly, so we ship the unloaded image instead).
 *
 * Structure: COPYR1 (eye-catcher X'CA6D0F') + COPYR2 (source DEB/device
 * descriptors), then a sequence of CKD record images.  Each record image =
 *      F(1) MBBCCHHR(8: M BB CC HH R) KL(1) DL(2)  [+ KEY(KL)] + DATA(DL)
 * Layout:
 *   [328B env header]          COPYR1 + COPYR2                (echoed verbatim)
 *   [dir record]               count(KL=8,DL=256) + key FF*8 + 256B dir block
 *   [dir EOF]                  12 zero bytes (end-of-directory marker record)
 *   per member, per block:     count(KL=0, DL=blocklen, MBBCCHHR) + DATA
 *   per member:  a DL=0 EOF record ends the member.
 *                Single member: one block per track (R=1).  Several members:
 *                records pack CONTIGUOUSLY (R incrementing along each track),
 *                the EOF being the next record in the sequence -- the layout a
 *                real IEBCOPY unload produces (oracle e2e2.iebcopy-unload.bin).
 *                Members in directory (name-sorted) order; the load is
 *                directory-driven (each member found via its directory TTR).
 *
 * Field classes (advisor reframe -- this is synthesis, not byte-identity to a
 * member function): COPYR1/COPYR2, device geometry (CC=0x8d) and the base R
 * (0x0c) are *environment* and echoed from a known-good unload; member name,
 * block split, R sequence, DL and the directory TTRs are *member-derived* and
 * built here.  v1 validates by host byte-identity to e2e.iebcopy-unload.bin;
 * the real oracle is IEBCOPY LOAD + run on MVS.
 * ==========================================================================*/

/* The COPYR1 + COPYR2 template is mvs_unload_env_hdr in common/mvs370: byte for
 * byte the same image xmit370 echoes, so it lives in one place. */

/* PDS2 directory user-data (24B), echoed template.  build_userdata() overlays
 * the computed first-text TTR.  TODO(generalise): compute the module
 * attributes (PDS2ATR), entry point (PDS2EPA) and total length (PDS2STOR) from
 * the member's CESD/control records per the IHAPDS layout, instead of echoing
 * this one member's values. */
/* ud[8] = PDS2ATR1 is 03 -- EXEC|1BLK, neither RENT nor REUS -- IEWL's own
 * default: HEWLFINT clears the attribute bytes before PARM processing, and a
 * plain IEWL link lists ATTR 03F2 under IEHLIST (mvsdev 2026-09-23).  It was C3
 * (RENT+REUS) until cc370#100, so every module claimed reentrancy nobody had
 * declared -- and httpd shares one copy of a RENT module between concurrent
 * requests (CDUSE 3 on mvsdev, 2026-10-04) while cc370 keeps writable statics
 * in the CSECT.  RENT/REUS/REFR are now asked for with --rent/--reus/--refr,
 * which mbt passes from project.toml. */
static const unsigned char unload_userdata[24] = {
    0x00, 0x00, 0x11, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03, 0xf2, 0x00, 0x00,
    0x08, 0x00, 0x08, 0x00, 0x00, 0x00, 0x88, 0x00, 0x00, 0x01, 0x00, 0x00 };

/* echoed environment: cylinder of the source PDS data extent (= UDEBX extent
 * start in the env header) and the base record number on its first track (the
 * source PDS reserved R=1..0x0b for directory blocks before member data). */
#define UNLOAD_FIRST_R  0x0c
/* Multi-member contiguous packing must respect the REAL 3350 track geometry, not the
 * BLKSIZE.  A 3350 track holds 19069 data bytes, and each record costs ~185 bytes of
 * gap+count overhead beyond its data (the 12-byte unload count field is NOT that
 * cost).  Packing by BLKSIZE/12-overhead over-packed tracks with many small records
 * (50+ records / 24 KB onto a 19 KB track) -> physically-impossible geometry that
 * program FETCH's channel program rejects with S106-0F (RCIOERR) even though BPAM
 * can still read the member.  Real IEBCOPY packs to this density (oracle e2e2: ~12
 * records/track, valid, fetches fine); single-member one-block-per-track also fetches
 * fine -- only the over-dense multi-member tracks fail. */
/* UDEBX (DEB data extent) fields within the 328-byte env header, patched when a
 * member needs more than one cylinder of tracks. */

/* write a 12-byte CKD count image: F + MBBCCHHR(M,BB,CC,HH,R) + KL + DL */
/* one physical block of a load-module member */
struct lmblock { long off, len; int is_text; int tt, r; };  /* tt,r assigned in emit_unload */
/* a member to be unloaded */
struct umember {
    unsigned char name[8];
    const unsigned char *bytes; long len;
    struct lmblock *blk; int nblk;   /* allocated by split_member; free after emit */
    int first_tt, first_r;   /* relative (track, record) of the member's first block -> directory TTR */
    int text_tt, text_r;     /* relative (track, record) of the first text block   -> PDS2TTRT */
    int eof_tt, eof_r;       /* relative (track, record) of the member's DL=0 EOF record */
    long entry, modlen;   /* PDS2EPA / PDS2STOR for the dir entry; <0 = echo template */
    int have_src_ud;         /* 1 if src_ud holds the member's real PDS2 user-data... */
    unsigned char src_ud[24];/* ...captured from a -iebcopy input (--pack); preserves AC,
                              * RENT/REUS/REFR/... that the bare member cannot carry */
    struct ualias *alias; int nalias;   /* alias directory entries naming this member */
};

/* An alias of a member (#466): a second directory entry with the member's TTR,
 * the alias bit, and the IHAPDS alias section.  entry is the alias's own
 * PDS2EPA -- IEWL gives an ALIAS that names an external symbol of the module
 * that symbol's address, and any other ALIAS the member's entry point
 * (MVSCE-LAB JOB01367: ALT2 -> X'14', RX1 -> X'10').  src_ud holds the entry's
 * 34 bytes when it came from a -iebcopy input (--pack). */
#define ALIAS_UD_LEN 34      /* basic 21 + PDSS02 11 (PDS2EPM, PDS2MNM) + APF 2 */
struct ualias {
    unsigned char name[8];
    long entry;
    int have_src_ud;
    unsigned char src_ud[ALIAS_UD_LEN];
};

/* Split a load-module member byte stream into its physical blocks (the records
 * a loader/IEWFETCH would see).  Record types by byte 0:
 *   X'20' CESD  -> 8-byte header + ESD bytes (count at off 6)
 *   X'80' IDR   -> length = byte 1 + 1
 *   high nibble 0 (control/RLD): 16 + ID-list(off 4) + RLD bytes(off 6);
 *                 if the TXT bit (X'01') is set a pure-text record of length
 *                 (off 14) follows as its OWN block.
 * Returns block count, or -1 on an unrecognised record. */
static int split_member(const unsigned char *m, long n, struct lmblock **out)
{
    int k = 0, cap = 256;
    struct lmblock *b = malloc(cap * sizeof *b);
    *out = NULL;
    if (!b) return -1;
#define ADDBLK(O, L, T) do {                                          \
        if (k >= cap) { cap *= 2; b = realloc(b, cap * sizeof *b);    \
                        if (!b) return -1; }                          \
        b[k].off = (O); b[k].len = (L); b[k].is_text = (T); k++;      \
    } while (0)
    {
        struct lmod_iter it;
        struct lmod_item r;
        int rc;
        lmod_iter_init(&it, m, n);
        while ((rc = lmod_iter_next(&it, &r)) == 1)
            ADDBLK(r.off, r.len, r.kind == LMOD_TEXT);
        if (rc < 0) { free(b); return -1; }   /* SYM/scatter: not produced by us */
    }
#undef ADDBLK
    *out = b;
    return k;
}

/* Total module storage (PDS2STOR) recovered from an already-linked member's
 * record stream -- needed by --pack, which reads bare .lm members and has no
 * link-time modlen.  A load module's CESD records (always first) carry every
 * section's final addr + length; the module spans 0..max(addr+len), and the
 * single-link path stores roundup8 of that (== roundup8(running)).  SD(0x00),
 * PC(0x04) and CM(0x05) are the section types that reserve storage. */
static int modlen_cesd(const struct lmod_esd *e, void *ctx)
{
    long *maxend = ctx;
    /* The low nibble: this used to test the whole byte, which under-reports the
     * module length for any member whose CESD kept its edit-time control bits
     * -- IEANUC01 would have come back 0, its whole nucleus being X'20' over an
     * SD.  See LMOD_ESD_FLAGS in obj370.h (#372). */
    if (obj_is_section(e->type)) {
        long end = e->addr + e->len;
        if (end > *maxend) *maxend = end;
    }
    return 1;
}

/* A bare member's entry point (#850): the address of a section or LR named
 * WANT in its own CESD.  The member carries no directory, but the CESD holds
 * every name the link gave an address -- @@CRT0 among them, wherever autocall
 * put it.  Returns the number of entries with that name. */
struct entry_find { unsigned char want[8]; long addr; int hits; };
static int entry_cesd(const struct lmod_esd *e, void *ctx)
{
    struct entry_find *f = ctx;
    if ((obj_is_section(e->type) || e->type == 0x03) && !memcmp(e->name, f->want, 8)) {
        f->addr = e->addr; f->hits++;
    }
    return 1;
}
static int member_entry(const unsigned char *m, long n, const char *want, long *addr)
{
    struct entry_find f;
    member_name(f.want, want); f.addr = 0; f.hits = 0;
    lmod_cesd_walk(m, n, entry_cesd, &f);
    *addr = f.addr;
    return f.hits;
}

/* --pack: the entry of a bare member, from --entry NAME or @@CRT0 in its
 * CESD; *from says which, for the warning.  Non-zero: refused (#850). */
static int bare_entry(const unsigned char *buf, long n, const char *file, const char *entryname,
                      long *entry, const char **from)
{
    const char *want = entryname ? entryname : "@@CRT0";
    long ea = 0;
    int hits = member_entry(buf, n, want, &ea);
    if (!hits && entryname) {
        fprintf(stderr, "ld370: --pack: --entry %s is not in the CESD of '%s'\n", entryname, file);
        return 1;
    }
    if (hits > 1) {
        fprintf(stderr, "ld370: --pack: '%s' names %s %d times in its CESD; the entry is ambiguous\n",
                file, want, hits);
        return 1;
    }
    *entry = ea;
    if (!hits) *from = "no @@CRT0 in its CESD";
    else if (entryname) *from = "--entry";
    else *from = "@@CRT0";
    return 0;
}
/* --entry names a BARE member's entry; a -iebcopy member keeps its own. */
static void warn_entry_iebcopy(const char *file, const char *entryname)
{
    if (entryname)
        fprintf(stderr, "ld370: warning: --entry does not apply to '%s'; a -iebcopy member "
                        "keeps the entry its directory holds\n", file);
}

static long member_modlen(const unsigned char *m, long n)
{
    long maxend = 0;
    lmod_cesd_walk(m, n, modlen_cesd, &maxend);
    return roundup8(maxend);
}

/* Reconstruct a umember from a SINGLE-member IEBCOPY unload -- the self-describing
 * form `ld370 -o X -iebcopy` writes.  Unlike a bare .lm, this carries the real
 * PDS2 entry point + module length in its directory, so --pack recovers BOTH
 * (the bare-.lm path can only recompute modlen, never the entry).  On success
 * sets m->name/bytes/len/entry/modlen (m->bytes is freshly malloc'd; the caller
 * frees it) and returns 0.  Returns -2 for a multi-member unload, -1 for a
 * malformed one, -3 on OOM. */
static int read_iebcopy_member(const unsigned char *u, long ulen, struct umember *m)
{
    long p = MVS_ENV_HDR_LEN, blen;                                 /* skip COPYR1 + COPYR2 */
    const unsigned char *e, *ud, *mainent = NULL; int nhw, nent = 0, done = 0;
    unsigned char *buf;
    if (ulen < MVS_ENV_HDR_LEN + 12 + 8 + 256 + 12) return -1;
    if (u[p + 9] != 8 || mvs_be16(u + p + 10) != 256) return -1;   /* directory record */
    /* Walk every directory block.  A single-member unload holds exactly one entry
     * WITHOUT the alias bit -- the member -- plus any number of alias entries
     * carrying its TTR (#466); they may sort before it (ACA < ACM) and spill into
     * further blocks.  Anything else is a library of several members. */
    m->nalias = 0; m->alias = NULL;
    while (!done && p + 12 + 8 + 256 <= ulen && u[p + 9] == 8 && mvs_be16(u + p + 10) == 256) {
        const unsigned char *dir = u + p + 20; int used = mvs_be16(dir), q = 2;
        if (used > 256) return -1;
        while (q + 12 <= used) {
            if (dir[q] == 0xFF) { done = 1; break; }        /* end-of-directory terminator */
            e = dir + q; nhw = e[11] & 0x1F; nent++;
            if (!(e[11] & 0x80)) {
                if (mainent) return -2;                     /* a second member -> multi-member */
                mainent = e;
            }
            q += 12 + nhw * 2;
        }
        p += 12 + 8 + 256;
    }
    if (!mainent || !done) return -1;                       /* need one real entry, terminated */
    if (p + 12 > ulen) return -1;
    p += 12;                                                /* the EOD marker */
    if (nent > 1) {
        m->alias = calloc((size_t)(nent - 1), sizeof *m->alias);
        if (!m->alias) return -3;
    }
    {   /* second pass over the same blocks: collect the aliases */
        long q0 = MVS_ENV_HDR_LEN; int fin = 0;
        while (!fin) {
            const unsigned char *dir = u + q0 + 20; int used = mvs_be16(dir), q = 2;
            while (q + 12 <= used) {
                if (dir[q] == 0xFF) { fin = 1; break; }
                e = dir + q; nhw = e[11] & 0x1F;
                if (e[11] & 0x80) {
                    struct ualias *a = &m->alias[m->nalias];
                    if (memcmp(e + 8, mainent + 8, 3)) {    /* an alias of some OTHER member */
                        free(m->alias); m->alias = NULL; m->nalias = 0; return -2;
                    }
                    memcpy(a->name, e, 8);
                    a->entry = mvs_be24(e + 12 + 15);       /* its own PDS2EPA */
                    if (nhw * 2 == ALIAS_UD_LEN) {
                        memcpy(a->src_ud, e + 12, ALIAS_UD_LEN); a->have_src_ud = 1;
                    }
                    m->nalias++;
                }
                q += 12 + nhw * 2;
            }
            q0 += 12 + 8 + 256;
        }
    }
    e = mainent; ud = e + 12; nhw = e[11] & 0x1F;
    memcpy(m->name, e, 8);
    m->modlen = mvs_be24(ud + 10);                          /* PDS2STOR (total storage) */
    m->entry  = mvs_be24(ud + 15);                          /* PDS2EPA  (entry point)   */
    /* Capture the WHOLE 24-byte PDS2 user-data so the re-packed directory keeps
     * every member-intrinsic attribute -- AC (PDSAPFAC), RENT/REUS/REFR/OVLY/...
     * (PDS2ATR1/2), FTBL etc. -- not just entry+modlen.  build_userdata then only
     * re-stamps PDS2TTRT (the one field that moves when the member is re-laid-out).
     * These attributes are NOT in the member records, only here. */
    if (nhw >= 12) { memcpy(m->src_ud, ud, 24); m->have_src_ud = 1; }
    buf = malloc((size_t)(ulen > 0 ? ulen : 1));
    if (!buf) { free(m->alias); m->alias = NULL; m->nalias = 0; return -3; }
    blen = 0;
    while (p + 12 <= ulen) {                            /* member data records until DL=0 */
        int kl = u[p + 9]; long dl = mvs_be16(u + p + 10);
        p += 12;
        if (dl == 0) break;                            /* member EOF */
        memcpy(buf + blen, u + p + kl, (size_t)dl); blen += dl;
        p += kl + dl;
    }
    m->bytes = buf; m->len = blen;
    return 0;
}

/* build the 24-byte PDS2 user-data for a member: echo template, overlay the
 * computed first-text TTR (relative track 0, record text_r). */
static void build_userdata(unsigned char ud[24], const struct umember *m)
{
    /* --pack from a -iebcopy: the input directory already has the member's real,
     * complete PDS2 user-data (entry, modlen, AC, RENT/REUS/REFR/...).  Keep it
     * verbatim and only re-stamp PDS2TTRT, the one field that depends on where
     * the member is laid out in the (possibly multi-member) output. */
    if (m->have_src_ud) {
        memcpy(ud, m->src_ud, 24);
        mvs_put16(ud, m->text_tt); ud[2] = (unsigned char)m->text_r;   /* PDS2TTRT */
        return;
    }
    memcpy(ud, unload_userdata, 24);
    mvs_put16(ud, m->text_tt); ud[2] = (unsigned char)m->text_r;   /* PDS2TTRT = (text_tt, text_r) */
    if (m->modlen >= 0) {                                     /* computed from the link */
        long ftbl = m->modlen, origin = 0; int j, ntext = 0, have_rld = 0, first_text = -1;
        for (j = 0; j < m->nblk; j++) {
            if (m->blk[j].is_text) {                         /* PDS2FTBL = length of the FIRST text */
                if (first_text < 0) { first_text = j; ftbl = m->blk[j].len; }
                ntext++;                                     /* record, not the whole module -- they */
            } else if (m->bytes[m->blk[j].off] & 0x02)       /* coincide only for a 1-text module */
                have_rld = 1;                                /* a control/RLD record carrying RLD items */
        }
        if (first_text > 0) {                                /* control record precedes the first text */
            long co = m->blk[first_text - 1].off;            /* its CCW load address (off 9-11) = origin */
            origin = ((long)m->bytes[co + 9] << 16) | (m->bytes[co + 10] << 8) | m->bytes[co + 11];
        }
        mvs_put24(ud + 10, m->modlen);                           /* PDS2STOR (total storage) */
        mvs_put16(ud + 13, (int)ftbl);                           /* PDS2FTBL (first text block len) */
        /* PDS2ATR1/2: the template is from a single-text, no-RLD, origin=0,
         * entry=0 module.  Recompute the per-module flags so multi-text / RLD /
         * non-zero-entry modules are described truthfully -- PDS21BLK left set on
         * a multi-block module makes program fetch take the single-block load
         * path and load ONLY the first text block (-> S0C1 past it).  Keep
         * RENT/REUS/EXEC (ATR1) and FLVL/LEF (ATR2) from the template. */
        ud[8] = (unsigned char)((ud[8] & ~0x01)              /* PDS21BLK: one text block AND no RLD */
                 | ((ntext == 1 && !have_rld) ? 0x01 : 0));
        ud[9] = (unsigned char)((ud[9] & ~(0x10 | 0x40 | 0x20))
                 | (have_rld ? 0 : 0x10)                     /* PDS2NRLD: no RLD items */
                 | (origin == 0 ? 0x40 : 0)                  /* PDS2ORG0: first-text origin is zero */
                 | (m->entry == 0 ? 0x20 : 0));              /* PDS2EP0:  entry point is zero */
    }
    if (m->entry >= 0)
        mvs_put24(ud + 15, m->entry);                            /* PDS2EPA (entry point) */
    /* APF section (IHAPDS PDSAPF), valid because PDS2FTB1 PDSAPFLG (ud[18] bit4,
     * 0x88 in the template) is set: PDSAPFCT = length of the AC in bytes (1),
     * PDSAPFAC = the authorization code (SETCODE AC(n)).  Leaving PDSAPFCT 0 with
     * PDSAPFLG set is malformed -- the directory shows AC '??'.  The entry point
     * lives at PDS2EPA (ud+15), NOT here, so writing the AC does not re-authorize
     * by accident (the bug 7a49c29d guarded against). */
    ud[21] = 1; ud[22] = (unsigned char)apfcode; ud[23] = 0;

    /* PDS2ATR1 attributes, applied like --ac to the freshly built module (a --pack
     * of a pre-built -iebcopy returned above, keeping the member's own attributes
     * set at ITS build).  The default is neither since cc370#100; the set-flags
     * stay orthogonal (see set_rent above): IEWL's RENT is --rent --reus.
     * --norent/--noreus clear, and are kept so a build that states both
     * directions links the same under either default. */
    if (no_rent) ud[8] = (unsigned char)(ud[8] & ~0x80);     /* clear PDS2RENT */
    if (no_reus) ud[8] = (unsigned char)(ud[8] & ~0x40);     /* clear PDS2REUS */
    if (set_rent) ud[8] = (unsigned char)(ud[8] | 0x80);     /* set PDS2RENT */
    if (set_reus) ud[8] = (unsigned char)(ud[8] | 0x40);     /* set PDS2REUS */
    if (set_refr) ud[9] = (unsigned char)(ud[9] | 0x01);     /* set PDS2REFR -- ATR2 */
}

/* The 34-byte user data of an alias entry, from its member's finished 24.
 * Layout measured on IEWL's own output (MVSCE-LAB JOB01367): the member's basic
 * section with PDS2EPA replaced by the alias's entry, then the IHAPDS alias
 * section -- PDS2EPM (the member's entry) and PDS2MNM (the member's name) --
 * then the APF section with NO pad byte (21 + 11 + 2 = 34; the member's 24 carry
 * one pad byte after APF).  An alias read from a -iebcopy input keeps its own
 * bytes, re-stamping only what the layout moves (PDS2TTRT) and the member name,
 * which a --pack NAME= may have changed. */
static void build_alias_userdata(unsigned char aud[ALIAS_UD_LEN],
                                 const unsigned char mud[24],
                                 const struct umember *m, const struct ualias *a)
{
    if (a->have_src_ud) {
        memcpy(aud, a->src_ud, ALIAS_UD_LEN);
        memcpy(aud, mud, 3);                                  /* PDS2TTRT = the member's */
        memcpy(aud + 24, m->name, 8);                         /* PDS2MNM */
        return;
    }
    memcpy(aud, mud, 21);                                     /* basic section */
    mvs_put24(aud + 15, a->entry);                            /* PDS2EPA: the alias's entry */
    memcpy(aud + 21, mud + 15, 3);                            /* PDS2EPM: the member's entry */
    memcpy(aud + 24, m->name, 8);                             /* PDS2MNM */
    memcpy(aud + 32, mud + 21, 2);                            /* APF: PDSAPFCT, PDSAPFAC */
}

/* One directory entry of the output library: a member (ai < 0) or one of its
 * aliases.  Entries are laid out in ascending EBCDIC name order and assigned to
 * 256-byte directory blocks by BYTES, not by count: an alias entry is 46 bytes
 * against a member's 36, so the old "7 per block" was only right while every
 * entry was a member.  IEWL's library (JOB01367) holds 6 entries in its first
 * block (248 of 256 bytes) because the 7th, an alias, would not fit. */
struct dent { const unsigned char *name; int mi, ai, blk; };

static int dent_len(const struct dent *d) { return d->ai < 0 ? 12 + 24 : 12 + ALIAS_UD_LEN; }

/* Build the sorted entry list for mem[] and assign each entry its directory
 * block; *ndb gets the block count.  The FF terminator (12 bytes) goes into the
 * last block, or into a block of its own when it does not fit -- which for
 * uniform 36-byte entries is the old 7/7/.../n+FF layout exactly (CBT571 XFASM
 * oracle: 7/7/2).  Shared by emit_unload and unload_size, so the size the buffer
 * is allocated to and the bytes written cannot drift apart.  Returns the entry
 * list (caller frees) and its length via *nd, or NULL with a message on a
 * duplicate name or out of memory. */
static struct dent *dir_layout(struct umember *mem, int nmem, int *nd, int *ndb)
{
    int n = nmem, i, j, k, blk = 0, used = 2;
    struct dent *d;
    for (i = 0; i < nmem; i++) n += mem[i].nalias;
    d = malloc((size_t)(n > 0 ? n : 1) * sizeof *d);
    if (!d) { fprintf(stderr, "ld370: out of memory for the directory\n"); return NULL; }
    for (i = 0, k = 0; i < nmem; i++) {
        d[k].name = mem[i].name; d[k].mi = i; d[k].ai = -1; k++;
        for (j = 0; j < mem[i].nalias; j++) {
            d[k].name = mem[i].alias[j].name; d[k].mi = i; d[k].ai = j; k++;
        }
    }
    for (i = 1; i < n; i++) {                              /* insertion sort by name */
        struct dent t = d[i];
        for (j = i; j > 0 && memcmp(d[j - 1].name, t.name, 8) > 0; j--) d[j] = d[j - 1];
        d[j] = t;
    }
    for (i = 1; i < n; i++)
        if (!memcmp(d[i - 1].name, d[i].name, 8)) {
            fprintf(stderr, "ld370: '%s' names two directory entries (a member or alias "
                            "may appear only once in a library)\n", mvs_nm(d[i].name));
            free(d); return NULL;
        }
    for (i = 0; i < n; i++) {
        if (used + dent_len(&d[i]) > 256) { blk++; used = 2; }
        d[i].blk = blk; used += dent_len(&d[i]);
    }
    if (used + 12 > 256) blk++;                            /* the FF terminator's own block */
    *nd = n; *ndb = blk + 1;
    return d;
}

/* COPYR1 logical-record length within the 328-byte env header (COPYR2 is the
 * remaining 276). IEBCOPY/TRANSMIT writes COPYR1 and COPYR2 as separate
 * records (confirmed by IDCAMS PRINT of a real unload). */

/* Emit the IEBCOPY unloaded image of one-or-more members into o[]; return the
 * byte length.  If bounds!=NULL, fill the 4 logical-record end offsets the
 * unload is split into when transmitted: COPYR1, COPYR2, directory(+EOD),
 * member-data(+EOM) -- the 4 data records of the XMIT payload.
 * Single member: device-agnostic one block per track (a block <= UBLKSIZE fits
 * any target DASD track, so the image loads regardless of the end-user's device;
 * 3.8j IEBCOPY writes RECFM=U blocks as-is + relocates TTRs, it has no COPYMOD).
 * Several members: contiguous packing (R incrementing along each track), the
 * layout a real IEBCOPY unload produces -- the only layout RECV370 reloads.
 * One directory block. */
static long emit_unload(unsigned char *o, struct umember *mem, int nmem, long *bounds)
{
    long p = 0; int i, j, ntracks;
    unsigned char dir[256]; long used;

    /* PDS directory entries must be in ascending EBCDIC name order; sort the
     * members once so both the directory and the data area agree (insertion
     * sort -- nmem is small). */
    for (i = 1; i < nmem; i++) {
        struct umember t = mem[i];
        for (j = i; j > 0 && memcmp(mem[j - 1].name, t.name, 8) > 0; j--)
            mem[j] = mem[j - 1];
        mem[j] = t;
    }

    /* Guard: a pre-built member block larger than the declared library BLKSIZE
     * cannot be reloaded (it would not fit one PDS block) -- the silent path to a
     * deploy-time sizing abend.  --pack does not re-split, and mbt's SHA256 stamps
     * skip rebuilding unchanged .c, so a member built at a larger --blocksize is the
     * likely first-deploy state, not a corner case.  Refuse on the host instead. */
    for (i = 0; i < nmem; i++)
        for (j = 0; j < mem[i].nblk; j++)
            if (mem[i].blk[j].len > src_blksize) {
                fprintf(stderr, "ld370: member '%s' has a %ld-byte block > --blocksize "
                        "%ld; rebuild it with a matching --blocksize\n",
                        mvs_nm(mem[i].name), mem[i].blk[j].len, src_blksize);
                return -1;
            }

    memcpy(o + p, mvs_unload_env_hdr, MVS_ENV_HDR_LEN);                 /* COPYR1 + COPYR2 */
    /* Stamp the runtime BLKSIZE into the echoed COPYR1: off 6 = library BLKSIZE
     * (== INMR02#1 INM_BLKSZ, the target lib), off 14 = unloaded-PS BLKSIZE
     * (== INMR02#2 INM_BLKSZ).  Both confirmed against real oracles: e2e 3350/19069,
     * CBT 3380/6144 (off6 == INMR02#1, off14 == INMR02#2).  The template baked 19069
     * at both; off 14 was a latent skew (its INMR02#2 already declared MINBLK). */
    mvs_put16(o + p + MVS_XC1BLKSZ, (int)src_blksize);
    mvs_put16(o + p + MVS_XC1TBLKS, (int)UNLOAD_BLKSIZE);
    p += MVS_ENV_HDR_LEN;
    if (bounds) { bounds[0] = MVS_COPYR1_LEN; bounds[1] = MVS_ENV_HDR_LEN; }

    /* Assign each block (and each member's DL=0 EOF) a relative (track, record).
     *  - single member (validated, device-agnostic): ONE block per track at R=1
     *    (track_cap 0 => every record forces a new track).  A block <= UBLKSIZE
     *    fits any DASD track, so a big multi-track member loads regardless of the
     *    end-user's device.
     *  - several members (a library): pack records CONTIGUOUSLY, R incrementing
     *    along each track, as a real IEBCOPY unload does (oracle
     *    e2e2.iebcopy-unload.bin: both members + EOFs share one track, R 7..18).
     *    The per-member EOF is the next record in the R-sequence, NOT its own
     *    track, and the directory TTR / PDS2TTRT carry the real R.  A member that
     *    fills a track wraps to R=1 on the next (multi-track-multi-member is coded
     *    here but only the single-track case is validated on MVS).
     *    NOTE: the operative multi-member fix was the XMIT per-member VS framing
     *    in emit_xmit (a member packed behind another's EOF in one VS record was
     *    lost on reload).  This contiguous layout is oracle-faithful and was
     *    validated ALONGSIDE that transport fix; it was not isolated as strictly
     *    necessary vs one-block-per-track, but it matches what IEBCOPY writes. */
    {
        /* track_cap/cost model in REAL 3350 bytes (MVS_TRK_OVH_3350 + data per record),
         * NOT unload bytes (12 + data) -- so a track never claims more records than a
         * 3350 physically holds.  Single member: 0 => one block per track. */
        long track_cap = (nmem == 1) ? 0 : MVS_TRK_PACK_CAP_3350;
        int tt = 0, r = 1; long trkbytes = 0;
        for (i = 0; i < nmem; i++) {
            int sawtext = 0;
            mem[i].first_tt = tt; mem[i].first_r = r;       /* defaults (nblk==0) */
            mem[i].text_tt = tt; mem[i].text_r = r;
            for (j = 0; j < mem[i].nblk; j++) {
                long need = MVS_TRK_OVH_3350 + mem[i].blk[j].len;   /* real 3350 track cost */
                if (r > 1 && trkbytes + need > track_cap) { tt++; r = 1; trkbytes = 0; }
                if (j == 0) {                               /* member's first block (post-wrap) */
                    mem[i].first_tt = tt; mem[i].first_r = r;
                    mem[i].text_tt = tt; mem[i].text_r = r;
                }
                mem[i].blk[j].tt = tt; mem[i].blk[j].r = r;
                if (mem[i].blk[j].is_text && !sawtext) {
                    mem[i].text_tt = tt; mem[i].text_r = r; sawtext = 1;
                }
                r++; trkbytes += need;
            }
            if (r > 1 && trkbytes + MVS_TRK_OVH_3350 > track_cap) { tt++; r = 1; trkbytes = 0; }
            mem[i].eof_tt = tt; mem[i].eof_r = r;           /* DL=0 EOF = next record */
            r++; trkbytes += MVS_TRK_OVH_3350;
        }
        ntracks = tt + 1;                                   /* highest relative track used + 1 */
    }

    /* grow the UDEBX data extent to span every track used (incl. each member's
     * EOF track), in whole cylinders, so the fake-DEB TTR<->MBBCCHHR conversion
     * stays valid. */
    mvs_udebx_extent(o, ntracks);

    /* directory: name-sorted entries -- members and their aliases -- split across
     * 256-byte PDS directory blocks by dir_layout().  Each block is one CKD record
     * count(0,0,0,KL=8,DL=256) + key + 256B; key = the high name in the block,
     * FF*8 on the last block, which also carries the FF end-of-directory
     * terminator.  Matches a real IEBCOPY UNLOAD: the CBT571 XFASM oracle (7/7/2
     * member entries, keys IFOX06/IFOX51/FF, all dir records at MBBCCHHR 0) and
     * IEWL's library with aliases (JOB01367: 6 + 1 entries, used 248 / 60, keys
     * RX1 / FF).  Was a single fixed dir[256] that overflowed at the 7th member
     * (>6 entries + terminator) -> SIGABRT. */
    {
        int nd, ndb, b, k = 0;
        struct dent *d = dir_layout(mem, nmem, &nd, &ndb);
        if (!d) return -1;
        for (b = 0; b < ndb; b++) {
            int last = (b == ndb - 1);
            const unsigned char *hiname = NULL;
            memset(dir, 0, sizeof dir);
            used = 2;
            for (; k < nd && d[k].blk == b; k++) {
                const struct umember *m = &mem[d[k].mi];
                unsigned char *e = dir + used, mud[24];
                memcpy(e, d[k].name, 8);
                mvs_put16(e + 8, m->first_tt);
                e[10] = (unsigned char)m->first_r;           /* TTR = the member's (first_tt, first_r) */
                build_userdata(mud, m);
                if (d[k].ai < 0) {
                    e[11] = 0x2c;                            /* alias=0, 1 TTR, 12 halfwords user data */
                    memcpy(e + 12, mud, 24);
                } else {
                    e[11] = 0x80 | 0x20 | (ALIAS_UD_LEN / 2);   /* X'B1': alias, 1 TTR, 17 halfwords */
                    build_alias_userdata(e + 12, mud, m, &m->alias[d[k].ai]);
                }
                used += dent_len(&d[k]);
                hiname = d[k].name;
            }
            if (last) { memset(dir + used, 0xff, 8); used += 12; }   /* FF end-of-dir terminator */
            mvs_put16(dir, (int)used);
            mvs_put_count(o + p, 0, 0, 0, 8, 256); p += 12;              /* dir block record */
            if (last || !hiname) memset(o + p, 0xff, 8);             /* key = high values */
            else memcpy(o + p, hiname, 8);                           /* key = high name in block */
            p += 8;
            memcpy(o + p, dir, 256); p += 256;
        }
        free(d);
        memset(o + p, 0, 12); p += 12;                               /* end-of-directory marker */
    }
    if (bounds) bounds[2] = p;                          /* directory blocks + EOD marker */

    /* member data: one CKD record image per physical block at its assigned
     * relative (track, record) -- CC = MVS_UNLOAD_DATA_CC + tt/MVS_TRKPERCYL_3350,
     * HH = tt%MVS_TRKPERCYL_3350.  Single member: one block per track, R=1.
     * Several members: contiguous, R incrementing along each track. */
    for (i = 0; i < nmem; i++) {
        for (j = 0; j < mem[i].nblk; j++) {
            long bl = mem[i].blk[j].len;
            int tt = mem[i].blk[j].tt, r = mem[i].blk[j].r;
            mvs_put_count(o + p, MVS_UNLOAD_DATA_CC + tt / MVS_TRKPERCYL_3350,
                      tt % MVS_TRKPERCYL_3350, r, 0, (int)bl); p += 12;
            memcpy(o + p, mem[i].bytes + mem[i].blk[j].off, bl); p += bl;
        }
        /* per-member DL=0 EOF -- the on-disk end of file ends the member on
         * reload (IEBRSAM sets RDEOF).  The next member's data continues the
         * R-sequence (contiguous); directory exhaustion stops the load after the
         * last member (IEBDSCPY), so no extra trailer is needed. */
        mvs_put_count(o + p, MVS_UNLOAD_DATA_CC + mem[i].eof_tt / MVS_TRKPERCYL_3350,
                  mem[i].eof_tt % MVS_TRKPERCYL_3350, mem[i].eof_r, 0, 0); p += 12;
    }
    if (bounds) bounds[3] = p;                          /* member data + per-member EOF */
    return p;
}

/* Split each member, emit the unloaded image of all of them and write it to
 * path.  mem[].name/.bytes/.len must be set by the caller. Returns 0 on ok. */
/* Exact byte size emit_unload() writes for these (already split_member'd) members:
 * env header + directory blocks + EOD marker + per-block (12B count + data) + per-
 * member DL=0 EOF.  write_unload_mem / write_xmit malloc to this instead of a fixed
 * 4 MB buffer -- a multi-member test pack can be tens of MB (45 modules ~= 15.5 MB),
 * which overran the old static and SIGBUS'd. */
static long unload_size(struct umember *mem, int nmem)
{
    long sz = (long)sizeof mvs_unload_env_hdr + 12;   /* env header (328) + EOD marker */
    int nd, ndb, i, j;
    struct dent *d = dir_layout(mem, nmem, &nd, &ndb);   /* the layout emit_unload writes */
    if (!d) return -1;
    free(d);
    sz += (long)ndb * (12 + 8 + 256);             /* directory blocks (count12 + key8 + 256B) */
    for (i = 0; i < nmem; i++) {
        for (j = 0; j < mem[i].nblk; j++) sz += 12 + mem[i].blk[j].len;
        sz += 12;                                 /* per-member DL=0 EOF */
    }
    return sz;
}

static int write_unload_mem(const char *path, struct umember *mem, int nmem)
{
    unsigned char *unl; long ulen; FILE *f; int i;

    for (i = 0; i < nmem; i++) {
        mem[i].nblk = split_member(mem[i].bytes, mem[i].len, &mem[i].blk);
        if (mem[i].nblk < 0) {
            fprintf(stderr, "ld370: cannot split member '%s' (unknown record)\n", mvs_nm(mem[i].name));
            return 1;
        }
        trace("=== unload: member '%s', %d block(s), %ld bytes ===",
              mvs_nm(mem[i].name), mem[i].nblk, mem[i].len);
    }
    ulen = unload_size(mem, nmem);                          /* <0: the directory was refused */
    if (ulen < 0) { for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; } return 1; }
    unl = malloc((size_t)(ulen + 64));                      /* +64 paranoia margin */
    if (!unl) { fprintf(stderr, "ld370: out of memory for unload image\n");
                for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; } return 1; }
    ulen = emit_unload(unl, mem, nmem, NULL);
    if (ulen < 0) { free(unl); for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; } return 1; }
    f = fopen(path, "wb");
    if (!f) { fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno)); free(unl); for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; } return 1; }
    fwrite(unl, 1, (size_t)ulen, f);
    fclose(f);
    free(unl);
    for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; }
    trace("=== done: wrote %ld-byte unloaded image (%d member%s) to %s ===",
          ulen, nmem, nmem == 1 ? "" : "s", path);
    return 0;
}

/* convenience: unload a single in-memory member */
static int write_unload(const char *path, const char *name,
                        const unsigned char *member, long mlen, long entry, long modlen,
                        struct ualias *al, int nal)
{
    struct umember m;
    memset(&m, 0, sizeof m);
    member_name(m.name, name);
    m.bytes = member; m.len = mlen; m.entry = entry; m.modlen = modlen;
    m.alias = al; m.nalias = nal;
    return write_unload_mem(path, &m, 1);
}

/* ============================================================================
 * XMIT (TSO TRANSMIT / NETDATA) emitter
 *
 * Wraps the IEBCOPY unloaded image (the 4 logical records emit_unload marks via
 * its bounds[]) in the NETDATA/INMR control structure TSO TRANSMIT generates,
 * as RECFM=FB LRECL=80.  This is the host->MVS install transport: FB80 uploads
 * cleanly as a binary sequential dataset (mvsMF splits on the 80-byte records)
 * and TSO RECEIVE / RECV370 reinstates the load-library member.  (The bare
 * IEBCOPY-unload path is blocked -- mvsMF cannot rebuild the unload's
 * variable-spanned records on upload; FB80 sidesteps it.  Precedent: Dignus
 * PLINK ships a TSO TRANSMIT file.)
 *
 * Logical records (NETDATA-segmented into the FB80 stream):
 *   INMR01  header      node/user/timestamp/file-count
 *   INMR02  control #1   IEBCOPY -> the SOURCE load library DCB (RECFM=U, PO)
 *   INMR02  control #2   INMCOPY -> the unloaded form DCB (RECFM=VS, PS)
 *   INMR03  data descriptor
 *   COPYR1 COPYR2 dir+EOD member+EOM   the 4 unload records (data)
 *   INMR06  trailer
 * Each is split into <=253-byte segments: len(1, incl. 2-byte hdr) + flags(1) +
 * data; flags 0x80=first-of-record, 0x40=last, 0x20=control.  Segments pack
 * continuously into 80-byte records; the final record is zero-padded.
 *
 * One file is transmitted (a load library) => INM_NUMF=1; a multi-member library
 * is still one file, its members inside the unload directory (no wrapper change
 * for --pack).  Validated host-side structurally vs an e2e.xmit.bin oracle
 * modulo INM_FTIME (an inherent timestamp carve-out); real oracle = RECEIVE+run.
 *
 * INM_SIZE / INM_DIR are computed from the packed data so RECEIVE allocates the
 * target large enough (a hardcoded constant caused SB37 on multi-module packs);
 * the source DCB (BLKSIZE/RECFM) is still echoed -- see TODO.
 * ==========================================================================*/

/* day-of-year -> month/day, for turning LDDATE's YYDDD into a calendar date.
 * Done by hand rather than through mktime() so no timezone or DST rule can move
 * the result: the whole point of LDDATE is a byte-reproducible output. */
static void ddd_to_md(int year4, int ddd, int *mo, int *dd)
{
    static const int ml[12] = { 31,28,31,30,31,30,31,31,30,31,30,31 };
    int leap = (year4 % 4 == 0 && (year4 % 100 != 0 || year4 % 400 == 0));
    int m;
    for (m = 0; m < 12; m++) {
        int n = ml[m] + (m == 1 && leap);
        if (ddd <= n) break;
        ddd -= n;
    }
    if (m > 11) { m = 11; ddd = 31; }      /* ddd=366 in a common year: clamp */
    *mo = m + 1; *dd = ddd;
}

/* The date and time the toolchain stamps on what it writes: the host clock,
 * then LDDATE/LDTIME over it, then the clamp.  One resolution for every date
 * (INMFTIME, the VMARC member header), so a test that pins LDDATE/LDTIME pins
 * them all.  YYDDD carries no century; the toolchain's epoch is 2000, matching
 * the packed YYDDDF in the IDR.  A failing localtime is an error, named by WHAT. */
struct ldclock { int yy, mo, dd, hh, mi, ss; };   /* yy: the four-digit year */

static void ld_clock(struct ldclock *c, const char *what)
{
    time_t t = time(NULL); struct tm *tm = localtime(&t);
    int dyy, ddd;

    if (!tm) { fprintf(stderr, "ld370: cannot obtain local time for %s\n", what); exit(2); }
    c->yy = tm->tm_year + 1900;
    c->mo = tm->tm_mon + 1; c->dd = tm->tm_mday;
    c->hh = tm->tm_hour; c->mi = tm->tm_min; c->ss = tm->tm_sec;

    if (ld_lddate(&dyy, &ddd)) { c->yy = 2000 + dyy; ddd_to_md(c->yy, ddd, &c->mo, &c->dd); }
    ld_ldtime(&c->hh, &c->mi, &c->ss);

    /* Clamp each field to its print width [0..9999]/[0..99] so a fixed-width
     * format of it is provably in bounds.  This must come AFTER the overrides,
     * not before: the compiler can bound neither struct tm nor ddd_to_md's
     * outputs, and clamping only the struct tm values leaves a sprintf of them
     * unprovable -- gcc rejects it with -Wformat-overflow, which Apple clang
     * does not raise, so it fails in CI and not on a Mac. */
    c->yy = (c->yy % 10000 + 10000) % 10000;
    c->mo = (c->mo % 100 + 100) % 100; c->dd = (c->dd % 100 + 100) % 100;
    c->hh = (c->hh % 100 + 100) % 100; c->mi = (c->mi % 100 + 100) % 100;
    c->ss = (c->ss % 100 + 100) % 100;
}

/* Local time as a 16-EBCDIC-digit INM_FTIME (YYYYMMDDHHMMSShh).
 *
 * Honours LDDATE/LDTIME like the LKED IDR does.  It did not before, and that
 * made an ld370 .xmit impossible to byte-compare between two runs: everything
 * else in the file is deterministic, so a test pinning LDDATE/LDTIME still saw
 * the two seconds digits here change underneath it. */
static void xmit_ftime(unsigned char e[16])
{
    char a[17]; struct ldclock c; int i;

    ld_clock(&c, "INMFTIME");
    /* the unsigned modulo is what gcc can bound through the struct (-Wformat-overflow=2) */
    snprintf(a, sizeof a, "%04u%02u%02u%02u%02u%02u00", (unsigned)c.yy % 10000u, (unsigned)c.mo % 100u,
            (unsigned)c.dd % 100u, (unsigned)c.hh % 100u, (unsigned)c.mi % 100u, (unsigned)c.ss % 100u);
    for (i = 0; i < 16; i++) e[i] = mvs_a2e(a[i]);
}

/* Build the XMIT of one unloaded image (unl[0..bounds[3]) split at bounds[])
 * into o[]; dsn = target load-library name (informational + RECEIVE default).
 * Returns the FB80 byte length. */
static long emit_xmit(unsigned char *o, const unsigned char *unl, const long *bounds,
                      const char *dsn)
{
    unsigned char r[1024]; long rp, p = 0; unsigned char ft[16];
    /* Size the target from the ACTUAL packed data.  INM_SIZE was a hardcoded E2E
     * constant (19069 = one 3350 block), so TSO/NJE38 RECEIVE -- which allocates
     * the target dataset itself from INM_SIZE -- gave ~1 track to ANY library and
     * a multi-module pack abended SB37 (out of space) even on a near-empty volume.
     * INMR02 #1 (IEBCOPY) sizes the reloaded load library = the member DATA space
     * (the directory is separate, via INM_DIR); #2 (INMCOPY) sizes the unloaded VS
     * form.  INM_DIR scales with the directory block count. */
    long data_size = bounds[3] - bounds[2];          /* member-data records (PDS data space) */
    long unl_size  = bounds[3];                       /* whole unloaded VS form */
    long q; int ndb = 0, inmdir;
    for (q = bounds[1]; q < bounds[2] && unl[q + 9] == 8 && mvs_be16(unl + q + 10) == 256; q += 12 + 8 + 256)
        ndb++;                                        /* count directory blocks */
    inmdir = (ndb + 5 < 10) ? 10 : ndb + 5;           /* >= entries needed, with headroom */

    /* INMR01 -- transmission header */
    rp = mvs_inmr_hdr(r, 1);
    mvs_tui(r, &rp, INM_LRECL, 80, 4);
    mvs_tus(r, &rp, INM_FNODE, "ORIGNODE");
    mvs_tus(r, &rp, INM_FUID,  "IBMUSER");
    mvs_tus(r, &rp, INM_TNODE, "IBMUSER");
    mvs_tus(r, &rp, INM_TUID,  "DUMMY");
    xmit_ftime(ft); mvs_tu(r, &rp, INM_FTIME, ft, 16);
    mvs_tui(r, &rp, INM_NUMF, 1, 1);
    mvs_netdata_seg(o, &p, r, rp, 1);

    /* INMR02 #1 -- IEBCOPY: attributes of the SOURCE load library (recreated by
     * RECEIVE, which allocates the target from INM_SIZE/INM_DIR).  TODO: the DCB
     * (BLKSIZE/RECFM) is still echoed from the E2E source library. */
    rp = mvs_inmr_hdr(r, 2);
    mvs_put24(r + rp, 0); r[rp + 3] = 1; rp += 4;            /* file number = 1 */
    mvs_tus(r, &rp, INM_UTILN, "IEBCOPY");
    mvs_tui(r, &rp, INM_SIZE, data_size, 4);
    mvs_tui(r, &rp, INM_DIR, inmdir, 3);
    mvs_tui(r, &rp, INM_LRECL, 0, 4);
    mvs_tui(r, &rp, INM_DSORG, MVS_DSORG_PO, 2);
    mvs_tui(r, &rp, INM_BLKSZ, UNLOAD_SRC_BLKSIZE, 4);       /* source load-library BLKSIZE */
    mvs_tui(r, &rp, INM_RECFM, (MVS_RECFM_U << 8) | MVS_INMRECFM_X02, 2);   /* as e2e.iewl.xmit (#117) */
    mvs_tu_dsname(r, &rp, dsn);
    mvs_netdata_seg(o, &p, r, rp, 1);

    /* INMR02 #2 -- INMCOPY: attributes of the unloaded form (the in-stream data,
     * RECFM=VS).  Constant for our IEBCOPY-unload format. */
    rp = mvs_inmr_hdr(r, 2);
    mvs_put24(r + rp, 0); r[rp + 3] = 1; rp += 4;
    mvs_tus(r, &rp, INM_UTILN, "INMCOPY");
    mvs_tui(r, &rp, INM_SIZE, unl_size, 4);
    mvs_tui(r, &rp, INM_LRECL, UNLOAD_BLKSIZE - 4, 4);       /* VS: max logical record = BLKSIZE-4 */
    mvs_tui(r, &rp, INM_DSORG, MVS_DSORG_PS, 2);
    mvs_tui(r, &rp, INM_BLKSZ, UNLOAD_BLKSIZE, 4);           /* = IEBCOPY MINBLK; must hold one record unspanned */
    mvs_tui(r, &rp, INM_RECFM, MVS_INMRECFM_INMCOPY, 2);
    mvs_netdata_seg(o, &p, r, rp, 1);

    /* INMR03 -- data record descriptor.  INM_SIZE mirrors INMR02#1 (the IEBCOPY
     * file), as the e2e oracle has it (INMR03 INM_SIZE == INMR02#1 INM_SIZE); it was
     * the last hardcoded 19069 the INM_SIZE/SB37 fix left behind -- RECEIVE ignores
     * it (a wrong value never abended), but keep it consistent with the packed data. */
    rp = mvs_inmr_hdr(r, 3);
    mvs_tui(r, &rp, INM_SIZE, data_size, 4);
    mvs_tui(r, &rp, INM_LRECL, 80, 4);
    mvs_tui(r, &rp, INM_DSORG, 0x4000, 2);
    mvs_tui(r, &rp, INM_RECFM, 0x0001, 2);
    mvs_netdata_seg(o, &p, r, rp, 1);

    /* COPYR1 / COPYR2 are one logical record each. */
    mvs_netdata_seg(o, &p, unl,             bounds[0],              0);
    mvs_netdata_seg(o, &p, unl + bounds[0], bounds[1] - bounds[0], 0);
    /* directory: each 256-byte directory block is its OWN VS record -- IEBCOPY
     * reads SYSUT1 one VS record at a time, so packing several dir blocks into one
     * would lose all but the first (same failure mode as the per-member case
     * below).  The trailing EOD marker (DL=0) rides with the LAST dir block, so
     * the single-block image stays byte-identical to the validated one. */
    {
        long q = bounds[1];
        while (q < bounds[2]) {
            long reclen = 12 + unl[q + 9] + mvs_be16(unl + q + 10);
            long nq = q + reclen;
            if (nq < bounds[2]) {                  /* bundle the trailing EOD with the last block */
                long nlen = 12 + unl[nq + 9] + mvs_be16(unl + nq + 10);
                if (nq + nlen >= bounds[2]) reclen += nlen;
            }
            mvs_netdata_seg(o, &p, unl + q, reclen, 0);
            q += reclen;
        }
    }
    /* member data: pack whole CKD records (count12 + KL + DL) into logical
     * records of <= MAXTEXT bytes (the IEBCOPY-unload's variable records cannot
     * exceed the reload buffer).  CRUCIAL for multi-member: end the logical
     * record at every per-member DL=0 EOF.  IEBCOPY LOAD reads SYSUT1 one VS
     * record at a time; packing a later member's data BEHIND a member's EOF in
     * the same VS record loses it on reload -> IEB183I (every 2-member layout
     * abended this way).  A real TSO TRANSMIT frames each unload record
     * separately; this matches it at the member boundary.  (Single member:
     * its only DL=0 is the trailing EOM, so the framing is unchanged -- the
     * validated RC=7 image is byte-identical.) */
    {
        long q = bounds[2];
        while (q < bounds[3]) {
            long cs = q, clen = 0;
            while (q < bounds[3]) {
                long dl = mvs_be16(unl + q + 10);
                long reclen = 12 + unl[q + 9] + dl;
                if (clen > 0 && clen + reclen > MAXTEXT) break;
                clen += reclen; q += reclen;
                if (dl == 0) break;             /* member EOF -> end this VS record */
                if (clen >= MAXTEXT) break;
            }
            mvs_netdata_seg(o, &p, unl + cs, clen, 0);
        }
    }

    /* INMR06 -- trailer */
    rp = mvs_inmr_hdr(r, 6);
    mvs_netdata_seg(o, &p, r, rp, 1);

    while (p % 80) o[p++] = 0;                           /* pad final FB80 record */
    return p;
}

/* Build the XMIT image of members[] and write it to path. */
static int write_xmit(const char *path, struct umember *mem, int nmem, const char *dsn)
{
    unsigned char *unl, *xm; long bounds[4], ulen, xlen, usize; FILE *f; int i;

    for (i = 0; i < nmem; i++) {
        mem[i].nblk = split_member(mem[i].bytes, mem[i].len, &mem[i].blk);
        if (mem[i].nblk < 0) {
            fprintf(stderr, "ld370: cannot split member '%s' (unknown record)\n", mvs_nm(mem[i].name));
            return 1;
        }
    }
    /* unl sized exactly to the unload; xm bounds the XMIT = unload + NETDATA segment
     * headers (<=1%) + INMR control records + FB80 rounding -- usize/32 + 64 KB covers it. */
    usize = unload_size(mem, nmem);
    if (usize < 0) { for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; } return 1; }
    unl = malloc((size_t)(usize + 64));
    xm  = malloc((size_t)(usize + usize / 32 + 65536));
    if (!unl || !xm) { fprintf(stderr, "ld370: out of memory for XMIT image\n");
                       free(unl); free(xm);
                       for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; } return 1; }
    ulen = emit_unload(unl, mem, nmem, bounds);
    if (ulen < 0) { free(unl); free(xm);
                    for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; } return 1; }
    xlen = emit_xmit(xm, unl, bounds, dsn);
    f = fopen(path, "wb");
    if (!f) { fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno)); free(unl); free(xm);
              for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; } return 1; }
    fwrite(xm, 1, (size_t)xlen, f);
    fclose(f);
    free(unl); free(xm);
    for (i = 0; i < nmem; i++) { free(mem[i].blk); mem[i].blk = NULL; }
    trace("=== done: wrote %ld-byte XMIT (%d FB80 recs, %d member%s) to %s ===",
          xlen, (int)(xlen / 80), nmem, nmem == 1 ? "" : "s", path);
    return 0;
}

/* convenience: XMIT a single in-memory member */
static int write_xmit1(const char *path, const char *name, const unsigned char *member,
                       long mlen, const char *dsn, long entry, long modlen,
                       struct ualias *al, int nal)
{
    struct umember m;
    memset(&m, 0, sizeof m);
    member_name(m.name, name);
    m.bytes = member; m.len = mlen; m.entry = entry; m.modlen = modlen;
    m.alias = al; m.nalias = nal;
    return write_xmit(path, &m, 1, dsn);
}

/* --pack with a link input (#894): every operand after --pack is a member,
 * and objects, archives, -l and -L belong to a link, which a pack does not do. */
static int pack_link_input(const char *what)
{
    fprintf(stderr, "ld370: '%s' is a link input, but --pack links nothing; put --pack "
                    "before the members to pack and leave objects, archives, -l and -L "
                    "to a link\n", what);
    return 2;
}

/* The member name a link takes from -o: the base name up to its FIRST
 * period, upper case, NOT cut -- the caller checks it, so an over-long name
 * is refused rather than shortened (#807).  The check and every writer use
 * this one function: the check used to cut at the last period, so
 * `-o app.v1.lm` was refused as APP.V1 while APP would have been written
 * (#895). */
static const char *member_from_out(const char *path)
{
    static char nmbuf[256]; const char *s = path, *p; size_t i;
    for (p = path; *p; p++) if (*p == '/' || *p == '\\') s = p + 1;
    for (i = 0; i < sizeof nmbuf - 1 && s[i] && s[i] != '.'; i++)
        nmbuf[i] = (s[i] >= 'a' && s[i] <= 'z') ? (char)(s[i] - 'a' + 'A') : s[i];
    nmbuf[i] = 0;
    return nmbuf;
}

/* derive a member name from a file path for --pack: strip the directory and the
 * final extension, uppercase the rest (do NOT truncate -- the caller validates
 * the length so an over-long name is reported, not silently cut). */
static const char *member_from_path(const char *path)
{
    static char nmbuf[256]; const char *s = path, *p, *dot; size_t len, i;
    for (p = path; *p; p++) if (*p == '/' || *p == '\\') s = p + 1;
    len = strlen(s);
    dot = strrchr(s, '.');
    if (dot && dot != s) len = (size_t)(dot - s);          /* drop final extension */
    if (len >= sizeof nmbuf) len = sizeof nmbuf - 1;
    for (i = 0; i < len; i++) {
        char c = s[i];
        nmbuf[i] = (c >= 'a' && c <= 'z') ? (char)(c - 'a' + 'A') : c;
    }
    nmbuf[len] = 0;
    return nmbuf;
}

/* a conformant MVS PDS member name: 1-8 chars, first alphabetic or national
 * (@ # $), the rest alphanumeric or national.  Case-insensitive (the name is
 * uppercased when the 8-byte EBCDIC member name is built). */
static int valid_member_name(const char *name)
{
    size_t i, n = strlen(name);
    if (n < 1 || n > 8) return 0;
    for (i = 0; i < n; i++) {
        char c = name[i];
        int alpha = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                    c == '@' || c == '#' || c == '$';
        int digit = (c >= '0' && c <= '9');
        if (i == 0) { if (!alpha) return 0; }
        else if (!alpha && !digit) return 0;
    }
    return 1;
}

/* resolve -lNAME to lib<NAME>.a in the -L dirs (then '.') and load it */
static int load_lib(const char *name, char **Ldir, int nLdir)
{
    char path[1024]; int d;
    for (d = 0; d <= nLdir; d++) {
        const char *dir = (d < nLdir) ? Ldir[d] : "."; FILE *t;
        snprintf(path, sizeof path, "%s/lib%s.a", dir, name);
        t = fopen(path, "rb");
        if (t) { fclose(t); return load_archive(path); }
    }
    fprintf(stderr, "ld370: cannot find -l%s\n", name);
    return 1;
}
static int ends_with(const char *s, const char *suf)
{
    size_t ls = strlen(s), lf = strlen(suf);
    return ls >= lf && !strcmp(s + ls - lf, suf);
}
static int ends_with_ci(const char *s, const char *suf)
{
    size_t ls = strlen(s), lf = strlen(suf);
    return ls >= lf && ci_eq(s + ls - lf, suf);
}
/* derive a transport-file name from the base output: <base><suf>, e.g. app.xmit */
static const char *with_suffix(char *buf, size_t n, const char *base, const char *suf)
{
    snprintf(buf, n, "%s%s", base, suf);
    return buf;
}

/* The self-check on the text records (#1052): ld370 once left whole CSECTs
 * out of a module and ended rc 0.  Each control record is read back from the
 * output -- load address and length, as program fetch takes them -- and marked
 * in SEEN; a record of length 0 or one that carries a byte again is an error. */
static int note_text(unsigned char *seen, long modlen, const unsigned char *cr)
{
    long at = mvs_be24(cr + 9), n = mvs_be16(cr + 14), k;
    if (!n || at + n > modlen) {
        fprintf(stderr, "ld370: internal error: text record of length %ld at %06lX in a module of "
                        "length %06lX; no module written\n", n, at, modlen);
        return 0;
    }
    for (k = at; k < at + n; k++) {
        if (seen[k]) {
            fprintf(stderr, "ld370: internal error: the text at %06lX is in two records; "
                            "no module written\n", k);
            return 0;
        }
        seen[k] = 1;
    }
    return 1;
}

/* Every byte of every section with a length is in a record.  Common sections
 * have no text, and --sparse-text leaves out what no TXT card defined. */
static int text_complete(const unsigned char *seen, const int *gidx, int nsect)
{
    int i;
    for (i = 1; i <= nsect; i++) {
        const struct gsym *s = &G[gidx[i]];
        long k, lost = 0;
        if (s->type == T_CM) continue;
        for (k = s->org; k < s->org + s->len; k++)
            if (!seen[k] && !(sparse_text && !moddef[k])) lost++;
        if (lost) {
            fprintf(stderr, "ld370: internal error: %ld of %ld byte(s) of section '%s' at %06lX are in no "
                            "text record; no module written\n", lost, s->len, mvs_nm(s->name), s->org);
            return 0;
        }
    }
    return 1;
}

/* Each --alias names a directory entry of its own: not the member, and
 * not once more (#821).  0 with a message when one does. */
/* Can PATH be written?  Says why when not.  An output that fails is found
 * before the member is written, not after (#821). */
static char unlbuf_pre[1024];
static int writable(const char *path)
{
    FILE *t = fopen(path, "w");
    if (!t) { fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno)); return 0; }
    fclose(t);
    return 1;
}
static int aliases_ok(const char *member, const char *const *al, int nal)
{
    unsigned char nm[8];
    member_name(nm, member);
    for (int x = 0; x < nal; x++) {
        unsigned char a1[8];
        member_name(a1, al[x]);
        if (!memcmp(a1, nm, 8)) {
            fprintf(stderr, "ld370: --alias %s is the member's own name\n", al[x]);
            return 0;
        }
        for (int y = x + 1; y < nal; y++) {
            unsigned char a2[8];
            member_name(a2, al[y]);
            if (!memcmp(a1, a2, 8)) {
                fprintf(stderr, "ld370: --alias %s is given twice\n", al[x]);
                return 0;
            }
        }
    }
    return 1;
}
/* The module address of a defined external -- a section (SD/PC) or an LD entry
 * inside one.  Shared by --entry and --alias, so an alias resolves a name
 * exactly the way the entry point does.  Returns 1 and sets *addr when found. */
static int find_symbol(const char *name, long *addr)
{
    unsigned char en[8]; int gi;
    member_name(en, name);
    for (gi = 0; gi < nG; gi++) {
        if (memcmp(G[gi].name, en, 8)) continue;
        if (G[gi].is_sect) { *addr = G[gi].org; return 1; }
        if (G[gi].type == 0x03 && G[gi].owner >= 0 && G[G[gi].owner].is_sect) {
            *addr = G[G[gi].owner].org + G[gi].in_addr; return 1;
        }
    }
    return 0;
}

/* --map: a text load map, one line per section in origin order with the input
 * it came from, the entries it defines indented beneath it.  IEWL's MAP answers
 * the same question, but page-formatted; this one is meant to be diffed, so it
 * carries no clock and no page headers, and the same link on the same host
 * gives the same text (cc370#9).  Paths are printed as ld370 was given them. */
static int map_ld_cmp(const void *a, const void *b)
{
    const struct gsym *x = &G[*(const int *)a], *y = &G[*(const int *)b];
    const struct gsym *ox = &G[x->owner], *oy = &G[y->owner];
    if (ox->org != oy->org) return ox->org < oy->org ? -1 : 1;
    if (ox->gid != oy->gid) return ox->gid < oy->gid ? -1 : 1;
    if (x->in_addr != y->in_addr) return x->in_addr < y->in_addr ? -1 : 1;
    return memcmp(x->name, y->name, 8);
}
/* --xref: every address constant that names an external symbol -- an RLD item
 * whose R pointer is an ER, a WX or a common (CM) section, which is resolved by
 * name across objects too (IEWL lists those: JOB00352, #845) -- listed under the section
 * that holds it, at its offset in that section, with the section the name
 * resolved to.  IEWL's XREF answers the same "who references whom". */
struct xref { int sect; long off; int flag; unsigned char name[8]; int target; int weak; };
static int map_xref_cmp(const void *a, const void *b)
{
    const struct xref *x = a, *y = b;
    const struct gsym *sx = &G[x->sect], *sy = &G[y->sect];
    if (sx->org != sy->org) return sx->org < sy->org ? -1 : 1;
    if (sx->gid != sy->gid) return sx->gid < sy->gid ? -1 : 1;
    if (x->off != y->off) return x->off < y->off ? -1 : 1;
    return memcmp(x->name, y->name, 8);
}
/* An RLD item located inside a dropped duplicate section goes with it, and
 * one located in a kept section moves with that section's compaction (#102). */
static int rld_dropped(const struct obj *o, int j)
{
    int P = o->rld[j].P;
    return P >= 1 && P < MAXESD && o->loc[P].used && o->loc[P].dropped;
}
static long rld_modaddr(const struct obj *o, int j)
{
    int P = o->rld[j].P; long a = o->rld[j].addr;
    if (P >= 1 && P < MAXESD && o->loc[P].used) a += o->loc[P].newaddr - o->loc[P].addr;
    return o->object_base + a;
}
static struct xref *collect_xrefs(int *nx)
{
    struct xref *x = NULL; long cap = 0; int n = 0, i, j;
    for (i = 0; i < nO; i++) {
        struct obj *o = &O[i];
        for (j = 0; j < o->nrld; j++) {
            int R = o->rld[j].R, P = o->rld[j].P, Pg, Rg;
            if (rld_dropped(o, j)) continue;
            if (R < 1 || R >= MAXESD || !o->loc[R].used) continue;
            if (o->loc[R].type != T_ER && o->loc[R].type != T_WX && o->loc[R].type != T_CM) continue;   /* a reference inside the object */
            Pg = local_to_g(o, P); Rg = local_to_g(o, R);
            if (Pg < 0 || !G[Pg].is_sect) continue;
            x = grow_arr(x, &cap, n + 1, sizeof *x);
            x[n].sect = Pg; x[n].off = o->rld[j].addr - o->loc[P].addr; x[n].flag = o->rld[j].flag;
            memcpy(x[n].name, o->loc[R].name, 8);
            x[n].weak = o->loc[R].type == T_WX;
            x[n].target = -1;
            if (Rg >= 0 && G[Rg].is_sect) x[n].target = Rg;
            else if (Rg >= 0 && G[Rg].type == 0x03 && G[Rg].owner >= 0 && G[G[Rg].owner].is_sect) x[n].target = Rg;
            n++;
        }
    }
    if (n) qsort(x, (size_t)n, sizeof *x, map_xref_cmp);
    *nx = n;
    return x;
}
static void print_xref(FILE *f, const struct xref *x)
{
    static const char *con[4] = { "A", "V", "Q", "CXD" };
    fprintf(f, "  +%06lX  %-3s  %-8s  ", x->off, con[(x->flag >> 4) & 3], mvs_nm(x->name));
    if (x->target < 0) { fprintf(f, "unresolved%s\n", x->weak ? " (weak)" : ""); return; }
    {
        const struct gsym *t = &G[x->target];
        const struct gsym *s = t->is_sect ? t : &G[t->owner];
        long a = t->is_sect ? t->org : s->org + t->in_addr;
        fprintf(f, "%06lX  in ", a);
        if (s->type == T_PC) fprintf(f, "PC %06lX\n", s->org); else fprintf(f, "%s\n", mvs_nm(s->name));
    }
}
static const char *map_type(int t)
{
    return t == T_SD ? "SD" : t == T_PC ? "PC" : t == T_CM ? "CM" : t == T_WX ? "WX" : "ER";
}
static int write_map(const char *path, const char *mname, const char *entryname, int entry_obj,
                     long entry_addr, long modlen, const int *gidx, int nsect, int want_xref)
{
    FILE *f = strcmp(path, "-") ? fopen(path, "w") : stdout;
    int *ld, nld = 0, i, k, kx = 0, nx = 0, nunres = 0, nloose = 0;
    struct xref *xr = NULL;
    unsigned char mn[8];
    if (!f) { fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno)); return 1; }
    ld = malloc((size_t)(nG ? nG : 1) * sizeof *ld);
    if (!ld) { fprintf(stderr, "ld370: out of memory\n"); if (f != stdout) fclose(f); return 1; }
    for (i = 0; i < nG; i++)
        if (!G[i].is_sect && G[i].type == 0x03) {
            if (G[i].owner >= 0 && G[G[i].owner].is_sect) ld[nld++] = i; else nloose++;
        } else if (!G[i].is_sect) nunres++;
    qsort(ld, (size_t)nld, sizeof *ld, map_ld_cmp);
    if (want_xref) xr = collect_xrefs(&nx);

    member_name(mn, mname);
    fprintf(f, "LD370 MAP  %s  ENTRY ", mvs_nm(mn));
    if (entryname) fprintf(f, "%s %06lX", entryname, entry_addr);
    else if (entry_obj >= 0) fprintf(f, "%06lX (END card)", entry_addr);
    else fprintf(f, "%06lX (none given)", entry_addr);
    fprintf(f, "  LENGTH %06lX\n\nSECTION   TYPE  ORIGIN  LENGTH  SOURCE\n", modlen);
    if (want_xref) fprintf(f, "  ENTRY         ADDRESS\n  +OFFSET  CON  SYMBOL    ADDRESS  IN SECTION\n");
    for (i = 1, k = 0; i <= nsect; i++) {
        const struct gsym *g = &G[gidx[i]];
        const struct obj *o = g->def_obj >= 0 ? &O[g->def_obj] : NULL;
        fprintf(f, "%-8s  %-4s  %06lX  %06lX  ", mvs_nm(g->name), map_type(g->type), g->org, g->len);
        if (!o) fprintf(f, "%s\n", g->type == T_CM ? "(common, longest contribution)" : "?");
        else if (o->src_kind == SRC_EXPLICIT) fprintf(f, "%s\n", o->src_path);
        else fprintf(f, "%s(%s) %s\n", AR[o->src_ar].path, member_label(o->src_ar, o->src_off),
                     o->src_kind == SRC_AUTOCALL ? "autocall" : "include");
        for (; k < nld && G[ld[k]].owner == gidx[i]; k++)
            fprintf(f, "  %-8s      %06lX\n", mvs_nm(G[ld[k]].name), g->org + G[ld[k]].in_addr);
        for (; kx < nx && xr[kx].sect == gidx[i]; kx++) print_xref(f, &xr[kx]);
    }
    if (nunres) {                               /* only reachable with --allow-unresolved, or weak */
        fprintf(f, "\nUNRESOLVED\n");
        for (i = 0; i < nG; i++)
            if (!G[i].is_sect && G[i].type != 0x03) fprintf(f, "%-8s  %s\n", mvs_nm(G[i].name), map_type(G[i].type));
    }
    if (nloose) {                               /* an entry whose owning section is unknown: listed, not dropped */
        fprintf(f, "\nENTRIES WITHOUT A SECTION\n");
        for (i = 0; i < nG; i++)
            if (!G[i].is_sect && G[i].type == 0x03 && !(G[i].owner >= 0 && G[G[i].owner].is_sect))
                fprintf(f, "%-8s  %06lX\n", mvs_nm(G[i].name), G[i].in_addr);
    }
    free(ld); free(xr);
    if (f != stdout && fclose(f)) { fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno)); return 1; }
    return 0;
}

/* ---- --cms-module: VM/370 CMS MODULE writer (internals/cms-module-format.md,
 * "Writer rules").  The module is the 80-byte header, the image linked for
 * cms_load, and the loader table, written as the record stream CMS keeps in its
 * 800-byte blocks: a 2-byte big-endian length, then the record. ---- */

/* Pseudo-registers (ESD type 6, a DXD or the Q-type constants' target) and the CXD word.  The CMS
 * loader gives each name a place in the pseudo-register area when it first meets it, on the
 * alignment of its ESD item; a later item of the same name only lengthens the table entry, not
 * the area (measured: probes/pr).  The CXD constant is the length of the whole area. */
struct prent { unsigned char name[8]; long off, len; };
static struct prent *PRT; static long prcap;
static int nPR = 0, cxd_obj = -1;
static long pr_cum = 0;

static void cms_pr_scan(void)
{
    int i, k, j;
    for (i = 0; i < nO; i++) {
        const struct obj *o = &O[i];
        for (k = 0; k < o->nesq; k++) {
            const struct esdit *e = &o->esq[k];
            long len; int algn, x;
            if (e->type != 6 || e->id < 1 || e->id >= MAXESD) continue;
            len = o->loc[e->id].len; algn = o->loc[e->id].algn & 7;
            for (x = 0; x < nPR && memcmp(PRT[x].name, e->name, 8); x++)
                ;
            if (x < nPR) { if (len > PRT[x].len) PRT[x].len = len; continue; }
            PRT = grow_arr(PRT, &prcap, nPR + 1, sizeof *PRT);
            memcpy(PRT[nPR].name, e->name, 8);
            PRT[nPR].off = (pr_cum + algn) & ~(long)algn;
            PRT[nPR].len = len;
            pr_cum = PRT[nPR].off + len;
            nPR++;
        }
        for (j = 0; cxd_obj < 0 && j < o->nrld; j++)
            if (((o->rld[j].flag >> 4) & 3) == 3) cxd_obj = i;
    }
}

static int cms_pr_find(const unsigned char *name)
{
    int x;
    for (x = 0; x < nPR; x++) if (!memcmp(PRT[x].name, name, 8)) return x;
    return -1;
}

static void cms_pr_free(void)
{
    free(PRT);
    PRT = NULL; prcap = 0; nPR = 0;
    cxd_obj = -1; pr_cum = 0;
}

/* The place of the pseudo-register a Q-type constant names, or -1 after a message. */
static long cms_qcon_place(const struct obj *o, int j, long modaddr)
{
    int R = o->rld[j].R;
    int px = R >= 1 && R < MAXESD ? cms_pr_find(o->loc[R].name) : -1;
    if (px >= 0) return PRT[px].off;
    fprintf(stderr, "ld370: --cms-module: %s: the Q-type constant at %06lX (module offset %06lX) names a "
                    "pseudo-register with no entry in the pseudo-register table; no module written\n",
            o->src_path ? o->src_path : "an archive member", o->rld[j].addr, modaddr);
    return -1;
}

/* Relocate a Q-type constant (the place of its pseudo-register in the area) or a CXD constant
 * (the length of the area): 1 done, 0 the item is neither, -1 refused after a message. */
static int cms_pr_reloc(const struct obj *o, int j, long loc, int len)
{
    int kind = (o->rld[j].flag >> 4) & 3;
    long v;
    if (!cms_module || kind < 2) return 0;
    v = mvs_rdval(mod + loc, len);
    if (kind == 2) {
        long place = cms_qcon_place(o, j, loc);
        if (place < 0) return -1;
        v += place;
    } else
        v += pr_cum;
    mvs_wrval(mod + loc, v, len);
    return 1;
}

/* What the writer does not carry: a refusal here is loud, never a dropped item. */
static int cms_refuse(void)
{
    int n = 0, i, k, j;
    for (i = 0; i < nO; i++) {
        const struct obj *o = &O[i];
        const char *where = o->src_path ? o->src_path : "an archive member";
        for (k = 0; k < o->nesq; k++) {
            int t = o->esq[k].type;
            if (t == T_SD || t == T_LD || t == T_ER || t == T_PC || t == T_CM || t == T_WX || t == 6) continue;
            fprintf(stderr, "ld370: --cms-module: %s: '%s' is an ESD item of type %d, which the CMS loader "
                            "table has no entry for\n", where, mvs_nm(o->esq[k].name), t);
            n++;
        }
        for (j = 0; j < o->nrld; j++) {
            int flag = o->rld[j].flag, R = o->rld[j].R;
            if (((flag >> 4) & 3) == 2 && !(R >= 1 && R < MAXESD && o->loc[R].used && o->loc[R].type == 6)) {
                fprintf(stderr, "ld370: --cms-module: %s: the Q-type constant at %06lX names no "
                                "pseudo-register\n", where, o->rld[j].addr);
                n++;
            }
        }
    }
    if (pr_cum > 0xFFFF) {
        fprintf(stderr, "ld370: --cms-module: the pseudo-registers take %ld bytes; the header holds 65535\n", pr_cum);
        n++;
    }
    return n;
}

/* ---- -vmarc: the MODULE as a VMARC archive (internals/vmarc-format.md).  The
 * archive is an F 80 file, written as it goes: a member is a 38-byte head, the
 * records of the original file each behind a 2-byte length, 0000, and zeros up
 * to the next 80-byte record.  Only the method STORE is written. ---- */

#define VMARC_REC 80

struct vmarc {
    FILE *f;
    unsigned char card[VMARC_REC];
    int fill;
};

static int vmarc_bytes(struct vmarc *v, const unsigned char *d, long n)
{
    while (n > 0) {
        long k = VMARC_REC - v->fill;
        if (k > n) k = n;
        memcpy(v->card + v->fill, d, (size_t)k);
        v->fill += (int)k; d += k; n -= k;
        if (v->fill == VMARC_REC) {
            if (fwrite(v->card, 1, VMARC_REC, v->f) != VMARC_REC) return 1;
            v->fill = 0;
        }
    }
    return 0;
}

/* A CMS file name: 1 to 8 of letters (written upper case), digits and $ + - : _.
 * That is what the guest's VMARC UNPACK takes and CMS then finds by name; # and @ are
 * left out because they are the console's line-end and character-delete characters
 * (internals/vmarc-format.md, "File names"). */
static int cms_valid_name(const char *name)
{
    size_t i, n = strlen(name);
    if (n < 1 || n > 8) return 0;
    for (i = 0; i < n; i++) {
        char c = name[i];
        if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
              strchr("$+-:_", c)))
            return 0;
    }
    return 1;
}

/* the member head; recfm is 'F' or 'V', lrecl the longest record, c the date of the
 * member (resolved by the caller before any file is opened) */
static int vmarc_begin(struct vmarc *v, const char *fn, const char *ft, const char *fm,
                       long lrecl, int recfm, const struct ldclock *c)
{
    unsigned char h[38];
    const char *fld[3]; int wid[3] = { 8, 8, 2 }, off[3] = { 10, 18, 26 }, k;
    size_t i;

    fld[0] = fn; fld[1] = ft; fld[2] = fm;
    memset(h, 0x40, sizeof h);
    memcpy(h, "\x7A\xC3\xC6\xC6", 4);                       /* ":CFF" */
    h[8] = 0x01; h[9] = 0x01;                                 /* observed constants; 01 = STORE */
    for (k = 0; k < 3; k++)
        for (i = 0; i < (size_t)wid[k] && fld[k][i]; i++) {
            char ch = fld[k][i];
            h[off[k] + i] = mvs_a2e(ch >= 'a' && ch <= 'z' ? ch - 'a' + 'A' : ch);
        }
    mvs_put16(h + 28, (int)lrecl);
#define BCD(x) ((unsigned char)((((x) / 10) << 4) | ((x) % 10)))
    h[30] = BCD(c->yy % 100); h[31] = BCD(c->mo); h[32] = BCD(c->dd);
    h[33] = BCD(c->hh); h[34] = BCD(c->mi); h[35] = BCD(c->ss);
#undef BCD
    h[36] = mvs_a2e(recfm);
    h[37] = 0x60;                                             /* observed constant for STORE */
    return vmarc_bytes(v, h, sizeof h);
}

static int vmarc_end(struct vmarc *v)
{
    static const unsigned char zero[VMARC_REC] = { 0 };
    if (vmarc_bytes(v, zero, 2)) return 1;                    /* 0000: end of member */
    return v->fill ? vmarc_bytes(v, zero, VMARC_REC - v->fill) : 0;
}

/* where the records of a CMS MODULE go: the MODULE file, and the archive when
 * -vmarc asked for one.  Both hold the 2-byte length and the record.  Returns 0,
 * 1 (MODULE write failed), 2 (record refused, message printed), 3 (archive write failed). */
struct cms_sink { FILE *f; struct vmarc *va; };

static int cms_put_rec(struct cms_sink *sk, const unsigned char *d, long n)
{
    unsigned char l[2];
    if (sk->va && (n < 1 || n > 65535)) {                    /* refused: not an I/O error */
        fprintf(stderr, "ld370: -vmarc cannot hold a record of %ld bytes (1 to 65535)\n", n);
        return 2;
    }
    mvs_put16(l, (int)n);
    if (fwrite(l, 1, 2, sk->f) != 2 || (n > 0 && fwrite(d, 1, (size_t)n, sk->f) != (size_t)n)) return 1;
    if (sk->va && (vmarc_bytes(sk->va, l, 2) || vmarc_bytes(sk->va, d, n))) return 3;
    return 0;
}

/* The entry address: --entry NAME (entry_rel, module relative), else the first
 * END card that carries an address, else the first TXT card of the load. */
static int cms_entry_addr(const char *entryname, long entry_rel, long *addr, int *named)
{
    int i;
    *named = 1;                                  /* the loader's ENDCDADR: END address or RESET */
    if (entryname) { *addr = entry_rel + cms_load; return 0; }
    for (i = 0; i < nO; i++) {
        const struct obj *o = &O[i];
        int id = o->entry_id;
        if (!o->has_entry) continue;
        if (id < 1 || id >= MAXESD || !o->loc[id].used) {
            fprintf(stderr, "ld370: --cms-module: the END card of %s names an unknown section\n",
                    o->src_path ? o->src_path : "an archive member");
            return 1;
        }
        *addr = G[o->loc_g[id]].org + (o->entry_off - o->loc[id].addr) + cms_load;
        return 0;
    }
    *named = 0;
    for (i = 0; i < nO; i++) {
        const struct obj *o = &O[i];
        int id = o->txt_id;
        if (!o->has_txt) continue;
        if (id < 1 || id >= MAXESD || !o->loc[id].used) {
            fprintf(stderr, "ld370: --cms-module: a TXT card of %s names an unknown section\n",
                    o->src_path ? o->src_path : "an archive member");
            return 1;
        }
        *addr = G[o->loc_g[id]].org + (o->txt_addr - o->loc[id].addr) + cms_load;
        return 0;
    }
    fprintf(stderr, "ld370: --cms-module: no entry point: no --entry, no END card with an address, "
                    "no text\n");
    return 1;
}

/* ---- the CMS MODULE writer: loader table, header, files ---- */

enum { TK_SYM, TK_PR, TK_CXD };
struct tent { unsigned char name[8]; int kind; int pcg; int weak; int dead; };   /* pcg: gsym of a PC item, else -1 */
struct tlist {
    struct tent *v;
    long n;
    long cap;
    int npc;                                        /* the PC items named so far */
};

#define CMS_HDR_LEN 80
struct cms_mod {
    unsigned char hdr[CMS_HDR_LEN];
    unsigned char *tab;
    long entry;
    long modlen;
    long tablen;
    int named;
    int nunres;
    int fform;
    int with_table;
    const char *path;
    const char *vmarc_path;                         /* NULL: no archive */
    const char *vmarc_fn;
    const struct ldclock *vclock;
};

static void cms_cannot_write(const char *path)
{
    fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno));
}

/* 0, or 1 with the message printed: the image cannot be a MODULE */
static int cms_module_precheck(long modlen)
{
    if (modlen <= 0) { fprintf(stderr, "ld370: --cms-module: the link has no text\n"); return 1; }
    if (cms_load + modlen > MOD_ARCH_MAX) {
        fprintf(stderr, "ld370: --cms-module: %ld bytes at %lX exceed 24-bit addressing\n", modlen, cms_load);
        return 1;
    }
    if (cms_trans && modlen > 0x10000L - CMS_TRANS_AREA) {
        fprintf(stderr, "ld370: --cms-module: %ld bytes do not fit the transient area (X'E000' to X'FFFF', "
                        "%ld bytes); the CMS loader stops with DMSLIO109S\n", modlen, 0x10000L - CMS_TRANS_AREA);
        return 1;
    }
    return 0;
}

/* a new entry of the name list: no name, not a PC item, not weak, not dead */
static struct tent *cms_tent_add(struct tlist *l, int kind)
{
    struct tent *e;
    l->v = grow_arr(l->v, &l->cap, l->n + 1, sizeof *l->v);
    e = &l->v[l->n++];
    memset(e->name, 0, 8);
    e->kind = kind;
    e->pcg = -1;
    e->weak = 0;
    e->dead = 0;
    return e;
}

/* the live entry of this kind that carries this name, else NULL */
static struct tent *cms_tent_find(const struct tlist *l, int kind, const unsigned char *name)
{
    for (long x = 0; x < l->n; x++) {
        struct tent *t = &l->v[x];
        if (t->kind == kind && t->pcg < 0 && !t->dead && !memcmp(t->name, name, 8)) return t;
    }
    return NULL;
}

/* a PC item has no name and gets the next generated one, ".000003" on a fresh system */
static void cms_tent_pc(struct tlist *l, const struct obj *o, const struct esdit *e)
{
    char gn[16];
    struct tent *t = cms_tent_add(l, TK_SYM);
    snprintf(gn, sizeof gn, ".%06d", CMS_SYM_START + 1 + l->npc);
    member_name(t->name, gn);
    t->pcg = o->loc_g[e->id];
    l->npc++;
}

/* a pseudo-register is entered once, by its first ESD item */
static void cms_tent_pr(struct tlist *l, const struct esdit *e)
{
    if (cms_tent_find(l, TK_PR, e->name)) return;
    memcpy(cms_tent_add(l, TK_PR)->name, e->name, 8);
}

static void cms_tent_sym(struct tlist *l, const struct esdit *e)
{
    struct tent *t = cms_tent_find(l, TK_SYM, e->name);
    if (t) {
        /* a strong reference to a name only a WX has entered voids the WX's entry
         * (it stays, nameless, value 0) and gets an entry of its own here */
        if (!(t->weak && e->type == T_ER)) return;
        t->dead = 1;
    }
    t = cms_tent_add(l, TK_SYM);
    memcpy(t->name, e->name, 8);
    t->weak = e->type == T_WX;
}

/* the loader's table lists a name from the card that first mentions it.  The CXD
 * entry comes after the ESD items of the object whose RLD items first carry a CXD. */
static void cms_names_collect(struct tlist *l)
{
    for (int i = 0; i < nO; i++) {
        for (int k = 0; k < O[i].nesq; k++) {
            const struct esdit *e = &O[i].esq[k];
            if (e->type == T_PC) cms_tent_pc(l, &O[i], e);
            else if (e->type == 6) cms_tent_pr(l, e);
            else cms_tent_sym(l, e);
        }
        if (i == cxd_obj) cms_tent_add(l, TK_CXD);
    }
}

/* name zero; REFINFO the length, value the place in the area.  0, or 1 with the message printed. */
static int cms_table_pr(unsigned char *t, const struct tent *e)
{
    int px = cms_pr_find(e->name);
    const struct prent *pr;
    if (px < 0) {
        fprintf(stderr, "ld370: --cms-module: the pseudo-register '%s' has no entry in the "
                        "pseudo-register table; no module written\n", mvs_nm(e->name));
        return 1;
    }
    pr = &PRT[px];
    mvs_put24(t + 9, pr->len);
    mvs_put32(t + 12, (unsigned long)pr->off);
    return 0;
}

/* The entry of a name the link defined: 1 when it was written, 0 when the name has no
 * definition (the entry stays all zero). */
static int cms_table_sym(unsigned char *t, const unsigned char *name, int gi, int *nunres)
{
    if (gi >= 0 && G[gi].is_sect && (G[gi].type == T_SD || G[gi].type == T_PC)) {
        long fac = (G[gi].org + cms_load) - G[gi].asm_addr;   /* relocation factor, signed */
        memcpy(t, name, 8);
        mvs_put24(t + 9, (unsigned long)fac & 0xFFFFFFUL);
        mvs_put32(t + 12, (unsigned long)(G[gi].org + cms_load));
        t[16] = (unsigned char)(0x02 | (fac < 0 ? 0x01 : 0));       /* CSECT, REFNEG */
        return 1;
    }
    if (gi >= 0 && G[gi].is_sect && G[gi].type == T_CM) {
        memcpy(t, name, 8);
        mvs_put24(t + 9, G[gi].len);
        mvs_put32(t + 12, (unsigned long)(G[gi].org + cms_load));
        return 1;
    }
    if (gi >= 0 && G[gi].type == 0x03 && G[gi].owner >= 0 && G[G[gi].owner].is_sect) {
        memcpy(t, name, 8);
        mvs_put32(t + 12, (unsigned long)(G[G[gi].owner].org + G[gi].in_addr + cms_load));
        return 1;
    }
    /* CMS writes an all-zero entry; only its value, a loader work-area address, varies.
     * A weak external left unresolved is not an error: UNRES stays clear. */
    if (!(gi >= 0 && G[gi].type == T_WX)) (*nunres)++;
    return 0;
}

/* One 20-byte entry of the loader table.  0, or 1 with the message printed. */
static int cms_table_entry(unsigned char *t, const struct tent *e, int *nunres)
{
    int gi;
    if (e->kind == TK_PR) return cms_table_pr(t, e);
    if (e->kind == TK_CXD) {                     /* name zero; the length of the whole area */
        mvs_put32(t + 12, (unsigned long)pr_cum);
        return 0;
    }
    if (e->dead) return 0;
    gi = e->pcg >= 0 ? e->pcg : g_find(e->name);
    if (!cms_table_sym(t, e->name, gi, nunres)) return 0;
    for (int i = 0; i < nO; i++)                 /* the name a library search looked up: REFLBT */
        if (O[i].autocalled && !memcmp(O[i].ac_name, e->name, 8)) t[16] |= 0x04;
    return 0;
}

/* The table with SYSREF and NUCON behind it; tab holds l->n + 2 entries.  0, or 1 with the
 * message printed. */
static int cms_table_build(const struct tlist *l, unsigned char *tab, int *nunres)
{
    for (long k = 0; k < l->n; k++)              /* the file holds the table in reverse order */
        if (cms_table_entry(tab + (l->n - 1 - k) * 20, &l->v[k], nunres)) return 1;
    memcpy(tab + l->n * 20, "\xE2\xE8\xE2\xD9\xC5\xC6\x40\x40", 8);      /* SYSREF */
    mvs_put24(tab + l->n * 20 + 9, 0x600); mvs_put32(tab + l->n * 20 + 12, 0x600);
    memcpy(tab + (l->n + 1) * 20, "\xD5\xE4\xC3\xD6\xD5\x40\x40\x40", 8); /* NUCON */
    return 0;
}

/* header: +0..+15 and the counts are computed; the rest is the stale loader
 * state of this CMS build, which LOADMOD does not read */
static void cms_header_build(struct cms_mod *m, const struct tlist *l)
{
    unsigned char *hdr = m->hdr;
    char sym[16];
    int cnt = CMS_SYM_START + l->npc;
    memset(hdr, 0, CMS_HDR_LEN);
    mvs_put32(hdr + 0, (unsigned long)m->entry);
    mvs_put32(hdr + 4, (unsigned long)cms_load);
    mvs_put32(hdr + 8, (unsigned long)(cms_load + m->modlen));
    mvs_put32(hdr + 12, (unsigned long)(cms_load + m->modlen));
    mvs_put32(hdr + 16, 0x00F82774UL);
    mvs_put32(hdr + 28, 0x00000161UL);
    hdr[32] = (unsigned char)(0x44 | (m->named ? 0x08 : 0) | (gm_system ? 0x01 : 0));
    hdr[33] = (unsigned char)(cms_load == CMS_USER_AREA ? 0x80 : 0x00);
    if (gm_str == 1) hdr[33] |= 0x80;
    if (gm_str == 2) hdr[33] &= 0x7F;
    hdr[33] |= (unsigned char)ld_flag2;
    mvs_put16(hdr + 34, (int)(l->n + 2));
    mvs_put16(hdr + 36, (int)pr_cum);
    mvs_put16(hdr + 40, m->with_table ? (int)(l->n + 2) : 0);
    hdr[42] = m->nunres ? 0x80 : 0x00;
    hdr[43] = (unsigned char)((gm_nomap ? 0x80 : 0) | (gm_dos ? 0x20 : 0) | (gm_all ? 0x10 : 0));
    mvs_put32(hdr + 44, 0x02C5E2C4UL);
    /* the symbol generator state after npc generated names: DSYM, JSYM, NXTSYM */
    mvs_put32(hdr + 52, (unsigned long)(cnt * 256 + 0x0C));
    mvs_put32(hdr + 56, (unsigned long)(cnt * 10));
    snprintf(sym, sizeof sym, "Z%06d", cnt);
    member_name(hdr + 60, sym);
}

/* The records: the transient SYSTEM module without STR is one F record, no header; else the
 * header, the image in chunks, and the table.  0, or what cms_put_rec returns. */
static int cms_put_all(struct cms_sink *sk, const struct cms_mod *m)
{
    int r;
    if (m->fform) return cms_put_rec(sk, mod, m->modlen);
    if ((r = cms_put_rec(sk, m->hdr, CMS_HDR_LEN))) return r;
    for (long p = 0; p < m->modlen; p += 65535)
        if ((r = cms_put_rec(sk, mod + p, m->modlen - p > 65535 ? 65535 : m->modlen - p))) return r;
    return m->with_table ? cms_put_rec(sk, m->tab, m->tablen) : 0;
}

/* open the archive and write the member head.  0, or 1 with the message printed
 * (va->f is open when the head failed). */
static int cms_vmarc_open(struct vmarc *va, const struct cms_mod *m)
{
    long lrecl;
    va->f = fopen(m->vmarc_path, "wb");
    if (!va->f) { cms_cannot_write(m->vmarc_path); return 1; }
    lrecl = m->with_table && m->tablen > 80 ? m->tablen : 80;   /* the records: header, image chunks, table */
    if (lrecl < (m->modlen > 65535 ? 65535 : m->modlen)) lrecl = m->modlen > 65535 ? 65535 : m->modlen;
    if (vmarc_begin(va, m->vmarc_fn, "MODULE", "A1", lrecl, 'V', m->vclock)) {
        cms_cannot_write(m->vmarc_path);
        return 1;
    }
    return 0;
}

/* close the archive after the last record.  0, or 1 with the message printed. */
static int cms_vmarc_close(struct vmarc *va, const struct cms_mod *m)
{
    if (vmarc_end(va)) { cms_cannot_write(m->vmarc_path); return 1; }
    if (fclose(va->f)) { va->f = NULL; cms_cannot_write(m->vmarc_path); return 1; }
    va->f = NULL;
    return 0;
}

/* Everything after the files are opened: the archive head, the records, the close of both.
 * *fp is set NULL once the MODULE file is closed.  0, or 1 with the message printed. */
static int cms_write_run(FILE **fp, struct vmarc *va, const struct cms_mod *m)
{
    struct cms_sink sk;
    int r;

    sk.f = *fp; sk.va = NULL;
    if (m->vmarc_path) {
        if (cms_vmarc_open(va, m)) return 1;
        sk.va = va;
    }
    r = cms_put_all(&sk, m);                                    /* 1 MODULE write, 2 refused, 3 archive write */
    if (r == 2) return 1;
    if (r) { cms_cannot_write(r == 1 ? m->path : m->vmarc_path); return 1; }
    if (fclose(*fp)) { *fp = NULL; cms_cannot_write(m->path); return 1; }
    *fp = NULL;
    if (va->f && cms_vmarc_close(va, m)) return 1;
    return 0;
}

/* The MODULE file, and the archive when vmarc_path is set.  0, or 1 with the message printed.
 * Both files are closed on every way out; nothing is removed. */
static int cms_write_files(const struct cms_mod *m)
{
    FILE *f;
    struct vmarc va;
    int rc;

    va.f = NULL; va.fill = 0;
    if (m->vmarc_path && !writable(m->vmarc_path)) return 1;    /* before the MODULE is touched */
    f = fopen(m->path, "wb");
    if (!f) { cms_cannot_write(m->path); return 1; }
    rc = cms_write_run(&f, &va, m);
    if (f) fclose(f);
    if (va.f) fclose(va.f);
    return rc;
}

/* the table, the header and the files of one MODULE; l holds the names.  0, or 1 with the
 * message printed. */
static int cms_module_emit(struct cms_mod *m, const struct tlist *l)
{
    int rc = 1;
    if (l->n + 2 > 65535 / 20) {
        fprintf(stderr, "ld370: --cms-module: %ld loader table entries do not fit one record\n", l->n + 2);
        return 1;
    }
    m->tablen = (l->n + 2) * 20;
    m->tab = calloc((size_t)(l->n + 2), 20);
    if (!m->tab) { fprintf(stderr, "ld370: out of memory\n"); return 1; }
    if (!cms_table_build(l, m->tab, &m->nunres)) {
        cms_header_build(m, l);
        trace("  CMS MODULE: entry %06lX, image %06lX..%06lX, %ld loader table entries, %d undefined",
              m->entry, cms_load, cms_load + m->modlen, l->n + 2, m->nunres);
        rc = cms_write_files(m);
    }
    free(m->tab);
    m->tab = NULL;
    return rc;
}

static int write_cms_module(const char *path, const char *entryname, long entry_rel, long modlen,
                            const char *vmarc_path, const char *vmarc_fn, const struct ldclock *vclock)
{
    struct cms_mod m;
    struct tlist l = { NULL, 0, 0, 0 };
    int rc = 1;

    memset(&m, 0, sizeof m);
    m.modlen = modlen;
    m.path = path; m.vmarc_path = vmarc_path; m.vmarc_fn = vmarc_fn; m.vclock = vclock;
    m.fform = cms_trans && gm_system && gm_str != 1;   /* transient SYSTEM module without STR: one F record, no header */
    m.with_table = !gm_nomap && !cms_trans;
    if (!cms_module_precheck(modlen) && !cms_entry_addr(entryname, entry_rel, &m.entry, &m.named)) {
        cms_names_collect(&l);
        rc = cms_module_emit(&m, &l);
    }
    free(l.v);
    cms_pr_free();
    return rc;
}

/* ---- --cms-module --pack -vmarc: host files into one VMARC archive.  Each operand is
 * FN.FT=FILE.  FT MODULE: FILE is a MODULE as --cms-module writes it (2-byte length +
 * record), copied record by record, RECFM V.  FT TEXT: FILE is an object deck, a whole
 * number of 80-byte cards, RECFM F.  Every input is read through once to check it and to
 * find its longest record (the LRECL in the member head) before anything is written; the
 * second pass copies it.  A failure after the archive is opened removes the archive. ---- */

struct vpmem {
    char fn[9], ft[9];
    const char *file;
    int text;                   /* FT TEXT (F 80), else MODULE (V) */
    long lrecl;                 /* the longest record */
};

static void vp_upper(char *d, const char *s, size_t n)
{
    size_t i;
    for (i = 0; i < n; i++) d[i] = s[i] >= 'a' && s[i] <= 'z' ? (char)(s[i] - 'a' + 'A') : s[i];
    d[n] = '\0';
}

/* FN.FT=FILE; 0, or 2 with the message printed */
static int vp_parse(struct vpmem *m, const char *spec)
{
    const char *eq = strchr(spec, '='), *dot;
    char id[64];
    size_t idn;

    if (!eq || eq == spec || !eq[1]) {
        fprintf(stderr, "ld370: --pack -vmarc: '%s' is not FN.FT=FILE\n", spec);
        return 2;
    }
    idn = (size_t)(eq - spec);
    dot = idn < sizeof id ? memchr(spec, '.', idn) : NULL;
    if (!dot) {
        fprintf(stderr, "ld370: --pack -vmarc: '%s' is not FN.FT=FILE (the file id is a name, a period, a type)\n", spec);
        return 2;
    }
    memcpy(id, spec, idn); id[idn] = '\0';
    id[dot - spec] = '\0';
    if (!cms_valid_name(id)) {
        fprintf(stderr, "ld370: --pack -vmarc: '%s' is not a CMS file name (1-8 characters: letters, digits, "
                        "$ + - : _)\n", id);
        return 2;
    }
    vp_upper(m->fn, id, strlen(id));
    if (strlen(id + (dot - spec) + 1) > 8) m->ft[0] = '\0';          /* too long to be a type below */
    else vp_upper(m->ft, id + (dot - spec) + 1, strlen(id + (dot - spec) + 1));
    if (!strcmp(m->ft, "TEXT")) m->text = 1;
    else if (!strcmp(m->ft, "MODULE")) m->text = 0;
    else {
        fprintf(stderr, "ld370: --pack -vmarc: the file type of '%.*s' is not supported (MODULE or TEXT)\n",
                (int)idn, spec);
        return 2;
    }
    m->file = eq + 1;
    m->lrecl = 0;
    return 0;
}

/* 1 after a read error, with the message printed */
static int vp_rderr(const char *file)
{
    fprintf(stderr, "ld370: cannot read %s: %s\n", file, strerror(errno));
    return 1;
}

static int vp_changed(const char *file)
{
    fprintf(stderr, "ld370: %s changed while it was read\n", file);
    return 1;
}

/* read one input through: sets m->lrecl.  0, 1 (cannot read) or 2 (refused, message printed). */
static int vp_check(struct vpmem *m, unsigned char *buf)
{
    FILE *f = fopen(m->file, "rb");
    long nrec = 0, first = 0, n = 0;
    int rc = 0;
    size_t k;

    if (!f) { fprintf(stderr, "ld370: cannot open %s: %s\n", m->file, strerror(errno)); return 1; }
    if (m->text) {
        while ((k = fread(buf, 1, 4096, f)) > 0) n += (long)k;
        if (ferror(f)) rc = vp_rderr(m->file);
        else if (n == 0 || n % 80) {
            fprintf(stderr, "ld370: --pack -vmarc: %s is %ld bytes, not a whole number of 80-byte cards "
                            "(%s.%s is an F 80 file)\n", m->file, n, m->fn, m->ft);
            rc = 2;
        }
        m->lrecl = 80;
    } else {
        for (;;) {
            unsigned char l[2];
            k = fread(l, 1, 2, f);
            if (k == 0 && !ferror(f)) break;
            if (ferror(f)) { rc = vp_rderr(m->file); break; }
            if (k != 2) {
                fprintf(stderr, "ld370: --pack -vmarc: %s ends inside the length of record %ld; it is not a "
                                "MODULE (--cms-module output)\n", m->file, nrec + 1);
                rc = 2; break;
            }
            n = (l[0] << 8) | l[1];
            if (n == 0) {
                fprintf(stderr, "ld370: --pack -vmarc: %s has an empty record (record %ld); VMARC cannot hold one\n",
                        m->file, nrec + 1);
                rc = 2; break;
            }
            k = fread(buf, 1, (size_t)n, f);
            if (ferror(f)) { rc = vp_rderr(m->file); break; }
            if (k != (size_t)n) {
                fprintf(stderr, "ld370: --pack -vmarc: %s ends inside record %ld; it is not a MODULE "
                                "(--cms-module output)\n", m->file, nrec + 1);
                rc = 2; break;
            }
            if (++nrec == 1) first = n;
            if (n > m->lrecl) m->lrecl = n;
        }
        if (!rc && (nrec < 2 || first != 80)) {
            fprintf(stderr, "ld370: --pack -vmarc: %s is not a MODULE (--cms-module output): it holds the "
                            "80-byte header record and the image (and, as a rule, the loader table)\n", m->file);
            rc = 2;
        }
    }
    fclose(f);
    return rc;
}

/* the records of one checked input into the archive; 0, 1 (input) or 3 (archive write) */
static int vp_copy(struct vmarc *v, const struct vpmem *m, unsigned char *buf)
{
    FILE *f = fopen(m->file, "rb");
    int rc = 0;

    if (!f) { fprintf(stderr, "ld370: cannot open %s: %s\n", m->file, strerror(errno)); return 1; }
    for (;;) {
        unsigned char l[2];
        long n;
        if (m->text) {
            size_t k = fread(buf, 1, 80, f);
            if (k == 0 && !ferror(f)) break;
            if (k != 80) { rc = ferror(f) ? vp_rderr(m->file) : vp_changed(m->file); break; }
            n = 80;
        } else {
            size_t k = fread(l, 1, 2, f);
            if (k == 0 && !ferror(f)) break;
            n = k == 2 ? (l[0] << 8) | l[1] : 0;
            if (n == 0 || fread(buf, 1, (size_t)n, f) != (size_t)n) {
                rc = ferror(f) ? vp_rderr(m->file) : vp_changed(m->file);
                break;
            }
        }
        mvs_put16(l, (int)n);
        if (vmarc_bytes(v, l, 2) || vmarc_bytes(v, buf, n)) { rc = 3; break; }
    }
    fclose(f);
    return rc;
}

/* spec: n operands FN.FT=FILE.  0, 1 (I/O) or 2 (refused: usage or input), messages printed */
static int write_vmarc_pack(const char *path, char **spec, int n, const struct ldclock *clk)
{
    struct vpmem *m = calloc((size_t)n, sizeof *m);
    unsigned char *buf = malloc(65535);
    struct vmarc v;
    int i, j, rc = 0, opened = 0;

    v.f = NULL; v.fill = 0;
    if (!m || !buf) { fprintf(stderr, "ld370: out of memory\n"); rc = 1; goto done; }
    for (i = 0; i < n; i++) if ((rc = vp_parse(&m[i], spec[i]))) goto done;
    for (i = 0; i < n; i++)
        for (j = 0; j < i; j++)
            if (!strcmp(m[i].fn, m[j].fn) && !strcmp(m[i].ft, m[j].ft)) {
                fprintf(stderr, "ld370: --pack -vmarc: the file %s %s A1 is named twice\n", m[i].fn, m[i].ft);
                rc = 2; goto done;
            }
    for (i = 0; i < n; i++) if ((rc = vp_check(&m[i], buf))) goto done;

    v.f = fopen(path, "wb");
    if (!v.f) { fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno)); rc = 1; goto done; }
    opened = 1;
    for (i = 0; i < n; i++) {
        int r = vmarc_begin(&v, m[i].fn, m[i].ft, "A1", m[i].lrecl, m[i].text ? 'F' : 'V', clk) ? 3 : 0;
        if (!r) r = vp_copy(&v, &m[i], buf);
        if (!r && vmarc_end(&v)) r = 3;
        if (r) {
            if (r == 3) fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno));
            rc = 1; goto done;
        }
    }
    if (fclose(v.f)) { v.f = NULL; fprintf(stderr, "ld370: cannot write %s: %s\n", path, strerror(errno)); rc = 1; goto done; }
    v.f = NULL;
done:
    if (v.f) fclose(v.f);
    if (rc && opened) remove(path);          /* no half archive stays behind */
    free(m); free(buf);
    return rc;
}

static void usage(FILE *f)
{
    fprintf(f,
                "usage: ld370 [-v] -o OUT [-L DIR -l NAME] [--include NAME] [--entry NAME]\n"
                "             [--alias NAME]... [-xmit] [-iebcopy] [--dsn DS] [--name N] [--blocksize N]\n"
                "             [--ac N] [--rent|--norent] [--reus|--noreus] [--refr]\n"
                "             [--sparse-text] [--warn-shadow] [--map FILE [--xref]] OBJ...\n"
                "         -o OUT writes a load-module member; -xmit/-iebcopy also\n"
                "         emit OUT.xmit / OUT.iebcopy (host->MVS transport).  OUT defaults to a.out;\n"
                "         with --cms-module there is no default and -o is required.\n"
                "       ld370 --cms-module [--load-address HEX|trans] [--entry NAME] [--allow-unresolved]\n"
                "             [--genmod LIST] [--cms-load LIST] [-vmarc [--name FN]] -o OUT [-L DIR -l NAME]\n"
                "             [--include NAME] OBJ...\n"
                "         writes a VM/370 CMS MODULE (record stream: 2-byte length + record) linked\n"
                "         for the load address, default 20000; trans is LOAD ORIGIN TRANS (X'E000').\n"
                "         --genmod gives the options of GENMOD (map nomap str nostr system os dos all),\n"
                "         --cms-load those of LOAD (nomap noauto nolibe type norep noinv nodup), comma\n"
                "         separated.  A transient module with system and without str is the one F\n"
                "         record, no header.  Refuses what it cannot write.\n"
                "         (a CMS TXTLIB, named *.txtlib, is a library here: ld370 --cms-module ... LIB.txtlib)\n"
                "         -vmarc also writes OUT.vmarc, the MODULE as the VMARC archive (method\n"
                "         STORE) of the file FN MODULE A1; FN is --name, default the -o name.\n"
                "       ld370 --cms-module --pack -vmarc -o OUT FN.FT=FILE [FN.FT=FILE ...]\n"
                "         no link: packs the files into OUT.vmarc, a VMARC archive (STORE), one\n"
                "         member FN FT A1 each.  FT is MODULE (a --cms-module output, copied\n"
                "         record by record) or TEXT (an F 80 file: its size is a multiple of 80).\n"
                "       ld370 --version | -V\n"
                "         print the toolchain version and the commit it was built from.\n"
                "       ld370 --help | -h\n"
                "         print this text.\n"
                "       ld370 --pack M1 [M2 ...] -o OUT [-xmit] [-iebcopy]\n"
                "             [--ac N] [--rent] [--reus] [--refr] [--norent] [--noreus]\n"
                "             [--blocksize N]\n"
                "         pack pre-built member(s) into OUT.xmit / OUT.iebcopy (no linking);\n"
                "         member name = file basename, or NAME=FILE to set it; default -xmit.\n"
                "         Pack each member's .iebcopy, NOT its bare .lm: the AC and\n"
                "         RENT/REUS live in the PDS directory, which only the .iebcopy form\n"
                "         carries --\n"
                "             ld370 -o NAME --name NAME obj... -iebcopy\n"
                "             ld370 --pack NAME=NAME.iebcopy -o OUT -xmit\n"
                "         A bare member packs at --entry NAME, else @@CRT0, found in its\n"
                "         CESD (entry 0 when it has no @@CRT0, #850), and takes --ac and the\n"
                "         attribute options from THIS command, not from its build.\n"
                "         --blocksize N sets the target library BLKSIZE (default 15040;\n"
                "         use the SAME value when building and packing a module).\n"
                "         A module is marked neither RENT nor REUS unless asked, as IEWL\n"
                "         does: --rent/--reus/--refr SET the PDS2 attributes; --norent and\n"
                "         --noreus are accepted and change nothing on their own.  REFR is\n"
                "         PDS2ATR2, not ATR1.  The attributes reach the DIRECTORY\n"
                "         entry, so they are visible only in -iebcopy/-xmit output --\n"
                "         a bare -o member is byte-identical with and without them.\n"
                "         --alias NAME adds an alias directory entry (IEWL ALIAS): it enters\n"
                "         at NAME if NAME is a symbol of the module, else at the entry point.\n"
                "         --pack keeps the aliases of its -iebcopy inputs.\n"
                "         --map FILE writes a text load map (\"-\" = stdout): each section in\n"
                "         origin order with its input -- object path, or archive(member)\n"
                "         and whether --include or autocall pulled it -- its entries\n"
                "         beneath it, and any unresolved names.  No clock, so maps diff.\n"
                "         --xref adds, under each section, every address constant naming an\n"
                "         external symbol: its offset, A/V, the name and where it resolved.\n"
                "         --sparse-text omits text records no TXT card covered, so a DS\n"
                "         reservation is left unwritten.  OFF by default: it costs\n"
                "         byte-fidelity to IEWL (which writes those records) and relies on\n"
                "         program fetch zeroing what it does not load -- measured on MVS\n"
                "         3.8j, but not under storage pressure.  internals/measurements/.\n");
}

/* What a --pack input is when it is not a member: an archive, an object deck
 * or an XMIT, or NULL. */
static const char *pack_not_member(const unsigned char *b, long n)
{
    if (n < 8) return NULL;
    if (!memcmp(b, "!<arch>\n", 8)) return "an archive";
    if (b[0] == 0x02) return "an object deck (link it first)";
    if (b[2] == 0xC9 && b[3] == 0xD5 && b[4] == 0xD4 && b[5] == 0xD9) return "a TSO transmission (XMIT)";
    return NULL;
}

/* The options that take a value.  One given last used to fall through to the
 * input list -- `-e' last reported "cannot open -e" (#807). */
static int takes_value(const char *a)
{
    static const char *const v[] = { "-o", "--dsn", "--name", "--entry", "-e", "--alias",
        "--include", "-i", "--map", "--ac", "--blocksize", "-L", "-l", "--load-address", "--genmod", "--cms-load", NULL };
    for (int k = 0; v[k]; k++) if (!strcmp(a, v[k])) return 1;
    return 0;
}

/* The option list of a CMS command the module file records: --genmod is GENMOD's
 * (MAP NOMAP STR NOSTR SYSTEM OS DOS ALL), --cms-load is LOAD's (NOMAP NOAUTO NOLIBE TYPE
 * NOREP NOINV NODUP and their opposites).  Words are separated by commas, in either case. */
static int cms_options(const char *opt, const char *list, int genmod)
{
    const char *p = list;
    while (*p) {
        char w[16]; size_t n = 0;
        while (*p == ',') p++;
        if (!*p) break;
        while (*p && *p != ',') { if (n < sizeof w - 1) w[n++] = (char)((*p >= 'A' && *p <= 'Z') ? *p + 32 : *p); p++; }
        w[n] = 0;
        if (genmod) {
            if (!strcmp(w, "map")) gm_nomap = 0;
            else if (!strcmp(w, "nomap")) gm_nomap = 1;
            else if (!strcmp(w, "str")) gm_str = 1;
            else if (!strcmp(w, "nostr")) gm_str = 2;
            else if (!strcmp(w, "system")) gm_system = 1;
            else if (!strcmp(w, "os")) gm_dos = 0;
            else if (!strcmp(w, "dos")) gm_dos = 1;
            else if (!strcmp(w, "all")) gm_all = 1;
            else goto bad;
        } else {
            if (!strcmp(w, "nomap")) ld_flag2 |= 0x40;
            else if (!strcmp(w, "map")) ld_flag2 &= ~0x40;
            else if (!strcmp(w, "noauto")) ld_flag2 |= 0x10;
            else if (!strcmp(w, "auto")) ld_flag2 &= ~0x10;
            else if (!strcmp(w, "nolibe")) { ld_flag2 |= 0x01; ld_nolibe = 1; }
            else if (!strcmp(w, "libe")) { ld_flag2 &= ~0x01; ld_nolibe = 0; }
            else if (!strcmp(w, "type")) ld_flag2 |= 0x08;
            else if (!strcmp(w, "notype")) ld_flag2 &= ~0x08;
            else if (!strcmp(w, "norep")) ld_flag2 |= 0x04;
            else if (!strcmp(w, "rep")) ld_flag2 &= ~0x04;
            else if (!strcmp(w, "noinv")) ld_flag2 |= 0x02;
            else if (!strcmp(w, "inv")) ld_flag2 &= ~0x02;
            else if (!strcmp(w, "nodup")) ld_nodup = 1;
            else if (!strcmp(w, "dup")) ld_nodup = 0;
            else if (!strcmp(w, "clear") || !strcmp(w, "noclear")) ;    /* the image is always zero-filled */
            else goto bad;
        }
    }
    return 0;
bad:
    fprintf(stderr, "ld370: %s: not an option of %s (%s)\n", opt, genmod ? "GENMOD" : "LOAD",
            genmod ? "map, nomap, str, nostr, system, os, dos, all"
                   : "nomap, noauto, nolibe, type, norep, noinv, nodup, and their opposites");
    return 2;
}

/* A whole decimal number, or -1 with a message naming the option. */
static long number_arg(const char *opt, const char *val)
{
    char *end;
    long n = strtol(val, &end, 10);
    if (!*val || *end || n < 0) {
        fprintf(stderr, "ld370: %s takes a number, not '%s'\n", opt, val);
        return -1;
    }
    return n;
}

/* An OS/360 object deck: 80-byte cards, each beginning X'02', with an END card.
 * Anything else used to link at rc 0 into an empty member (`ld370 -o T hello.c',
 * #807). */
static const char *not_a_deck(const unsigned char *d, long n)
{
    int end = 0;
    if (n >= 8 && !memcmp(d, "!<arch>\n", 8)) return "is an archive; name it with .a, or link it with -l";
    if (txtlib_is(d, n)) return "is a CMS TXTLIB, not an object deck; name it with .txtlib to use it as a library";
    if (n >= 8 && d[2] == 0xC9 && d[3] == 0xD5 && d[4] == 0xD4 && d[5] == 0xD9 && d[6] == 0xF0 && d[7] == 0xF1)
        return "is a TSO transmission (XMIT), not an object deck";
    if (n <= 0 || n % 80) return "is not an object deck (not a multiple of 80-byte cards)";
    for (long k = 0; k < n; k += 80) {
        if (d[k] != 0x02) return "is not an object deck (a card does not begin X'02')";
        if (d[k + 1] == 0xC5 && d[k + 2] == 0xD5 && d[k + 3] == 0xC4) end = 1;
    }
    return end ? NULL : "is not an object deck (no END card)";
}

int main(int argc, char **argv)
{
    const char *outfile = NULL, *unloadfile = NULL, *mname = NULL;
    const char *xmitfile = NULL, *dsn = NULL, *entryname = NULL, *mapfile = NULL;
    int want_xref = 0;
    /* command-line lists, sized to argc (their exact upper bound -- each entry is
     * a distinct argv slot); no fixed cap to silently drop past. */
    const char **objfiles = malloc((size_t)argc * sizeof *objfiles);
    char **packspec      = malloc((size_t)argc * sizeof *packspec);
    char **Ldir          = malloc((size_t)argc * sizeof *Ldir);
    const char **incspec = malloc((size_t)argc * sizeof *incspec); int ninc = 0;
    const char **aliasv  = malloc((size_t)argc * sizeof *aliasv);  int naliasv = 0;
    if (!objfiles || !packspec || !Ldir || !incspec || !aliasv) { fprintf(stderr, "ld370: out of memory\n"); return 1; }
    int nobjf = 0, npack = 0, nLdir = 0, pack_mode = 0, i, j;
    int ac_given = 0, blk_given = 0;
    int want_xmit = 0, want_unload = 0;          /* -xmit/-iebcopy: no-arg format flags (additive) */
    int want_vmarc = 0;                          /* -vmarc: also OUT.vmarc, with --cms-module */
    char xmitbuf[2048], unlbuf[2048];            /* derived <out>.xmit / <out>.iebcopy names */
    char vmarcbuf[2048];                         /* derived <out>.vmarc name */
    const char *vmarc_fn = NULL;                 /* the file name in the archive */
    struct ldclock vclock;                       /* the member date, resolved before any output is opened */
    const char *link_input = NULL;               /* first object/archive/-l/-L: refused with --pack (#894) */
    FILE *f;

    for (i = 1; i < argc; i++) {
        if (takes_value(argv[i]) && i + 1 >= argc) {
            fprintf(stderr, "ld370: %s needs a value\n", argv[i]);
            return 2;
        }
        if (!strcmp(argv[i], "--version") || !strcmp(argv[i], "-V")) { printf("ld370 %s (%s)\n", CC370_VERSION, CC370_COMMIT); return 0; }
        else if (!strcmp(argv[i], "--help") || !strcmp(argv[i], "-h")) { usage(stdout); return 0; }
        else if (!strcmp(argv[i], "-o") && i + 1 < argc) outfile = argv[++i];
        else if (!strcmp(argv[i], "-iebcopy")) want_unload = 1;   /* also emit OUT.iebcopy (unloaded PDS) */
        else if (!strcmp(argv[i], "-xmit")) want_xmit = 1;        /* also emit OUT.xmit (TSO TRANSMIT) */
        else if (!strcmp(argv[i], "-vmarc")) want_vmarc = 1;      /* also emit OUT.vmarc (CMS VMARC archive) */
        /* NB: no -lmod flag -- it would collide with -l (link libmod.a); the
           load-module member at -o is the default output, no flag needed. */
        else if (!strcmp(argv[i], "--dsn") && i + 1 < argc) dsn = argv[++i];
        else if (!strcmp(argv[i], "--name") && i + 1 < argc) mname = argv[++i];
        else if ((!strcmp(argv[i], "--entry") || !strcmp(argv[i], "-e")) && i + 1 < argc) entryname = argv[++i];
        else if (!strcmp(argv[i], "--alias") && i + 1 < argc) aliasv[naliasv++] = argv[++i];
        else if ((!strcmp(argv[i], "--include") || !strcmp(argv[i], "-i")) && i + 1 < argc) incspec[ninc++] = argv[++i];
        else if (!strcmp(argv[i], "--map") && i + 1 < argc) mapfile = argv[++i];   /* text load map, "-" = stdout */
        else if (!strcmp(argv[i], "--xref")) want_xref = 1;           /* add the references to the map */
        else if (!strcmp(argv[i], "--cms-module")) cms_module = 1;     /* write a VM/370 CMS MODULE */
        else if (!strcmp(argv[i], "--genmod") && i + 1 < argc) { if (cms_options("--genmod", argv[++i], 1)) return 2; cms_opt_given = 1; }
        else if (!strcmp(argv[i], "--cms-load") && i + 1 < argc) { if (cms_options("--cms-load", argv[++i], 0)) return 2; cms_opt_given = 1; }
        else if (!strcmp(argv[i], "--load-address") && i + 1 < argc && !strcmp(argv[i + 1], "trans")) {
            i++; cms_trans = 1; cms_load = CMS_TRANS_AREA; cms_load_given = 1;     /* LOAD ORIGIN TRANS */
        }
        else if (!strcmp(argv[i], "--load-address") && i + 1 < argc) {
            char *end; unsigned long v;
            const char *a = argv[++i], *q;
            for (q = a; (*q >= '0' && *q <= '9') || (*q >= 'A' && *q <= 'F') || (*q >= 'a' && *q <= 'f'); q++)
                ;                                                  /* hex digits only: no 0x, blanks or sign */
            v = strtoul(a, &end, 16);
            if (!*a || *q || *end || v > 0xFFFFFFUL || v % 8 || v < (unsigned long)CMS_USER_AREA) {
                fprintf(stderr, "ld370: --load-address takes a hexadecimal address, a multiple of 8, "
                                "from 20000 to FFFFF8, or trans, not '%s'\n", a);
                return 2;
            }
            cms_load = (long)v; cms_load_given = 1;
        }
        else if (!strcmp(argv[i], "--sparse-text")) sparse_text = 1;  /* elide records no TXT card covered */
        else if (!strcmp(argv[i], "--pack")) pack_mode = 1;       /* positional args after this are members to pack */
        else if (!strcmp(argv[i], "--verbose") || !strcmp(argv[i], "-v")) verbose = 1;
        else if (!strcmp(argv[i], "--allow-unresolved")) allow_unresolved = 1;
        else if (!strcmp(argv[i], "--warn-shadow")) warn_shadow = 1;
        else if (!strcmp(argv[i], "--ac") && i + 1 < argc) {
            /* PDSAPFAC is one byte: 300 was stored as 44 (#807). */
            long ac = number_arg("--ac", argv[++i]);
            if (ac < 0) return 2;
            if (ac > 255) { fprintf(stderr, "ld370: --ac %ld out of range (0..255)\n", ac); return 2; }
            apfcode = (int)ac; ac_given = 1;
        }
        else if (!strcmp(argv[i], "--norent")) no_rent = 1;       /* clear PDS2RENT */
        else if (!strcmp(argv[i], "--noreus")) no_reus = 1;       /* clear PDS2REUS */
        else if (!strcmp(argv[i], "--rent")) set_rent = 1;        /* set PDS2RENT */
        else if (!strcmp(argv[i], "--reus")) set_reus = 1;        /* set PDS2REUS */
        else if (!strcmp(argv[i], "--refr")) set_refr = 1;        /* set PDS2REFR (ATR2) */
        else if (!strcmp(argv[i], "--blocksize") && i + 1 < argc) {
            blk_given = 1;
            src_blksize = number_arg("--blocksize", argv[++i]);   /* "abc" said "0 out of range" (#807) */
            if (src_blksize < 0) return 2;
        }
        /* -l and -L belong to a link.  After --pack they are refused before a
         * library is searched; before it, after the loop (#894). */
        else if (pack_mode && (!strncmp(argv[i], "-L", 2) || !strncmp(argv[i], "-l", 2)))
            return pack_link_input(argv[i]);
        else if (!strcmp(argv[i], "-L") && i + 1 < argc) { link_input = argv[i]; Ldir[nLdir++] = argv[++i]; }
        else if (!strncmp(argv[i], "-L", 2)) { link_input = argv[i]; Ldir[nLdir++] = argv[i] + 2; }
        else if (!strcmp(argv[i], "-l") && i + 1 < argc) { int r; link_input = argv[i + 1]; r = load_lib(argv[++i], Ldir, nLdir); if (r) return r; }
        else if (!strncmp(argv[i], "-l", 2)) { int r; link_input = argv[i]; r = load_lib(argv[i] + 2, Ldir, nLdir); if (r) return r; }
        else if (argv[i][0] == '-' && argv[i][1]) {         /* was taken as an input file (#807) */
            fprintf(stderr, "ld370: unknown option '%s' (ld370 --help)\n", argv[i]);
            return 2;
        }
        else if (pack_mode) packspec[npack++] = argv[i];   /* member to pack */
        else if (ends_with(argv[i], ".a") || ends_with_ci(argv[i], ".txtlib")) { int r; if (!link_input) link_input = argv[i]; r = load_archive(argv[i]); if (r) return r; }
        else { if (!link_input) link_input = argv[i]; objfiles[nobjf++] = argv[i]; }
    }
    /* --pack links nothing.  An operand named before it went into the link
     * list and the pack ignored it -- rc 0, the library one member short
     * (#894); and --pack with no member at all linked the operands instead. */
    if (pack_mode && link_input) return pack_link_input(link_input);
    if (pack_mode && !npack) {
        fprintf(stderr, "ld370: --pack names no member to pack (ld370 --pack MEMBER... -o OUT)\n");
        return 2;
    }
    if (!cms_module) {
        int k;
        for (k = 0; k < nAR; k++)
            if (AR[k].txtlib) {
                fprintf(stderr, "ld370: %s is a CMS TXTLIB; it is a library for --cms-module\n", AR[k].path);
                return 2;
            }
    }
    if ((cms_load_given || cms_opt_given) && !cms_module) {
        fprintf(stderr, "ld370: %s needs --cms-module\n", cms_load_given ? "--load-address" : "--genmod and --cms-load");
        return 2;
    }
    if (want_vmarc && !cms_module) {
        fprintf(stderr, "ld370: -vmarc belongs to --cms-module\n");
        return 2;
    }
    if (cms_module) {
        const struct { const char *name; int set; } not_for_cms[] = {
            { "--map", mapfile != NULL }, { "--dsn", dsn != NULL }, { "--name", mname != NULL && !want_vmarc },
            { "--pack", pack_mode != 0 && !want_vmarc }, { "-xmit", want_xmit != 0 }, { "-iebcopy", want_unload != 0 },
            { "--alias", naliasv != 0 }, { "--xref", want_xref != 0 }, { "--sparse-text", sparse_text != 0 },
            { "--ac", ac_given != 0 }, { "--rent", set_rent != 0 }, { "--norent", no_rent != 0 },
            { "--reus", set_reus != 0 }, { "--noreus", no_reus != 0 }, { "--refr", set_refr != 0 },
            { "--blocksize", blk_given != 0 },
        };
        const char *bad = NULL;
        size_t nb;
        for (nb = 0; !bad && nb < sizeof not_for_cms / sizeof *not_for_cms; nb++)
            if (not_for_cms[nb].set) bad = not_for_cms[nb].name;
        if (bad) {
            if (!strcmp(bad, "--name") || !strcmp(bad, "--pack")) /* these two are allowed with -vmarc */
                fprintf(stderr, "ld370: %s applies to --cms-module only with -vmarc\n", bad);
            else
                fprintf(stderr, "ld370: %s is a load-module option and does not apply to --cms-module\n", bad);
            return 2;
        }
        if (!outfile) { fprintf(stderr, "ld370: --cms-module needs -o OUT\n"); return 2; }
        if (pack_mode) {
            const struct { const char *name; int set; } not_for_pack[] = {
                { "--name", mname != NULL }, { "--entry", entryname != NULL }, { "--include", ninc != 0 },
                { "--load-address", cms_load_given != 0 }, { "--allow-unresolved", allow_unresolved != 0 },
                { "--genmod and --cms-load", cms_opt_given != 0 },
            };
            size_t nb;
            for (nb = 0; nb < sizeof not_for_pack / sizeof *not_for_pack; nb++)
                if (not_for_pack[nb].set) {
                    fprintf(stderr, "ld370: %s is a link option and does not apply to --pack\n", not_for_pack[nb].name);
                    return 2;
                }
            ld_clock(&vclock, "the VMARC member date");
            return write_vmarc_pack(with_suffix(vmarcbuf, sizeof vmarcbuf, outfile, ".vmarc"), packspec, npack, &vclock);
        }
        if (want_vmarc) {
            vmarc_fn = mname ? mname : member_from_out(outfile);
            if (!cms_valid_name(vmarc_fn)) {
                fprintf(stderr, "ld370: '%s' is not a CMS file name (1-8 characters: letters, digits, "
                                "$ + - : _)\n", vmarc_fn);
                return 2;
            }
            if (cms_trans && gm_system && gm_str != 1) {
                fprintf(stderr, "ld370: -vmarc does not apply to the headerless SYSTEM module form "
                                "(add --genmod STR)\n");
                return 2;
            }
            ld_clock(&vclock, "the VMARC member date");   /* a bad LDDATE/LDTIME ends here, before a file is opened */
        }
    }
    if (!dsn) dsn = "IBMUSER.HOST.LOAD";       /* INM_DSNAM default; RECEIVE DA(...) overrides */

    /* Refuse a set/clear pair rather than resolve it.  Last-wins and set-wins are
     * both defensible, which is the reason neither is right: the caller asked for
     * two incompatible things and the only honest answer is to say so.  Same shape
     * as --blocksize's range check below and ar370's size-field bound. */
    if ((set_rent && no_rent) || (set_reus && no_reus)) {
        fprintf(stderr, "ld370: %s given with %s; the two ask for opposite "
                        "attributes and ld370 will not choose between them\n",
                (set_rent && no_rent) ? "--rent" : "--reus",
                (set_rent && no_rent) ? "--norent" : "--noreus");
        return 2;
    }

    /* --blocksize bounds: >= 1K (smallest IEWL text size), and small enough that the
     * unloaded-PS BLKSIZE (UNLOAD_BLKSIZE = src_blksize + 20) stays within the
     * conventional 32760 QSAM/BLKSIZE ceiling -- so RECEIVE can allocate the PS form
     * and the COPYR1 off-14 / INMR02 halfword fields never overflow.  32740 keeps
     * both the library blocksize and N+20 valid (real LINKLIBs are 6144..19069). */
    if (src_blksize < 1024 || src_blksize > 32740) {
        fprintf(stderr, "ld370: --blocksize %ld out of range (1024..32740)\n", src_blksize);
        return 2;
    }
    maxtext = pick_maxtext(src_blksize);

    /* --alias names a second directory entry for the member being LINKED.  A pack
     * has no single member to attach it to -- its aliases come from the -iebcopy
     * inputs, which carry them -- so refuse rather than guess which one. */
    for (i = 0; i < naliasv; i++)
        if (!valid_member_name(aliasv[i])) {
            fprintf(stderr, "ld370: invalid alias name '%s' (1-8 chars, letter or @#$ "
                            "first, then letters/digits/@#$)\n", aliasv[i]);
            return 2;
        }
    /* --xref is printed into the map, as IEWL's XREF includes its MAP. */
    if (want_xref && !mapfile) {
        fprintf(stderr, "ld370: --xref adds the references to the load map; give --map FILE\n");
        return 2;
    }
    /* A pack links nothing, so there is no map to write -- refused, not dropped:
     * a flag the parser accepts and the pack path ignores is cc370#37's shape. */
    if (mapfile && pack_mode) {
        fprintf(stderr, "ld370: --map applies to a link, not to --pack; a pack places "
                        "no sections\n");
        return 2;
    }
    if (naliasv && pack_mode) {
        fprintf(stderr, "ld370: --alias applies to a link, not to --pack; build the member "
                        "with --alias and -iebcopy, and pack that -- its aliases come along\n");
        return 2;
    }

    /* Output format is flag-driven (ld-style), not -o-extension-driven:
     * `-o OUT` always names a raw load-module member, and `-xmit` / `-iebcopy`
     * are no-arg flags that ADDITIONALLY emit OUT.xmit / OUT.iebcopy (the
     * host->MVS transport wrappers).  They never replace the member -- e.g.
     * `ld370 -o app -xmit` writes both `app` (LMOD) and `app.xmit`. */

    /* --- pack pre-built load-module members into one transport image/library.
     *     ld370 --pack M1.lm M2.lm ... -o OUT [-xmit] [-iebcopy] [NAME=FILE ...]
     *   No linking: each input is an already-built flat member.  One member is the
     *   common case (== the old --unload-from); 2+ build a multi-member library.
     *   The member name comes from the file's basename (extension stripped,
     *   uppercased) unless given explicitly as NAME=FILE.  --pack only ever emits a
     *   container, so with neither flag it defaults to -xmit. --- */
    if (npack) {
        struct umember *m = calloc((size_t)npack, sizeof *m); int rc = 0, nbare = 0;
        const char **entry_from = calloc((size_t)npack, sizeof *entry_from);   /* where a bare member's entry came from */
        if (!entry_from) { fprintf(stderr, "ld370: out of memory\n"); free(m); return 1; }
        if (!m) { fprintf(stderr, "ld370: out of memory\n"); return 1; }
        if (!outfile) { fprintf(stderr, "ld370: --pack needs -o OUT (base name)\n"); return 2; }
        /* --entry names the entry of each BARE member, looked up in its own
         * CESD (#850); a -iebcopy member keeps the entry in its directory. */
        /* The other link-only options were dropped without a word (#807). */
        if (mname) {
            fprintf(stderr, "ld370: --name applies to a link, not to --pack; name a packed "
                            "member as NAME=FILE\n");
            return 2;
        }
        if (sparse_text)
            fprintf(stderr, "ld370: warning: --sparse-text is ignored by --pack; it shapes "
                            "the text records of a link\n");
        if (warn_shadow)
            fprintf(stderr, "ld370: warning: --warn-shadow is ignored by --pack; it reports "
                            "archive members a link pulls\n");
        if (ninc) {                                 /* a link input has no place in a pack (#821) */
            fprintf(stderr, "ld370: --include names a link input; --pack takes members only\n");
            return 2;
        }
        if (allow_unresolved)
            fprintf(stderr, "ld370: warning: --allow-unresolved is ignored by --pack; a pack "
                            "resolves nothing\n");
        if (!want_unload && !want_xmit) want_xmit = 1;   /* container-only: default to xmit */
        for (i = 0; i < npack; i++) {
            char *spec = packspec[i], *eq = strchr(spec, '=');
            const char *file, *name = NULL; long n; unsigned char *buf; size_t got;
            if (eq) {                                    /* NAME=FILE: explicit member name */
                *eq = 0; name = spec; file = eq + 1;
                if (!valid_member_name(name)) {
                    fprintf(stderr, "ld370: invalid member name '%s' in --pack (1-8 chars, "
                                    "letter or @#$ first, then letters/digits/@#$)\n", name);
                    return 2;
                }
            } else file = spec;
            f = fopen(file, "rb");
            if (!f) { fprintf(stderr, "ld370: cannot read %s: %s\n", file, strerror(errno)); return 1; }
            fseek(f, 0, SEEK_END); n = ftell(f); fseek(f, 0, SEEK_SET);
            buf = malloc((size_t)(n > 0 ? n : 1));
            if (!buf) { fclose(f); fprintf(stderr, "ld370: out of memory\n"); return 1; }
            got = fread(buf, 1, (size_t)n, f); (void)got; fclose(f);

            /* Two input forms:
             *  - single-member IEBCOPY unload (COPYR1 eyecatcher 00 CA 6D 0F):
             *    self-describing -- recover the REAL PDS2 entry + modlen from its
             *    directory (the only way to get a non-zero entry into --pack).
             *  - bare .lm member: recompute modlen from the CESD (else build_userdata
             *    echoes the template's 8 -> SIZE 8 on MVS); the entry is not present
             *    in a bare member, so assume 0 (start of module). */
            /* An XMIT, an archive or an object deck is not a member: it used to
             * fail later with "cannot split member (unknown record)" (#807). */
            {
                const char *what = pack_not_member(buf, n);
                if (what) {
                    fprintf(stderr, "ld370: --pack: '%s' is %s, not a load module; pack the member "
                                    "or its -iebcopy\n", file, what);
                    free(buf); return 2;
                }
                /* anything else that is no member either -- a C source -- was
                 * warned as a bare module and then failed rc 1 (#821) */
                if (!(n >= 4 && buf[1] == 0xCA && buf[2] == 0x6D && buf[3] == 0x0F) && !lmod_plausible(buf, n)) {
                    fprintf(stderr, "ld370: --pack: '%s' is not a load module\n", file);
                    free(buf); return 2;
                }
            }
            if (n >= 4 && buf[1] == 0xCA && buf[2] == 0x6D && buf[3] == 0x0F) {
                int r2 = read_iebcopy_member(buf, n, &m[i]);
                free(buf);                               /* member bytes copied out by the parser */
                if (r2 == -2) { fprintf(stderr, "ld370: --pack: '%s' is a multi-member unload; "
                                       "pass single-member -iebcopy files\n", file); return 2; }
                if (r2 != 0)  { fprintf(stderr, "ld370: --pack: '%s' is a malformed unload\n", file); return 2; }
                warn_entry_iebcopy(file, entryname);
                if (name) member_name(m[i].name, name);  /* explicit NAME= overrides the dir name */
            } else {
                if (!name) {                             /* derive the name from the basename */
                    name = member_from_path(file);
                    if (!valid_member_name(name)) {
                        fprintf(stderr, "ld370: cannot derive a valid MVS member name from '%s' (got '%s')\n"
                                        "       give it explicitly as NAME=%s\n", file, name, file);
                        free(buf); return 2;
                    }
                }
                member_name(m[i].name, name); m[i].bytes = buf; m[i].len = n;
                m[i].modlen = member_modlen(buf, n);
                /* The entry was assumed at 0, which held only while the driver
                 * linked crt0.o first; with @@CRT0 pulled by autocall it lands
                 * elsewhere and the module started at the wrong address (#850).
                 * Take it from the CESD: --entry NAME, else @@CRT0; a module
                 * without @@CRT0 (plain assembler) still packs at 0, warned. */
                if (bare_entry(buf, n, file, entryname, &m[i].entry, &entry_from[i])) { free(buf); return 1; }
                /* A bare member is packed at entry 0 and at THIS command's
                 * attributes, and nothing in the output says which of those
                 * were the module's own.  An unauthorized module is
                 * indistinguishable from an authorized one until it runs, and
                 * then the first MODESET ends the step S047 with an empty
                 * SYSPRINT -- the stdio buffers go with the unclosed DCB -- so
                 * the symptom is "no output and an abend" with nothing pointing
                 * at the link (cc370#37, two deploy cycles).  Say it here
                 * instead.  A warning and not a refusal: this is a documented
                 * working path -- --ac/--norent/--noreus DO apply on it, which
                 * is how libc370's authorized probes are built -- and thirteen
                 * call sites in our own suites pack bare members on purpose,
                 * where the directory metadata is not what is under test. */
                nbare++;
                fprintf(stderr, "ld370: warning: '%s' is a bare load module: packing %s at "
                                "entry %06lX (%s), AC %d, %s\n", file, mvs_nm(m[i].name),
                        m[i].entry, entry_from[i], apfcode,
                        (set_rent && set_reus) ? "RENT REUS" : set_rent ? "RENT, not REUS"
                                                 : set_reus ? "REUS, not RENT" : "neither RENT nor REUS");
            }
        }
        /* A name used twice is the command line's error, found before anything
         * is written: rc 2 (#821).  dir_layout says which name. */
        {
            int nd;
            int ndb;
            struct dent *dd = dir_layout(m, npack, &nd, &ndb);
            if (!dd) return 2;
            free(dd);
        }
        /* Once, however many bare members there were.  The entry is taken from
         * the member's CESD now (#850); the attributes still come from this
         * command, so the -iebcopy form remains the one that keeps them. */
        if (nbare)
            fprintf(stderr,
                "ld370: note: a bare member carries no directory, so its attributes are\n"
                "       this command's. Build it with -iebcopy and pack that:\n"
                "           ld370 -o NAME --name NAME obj... -iebcopy\n"
                "           ld370 --pack NAME=NAME.iebcopy -o OUT -xmit\n");
        if (want_unload) rc = write_unload_mem(with_suffix(unlbuf, sizeof unlbuf, outfile, ".iebcopy"), m, npack);
        if (!rc && want_xmit) rc = write_xmit(with_suffix(xmitbuf, sizeof xmitbuf, outfile, ".xmit"), m, npack, dsn);
        for (i = 0; i < npack; i++) { free((void *)m[i].bytes); free(m[i].alias); }
        free(m); free(entry_from);
        return rc;
    }

    /* normal link, no explicit output: default to a raw load-module member named
     * a.out, like GNU ld -- so `cc370 foo.c` (no -o) yields a.out (a LMOD member). */
    if ((nobjf || ninc) && !outfile)
        outfile = "a.out";

    /* a link needs content: explicit objects, or --include members to pull
     * (the faithful mbt model -- INCLUDE the listed NCALIB members + autocall,
     * no "explicit object" concept). */
    if (!nobjf && !ninc) { usage(stderr); return 2; }

    /* The member name reaches the directory (-xmit, -iebcopy) and the map.  From
     * --name or -o it was neither checked nor measured: `1BAD' was accepted and
     * `verylongname' silently became VERYLONG (#807).  A bare -o member carries
     * no name, so a host-only link is not held to it. */
    if (want_xmit || want_unload || mapfile) {
        const char *nm = mname;
        if (!nm) nm = member_from_out(outfile ? outfile : "a.out");
        if (!valid_member_name(nm)) {
            fprintf(stderr, "ld370: '%s' (%s) is not a valid MVS member name (1-8 chars, letter "
                            "or @#$ first, then letters/digits/@#$)%s\n", nm,
                    mname ? "--name" : "from -o", mname ? "" : "; give --name");
            return 2;
        }
    }

    /* flag-driven transport outputs: derive OUT.xmit / OUT.unl from the member name */
    if (want_xmit)   xmitfile   = with_suffix(xmitbuf, sizeof xmitbuf, outfile, ".xmit");
    if (want_unload) unloadfile = with_suffix(unlbuf,  sizeof unlbuf,  outfile, ".iebcopy");

    /* --- PASS 1: read every explicit object module --- */
    trace("=== PASS 1: read %d object module(s) ===", nobjf);
    for (i = 0; i < nobjf; i++) {
        long n; unsigned char *b = mvs_read_file(objfiles[i], &n);
        trace("- object: %s", objfiles[i]);
        /* mvs_read_file says nothing on failure, and this used to end the
           link at rc 1 without a word (#519, #713) -- a missing crt0.o or an
           object not yet built looked like a linker that had silently died. */
        if (!b) { fprintf(stderr, "ld370: cannot open %s: %s\n", objfiles[i], strerror(errno)); return 1; }
        {
            const char *why = not_a_deck(b, n);
            if (why) { fprintf(stderr, "ld370: %s %s\n", objfiles[i], why); free(b); return 1; }
        }
        O = grow_arr(O, &Ocap, nO + 1, sizeof *O);
        parse_object(b, n, &O[nO]);
        O[nO].src_kind = SRC_EXPLICIT; O[nO].src_path = objfiles[i];
        free(b);
        nO++;
    }

    /* --- force-include (IEWL INCLUDE) before autocall, then autocall --- */
    if (ninc) {
        trace("=== include: %d forced member(s) ===", ninc);
        if (do_includes(incspec, ninc)) return 1;
    }
    if (nAR && !(cms_module && ld_nolibe)) {      /* LOAD NOLIBE: no TXTLIB search at all */
        trace("=== autocall: %d archive(s) ===", nAR);
        if (autocall()) return 1;
        /* The entry point is a reference too (#107): nothing calls @@CRT0, so
         * autocall alone has nothing to search for and the CRT could not live
         * inside libc.a.  An entry still undefined after the fixpoint is
         * pulled by name and the fixpoint run again, so the member feeds the
         * ordinary closure (@@START, @@EXIT, ...).  It is seeded AFTER the
         * fixpoint rather than before it so that no link which resolved its
         * entry before changes: one whose entry member some ER pulled anyway
         * keeps that member where it was, byte for byte.  An entry nothing
         * defines still fails below, with the message it always had. */
        if (entryname) {
            unsigned char en[8];
            member_name(en, entryname);
            if (!is_defined(en)) {
                int r;
                trace("  --entry %s still undefined: autocall by name", entryname);
                r = pull_definer(mvs_nm(en));
                if (r < 0) return 1;
                if (r > 0 && autocall()) return 1;
            }
        }
        if (nO > nobjf) trace("  pulled %d member(s); %d object(s) total", nO - nobjf, nO);
    }

    /* --- PASS 2: build the composite ESD (resolve ER -> SD/LR by name) --- */
    trace("=== PASS 2: build composite ESD, resolve references ===");
    for (i = 0; i < nO; i++) {
        struct obj *o = &O[i];
        for (j = 1; j < MAXESD; j++) {
            int t, gi;
            if (!o->loc[j].used) continue;
            t = o->loc[j].type;
            /* PC (private code) is a distinct section per object even though its
             * name is blank -- give it a fresh gsym; named SD/CM/ER merge. */
            gi = (t == T_PC) ? g_new(o->loc[j].name) : g_intern(o->loc[j].name, t);
            o->loc_g[j] = gi;
            /* A CSECT name an earlier object already defined: IEWL keeps the FIRST
             * definition and deletes the later one -- its text, its space and the
             * RLD items located in it -- without a message, and every reference
             * to the name binds to the first (HEWLFESD ESD14/ESD15/DELCHN; MVSCE-LAB
             * JOB01409, tests/run_iewl_dupcsect_oracle.py; #102).  ld370 used to
             * overwrite the definition, so the LAST copy won and both copies'
             * text stayed in the module. */
            if (t == T_SD && G[gi].is_sect && G[gi].type == T_SD) {
                o->loc[j].dropped = 1; o->has_drop = 1;
                if (cms_module) {      /* the CMS loader keeps the first and skips this one, DMSLDR 202W */
                    if (!ld_nodup)
                        fprintf(stderr, "ld370: warning: duplicate identifier '%s' in %s; the first "
                                        "definition is kept and this one dropped, as the CMS loader does\n",
                                mvs_nm(o->loc[j].name), O[i].src_path ? O[i].src_path : "an object");
                    continue;
                }
                /* IEWL says nothing and ends rc 0; ld370 does the same to the
                 * module and the return code, but names what it dropped (#807). */
                fprintf(stderr, "ld370: note: CSECT %s defined again in %s; the first "
                                "definition is kept and this one dropped, as IEWL does\n",
                        mvs_nm(o->loc[j].name), O[i].src_path ? O[i].src_path : "an object");
            } else if (t == T_CM) {
                merge_common(gi, o->loc[j].len,       /* one area per name, longest wins */
                             O[i].src_path ? O[i].src_path : "an object");
            } else if (is_sect_type(t)) {             /* a section definition */
                /* an SD after the common of its name replaces it (#941) */
                if (t == T_SD && G[gi].is_sect && G[gi].type == T_CM && G[gi].len > o->loc[j].len)
                    common_too_long(gi, G[gi].len, o->loc[j].len,
                                    O[i].src_path ? O[i].src_path : "an object");
                G[gi].is_sect = 1; G[gi].type = t; G[gi].len = o->loc[j].len;
                G[gi].def_obj = i; G[gi].in_addr = o->loc[j].addr;   /* its object + origin within it */
                G[gi].asm_addr = o->loc[j].addr;
            }
        }
        for (j = 0; j < o->nld; j++) {            /* label defs (entries) -> composite LR (type 03) */
            int gi, ol = o->ld[j].owner_local;
            if (ol >= 1 && ol < MAXESD && o->loc[ol].used && o->loc[ol].dropped) {
                /* an ENTRY of a dropped duplicate goes with it (JOB01409: QE) */
                trace("  entry '%s' dropped with its section", mvs_nm(o->ld[j].name));
                continue;
            }
            gi = g_intern(o->ld[j].name, T_LD);
            /* FIRST definition wins (IEWL semantics).  Every cc370 C program
             * defines @@MAIN; a library file that also carries a main() (jespr,
             * jesst) must NOT, when autocalled for a helper, overwrite the app's
             * @@MAIN and hijack the entry.  Since --include members are processed
             * before autocall, the app's entry is seen first and kept. */
            if (G[gi].type == 0x03 && G[gi].owner >= 0) {
                trace("  duplicate entry '%s' ignored (first definition kept)", mvs_nm(o->ld[j].name));
                if (cms_module) {
                    if (!ld_nodup)
                        fprintf(stderr, "ld370: warning: duplicate identifier '%s' in %s; the first "
                                        "definition is kept, as the CMS loader does\n",
                                mvs_nm(o->ld[j].name), o->src_path ? o->src_path : "an archive member");
                    continue;
                }
                /* IEWL reports this whichever way the second definition came
                 * in: IEW0241 DOUBLY DEFINED, RC 4, first definition kept --
                 * for an autocalled member (MVSCE-LAB JOB01408, test TC) and
                 * for two explicitly included decks (JOB01639, cc370#478),
                 * where a reference from a third deck binds to the first.
                 * The case that matters: cc370 cuts external names to 8
                 * characters, so two different C functions in two objects can
                 * land on one name, and every caller then gets the first. */
                if (o->autocalled)
                    fprintf(stderr, "ld370: warning: '%s' doubly defined: autocalled member %s in %s "
                                    "defines it again (first definition kept)\n",
                            mvs_nm(o->ld[j].name), member_label(o->ac_ar, o->ac_off), AR[o->ac_ar].path);
                else if (o->src_kind == SRC_INCLUDE)
                    fprintf(stderr, "ld370: warning: '%s' doubly defined: included member %s in %s "
                                    "defines it again (first definition kept)\n",
                            mvs_nm(o->ld[j].name), member_label(o->src_ar, o->src_off), AR[o->src_ar].path);
                else
                    fprintf(stderr, "ld370: warning: '%s' doubly defined: %s defines it again "
                                    "(first definition kept)\n", mvs_nm(o->ld[j].name),
                            o->src_path ? o->src_path : "an object");
                nwarn++;
                continue;
            }
            /* An LD's address in the deck is object-relative; every consumer
             * adds it to the OWNER's final origin, so keep it owner-relative.
             * The two differ only when the owner is not the object's first
             * section -- never in cc370's one-section C objects (cc370#522). */
            G[gi].type = 0x03;
            G[gi].owner = (ol >= 1 && ol < MAXESD && o->loc[ol].used) ? o->loc_g[ol] : -1;
            G[gi].in_addr = o->ld[j].addr - (G[gi].owner >= 0 ? o->loc[ol].addr : 0);
        }
    }
    {
        int nunres = 0;
        for (i = 0; i < nG; i++)
            if (!G[i].is_sect && G[i].type == T_ER) {
                if (nunres == 0)
                    fprintf(stderr, "ld370: unresolved external reference(s):\n");
                fprintf(stderr, "    %s\n", mvs_nm(G[i].name));
                nunres++;
            }
        if (ncomerr) {
            fprintf(stderr, "ld370: %d common area(s) longer than their control section -- "
                            "no module written\n", ncomerr);
            return 1;
        }
        if (nunres && !allow_unresolved) {
            fprintf(stderr, "ld370: %d unresolved external(s) -- the module would S0C4 "
                            "at runtime (each is a NULL adcon); add the defining object/"
                            "archive, or pass --allow-unresolved to override\n", nunres);
            return 1;
        }
        if (nunres)
            fprintf(stderr, "ld370: %d unresolved external(s) left for the loader "
                            "(--allow-unresolved)\n", nunres);
        if (cms_module) cms_pr_scan();
        if (cms_module && cms_refuse()) {
            fprintf(stderr, "ld370: --cms-module: no module written\n");
            cms_pr_free();
            return 1;
        }
    }

    /* --- address assignment ---
     * Stack whole OBJECTS, each at a doubleword base; within an object the
     * assembler already laid out its sections, so a section's final origin =
     * its object's base + the section's origin within that object. ESDIDs:
     * sections first (appearance order), then unresolved ERs. */
    trace("=== assign addresses: stack objects, place sections ===");
    long running = 0;
    for (i = 0; i < nO; i++) {
        struct obj *o = &O[i];
        long osize = 0; int jj;
        if (cms_module) {
            /* The CMS loader places each control section, in ESD order, on the next doubleword,
             * wherever the assembler put it; a duplicate takes no space (probes/org, probes/dup). */
            o->has_drop = 1; o->object_base = 0;
            for (jj = 1; jj < MAXESD; jj++) {
                if (!o->loc[jj].used || !is_obj_sect(o->loc[jj].type) || o->loc[jj].dropped) continue;
                running = roundup8(running);
                o->loc[jj].newaddr = running;
                if (G[o->loc_g[jj]].def_obj == i) G[o->loc_g[jj]].in_addr = running;
                running += o->loc[jj].len;
            }
            continue;
        }
        /* Compact a dropped duplicate out of its object: every section after
         * it moves down by the span it occupied (to the next section's origin),
         * which is IEWL's layout -- OC moved up to the doubleword after OB
         * (JOB01409).  An object with nothing dropped keeps its layout. */
        if (o->has_drop) {
            long removed = 0, last = -1;
            for (;;) {                                 /* sections in origin order */
                int nx = -1;
                for (jj = 1; jj < MAXESD; jj++)
                    if (o->loc[jj].used && is_obj_sect(o->loc[jj].type) && o->loc[jj].addr > last
                        && (nx < 0 || o->loc[jj].addr < o->loc[nx].addr)) nx = jj;
                if (nx < 0) break;
                last = o->loc[nx].addr;
                for (jj = 1; jj < MAXESD; jj++)        /* every section at this origin */
                    if (o->loc[jj].used && is_obj_sect(o->loc[jj].type) && o->loc[jj].addr == last)
                        o->loc[jj].newaddr = last - removed;
                if (o->loc[nx].dropped) {
                    long next = -1;
                    for (jj = 1; jj < MAXESD; jj++)
                        if (o->loc[jj].used && is_obj_sect(o->loc[jj].type) && o->loc[jj].addr > last
                            && (next < 0 || o->loc[jj].addr < next)) next = o->loc[jj].addr;
                    removed += (next >= 0 ? next : last + o->loc[nx].len) - last;
                }
            }
            for (jj = 1; jj < MAXESD; jj++)
                if (o->loc[jj].used && is_obj_sect(o->loc[jj].type) && !o->loc[jj].dropped
                    && G[o->loc_g[jj]].def_obj == i)
                    G[o->loc_g[jj]].in_addr = o->loc[jj].newaddr;
        }
        for (jj = 1; jj < MAXESD; jj++)
            if (o->loc[jj].used && is_obj_sect(o->loc[jj].type) && !o->loc[jj].dropped
                && o->loc[jj].newaddr + o->loc[jj].len > osize)
                osize = o->loc[jj].newaddr + o->loc[jj].len;
        o->object_base = running;
        running += roundup8(osize);
    }
    /* Common sections follow every object, each on a doubleword, in the order
     * their names first appeared: CMA 0, CMB x10, then CBLK x20 and GBLK x38,
     * total length x40 (JOB00352).  They carry no text, so the text ends here. */
    long textend = roundup8(running);
    for (i = 0; i < nG; i++)
        if (G[i].is_sect && G[i].type == T_CM) {
            G[i].in_addr = roundup8(running);
            running = G[i].in_addr + G[i].len;
        }
    long modlen = roundup8(running);
    int gid = 0;
    for (i = 0; i < nG; i++)
        if (G[i].is_sect) {
            G[i].gid = ++gid;
            G[i].org = (G[i].def_obj >= 0 ? O[G[i].def_obj].object_base : 0) + G[i].in_addr;
            trace("  section '%s' -> ESDID %d  origin=%06lX  length=%ld",
                  mvs_nm(G[i].name), G[i].gid, G[i].org, G[i].len);
        }
    int nsect = gid;
    for (i = 0; i < nG; i++)
        if (!G[i].is_sect) G[i].gid = ++gid;          /* unresolved ERs get ids after sections */
    /* gidx[1..nsect] = section G[] indices in INCREASING ORIGIN order -- the order
     * the text packer walks the module image.  This is NOT gid order: gid is
     * assigned in G[] creation order, so a section referenced early but DEFINED in a
     * late object (an ER later resolved to an SD -- e.g. ISTSO, defined in the last
     * linked object) gets a LOW gid but a HIGH origin.  The packer below greedily
     * walks gidx[1..nsect] assuming each origin is >= the previous; with a gid-order
     * index it broke the chunk at the out-of-order section and skipped every section
     * in between -> ~241 KB of text silently dropped from IRX#HELO -> S106 on FETCH.
     * Sorting by origin fixes that; for a module whose gid order already equals its
     * origin order (the common case) this produces the identical index, so its
     * output is byte-for-byte unchanged. */
    static int *gidx = NULL; static long gidxcap;
    gidx = grow_arr(gidx, &gidxcap, nsect + 1, sizeof *gidx);
    { int s = 0; for (i = 0; i < nG; i++) if (G[i].is_sect) gidx[++s] = i; }   /* 1-based */
    for (i = 2; i <= nsect; i++) {                     /* insertion sort by origin */
        int t = gidx[i], j2;
        for (j2 = i; j2 > 1 && G[gidx[j2 - 1]].org > G[t].org; j2--) gidx[j2] = gidx[j2 - 1];
        gidx[j2] = t;
    }

    /* entry point: --entry NAME resolves a named section/LD entry (the working
     * crent convention is ENTRY @@CRT0 -- the C startup that establishes the
     * runtime; the cc370 END-card entry is the @@MAIN stub, and entering there
     * skips @@CRT0's setup -> the runtime can't find its anchor -> S0C4). Without
     * --entry, fall back to the END-card section origin + offset of the first
     * object that names one. */
    long entry_addr = 0; int entry_obj = -1;
    if (entryname) {
        if (!find_symbol(entryname, &entry_addr)) { fprintf(stderr, "ld370: --entry symbol '%s' not found or unresolved\n", entryname); cms_pr_free(); return 1; }
        trace("  --entry %s -> %06lX", entryname, entry_addr);
    } else {
        for (i = 0; i < nO; i++)
            if (O[i].has_entry && O[i].entry_id >= 1 && O[i].entry_id < MAXESD && O[i].loc[O[i].entry_id].used) {
                entry_addr = G[O[i].loc_g[O[i].entry_id]].org + O[i].entry_off;
                entry_obj = i;
                break;
            }
    }
    trace("  module length = %ld  entry point = %06lX", modlen, entry_addr);

    /* --- build module text image + relocate address constants --- */
    mod_reserve(modlen);
    memset(mod, 0, modlen);
    memset(moddef, 0, modlen);
    for (i = 0; i < nO; i++) if (O[i].textlen) {
        struct obj *o = &O[i]; int jj;
        if (cms_module) {                             /* each section at its own place (not CM: no text) */
            for (jj = 1; jj < MAXESD; jj++) {
                long a = o->loc[jj].addr, n = o->loc[jj].len;
                if (!o->loc[jj].used || !is_obj_sect(o->loc[jj].type) || o->loc[jj].dropped) continue;
                if (a >= o->textlen) continue;
                if (a + n > o->textlen) n = o->textlen - a;
                memcpy(mod + o->loc[jj].newaddr, o->text + a, n);
            }
            continue;
        }
        if (!o->has_drop) {
            memcpy(mod + o->object_base, o->text, o->textlen);
            memcpy(moddef + o->object_base, o->defn, o->textlen);
            continue;
        }
        for (jj = 1; jj < MAXESD; jj++) {             /* kept sections only, each at its new origin */
            long a = o->loc[jj].addr, n = o->loc[jj].len;
            if (!o->loc[jj].used || !is_sect_type(o->loc[jj].type) || o->loc[jj].dropped) continue;
            if (a >= o->textlen) continue;
            if (a + n > o->textlen) n = o->textlen - a;
            memcpy(mod + o->object_base + o->loc[jj].newaddr, o->text + a, n);
            memcpy(moddef + o->object_base + o->loc[jj].newaddr, o->defn + a, n);
        }
    }
    trace("=== relocate address constants ===");
    const long cms_bias = cms_module ? cms_load : 0;   /* a CMS MODULE holds absolute addresses */
    for (i = 0; i < nO; i++) {
        struct obj *o = &O[i];
        for (j = 0; j < o->nrld; j++) {
            int Rg = local_to_g(o, o->rld[j].R), R = o->rld[j].R;
            long loc = rld_modaddr(o, j);
            int len = ((o->rld[j].flag >> 2) & 3) + 1;
            long base = -1;                           /* resolved final target address */
            if (rld_dropped(o, j)) continue;          /* located in a dropped duplicate: gone */
            int prc = cms_pr_reloc(o, j, loc, len);
            if (prc < 0) { cms_pr_free(); return 1; }
            if (prc > 0) continue;
            /* Relative to a dropped duplicate, an adcon keeps its offset and is
             * relocated against the KEPT copy, as IEWL does (OC's A(QE) -> x10,
             * JOB01409).  At offset 0 that is the kept section's start; past it,
             * the kept copy need not hold the same thing there -- in JOB01409 it
             * pointed into another section -- and IEWL says nothing.  Say so. */
            if (R >= 1 && R < MAXESD && o->loc[R].used && o->loc[R].dropped) {
                long off = mvs_rdval(mod + loc, len) - o->loc[R].addr;
                if (off != 0) {
                    fprintf(stderr, "ld370: warning: adcon at %06lX points %+ld bytes into CSECT '%s' of "
                                    "%s, a duplicate that was dropped (the first definition is kept); "
                                    "it now points into the kept copy, which may hold something else there\n",
                            loc, off, mvs_nm(o->loc[R].name),
                            o->src_path ? o->src_path : o->src_kind == SRC_AUTOCALL ? "an autocalled member"
                                                                                  : "an included member");
                    nwarn++;
                }
            }
            if (Rg >= 0 && G[Rg].is_sect)
                base = G[Rg].org + cms_bias;          /* section: its final origin */
            else if (Rg >= 0 && G[Rg].type == 0x03 && G[Rg].owner >= 0 && G[G[Rg].owner].is_sect)
                base = G[G[Rg].owner].org + G[Rg].in_addr + cms_bias;   /* LR (entry): owner origin + offset */
            if (base >= 0) {                          /* relocate by (final target - input value) */
                long delta = base - o->loc[o->rld[j].R].addr;
                long v = mvs_rdval(mod + loc, len) + (cms_module && (o->rld[j].flag & 0x02) ? -delta : delta);
                mvs_wrval(mod + loc, v, len);
                trace("  adcon@%06lX -> %s: %+ld (final %06lX)", loc, mvs_nm(G[Rg].name), delta, base);
            } else {
                trace("  adcon@%06lX -> %s: UNRESOLVED, left for the loader",
                      loc, Rg >= 0 ? mvs_nm(G[Rg].name) : "?");
            }
        }
    }

    if (cms_module) {
        long entry_rel = entryname ? entry_addr : 0;
        return write_cms_module(outfile, entryname, entry_rel, modlen,
                                want_vmarc ? with_suffix(vmarcbuf, sizeof vmarcbuf, outfile, ".vmarc") : NULL,
                                vmarc_fn, &vclock);
    }

    /* --- emit: CESD (composite ESD), <= 15 entries (240 bytes) per record like
     * IEWL/HEWLFOUT.  A single oversized CESD record is a format violation
     * (the doc/spec cap each record at 15 entries). Header: byte0=20, off4-5 =
     * ESD-ID of first entry, off6-7 = 16 x entries. All records carry byte0=20
     * (following IDR/text means none is the last-of-module 0x28). --- */
    trace("=== emit load-module record stream ===");
    long cesd_off = olen;
    {
        int in_rec = 0, nrec = 0;
        for (gid = 1; gid <= nG; gid++) {
            int gi = -1;
            for (i = 0; i < nG; i++) if (G[i].gid == gid) { gi = i; break; }
            if (in_rec == 0) {                        /* open a new CESD record */
                unsigned char h[8]; memset(h, 0, 8);
                h[0] = 0x20; mvs_put16(h + 4, gid);       /* off4-5 = first ESD-ID; off6-7 set on close */
                emit(h, 8); nrec++;
            }
            unsigned char e[16]; memset(e, 0, 16);
            memcpy(e, G[gi].name, 8);
            e[8] = (unsigned char)G[gi].type;
            if (G[gi].is_sect) {
                mvs_put24(e + 9, G[gi].org); e[12] = 0x01; mvs_put24(e + 13, G[gi].len);
            } else if (G[gi].type == 0x03) {  /* LR (label/entry): label address + owning section's ESDID */
                long oorg = G[gi].owner >= 0 ? G[G[gi].owner].org : 0;
                int  ogid = G[gi].owner >= 0 ? G[G[gi].owner].gid : 0;
                mvs_put24(e + 9, oorg + G[gi].in_addr); e[12] = 0x01; mvs_put24(e + 13, ogid);
            } else {                          /* unresolved ER: 00 .. 00 40 40 (matches IEWL) */
                e[12] = 0x00; e[13] = 0x00; e[14] = 0x40; e[15] = 0x40;
            }
            emit(e, 16); in_rec++;
            if (in_rec == 15 || gid == nG) {          /* close record: byte count at record off 6 */
                mvs_put16(out + olen - 16 * in_rec - 2, 16 * in_rec);
                in_rec = 0;
            }
        }
        /* An LR entry is not an ER; both were counted as "ER" (#807). */
        int nlr = 0;
        for (int g = 0; g < nG; g++) if (!G[g].is_sect && G[g].type == 0x03) nlr++;
        trace("  CESD:            %d record(s) <=15 entries (%d entr%s: %d section(s) + %d LR + %d ER)",
              nrec, nG, nG == 1 ? "y" : "ies", nsect, nlr, nG - nsect - nlr);
    }
    (void)cesd_off;

    /* --- SPZAP IDR (fixed 251B, header 80 FA 01 00, zero) --- */
    emitb(0x80); emitb(0xFA); emitb(0x01); emitb(0x00);
    for (i = 0; i < 247; i++) emitb(0);
    trace("  SPZAP-IDR:       251 bytes");

    emit_lked_idr();

    int total_rld = 0;
    for (i = 0; i < nO; i++) for (j = 0; j < O[i].nrld; j++) if (!rld_dropped(&O[i], j)) total_rld++;
    int have_rld = total_rld > 0;

    /* --- control + text records: split the module text into <= MAXTEXT-byte
     * records, each preceded by a control record naming the CSECTs it carries
     * (load address at off 9, length at off 14, ID/length list at off 16). A
     * single text record larger than the load-library blocksize overflows the
     * reload buffer (RECV370 U0200), so real modules are split. Sections are
     * gid 1..nsect in origin order; we pack whole sections per chunk, and split
     * a single section that is itself larger than MAXTEXT (see below). --- */
    unsigned char *seen = NULL;                        /* module bytes some text record carries */
    if (!(seen = calloc(modlen ? (size_t)modlen : 1, 1))) { fprintf(stderr, "ld370: out of memory\n"); return 1; }
    {
        int sg = 1, nchunk = 0;
        int ntext = 0;                                 /* the text sections; the CMs sort behind them */
        int lastfull = 0;                              /* position of the last one that has a length */
        for (i = 1; i <= nsect; i++) if (G[gidx[i]].type != T_CM) ntext++;
        for (i = 1; i <= ntext; i++) if (G[gidx[i]].type != T_CM && G[gidx[i]].len) lastfull = i;
        if (!lastfull) {                               /* IEWL: IEW0143 NO TEXT */
            fprintf(stderr, "ld370: no text: every control section is empty or common; "
                            "no module written\n");
            return 1;
        }
        while (sg <= ntext) {
            long cstart = G[gidx[sg]].org, cend = cstart; int first = sg, g, k, idlen;
            static unsigned char *cr = NULL; static long crcap;   /* one ID per section in the chunk */
            cr = grow_arr(cr, &crcap, 16 + 4 * (nsect + 1), 1);
            /* Greedily pack whole sections, at least one that has text.  An EMPTY
             * section -- the private code an EQU in front of the first CSECT
             * makes -- has the origin of its neighbour and must neither start,
             * end nor split a block: it used to move cend back and so cut the
             * CSECT in front of it out of the module (#1052).  It is listed
             * with the block it falls into; behind a block that has to be split,
             * which names its one section only, it goes with the next section
             * that has text.  A common section at the end of the text counts as
             * empty here, too: an empty section at its origin can sort it among
             * the text sections, and it has no text.  One that does not fit the
             * block ends the list in front of it. */
            int full = 0;                              /* position of the block's last section with text */
            int listed = 0;                            /* where the ID/length list ends, if before sg */
            while (sg <= ntext) {
                const struct gsym *s = &G[gidx[sg]];
                long send;
                if (!s->len || s->type == T_CM) {
                    if (cend - cstart > MAXTEXT && s->org >= cend && sg < lastfull) break;
                    if (!listed && sg < ntext && s->type == T_CM
                        && s->org + roundup8(s->len) - cstart > MAXTEXT) listed = sg;
                    sg++; continue;
                }
                send = (sg < ntext) ? s->org + roundup8(s->len) : textend;
                if (full && send - cstart > MAXTEXT) break;
                cend = send; full = sg++;
            }
            if (!listed) listed = sg;
            /* Emit the chunk [cstart,cend) as one or more text records, each
             * <= MAXTEXT.  A chunk of at most MAXTEXT is one record carrying
             * every section's (id,length).  A larger one holds a single section
             * with text, which is split into
             * MAXTEXT-sized records (intra-section split), each control record
             * carrying that one section's PARTIAL length -- byte-for-byte the
             * layout IEWL emits (a 40000-byte CSECT -> 18432/18432/3136).
             * Oversized records would blow the RECV370 reload buffer
             * (U0200-13 .RECVBLK) and the IEBCOPY reload BLKSIZE. */
            {
                int multi = cend - cstart <= MAXTEXT && (listed - first) > 1;
                int last_chunk = (sg > ntext);
                long p = cstart;
                do {
                    long rlen = cend - p; if (rlen > MAXTEXT) rlen = MAXTEXT;
                    int is_last = last_chunk && (p + rlen >= cend);
                    idlen = multi ? 4 * (listed - first) : 4;
                    memset(cr, 0, (size_t)(16 + idlen));
                    cr[0] = (is_last && !have_rld) ? 0x0D : 0x01;   /* MODEND on the very last record */
                    mvs_put16(cr + 4, idlen); mvs_put16(cr + 6, 0);
                    cr[8] = 0x06; mvs_put24(cr + 9, p); cr[12] = 0x40; mvs_put16(cr + 14, (int)rlen);
                    if (multi) {
                        for (g = first, k = 0; g < listed; g++, k++) {
                            int gi = gidx[g];           /* gidx is origin-sorted: g is a POSITION */
                            long span = (g < ntext ? G[gi].org + roundup8(G[gi].len) : textend) - G[gi].org;
                            mvs_put16(cr + 16 + 4 * k, G[gi].gid);    /* ID/length list = the CSECT's CESD-ID */
                            mvs_put16(cr + 18 + 4 * k, (int)span);
                        }
                    } else {                            /* one section (whole or a split piece) */
                        mvs_put16(cr + 16, G[gidx[full]].gid); mvs_put16(cr + 18, (int)rlen);
                    }
                    /* --sparse-text: a record no TXT card ever covered carries
                     * nothing the module actually said, so drop it and let the
                     * bytes come from the storage fetch is given.  The predicate
                     * is definedness, never the byte value: DC X'00' IS text and
                     * stays.  Off by default -- the default keeps ld370
                     * byte-faithful to IEWL, which does write such records. */
                    if (sparse_text) {
                        long zi; int any = 0;
                        for (zi = 0; zi < rlen; zi++)
                            if (moddef[p + zi]) { any = 1; break; }
                        if (!any && !(is_last && !have_rld)) { p += rlen; continue; }
                    }
                    emit(cr, 16 + idlen);               /* control record */
                    emit(mod + p, rlen);                /* text record (<= MAXTEXT) */
                    if (!note_text(seen, modlen, out + olen - rlen - idlen - 16)) return 1;
                    nchunk++; p += rlen;
                } while (p < cend);
            }
        }
        trace("  control+text:    %d chunk(s) over %ld-byte text", nchunk, modlen);
    }
    /* Nothing is written yet: a module that lost text must not reach disk. */
    if (!text_complete(seen, gidx, nsect)) return 1;
    free(seen);

    /* --- RLD records: emit RLD items in records of <= RLDMAX bytes of RLD
     * data.  IEWL caps each RLD record at 236 so the whole record (16-byte
     * header + data) fits program fetch's 256-byte RLD buffer (IEWFETCH FTRBUF);
     * one oversized RLD record makes fetch read past the buffer and relocate
     * garbage addresses -> S106 reason 0E.  Records are byte0=02 (RLD only)
     * except the last, which is 0E (RLD + MODEND + SEGEND).  The SAMERP
     * R/P-continuation must NOT cross a record boundary -- fetch reads each
     * record into a fresh buffer, so every record's first item carries its full
     * R/P.  The input object's own continuation bit is masked off the inherited
     * flag: its scope is the object card stream, not this record, and a stale
     * bit on a record's LAST item claims an item that is not there (issue #41);
     * the |= 0x01 below is the only place that may set it. --- */
    if (have_rld) {
        const long RLDMAX = 236;
        long rec_hdr = -1, rec_data = 0;
        int prevR = -1, prevP = -1; long prevflag_off = -1;
        for (i = 0; i < nO; i++) {
            struct obj *o = &O[i];
            for (j = 0; j < o->nrld; j++) {
                int Rg, Pg;
                if (rld_dropped(o, j)) continue;
                Rg = local_to_g(o, o->rld[j].R);
                Pg = local_to_g(o, o->rld[j].P);
                int Pgid = (Pg >= 0) ? G[Pg].gid : 0;
                long addr = rld_modaddr(o, j);
                int flag = o->rld[j].flag & ~0x01, Rgid = 0, resolved = 0, same, isize;
                if (Rg >= 0 && G[Rg].is_sect) { Rgid = G[Rg].gid; resolved = 1; }
                else if (Rg >= 0 && G[Rg].type == 0x03 && G[Rg].owner >= 0 && G[G[Rg].owner].is_sect) {
                    Rgid = G[G[Rg].owner].gid; resolved = 1;     /* LR adcon relocates via its owner section */
                } else if (Rg >= 0) Rgid = G[Rg].gid;
                if (!resolved) flag |= 0x80;                     /* unresolved -> do not relocate */
                same  = (rec_hdr >= 0 && Rgid == prevR && Pgid == prevP && prevflag_off >= 0);
                isize = same ? 4 : 8;                            /* flag+addr, or + R/P prefix */
                if (rec_hdr < 0 || rec_data + isize > RLDMAX) {  /* close prev record, start a new one */
                    unsigned char rh[16];
                    if (rec_hdr >= 0) mvs_put16(out + rec_hdr + 6, (int)rec_data);
                    memset(rh, 0, 16); rh[0] = 0x02;
                    rec_hdr = olen; emit(rh, 16); rec_data = 0;
                    prevR = prevP = -1; prevflag_off = -1; same = 0;   /* no continuation across records */
                }
                if (same) out[prevflag_off] |= 0x01;
                else { unsigned char rp[4]; mvs_put16(rp, Rgid); mvs_put16(rp + 2, Pgid); emit(rp, 4); rec_data += 4; }
                prevflag_off = olen;
                emitb(flag); { unsigned char a[3]; mvs_put24(a, addr); emit(a, 3); }
                rec_data += 4;
                prevR = Rgid; prevP = Pgid;
            }
        }
        if (rec_hdr >= 0) { mvs_put16(out + rec_hdr + 6, (int)rec_data); out[rec_hdr] = 0x0E; }
        trace("  RLD records:     %d item(s) in <=%ld-byte records (last byte0=0E)", total_rld, RLDMAX);
    }

    (void)entry_pt;
    /* An alias naming the member, or one alias given twice, is the command
     * line's error: rc 2, before anything is written (#821). */
    if (naliasv && (want_xmit || want_unload)
        && !aliases_ok(mname ? mname : member_from_out(outfile), aliasv, naliasv)) return 2;
    /* A map that cannot be written is found BEFORE the member is: it used to be
     * reported after the member was already on disk (#821). */
    if (mapfile && strcmp(mapfile, "-") && !writable(mapfile)) return 1;
    /* ...and so are the transport files, which are written after it. */
    if (outfile && want_xmit && !writable(with_suffix(unlbuf_pre, sizeof unlbuf_pre, outfile, ".xmit"))) return 1;
    if (outfile && want_unload && !writable(with_suffix(unlbuf_pre, sizeof unlbuf_pre, outfile, ".iebcopy"))) return 1;
    if (outfile) {                              /* the load-module member (always) */
        f = fopen(outfile, "wb");
        if (!f) { fprintf(stderr, "ld370: cannot write %s: %s\n", outfile, strerror(errno)); return 1; }
        if (fwrite(out, 1, olen, f) != (size_t)olen || fclose(f)) {
            fprintf(stderr, "ld370: cannot write %s: %s\n", outfile, strerror(errno)); return 1;
        }
        trace("=== done: wrote %ld-byte load module to %s ===", olen, outfile);
    }
    /* After the member, not before: a map for a module that was never written
     * would describe nothing on disk. */
    if (mapfile && write_map(mapfile, mname ? mname : member_from_out(outfile), entryname,
                             entry_obj, entry_addr, modlen, gidx, nsect, want_xref)) return 1;

    /* additionally emit the host->MVS transport wrappers when requested: -xmit
     * -> OUT.xmit (TSO TRANSMIT/NETDATA), -iebcopy -> OUT.iebcopy (IEBCOPY unload).
     * These never replace the member written above. */
    {
        const char *name = mname ? mname : member_from_out(outfile);
        /* --alias: each is a directory entry with this member's TTR.  IEWL's rule
         * for its entry point, measured (MVSCE-LAB JOB01367): an ALIAS that names
         * an external symbol of the module enters there (ALT2 -> X'14'); any
         * other ALIAS enters where the member does (RX1 -> X'10').  Resolved with
         * the same lookup as --entry.  The member's own name among them, or one
         * alias twice, is refused when the directory is laid out. */
        struct ualias *al = NULL;
        if (naliasv) {
            al = calloc((size_t)naliasv, sizeof *al);
            if (!al) { fprintf(stderr, "ld370: out of memory\n"); return 1; }
            for (i = 0; i < naliasv; i++) {
                long a;
                member_name(al[i].name, aliasv[i]);
                al[i].entry = find_symbol(aliasv[i], &a) ? a : entry_addr;
                trace("  --alias %s -> entry %06lX%s", aliasv[i], al[i].entry,
                      al[i].entry == entry_addr ? "" : " (a symbol of the module)");
            }
            if (!unloadfile && !xmitfile)
                fprintf(stderr, "ld370: warning: --alias has no effect without -iebcopy or "
                                "-xmit; a bare member carries no directory\n");
        }
        if (unloadfile && write_unload(unloadfile, name, out, olen, entry_addr, modlen, al, naliasv)) return 1;
        if (xmitfile && write_xmit1(xmitfile, name, out, olen, dsn, entry_addr, modlen, al, naliasv)) return 1;
        free(al);
    }
    return nwarn ? LD_WARN_RC : 0;
}
