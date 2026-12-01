/* xmit370 -- host-native TSO TRANSMIT / RECEIVE for MVS source libraries.
 *
 * Packs a host directory into a TSO TRANSMIT (NETDATA) file holding a
 * partitioned dataset with fixed-length records -- the shape a samplib, a JCL
 * library or a macro library has -- so a distribution can be built entirely on
 * the host and installed with one RECV370 step on MVS.  With --binary the
 * members are taken as raw records instead of text, which is the shape of an
 * object library (#954); --alias and --esd-aliases add alias entries, which is
 * how IEWL's automatic call finds a member by an entry name.  Also lists and
 * extracts XMIT files, including ones produced by real TSO TRANSMIT / XMIT370.
 *
 *   xmit370 create -o OUT.xmit --dsn HLQ.SAMPLIB [options] DIR
 *   xmit370 list    [-v] FILE.xmit
 *   xmit370 extract [-C DIR] FILE.xmit
 *
 * Relationship to ld370: ld370 emits the same two nested formats (IEBCOPY
 * unloaded PDS wrapped in NETDATA) for RECFM=U *load* libraries.  The container
 * is shared; what differs is the source-library DCB in COPYR1/INMR02, the
 * directory user data (ISPF statistics instead of load-module PDS2 fields) and
 * how member bytes are produced (fixed-length text records instead of
 * load-module record images).  The geometry model here is ld370's, which is
 * validated on real MVS -- see internals/unload-format.md.
 *
 * Format references: internals/xmit-source-pds.md, internals/unload-format.md,
 * internals/xmit-format.md.
 */

#include <ctype.h>
#include <dirent.h>
#include <fnmatch.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <time.h>

#include "mvs370.h"
#include "obj370.h"

#include "cc370-version.h"   /* CC370_VERSION, CC370_COMMIT (common/mkversion.sh) */
#define VERSION_STR "xmit370 " CC370_VERSION " (" CC370_COMMIT ")"

/* ---- IEBCOPY unload geometry ------------------------------------------------
 * Identical to ld370's, deliberately: this model (contiguous packing costed in
 * REAL 3350 track bytes) is what survived program FETCH on MVS.  Costing by
 * BLKSIZE instead over-packs tracks with many small records into a physically
 * impossible layout -- the S106-0F class of bug.  A source library has many
 * more, smaller blocks than a load library, so the density matters here more,
 * not less.  See internals/unload-format.md.
 */
#define DIR_BLK           256      /* PDS directory block                       */

/* COPYR1 field offsets (DXCOPYR1 / IEBLDUL) */

/* Largest NETDATA logical record RECV370 can take: RECVRCPY GETMAINs a fixed
 * 32 KiB buffer ("L R0,=A(32*1024)  max QSAM blocksize") and reserves the first
 * 4 bytes for an RDW, so one reloaded record may not exceed 32764 bytes.
 * (ld370 uses 18432 instead -- that is the IEWL TXTSIZE ceiling for load-module
 * text records, a different constraint, not RECV370's.) */
#define RECV_MAXREC 32764

/* A block sits on one track as a single record, so it may not exceed the
 * device's maximum block: track length 19254 less the 185-byte record overhead
 * = 19069, which is exactly the UMBLK the 3350 device table in COPYR1 carries. */

/* The COPYR1 + COPYR2 template is mvs_unload_env_hdr in common/mvs370: byte for
 * byte the same image ld370 echoes for a load library. */

/* ---- options ---- */
static const char *opt_dsn;
static const char *opt_out;
static const char *opt_outdir = ".";
static long opt_lrecl   = 80;
static long opt_blksize = 3120;      /* 39*80: the universally safe FB80 default */
static int  opt_recfm   = MVS_RECFM_FB;
static int  opt_stats   = 1;
static int  opt_tabs    = 8;         /* 0 = reject tabs */
static int  opt_latin1  = 0;         /* map bytes >= 0x80 through CP037 */
static int  opt_binary  = 0;         /* members are raw records, not text (#954) */
static int  opt_esd_aliases = 0;     /* every SD/LD name of an object deck becomes an alias */
static int  stats_given = 0;         /* --stats/--no-stats was given: --binary does not default it */
static int  blksize_given = 0;       /* --blocksize was given: RECFM=F does not default it */
static int  verbose     = 0;
static char opt_userid[9];
static int  have_stats_date = 0;
static struct tm stats_tm;

static const char **excl;
static int nexcl;

/* explicit NAME=FILE mappings */
struct mapping { char *name; const char *path; };   /* name points into argv, upper-cased in place */
static struct mapping *maps;
static int nmaps;
static struct mapping *amaps;        /* --alias ALIAS=MEMBER: name is the alias, path the member */
static int namaps;

static void die(const char *fmt, ...)
{
    va_list ap;
    fputs("xmit370: ", stderr);
    va_start(ap, fmt); vfprintf(stderr, fmt, ap); va_end(ap);
    fputc('\n', stderr);
    exit(2);
}

/* ---- members --------------------------------------------------------------*/

struct blk { long off, len; int tt, r; };

struct member {
    char name[9];                 /* ASCII, uppercase, NUL-terminated  */
    unsigned char ebc[8];         /* EBCDIC, blank-padded (sort key)   */
    char *path;
    time_t mtime;
    unsigned char *data;          /* EBCDIC, nrec * lrecl bytes        */
    long nrec;
    struct blk *blk;
    int nblk;
    int first_tt, first_r;        /* -> directory TTR                  */
    int eof_tt, eof_r;            /* the DL=0 end-of-member record     */
};

static struct member *mem;
static int nmem, memcap;

/* An alias: a second directory entry with its member's TTR and the alias bit
 * (#954).  `deck' is the object deck it was read from, NULL for an --alias;
 * the diagnostics say which. */
struct alias {
    char name[9];
    unsigned char ebc[8];
    char target[9];
    const char *deck;
    int m;                        /* index of the member, once resolved */
};
static struct alias *als;
static int nals, alscap;

/* One directory entry, member or alias, in EBCDIC name order. */
struct dent {
    unsigned char ebc[8];
    const struct member *m;       /* the member it points at (its TTR, its statistics) */
    int alias;
};
static struct dent *dents;
static int ndent;

static struct member *add_member(void)
{
    if (nmem >= memcap) {
        memcap = memcap ? memcap * 2 : 64;
        mem = realloc(mem, (size_t)memcap * sizeof *mem);
        if (!mem) die("out of memory");
    }
    memset(&mem[nmem], 0, sizeof mem[nmem]);
    return &mem[nmem++];
}

/* ---- member names ---------------------------------------------------------*/

/* An MVS member name is 1-8 of A-Z 0-9 @ # $, first character alphabetic or
 * @ # $.  Real libraries do contain names outside that (the ctca_demo oracle
 * has PEERS_1); those need an explicit --member mapping rather than a silent
 * mangling. */
static int valid_member_name(const char *s)
{
    int i, n = (int)strlen(s);
    if (n < 1 || n > 8) return 0;
    if (!(isalpha((unsigned char)s[0]) || s[0] == '@' || s[0] == '#' || s[0] == '$'))
        return 0;
    for (i = 0; i < n; i++)
        if (!(isalnum((unsigned char)s[i]) || s[i] == '@' || s[i] == '#' || s[i] == '$'))
            return 0;
    return 1;
}

/* basename, minus one trailing extension, uppercased -- and NOT cut to 8: a
 * longer name is reported by valid_member_name.  verylongname.txt silently
 * became VERYLONG, and only a resulting collision was noticed (#804). */
static void member_from_path(char out[64], const char *path)
{
    const char *b = strrchr(path, '/');
    const char *dot;
    size_t n;
    int i;
    b = b ? b + 1 : path;
    dot = strrchr(b, '.');
    n = dot && dot != b ? (size_t)(dot - b) : strlen(b);
    if (n > 63) n = 63;
    for (i = 0; i < (int)n; i++) out[i] = (char)toupper((unsigned char)b[i]);
    out[n] = 0;
}

/* ---- text -> fixed-length EBCDIC records ---------------------------------- */

/* Convert one host text file into fixed-length EBCDIC records.
 *
 * The record boundary IS the line break, so no line-terminator byte is ever
 * written -- in particular NOT the ecosystem \n -> NEL mapping, which would put
 * a stray 0x15 into a source card.  Tabs are expanded (column position is
 * load-bearing in assembler and JCL); anything that cannot be represented is a
 * hard error with file:line:column, never a silent substitution.
 */
/* Is the whole buffer well-formed UTF-8?  A file that is drives the diagnostic
 * for a high byte: valid UTF-8 means an editor wrote multi-byte characters that
 * simply have no EBCDIC equivalent (the fix is to clean the file), whereas an
 * ill-formed sequence means the bytes are single-byte Latin-1 -- which CP037
 * does cover, and which --latin1 maps losslessly. */
static int has_high_byte(const unsigned char *b, long n)
{
    for (long k = 0; k < n; k++) if (b[k] >= 0x80) return 1;
    return 0;
}

static int is_utf8(const unsigned char *b, long n)
{
    long i = 0;
    while (i < n) {
        unsigned char c = b[i];
        int extra;
        if (c < 0x80) { i++; continue; }
        else if ((c & 0xe0) == 0xc0) extra = 1;
        else if ((c & 0xf0) == 0xe0) extra = 2;
        else if ((c & 0xf8) == 0xf0) extra = 3;
        else return 0;
        if (i + extra >= n) return 0;
        while (extra--) if ((b[++i] & 0xc0) != 0x80) return 0;
        i++;
    }
    return 1;
}

static int text_to_records(struct member *m, const char *path)
{
    unsigned char *raw, *exp = NULL;
    long rlen, i, expcap = 0;
    long line = 1, cap = 0;
    int errs = 0, utf8;

    raw = mvs_read_file(path, &rlen);
    if (!raw) { fprintf(stderr, "xmit370: %s: cannot read\n", path); return 1; }
    utf8 = is_utf8(raw, rlen);
    /* --latin1 maps every byte >= 0x80 through CP037, which turns a UTF-8
     * file's multi-byte characters into two or three wrong ones.  It skipped
     * the UTF-8 test and said nothing (#804); the bytes are still mapped as
     * asked, but the file is named. */
    if (opt_latin1 && utf8 && has_high_byte(raw, rlen))
        fprintf(stderr, "xmit370: %s: warning: the file is UTF-8, and --latin1 maps each of its "
                        "bytes on its own; its non-ASCII characters will not survive\n", path);
#define MAXDIAG 8            /* a binary file would otherwise flood the terminal */
#define DIAG(...) do { if (errs < MAXDIAG) fprintf(stderr, __VA_ARGS__); } while (0)

    m->nrec = 0;
    i = 0;
    while (rlen > 0 && i <= rlen) {
        long start = i, end, col = 0, j;
        unsigned char *rec;

        while (i < rlen && raw[i] != '\n') i++;
        end = i;
        if (end > start && raw[end - 1] == '\r') end--;   /* CRLF: \r is terminator */
        /* a trailing newline at EOF does not create an extra empty record */
        if (start == rlen) break;

        /* expand the line into `exp`, validating every byte, so the width check
         * sees the real column count instead of a truncated one */
        for (j = start; j < end; j++) {
            unsigned char c = raw[j];
            long want = col + (c == '\t' && opt_tabs ? (long)opt_tabs : 1);
            if (want + 1 > expcap) {
                expcap = (want + 1) * 2;
                exp = realloc(exp, (size_t)expcap);
                if (!exp) die("out of memory");
            }
            if (c == '\t') {
                long stop;
                if (!opt_tabs) {
                    DIAG("%s:%ld:%ld: tab character (use --tabs N to expand)\n",
                         path, line, col + 1);
                    errs++; break;
                }
                stop = ((col / opt_tabs) + 1) * opt_tabs;
                while (col < stop) exp[col++] = ' ';
                continue;
            }
            if (c >= 0x80 && !opt_latin1) {
                if (utf8)
                    DIAG("%s:%ld:%ld: file is UTF-8; this character has no"
                         " EBCDIC equivalent -- use plain ASCII here\n", path, line, col + 1);
                else
                    DIAG("%s:%ld:%ld: byte 0x%02X is outside ASCII"
                         " (pass --latin1 to map it through CP037)\n", path, line, col + 1, c);
                errs++; break;
            }
            if (c < 0x20 || c == 0x7f) {
                DIAG("%s:%ld:%ld: control character 0x%02X in a text member"
                     " (binary content cannot be a fixed-length text member)\n",
                     path, line, col + 1, c);
                errs++; break;
            }
            exp[col++] = c;
        }
        while (col > 0 && exp[col - 1] == ' ') col--;      /* strip trailing blanks */
        if (col > opt_lrecl) {
            DIAG("%s:%ld:%ld: line is %ld columns, exceeds LRECL %ld\n",
                 path, line, opt_lrecl + 1, col, opt_lrecl);
            errs++;
            col = opt_lrecl;
        }

        if (m->nrec >= cap) {
            cap = cap ? cap * 2 : 64;
            m->data = realloc(m->data, (size_t)cap * (size_t)opt_lrecl);
            if (!m->data) die("out of memory");
        }
        rec = m->data + m->nrec * opt_lrecl;
        memset(rec, 0x40, (size_t)opt_lrecl);              /* pad with EBCDIC blanks */
        for (j = 0; j < col; j++) rec[j] = mvs_a2e(exp[j]);
        m->nrec++;

        if (i >= rlen) break;
        i++;                                               /* step over the '\n' */
        line++;
    }
    if (errs > MAXDIAG)
        fprintf(stderr, "%s: ... and %d more error(s)\n", path, errs - MAXDIAG);
    free(exp);
    free(raw);
    return errs;
#undef DIAG
#undef MAXDIAG
}

/* ---- binary members ------------------------------------------------------ */

/* --binary: the file IS the member's records, byte for byte -- an object deck,
 * or anything else already in EBCDIC.  Nothing is translated, padded or cut, so
 * a length that is not a whole number of records is an error rather than a
 * guess at what the last record should have been. */
static int binary_to_records(struct member *m, const char *path)
{
    long len;
    unsigned char *raw = mvs_read_file(path, &len);
    if (!raw) { fprintf(stderr, "xmit370: %s: cannot read\n", path); return 1; }
    if (len % opt_lrecl) {
        fprintf(stderr, "xmit370: %s: %ld bytes is not a whole number of %ld-byte records\n",
                path, len, opt_lrecl);
        free(raw);
        return 1;
    }
    m->data = raw;
    m->nrec = len / opt_lrecl;
    return 0;
}

/* ---- aliases ---------------------------------------------------------------*/

static void add_alias(const char *name, const char *target, const char *deck)
{
    struct alias *a;
    if (nals >= alscap) {
        alscap = alscap ? alscap * 2 : 64;
        als = realloc(als, (size_t)alscap * sizeof *als);
        if (!als) die("out of memory");
    }
    a = &als[nals++];
    memset(a, 0, sizeof *a);
    snprintf(a->name, sizeof a->name, "%s", name);
    snprintf(a->target, sizeof a->target, "%s", target);
    a->deck = deck;
    mvs_name8(a->ebc, a->name);
    a->m = -1;
}

/* --esd-aliases: an object deck's SD and LD names are what IEWL's automatic
 * call looks a member up by, so each one that is not the member's own name
 * becomes an alias.  ER, WX, CM and PR name nothing a reference can be
 * resolved to in this member, and private code has no name. */
struct esd_ctx { const struct member *m; };

static int esd_alias_fn(const struct obj_esd *e, void *ctx)
{
    struct esd_ctx *x = ctx;
    char nm[9];
    int k;
    if (e->type != OBJ_SD && e->type != OBJ_LD) return 1;
    for (k = 0; k < 8; k++) nm[k] = (char)mvs_e2a(e->name[k]);
    nm[8] = 0;
    for (k = 7; k >= 0 && nm[k] == ' '; k--) nm[k] = 0;
    if (!nm[0] || !strcmp(nm, x->m->name)) return 1;
    if (!valid_member_name(nm)) {
        fprintf(stderr, "xmit370: %s: warning: ESD name '%s' is not a member name; no alias for it\n",
                x->m->path, nm);
        return 1;
    }
    add_alias(nm, x->m->name, x->m->path);
    return 1;
}

static void esd_aliases(const struct member *m)
{
    struct esd_ctx x;
    long i;
    x.m = m;
    for (i = 0; i < m->nrec; i++) {
        const unsigned char *c = m->data + i * OBJ_CARD_LEN;
        if (obj_card_type(c) == OBJ_ESD) obj_esd_walk(c, esd_alias_fn, &x);
    }
}

/* Where an alias came from, for a diagnostic: its deck, or the option. */
static void put_origin(FILE *f, const struct alias *a)
{
    if (a->deck) fprintf(f, "an ESD name in %s", a->deck);
    else fprintf(f, "--alias %s=%s", a->name, a->target);
}

static int cmp_alias(const void *a, const void *b)
{
    const struct alias *x = a, *y = b;
    int c = memcmp(x->ebc, y->ebc, 8);
    return c ? c : strcmp(x->target, y->target);
}

static int find_member(const unsigned char ebc[8])
{
    int lo = 0;
    int hi = nmem - 1;                             /* mem[] is sorted by EBCDIC name */
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        int c = memcmp(mem[mid].ebc, ebc, 8);
        if (!c) return mid;
        if (c < 0) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

/* One alias name, every request for it: als[lo..hi), sorted by target.  The
 * rules (#954):
 *   - an --alias beats an ESD name; two --alias for different members is an error;
 *   - an ESD name that is already a member's name is no alias: that member
 *     defines the symbol too, so the automatic call still finds a definer
 *     (libc370: @@CRT0 is defined by @@CRT1 and @@CRTM as well as by @@CRT0);
 *   - an ESD name two members define is an error, unless an --alias names the
 *     one it should be: an alias that resolves to the wrong member links the
 *     wrong code, and nothing would say so until the program ran.
 * Keeps the surviving entry at als[*n].  Returns the number of errors. */
static int resolve_group(int lo, int hi, int *n)
{
    struct alias *pick = NULL;
    const struct alias *other = NULL;
    unsigned char t[8];
    int i;
    int mi;
    for (i = lo; i < hi; i++)                      /* an explicit request first */
        if (!als[i].deck) {
            if (pick && strcmp(pick->target, als[i].target)) other = &als[i];
            else if (!pick) pick = &als[i];
        }
    if (!pick) {
        if (find_member(als[lo].ebc) >= 0) {
            if (verbose) printf("%-8s an ESD name in %s: the member of that name wins, no alias\n",
                                als[lo].name, als[lo].deck);
            return 0;
        }
        pick = &als[lo];
        for (i = lo + 1; i < hi && !other; i++)
            if (strcmp(als[i].target, pick->target)) other = &als[i];
    }
    if (other) {
        fprintf(stderr, "xmit370: alias %s names two members: %s (", pick->name, pick->target);
        put_origin(stderr, pick);
        fprintf(stderr, ") and %s (", other->target);
        put_origin(stderr, other);
        fprintf(stderr, ")%s\n", pick->deck ? "; --alias NAME=MEMBER chooses one" : "");
        return 1;
    }
    if (find_member(pick->ebc) >= 0) {
        fprintf(stderr, "xmit370: alias %s (", pick->name);
        put_origin(stderr, pick);
        fputs(") is also the name of a member\n", stderr);
        return 1;
    }
    mvs_name8(t, pick->target);
    mi = find_member(t);
    if (mi < 0) {
        fprintf(stderr, "xmit370: alias %s (", pick->name);
        put_origin(stderr, pick);
        fprintf(stderr, ") names %s, which is not a member\n", pick->target);
        return 1;
    }
    for (i = lo; verbose && pick->deck == NULL && i < hi; i++)
        if (als[i].deck && strcmp(als[i].target, pick->target))
            printf("%-8s an ESD name in %s: --alias %s=%s wins\n",
                   als[i].name, als[i].deck, pick->name, pick->target);
    pick->m = mi;
    als[(*n)++] = *pick;
    return 0;
}

static int resolve_aliases(void)
{
    int lo = 0;
    int n = 0;
    int errs = 0;
    if (nals == 0) return 0;
    qsort(als, (size_t)nals, sizeof *als, cmp_alias);
    while (lo < nals) {
        int hi = lo + 1;
        while (hi < nals && !memcmp(als[hi].ebc, als[lo].ebc, 8)) hi++;
        errs += resolve_group(lo, hi, &n);
        lo = hi;
    }
    nals = n;
    return errs;
}

static int cmp_dent(const void *a, const void *b)
{
    const struct dent *x = a, *y = b;
    return memcmp(x->ebc, y->ebc, 8);
}

/* The directory: every member, and every alias with its member's TTR and user
 * data, in EBCDIC name order.  An alias carries the same statistics as its
 * member, as ISPF keeps them, so every entry has the same length. */
static void build_dents(void)
{
    int i;
    ndent = nmem + nals;
    dents = malloc((size_t)ndent * sizeof *dents);
    if (!dents) die("out of memory");
    for (i = 0; i < nmem; i++) {
        memcpy(dents[i].ebc, mem[i].ebc, 8);
        dents[i].m = &mem[i];
        dents[i].alias = 0;
    }
    for (i = 0; i < nals; i++) {
        memcpy(dents[nmem + i].ebc, als[i].ebc, 8);
        dents[nmem + i].m = &mem[als[i].m];
        dents[nmem + i].alias = 1;
    }
    qsort(dents, (size_t)ndent, sizeof *dents, cmp_dent);
}

/* ---- ISPF statistics ------------------------------------------------------*/

/* Packed 0cyydddF as ISPF stores creation/modification dates. */
static void packed_date(unsigned char d[4], const struct tm *t)
{
    int year = t->tm_year + 1900, ddd = t->tm_yday + 1;
    int yy = year % 100;
    d[0] = (unsigned char)(year >= 2000 ? 0x01 : 0x00);
    d[1] = (unsigned char)(((yy / 10) << 4) | (yy % 10));
    d[2] = (unsigned char)(((ddd / 100) << 4) | ((ddd / 10) % 10));
    d[3] = (unsigned char)(((ddd % 10) << 4) | 0x0f);
}
static unsigned char bcd2(int v) { return (unsigned char)(((v / 10) << 4) | (v % 10)); }

/* The 30-byte ISPF statistics user data, as measured on a real TSO TRANSMIT of
 * a source PDS (see internals/xmit-source-pds.md for the field map). */
static void build_ispf_stats(unsigned char ud[30], const struct member *m)
{
    struct tm t;
    long lines = m->nrec > 65535 ? 65535 : m->nrec;
    int i;

    if (have_stats_date) t = stats_tm;
    else {
        time_t mt = m->mtime;
        struct tm *p = localtime(&mt);
        t = *p;
    }
    memset(ud, 0, 30);
    ud[0] = 0x01;                       /* version    */
    ud[1] = 0x00;                       /* mod level  */
    ud[2] = 0x00;                       /* flags      */
    ud[3] = bcd2(t.tm_sec > 59 ? 59 : t.tm_sec);
    packed_date(ud + 4, &t);            /* created    */
    packed_date(ud + 8, &t);            /* changed    */
    ud[12] = bcd2(t.tm_hour); ud[13] = bcd2(t.tm_min);
    mvs_put16(ud + 14, (int)lines);     /* current lines */
    mvs_put16(ud + 16, (int)lines);     /* initial lines */
    mvs_put16(ud + 18, 0);              /* modified lines */
    for (i = 0; i < 8; i++)
        ud[20 + i] = opt_userid[i] ? mvs_a2e((unsigned char)opt_userid[i]) : 0x40;
    ud[28] = 0x40; ud[29] = 0x40;       /* filler, as the oracle has it */
}

/* ---- the unloaded image ---------------------------------------------------*/

static int ud_len(void)   { return opt_stats ? 30 : 0; }
static int ent_len(void)  { return 12 + ud_len(); }
static int dir_cbyte(void)
{
    /* alias(0x80) | number of TTRs in user data (bits 6-5) | halfwords (bits 4-0).
     * A source member's user data holds no TTR, so the load-module 0x2C becomes
     * 0x0F with ISPF statistics and 0x00 without.  An alias adds X'80'. */
    return (ud_len() / 2) & 0x1f;
}

/* Blocks per non-last / last directory block.  The last one must also hold the
 * 12-byte X'FF' end-of-directory entry. */
static int per_full(void) { return (DIR_BLK - 2) / ent_len(); }
static int per_last(void) { return (DIR_BLK - 2 - 12) / ent_len(); }

static int count_dir_blocks(void)
{
    int i = 0, n = 1;
    while (ndent - i > per_last()) { i += per_full(); n++; }
    return n;
}

/* Exact size emit_unload() writes, so the buffer is malloc'd to fit rather than
 * guessed (the fixed-buffer class of bug ld370 hit with large --pack sets). */
static long unload_size(void)
{
    long n = MVS_ENV_HDR_LEN + 12;                       /* header + EOD marker */
    int i, j;
    n += (long)count_dir_blocks() * (12 + 8 + DIR_BLK);
    for (i = 0; i < nmem; i++) {
        for (j = 0; j < mem[i].nblk; j++) n += 12 + mem[i].blk[j].len;
        n += 12;                                     /* per-member DL=0 EOF */
    }
    return n;
}

static int cmp_member(const void *a, const void *b)
{
    const struct member *x = a, *y = b;
    return memcmp(x->ebc, y->ebc, 8);
}

/* Split each member's records into BLKSIZE blocks and assign every block (and
 * every DL=0 EOF) a relative (track, record). */
static void assign_geometry(void)
{
    long rpb = opt_blksize / opt_lrecl;              /* records per block */
    int tt = 0, r = 1;
    long trkbytes = 0;
    int i;

    for (i = 0; i < nmem; i++) {
        struct member *m = &mem[i];
        long done = 0;
        int j;
        m->nblk = (int)((m->nrec + rpb - 1) / rpb);
        m->blk = m->nblk ? malloc((size_t)m->nblk * sizeof *m->blk) : NULL;
        if (m->nblk && !m->blk) die("out of memory");
        for (j = 0; j < m->nblk; j++) {
            long nr = m->nrec - done; if (nr > rpb) nr = rpb;
            m->blk[j].off = done * opt_lrecl;
            m->blk[j].len = nr * opt_lrecl;          /* last block short, not padded */
            done += nr;
        }

        m->first_tt = tt; m->first_r = r;            /* default for an empty member */
        for (j = 0; j < m->nblk; j++) {
            long need = MVS_TRK_OVH_3350 + m->blk[j].len;
            if (r > 1 && trkbytes + need > MVS_TRK_PACK_CAP_3350) { tt++; r = 1; trkbytes = 0; }
            if (j == 0) { m->first_tt = tt; m->first_r = r; }
            m->blk[j].tt = tt; m->blk[j].r = r;
            r++; trkbytes += need;
        }
        if (r > 1 && trkbytes + MVS_TRK_OVH_3350 > MVS_TRK_PACK_CAP_3350) { tt++; r = 1; trkbytes = 0; }
        m->eof_tt = tt; m->eof_r = r;
        r++; trkbytes += MVS_TRK_OVH_3350;
    }
}

/* Emit the IEBCOPY unloaded image.  bounds[] reports the four payload record
 * boundaries the NETDATA layer frames on: COPYR1, COPYR2, directory+EOD, data. */
/* The blocksize the unloaded form DECLARES (COPYR1 and INMR02 #2) is the
 * library's plus 20 -- but never less than 296.  A PDS directory block goes
 * out as a 288-byte logical record (12 count + 8 key + 256, with the end-of-
 * directory marker), which does not scale with --blocksize, and a RECFM=VS
 * record needs its 4-byte RDW inside LRECL (= BLKSIZE - 4): every record of a
 * working transmission is exactly LRECL - 4 at most.  So 288 + 4 + 4.  Below
 * that, RECEIVE refuses the file -- `--recfm f --blocksize 80', the only legal
 * pair for an unblocked 80-byte library, declared 100: NJE38 RECEIVE "logical
 * records that exceed the LRECL of the dataset", rc 8 (mvsdev JOB01342, with
 * 288 declared; #118).  At --blocksize 276 and above nothing changes. */
static long unl_blksize(void)
{
    long b = opt_blksize + 20;
    return b < 296 ? 296 : b;
}

static long emit_unload(unsigned char *o, long *bounds)
{
    long p = 0;
    int i, j, ntracks = 0;
    int esz = ent_len();

    memcpy(o, mvs_unload_env_hdr, MVS_ENV_HDR_LEN);
    /* Stamp the source-library DCB.  For a load library ld370 only has to touch
     * the two blocksizes; a source library differs in DSORG/LRECL/RECFM too, and
     * RECV370 allocates the target from exactly these when the JCL gives no DCB. */
    mvs_put16(o + MVS_XC1DSORG, MVS_DSORG_PO);
    mvs_put16(o + MVS_XC1BLKSZ, (int)opt_blksize);           /* library BLKSIZE  */
    mvs_put16(o + MVS_XC1LRECL, (int)opt_lrecl);
    o[MVS_XC1RECFM] = (unsigned char)opt_recfm;
    o[MVS_XC1KEYLN] = 0;
    mvs_put16(o + MVS_XC1TBLKS, (int)unl_blksize());         /* unloaded-PS BLKSIZE */
    p = MVS_ENV_HDR_LEN;
    bounds[0] = MVS_COPYR1_LEN;
    bounds[1] = MVS_ENV_HDR_LEN;

    for (i = 0; i < nmem; i++)
        if (mem[i].nblk && mem[i].blk[mem[i].nblk - 1].tt + 1 > ntracks)
            ntracks = mem[i].blk[mem[i].nblk - 1].tt + 1;
    for (i = 0; i < nmem; i++)
        if (mem[i].eof_tt + 1 > ntracks) ntracks = mem[i].eof_tt + 1;
    if (ntracks < 1) ntracks = 1;

    /* grow the UDEBX data extent to span every track used, in whole cylinders,
     * so the fake-DEB TTR <-> MBBCCHHR conversion stays valid */
    mvs_udebx_extent(o, ntracks);

    /* directory: name-sorted entries across 256-byte blocks, filled by SIZE
     * rather than by a fixed entry count (the entry is 42 bytes with ISPF
     * statistics, 12 without, 36 for ld370's load modules).  The last block
     * additionally carries the X'FF' end-of-directory entry. */
    {
        unsigned char dir[DIR_BLK];
        int lo = 0;
        for (;;) {
            int last = (ndent - lo <= per_last());
            int hi = last ? ndent : lo + per_full();
            int used = 2;
            memset(dir, 0, sizeof dir);
            for (i = lo; i < hi; i++) {
                unsigned char *e = dir + used;
                const struct member *m = dents[i].m;
                memcpy(e, dents[i].ebc, 8);
                mvs_put16(e + 8, m->first_tt);
                e[10] = (unsigned char)m->first_r;
                e[11] = (unsigned char)(dir_cbyte() | (dents[i].alias ? 0x80 : 0));
                if (opt_stats) build_ispf_stats(e + 12, m);
                used += esz;
            }
            if (last) { memset(dir + used, 0xff, 8); used += 12; }
            mvs_put16(dir, used);
            mvs_put_count(o + p, 0, 0, 0, 8, DIR_BLK); p += 12;
            if (last) memset(o + p, 0xff, 8);              /* key = high values */
            else memcpy(o + p, dents[hi - 1].ebc, 8);      /* key = high name   */
            p += 8;
            memcpy(o + p, dir, DIR_BLK); p += DIR_BLK;
            if (last) break;
            lo = hi;
        }
        memset(o + p, 0, 12); p += 12;                     /* end-of-directory */
    }
    bounds[2] = p;

    for (i = 0; i < nmem; i++) {
        for (j = 0; j < mem[i].nblk; j++) {
            long bl = mem[i].blk[j].len;
            int tt = mem[i].blk[j].tt, r = mem[i].blk[j].r;
            mvs_put_count(o + p, MVS_UNLOAD_DATA_CC + tt / MVS_TRKPERCYL_3350,
                          tt % MVS_TRKPERCYL_3350, r, 0, (int)bl); p += 12;
            memcpy(o + p, mem[i].data + mem[i].blk[j].off, (size_t)bl); p += bl;
        }
        mvs_put_count(o + p, MVS_UNLOAD_DATA_CC + mem[i].eof_tt / MVS_TRKPERCYL_3350,
                      mem[i].eof_tt % MVS_TRKPERCYL_3350, mem[i].eof_r, 0, 0); p += 12;
    }
    bounds[3] = p;
    return p;
}

/* Current local time as a 16-EBCDIC-digit INMFTIME.
 *
 * Every field is clamped to its print width first.  C's % keeps the sign of
 * the dividend, so a bare `tm_mon % 100` has range [-99, 99] and "%02d" would
 * emit three characters for a negative one; GCC cannot bound a struct tm and
 * rejects the sprintf into a[17] (-Wformat-overflow).  The double modulo makes
 * each field provably [0, 99] (the year [0, 9999]), so the output is exactly
 * 16 characters plus the terminator.  Same treatment as ld370's xmit_ftime. */
static void xmit_ftime(unsigned char e[16])
{
    char a[17];
    struct tm t;
    int i, yy, mo, dd, hh, mi, ss;
    if (have_stats_date) t = stats_tm;
    else { time_t now = time(NULL); t = *localtime(&now); }
    yy = ((t.tm_year + 1900) % 10000 + 10000) % 10000;
    mo = ((t.tm_mon + 1) % 100 + 100) % 100;
    dd = (t.tm_mday % 100 + 100) % 100;
    hh = (t.tm_hour % 100 + 100) % 100;
    mi = (t.tm_min % 100 + 100) % 100;
    ss = (t.tm_sec % 100 + 100) % 100;
    sprintf(a, "%04d%02d%02d%02d%02d%02d00", yy, mo, dd, hh, mi, ss);
    for (i = 0; i < 16; i++) e[i] = mvs_a2e((unsigned char)a[i]);
}

/* Wrap the unloaded image in NETDATA (RECFM=FB80). */
static long emit_xmit(unsigned char *o, const unsigned char *unl, const long *bounds)
{
    unsigned char r[1024], ft[16];
    long rp, p = 0;
    long data_size = bounds[3] - bounds[2];
    long unl_size  = bounds[3];
    long maxrec = opt_blksize + 20;
    int ndb = count_dir_blocks();
    int inmdir = ndb + 5 < 10 ? 10 : ndb + 5;

    if (maxrec > RECV_MAXREC) maxrec = RECV_MAXREC;

    rp = mvs_inmr_hdr(r, 1);
    mvs_tui(r, &rp, INM_LRECL, 80, 4);
    mvs_tus(r, &rp, INM_FNODE, "ORIGNODE");
    mvs_tus(r, &rp, INM_FUID,  opt_userid);
    mvs_tus(r, &rp, INM_TNODE, "ORIGNODE");
    mvs_tus(r, &rp, INM_TUID,  opt_userid);
    xmit_ftime(ft); mvs_tu(r, &rp, INM_FTIME, ft, 16);
    mvs_tui(r, &rp, INM_NUMF, 1, 1);
    mvs_netdata_seg(o, &p, r, rp, 1);

    /* INMR02 #1 -- IEBCOPY: the SOURCE library's attributes.  RECEIVE (and
     * RECV370 with a DCB-less SYSUT2) allocates the target dataset from these,
     * so unlike the load-library case they are computed, not echoed. */
    rp = mvs_inmr_hdr(r, 2);
    mvs_put24(r + rp, 0); r[rp + 3] = 1; rp += 4;        /* file number = 1 */
    mvs_tus(r, &rp, INM_UTILN, "IEBCOPY");
    mvs_tui(r, &rp, INM_SIZE, data_size, 4);
    mvs_tui(r, &rp, INM_DIR, inmdir, 3);
    mvs_tui(r, &rp, INM_LRECL, opt_lrecl, 4);
    mvs_tui(r, &rp, INM_DSORG, MVS_DSORG_PO, 2);
    mvs_tui(r, &rp, INM_BLKSZ, opt_blksize, 4);
    mvs_tui(r, &rp, INM_RECFM, opt_recfm << 8, 2);
    mvs_tu_dsname(r, &rp, opt_dsn);
    mvs_netdata_seg(o, &p, r, rp, 1);

    /* INMR02 #2 -- INMCOPY: the unloaded form itself (RECFM=VS) */
    rp = mvs_inmr_hdr(r, 2);
    mvs_put24(r + rp, 0); r[rp + 3] = 1; rp += 4;
    mvs_tus(r, &rp, INM_UTILN, "INMCOPY");
    mvs_tui(r, &rp, INM_SIZE, unl_size, 4);
    mvs_tui(r, &rp, INM_LRECL, unl_blksize() - 4, 4);
    mvs_tui(r, &rp, INM_DSORG, MVS_DSORG_PS, 2);
    mvs_tui(r, &rp, INM_BLKSZ, unl_blksize(), 4);
    mvs_tui(r, &rp, INM_RECFM, MVS_INMRECFM_INMCOPY, 2);   /* 4802, as every real transmission (#117) */
    mvs_netdata_seg(o, &p, r, rp, 1);

    rp = mvs_inmr_hdr(r, 3);
    mvs_tui(r, &rp, INM_SIZE, data_size, 4);
    mvs_tui(r, &rp, INM_LRECL, 80, 4);
    mvs_tui(r, &rp, INM_DSORG, MVS_DSORG_PS, 2);
    mvs_tui(r, &rp, INM_RECFM, 0x0001, 2);
    mvs_netdata_seg(o, &p, r, rp, 1);

    /* COPYR1 and COPYR2 are one logical record each */
    mvs_netdata_seg(o, &p, unl, bounds[0], 0);
    mvs_netdata_seg(o, &p, unl + bounds[0], bounds[1] - bounds[0], 0);

    /* Directory: one VS record per 256-byte block, the trailing EOD marker
     * riding with the last one.  A real TSO TRANSMIT bundles all directory
     * blocks into a single logical record instead (measured on the ctca_demo
     * oracle: 564 bytes = 2x276 + 12); ld370's per-block framing is the variant
     * that has been through RECV370, so it is what we emit.  See
     * internals/xmit-source-pds.md. */
    {
        long q = bounds[1];
        while (q < bounds[2]) {
            long reclen = 12 + unl[q + 9] + mvs_be16(unl + q + 10);
            long nq = q + reclen;
            if (nq < bounds[2]) {
                long nlen = 12 + unl[nq + 9] + mvs_be16(unl + nq + 10);
                if (nq + nlen >= bounds[2]) reclen += nlen;
            }
            mvs_netdata_seg(o, &p, unl + q, reclen, 0);
            q += reclen;
        }
    }

    /* Member data: whole CKD records packed into logical records, ALWAYS ending
     * at each member's DL=0 EOF.  IEBCOPY LOAD reads SYSUT1 one VS record at a
     * time and loses anything packed behind an EOF in the same record (IEB183I). */
    {
        long q = bounds[2];
        while (q < bounds[3]) {
            long cs = q, clen = 0;
            while (q < bounds[3]) {
                long dl = mvs_be16(unl + q + 10);
                long reclen = 12 + unl[q + 9] + dl;
                if (clen > 0 && clen + reclen > maxrec) break;
                clen += reclen; q += reclen;
                if (dl == 0) break;
                if (clen >= maxrec) break;
            }
            mvs_netdata_seg(o, &p, unl + cs, clen, 0);
        }
    }

    rp = mvs_inmr_hdr(r, 6);
    mvs_netdata_seg(o, &p, r, rp, 1);

    while (p % 80) o[p++] = 0;
    return p;
}

/* ---- create ---------------------------------------------------------------*/

static int excluded(const char *base)
{
    int i;
    for (i = 0; i < nexcl; i++)
        if (fnmatch(excl[i], base, 0) == 0) return 1;
    return 0;
}

static int scan_dir(const char *dir)
{
    DIR *d = opendir(dir);
    struct dirent *de;
    int errs = 0;
    if (!d) { fprintf(stderr, "xmit370: %s: cannot open directory\n", dir); return 1; }
    while ((de = readdir(d)) != NULL) {
        char path[4096];
        struct stat st;
        struct member *m;
        char name[64];
        if (de->d_name[0] == '.') continue;
        if (excluded(de->d_name)) continue;
        snprintf(path, sizeof path, "%s/%s", dir, de->d_name);
        if (stat(path, &st) != 0) { fprintf(stderr, "xmit370: %s: cannot stat\n", path); errs++; continue; }
        if (!S_ISREG(st.st_mode)) {
            if (S_ISDIR(st.st_mode))
                fprintf(stderr, "xmit370: %s: subdirectories are not members, skipped\n", path);
            continue;
        }
        member_from_path(name, path);
        if (!valid_member_name(name)) {
            fprintf(stderr, "xmit370: %s: '%s' is not a valid member name"
                    " (1-8 of A-Z 0-9 @ # $, first not a digit); use --member NAME=%s\n",
                    path, name, path);
            errs++; continue;
        }
        m = add_member();
        strcpy(m->name, name);
        mvs_name8(m->ebc, name);
        m->path = strdup(path);
        m->mtime = st.st_mtime;
    }
    closedir(d);
    return errs;
}

static int do_create(const char *dir)
{
    long usize, xcap, ulen, xlen;
    unsigned char *unl, *xm;
    long bounds[4];
    FILE *f;
    int i, errs = 0;

    if (!opt_out) die("create: -o OUT.xmit is required");
    if (opt_recfm == MVS_RECFM_F && !blksize_given) opt_blksize = opt_lrecl;   /* unblocked: one record a block */
    if (!opt_dsn) die("create: --dsn NAME is required");
    if (opt_lrecl < 1 || opt_lrecl > 32760) die("--lrecl %ld out of range (1..32760)", opt_lrecl);
    if (opt_blksize < opt_lrecl || opt_blksize > 32760)
        die("--blocksize %ld out of range (%ld..32760)", opt_blksize, opt_lrecl);
    if (opt_blksize % opt_lrecl)
        die("--blocksize %ld is not a multiple of --lrecl %ld", opt_blksize, opt_lrecl);
    if (opt_recfm == MVS_RECFM_F && opt_blksize != opt_lrecl)   /* unblocked: one record a block (#804) */
        die("--recfm f is unblocked: --blocksize must equal --lrecl (%ld), not %ld", opt_lrecl, opt_blksize);
    if (opt_blksize > MVS_TRK_MAXBLK_3350)
        die("--blocksize %ld exceeds %d, the largest block that fits one track",
            opt_blksize, MVS_TRK_MAXBLK_3350);
    if (opt_esd_aliases && !opt_binary)
        die("--esd-aliases reads object decks: it needs --binary");
    if (opt_esd_aliases && opt_lrecl != OBJ_CARD_LEN)
        die("--esd-aliases reads object decks: --lrecl must be %d, not %ld", OBJ_CARD_LEN, opt_lrecl);
    /* A line count means nothing on an object deck, so --binary leaves the
     * statistics out unless they are asked for. */
    if (opt_binary && !stats_given) opt_stats = 0;

    /* The userid defaults to the high-level qualifier of --dsn, which is
     * required; the $USER fallback the manual named could not be reached. */
    if (!opt_userid[0]) {
        int n = 0;
        while (opt_dsn[n] && opt_dsn[n] != '.' && n < 8) n++;
        memcpy(opt_userid, opt_dsn, (size_t)n);
        opt_userid[n] = 0;
    }
    for (i = 0; opt_userid[i]; i++) opt_userid[i] = (char)toupper((unsigned char)opt_userid[i]);

    if (dir) errs += scan_dir(dir);
    for (i = 0; i < nmaps; i++) {
        struct stat st;
        struct member *m;
        size_t nl = strlen(maps[i].name);
        /* upper-cased as a derived name is: `lower' was stored lowercase and
         * sorted ahead of every other member (#804) */
        for (char *c = maps[i].name; *c; c++) *c = (char)toupper((unsigned char)*c);
        if (nl < 1 || nl > 8)
            die("--member: '%s' is %d characters, a member name is 1-8",
                maps[i].name, (int)nl);
        /* An explicit mapping is deliberate, so a name outside the standard set
         * is allowed with a warning rather than refused -- real libraries do
         * contain them (the ctca_demo oracle has PEERS_1), and this is the
         * escape hatch the directory scan points at. */
        if (!valid_member_name(maps[i].name))
            fprintf(stderr, "xmit370: warning: '%s' is not a standard member name"
                    " (A-Z 0-9 @ # $); ISPF and TSO may not handle it\n", maps[i].name);
        if (stat(maps[i].path, &st) != 0)
            { fprintf(stderr, "xmit370: %s: cannot stat\n", maps[i].path); errs++; continue; }
        m = add_member();
        strncpy(m->name, maps[i].name, 8); m->name[8] = 0;
        mvs_name8(m->ebc, m->name);
        m->path = strdup(maps[i].path);
        m->mtime = st.st_mtime;
    }
    if (errs) return 1;
    if (nmem == 0) die("no members found");

    qsort(mem, (size_t)nmem, sizeof *mem, cmp_member);
    for (i = 1; i < nmem; i++)
        if (memcmp(mem[i - 1].ebc, mem[i].ebc, 8) == 0)
            die("duplicate member name %s (%s and %s)", mem[i].name, mem[i - 1].path, mem[i].path);

    for (i = 0; i < nmem; i++)
        errs += opt_binary ? binary_to_records(&mem[i], mem[i].path)
                           : text_to_records(&mem[i], mem[i].path);
    if (errs) { fprintf(stderr, "xmit370: %d error(s), no output written\n", errs); return 1; }

    for (i = 0; i < namaps; i++) {
        for (char *c = amaps[i].name; *c; c++) *c = (char)toupper((unsigned char)*c);
        if (!valid_member_name(amaps[i].name))
            die("--alias: '%s' is not a member name (1-8 of A-Z 0-9 @ # $, first not a digit)", amaps[i].name);
        /* the member may carry a non-standard name (--member allows one), but
         * never a longer one: cut to 8 it could name a different member */
        if (strlen(amaps[i].path) > 8)
            die("--alias %s: '%s' is %d characters, a member name is 1-8",
                amaps[i].name, amaps[i].path, (int)strlen(amaps[i].path));
        add_alias(amaps[i].name, amaps[i].path, NULL);
    }
    if (opt_esd_aliases)
        for (i = 0; i < nmem; i++) esd_aliases(&mem[i]);
    if (resolve_aliases()) { fprintf(stderr, "xmit370: no output written\n"); return 1; }

    assign_geometry();
    build_dents();
    usize = unload_size();
    unl = malloc((size_t)usize + 64);
    if (!unl) die("out of memory");
    ulen = emit_unload(unl, bounds);
    if (ulen > usize) die("internal: unload overrun (%ld > %ld)", ulen, usize);

    xcap = usize + usize / 32 + 65536;
    xm = malloc((size_t)xcap);
    if (!xm) die("out of memory");
    xlen = emit_xmit(xm, unl, bounds);

    f = fopen(opt_out, "wb");
    if (!f) die("%s: cannot write", opt_out);
    if (fwrite(xm, 1, (size_t)xlen, f) != (size_t)xlen) die("%s: write failed", opt_out);
    fclose(f);

    if (verbose) {
        for (i = 0; i < nmem; i++)
            printf("%-8s %6ld %s %4d block(s) TTR=%04X%02X  %s\n",
                   mem[i].name, mem[i].nrec, opt_binary ? "records" : "lines", mem[i].nblk,
                   mem[i].first_tt, mem[i].first_r, mem[i].path);
        for (i = 0; i < nals; i++) {
            printf("%-8s alias of %-8s  (", als[i].name, mem[als[i].m].name);
            put_origin(stdout, &als[i]);
            puts(")");
        }
        if (nals) printf("%s: %d alias(es)\n", opt_out, nals);
        printf("%s: %d member(s), %d directory block(s), RECFM=%s LRECL=%ld BLKSIZE=%ld, %ld bytes\n",
               opt_out, nmem, count_dir_blocks(),
               opt_recfm == MVS_RECFM_FB ? "FB" : "F", opt_lrecl, opt_blksize, xlen);
    }
    free(unl); free(xm);
    return 0;
}

/* ---- reading XMIT files ---------------------------------------------------*/

struct logrec { unsigned char *b; long len; int control; };

/* Reassemble the NETDATA segment stream into logical records. */
static struct logrec *read_xmit(const char *path, int *nrec_out, long *flen)
{
    unsigned char *d;
    long n, p = 0;
    struct logrec *recs = NULL;
    int nr = 0, cap = 0;
    unsigned char *cur = NULL;
    long curlen = 0;
    int curctl = 0;

    d = mvs_read_file(path, &n);
    if (!d) { fprintf(stderr, "xmit370: %s: cannot read\n", path); return NULL; }
    /* A transmission begins with the INMR01 control record.  Anything else
     * ended list and extract at rc 1 with no message (#804). */
    if (n < 8 || d[2] != 0xC9 || d[3] != 0xD5 || d[4] != 0xD4 || d[5] != 0xD9 || d[6] != 0xF0 || d[7] != 0xF1) {
        fprintf(stderr, "xmit370: %s: not a TSO transmission (it does not begin with INMR01)\n", path);
        free(d);
        return NULL;
    }
    *flen = n;
    while (p + 2 <= n) {
        int len = d[p], flags = d[p + 1];
        long dl;
        if (len < 2) break;                    /* zero padding at end of file */
        dl = len - 2;
        if (p + len > n) break;
        if (flags & NETSEG_FIRST) { free(cur); cur = NULL; curlen = 0; curctl = flags & NETSEG_CTL; }
        cur = realloc(cur, (size_t)curlen + (size_t)dl + 1);
        if (!cur) die("out of memory");
        memcpy(cur + curlen, d + p + 2, (size_t)dl);
        curlen += dl;
        if (flags & NETSEG_LAST) {
            if (nr >= cap) { cap = cap ? cap * 2 : 32; recs = realloc(recs, (size_t)cap * sizeof *recs); if (!recs) die("out of memory"); }
            recs[nr].b = cur; recs[nr].len = curlen; recs[nr].control = curctl;
            nr++;
            cur = NULL; curlen = 0;
        }
        p += len;
    }
    free(cur);
    free(d);
    *nrec_out = nr;
    return recs;
}

static const char *recfm_str(int rf)
{
    static char b[8];
    return mvs_recfm_name(rf, b);
}

static const char *tu_name(int key)
{
    switch (key) {
    case INM_DSNAM: return "INMDSNAM"; case INM_DIR:   return "INMDIR";
    case INM_BLKSZ: return "INMBLKSZ"; case INM_DSORG: return "INMDSORG";
    case INM_LRECL: return "INMLRECL"; case INM_RECFM: return "INMRECFM";
    case INM_TNODE: return "INMTNODE"; case INM_TUID:  return "INMTUID";
    case INM_FNODE: return "INMFNODE"; case INM_FUID:  return "INMFUID";
    case INM_FTIME: return "INMFTIME"; case INM_UTILN: return "INMUTILN";
    case INM_SIZE:  return "INMSIZE";  case INM_NUMF:  return "INMNUMF";
    default: return NULL;
    }
}
static int tu_is_text(int key)
{
    return key == INM_DSNAM || key == INM_UTILN || key == INM_TNODE ||
           key == INM_TUID  || key == INM_FNODE || key == INM_FUID || key == INM_FTIME;
}

/* Decode the text units of one INMRxx control record. */
static void show_textunits(const struct logrec *r)
{
    long p = 6;
    if (r->len >= 6 && r->b[5] == 0xf2) p = 10;    /* INMR02 has a 4-byte file number */
    while (p + 6 <= r->len) {
        int key = mvs_be16(r->b + p), cnt = mvs_be16(r->b + p + 2);
        const char *label = tu_name(key);
        long q = p + 4;
        int k;
        for (k = 0; k < cnt && q + 2 <= r->len; k++) {
            int len = mvs_be16(r->b + q);
            const unsigned char *v = r->b + q + 2;
            if (q + 2 + len > r->len) return;
            if (label && tu_is_text(key)) {
                int i;
                if (k == 0) printf("      %-10s ", label);
                else putchar('.');                      /* dsname qualifier separator */
                for (i = 0; i < len; i++) putchar(mvs_e2a(v[i]));
                if (k == cnt - 1) putchar('\n');
            } else if (label) {
                long val = mvs_rdval(v, len);
                if (key == INM_DSORG)
                    printf("      %-10s %s\n", label, val == MVS_DSORG_PO ? "PO" :
                           val == MVS_DSORG_PS ? "PS" : "?");
                else if (key == INM_RECFM) {        /* X'0001': INMR03's transmission form (#804) */
                    char nm[32];
                    printf("      %-10s %s (X'%04lX')\n", label, mvs_inmrecfm_name((int)val, nm), val);
                }
                else
                    printf("      %-10s %ld\n", label, val);
            }
            q += 2 + len;
        }
        p = q;
    }
}

/* ---- the unloaded payload -------------------------------------------------*/

struct dirent370 {
    unsigned char name[8];
    int tt, r;
    int cbyte;
    unsigned char ud[64];
    int udlen;
};

/* The payload's data logical records concatenated back into the unload image. */
static unsigned char *payload(struct logrec *recs, int nrec, long *plen)
{
    unsigned char *b = NULL;
    long n = 0;
    int i;
    for (i = 0; i < nrec; i++) {
        if (recs[i].control) continue;
        b = realloc(b, (size_t)n + (size_t)recs[i].len);
        if (!b) die("out of memory");
        memcpy(b + n, recs[i].b, (size_t)recs[i].len);
        n += recs[i].len;
    }
    *plen = n;
    return b;
}

/* COPYR1's length is the length of its logical record -- it is 52 bytes on MVS
 * 3.8j but 56 in some real transmissions, so it must never be assumed. */
static long copyr1_len(struct logrec *recs, int nrec)
{
    int i;
    for (i = 0; i < nrec; i++)
        if (!recs[i].control && recs[i].len >= 4 && recs[i].b[1] == 0xca &&
            recs[i].b[2] == 0x6d && recs[i].b[3] == 0x0f)
            return recs[i].len;
    return MVS_COPYR1_LEN;
}

/* The environment header is COPYR1 + COPYR2, each its own logical record, so
 * its length follows from the stream rather than from a fixed 328. */
static long env_hdr_len(struct logrec *recs, int nrec, long c1len)
{
    int i;
    for (i = 0; i < nrec; i++)
        if (!recs[i].control && recs[i].len == c1len && recs[i].b[1] == 0xca &&
            recs[i].b[2] == 0x6d && recs[i].b[3] == 0x0f)
            return c1len + (i + 1 < nrec && !recs[i + 1].control ? recs[i + 1].len : 0);
    return c1len;
}

static void decode_stats(const unsigned char *ud, int udlen)
{
    int i;
    if (udlen < 30) return;
    printf(" v%d.%d", ud[0], ud[1]);
    printf(" %d%02x/%x%02x", ud[4] ? 20 : 19, ud[5], ud[6] >> 4, ((ud[6] & 0xf) << 4) | (ud[7] >> 4));
    printf(" %02x:%02x", ud[12], ud[13]);
    printf(" %d lines", mvs_be16(ud + 14));
    printf(" ");
    for (i = 0; i < 8; i++) {
        unsigned char a = mvs_e2a(ud[20 + i]);
        if (a != ' ') putchar(a);
    }
}

/* Walk the directory blocks of an unloaded image. */
static int read_directory(const unsigned char *u, long ulen, long hdrlen,
                          struct dirent370 **out, long *data_off)
{
    struct dirent370 *e = NULL;
    int n = 0, cap = 0;
    long p = hdrlen;
    while (p + 12 <= ulen) {
        int kl = u[p + 9];
        long dl = mvs_be16(u + p + 10);
        long q;
        if (kl != 8 || dl != DIR_BLK) break;          /* first non-directory record */
        q = p + 12 + 8;
        if (q + DIR_BLK > ulen) break;
        {
            int used = mvs_be16(u + q);
            int o = 2;
            while (o + 12 <= used) {
                const unsigned char *ent = u + q + o;
                int c, hw;
                if (memcmp(ent, "\xff\xff\xff\xff\xff\xff\xff\xff", 8) == 0) break;
                c = ent[11];
                hw = c & 0x1f;
                if (n >= cap) { cap = cap ? cap * 2 : 32; e = realloc(e, (size_t)cap * sizeof *e); if (!e) die("out of memory"); }
                memcpy(e[n].name, ent, 8);
                e[n].tt = mvs_be16(ent + 8);
                e[n].r  = ent[10];
                e[n].cbyte = c;
                e[n].udlen = hw * 2 > 64 ? 64 : hw * 2;
                memcpy(e[n].ud, ent + 12, (size_t)e[n].udlen);
                n++;
                o += 12 + hw * 2;
            }
        }
        p = q + DIR_BLK;
    }
    while (p + 12 <= ulen && u[p + 9] == 0 && mvs_be16(u + p + 10) == 0 &&
           mvs_be16(u + p + 4) == 0 && mvs_be16(u + p + 6) == 0 && u[p + 8] == 0)
        p += 12;                                       /* end-of-directory marker */
    *out = e;
    *data_off = p;
    return n;
}

/* Geometry of the unloaded image, read from its own header rather than assumed.
 * The directory stores RELATIVE track numbers; the data records carry absolute
 * MBBCCHHR within the source DEB extent, so converting between them needs that
 * extent's origin and the device's tracks-per-cylinder.  Both are in the header
 * (DEB extent at COPYR2 offsets 74/76, XC1UHEAD at COPYR1 offset 26) -- taking
 * them from there is what makes this work on a foreign 3380 transmission as
 * well as on our own 3350-shaped one. */
struct geom { int start_cc, start_hh, trkpercyl; };

static struct geom read_geom(const unsigned char *u)
{
    struct geom g;
    g.trkpercyl = mvs_be16(u + 26);
    g.start_cc  = mvs_be16(u + 74);
    g.start_hh  = mvs_be16(u + 76);
    if (g.trkpercyl < 1) g.trkpercyl = MVS_TRKPERCYL_3350;
    return g;
}

/* relative track of a data record's absolute address */
static long rel_track(const struct geom *g, long cc, long hh)
{
    return (cc - g->start_cc) * g->trkpercyl + (hh - g->start_hh);
}

/* Collect one member's bytes by following its directory TTR through the data
 * records, as IEBCOPY's fake DEB does: start at the first record whose relative
 * (track, record) reaches the TTR, stop at the first DL=0 (end of member). */
static unsigned char *member_bytes(const unsigned char *u, long ulen, long data_off,
                                   const struct geom *g, int tt, int r, long *mlen)
{
    long p = data_off;
    long want = ((long)tt << 8) | (long)r;
    unsigned char *b = NULL;
    long n = 0;
    int started = 0;
    while (p + 12 <= ulen) {
        long cc = mvs_be16(u + p + 4), hh = mvs_be16(u + p + 6), rr = u[p + 8];
        long here = (rel_track(g, cc, hh) << 8) | rr;
        long dl = mvs_be16(u + p + 10);
        long reclen = 12 + u[p + 9] + dl;
        if (!started && here >= want) started = 1;
        if (started) {
            if (dl == 0) break;
            b = realloc(b, (size_t)n + (size_t)dl);
            if (!b) die("out of memory");
            memcpy(b + n, u + p + 12 + u[p + 9], (size_t)dl);
            n += dl;
        }
        p += reclen;
    }
    *mlen = n;
    return b;
}

/* The member an alias entry points at: the non-alias entry with its TTR. */
static const struct dirent370 *alias_target(const struct dirent370 *e, int n, const struct dirent370 *a)
{
    int i;
    for (i = 0; i < n; i++)
        if (!(e[i].cbyte & 0x80) && e[i].tt == a->tt && e[i].r == a->r) return &e[i];
    return NULL;
}

static int do_list(const char *path)
{
    struct logrec *recs;
    int nrec, i, nent;
    long flen, plen, hdrlen, c1len, data_off;
    unsigned char *u;
    struct dirent370 *ents;
    struct geom g;

    recs = read_xmit(path, &nrec, &flen);
    if (!recs) return 1;
    if (flen % 80) fprintf(stderr, "xmit370: %s: warning: not a multiple of 80 bytes\n", path);

    for (i = 0; i < nrec; i++) {
        int k;
        if (!recs[i].control || recs[i].len < 6) continue;
        printf("  ");
        for (k = 0; k < 6; k++) putchar(mvs_e2a(recs[i].b[k]));
        putchar('\n');
        show_textunits(&recs[i]);
    }

    u = payload(recs, nrec, &plen);
    if (!u) { free(recs); return 1; }
    c1len = copyr1_len(recs, nrec);
    hdrlen = env_hdr_len(recs, nrec, c1len);
    printf("  environment header %ld bytes (COPYR1 %ld + COPYR2)\n", hdrlen, c1len);
    if (plen >= 16) {
        printf("  source DCB: DSORG=%s RECFM=%s LRECL=%d BLKSIZE=%d (unloaded %d)\n",
               mvs_be16(u + MVS_XC1DSORG) == MVS_DSORG_PO ? "PO" : "PS",
               recfm_str(u[MVS_XC1RECFM]), mvs_be16(u + MVS_XC1LRECL),
               mvs_be16(u + MVS_XC1BLKSZ), mvs_be16(u + MVS_XC1TBLKS));
    }

    g = read_geom(u);
    nent = read_directory(u, plen, hdrlen, &ents, &data_off);
    {
        int na = 0;
        for (i = 0; i < nent; i++) na += (ents[i].cbyte & 0x80) != 0;
        if (na) printf("  %d member(s), %d alias(es):\n", nent - na, na);
        else printf("  %d member(s):\n", nent);
    }
    for (i = 0; i < nent; i++) {
        long mlen;
        unsigned char *b;
        if (ents[i].cbyte & 0x80) {                    /* an alias (#954) */
            const struct dirent370 *t = alias_target(ents, nent, &ents[i]);
            printf("    %-8s TTR=%04X%02X alias of ", mvs_nm(ents[i].name), ents[i].tt, ents[i].r);
            printf("%s", t ? mvs_nm(t->name) : "?");
            if (verbose) printf(" C=%02X ud=%d", ents[i].cbyte, ents[i].udlen);
            putchar('\n');
            continue;
        }
        b = member_bytes(u, plen, data_off, &g, ents[i].tt, ents[i].r, &mlen);
        printf("    %-8s TTR=%04X%02X %7ld bytes", mvs_nm(ents[i].name),
               ents[i].tt, ents[i].r, mlen);
        if (verbose) printf(" C=%02X ud=%d", ents[i].cbyte, ents[i].udlen);
        if (ents[i].udlen >= 30) decode_stats(ents[i].ud, ents[i].udlen);
        putchar('\n');
        free(b);
    }
    free(ents); free(u);
    for (i = 0; i < nrec; i++) free(recs[i].b);
    free(recs);
    return 0;
}

static int do_extract(const char *path)
{
    struct logrec *recs;
    int nrec, i, nent, rc = 0;
    long flen, plen, hdrlen, data_off;
    unsigned char *u;
    struct dirent370 *ents;
    struct geom g;
    int recfm;
    long lrecl;

    recs = read_xmit(path, &nrec, &flen);
    if (!recs) return 1;
    u = payload(recs, nrec, &plen);
    if (!u) { free(recs); return 1; }

    hdrlen = env_hdr_len(recs, nrec, copyr1_len(recs, nrec));
    if (plen < 16) { fprintf(stderr, "xmit370: %s: not an IEBCOPY unload payload\n", path); rc = 1; goto out; }
    recfm = u[MVS_XC1RECFM];
    lrecl = mvs_be16(u + MVS_XC1LRECL);

    g = read_geom(u);
    nent = read_directory(u, plen, hdrlen, &ents, &data_off);
    for (i = 0; i < nent; i++) {
        long mlen;
        unsigned char *b;
        char out[4096];
        FILE *f;
        /* An alias is a second name for a member that is extracted anyway; a
         * copy under the alias would come back as a second member (#954). */
        if (ents[i].cbyte & 0x80) {
            const struct dirent370 *t = alias_target(ents, nent, &ents[i]);
            if (verbose) {                         /* mvs_nm() returns one static buffer: two calls, two printfs */
                printf("%s: alias of ", mvs_nm(ents[i].name));
                printf("%s, not extracted\n", t ? mvs_nm(t->name) : "?");
            }
            continue;
        }
        b = member_bytes(u, plen, data_off, &g, ents[i].tt, ents[i].r, &mlen);
        snprintf(out, sizeof out, "%s/%s", opt_outdir, mvs_nm(ents[i].name));
        f = fopen(out, "wb");
        if (!f) { fprintf(stderr, "xmit370: %s: cannot write\n", out); rc = 1; free(b); continue; }
        if ((recfm & 0x80) && lrecl > 0 && !opt_binary) {
            long o;
            for (o = 0; o + lrecl <= mlen; o += lrecl) {
                long k = lrecl, x;
                while (k > 0 && b[o + k - 1] == 0x40) k--;      /* strip pad blanks */
                for (x = 0; x < k; x++) fputc(mvs_e2a(b[o + x]), f);
                fputc('\n', f);
            }
        } else {
            /* RECFM=U, or --binary (an object library): raw bytes.  This is
             * for inspection and archiving -- it is NOT a form ld370 --pack can
             * re-ingest, which needs the directory's entry point and attributes. */
            if (mlen) fwrite(b, 1, (size_t)mlen, f);
        }
        fclose(f);
        if (verbose) printf("%s (%ld bytes)\n", out, mlen);
        free(b);
    }
    free(ents);
out:
    free(u);
    for (i = 0; i < nrec; i++) free(recs[i].b);
    free(recs);
    return rc;
}

/* ---- CLI ------------------------------------------------------------------*/

static void usage(FILE *f)
{
    fputs(
"usage: xmit370 create -o OUT.xmit --dsn NAME [options] DIR\n"
"       xmit370 list    [-v] FILE.xmit\n"
"       xmit370 extract [-C DIR] [-v] FILE.xmit\n"
"\n"
"create options:\n"
"  --dsn NAME          target dataset name (required)\n"
"  -o FILE             output file (required)\n"
"  --lrecl N           logical record length (default 80)\n"
"  --blocksize N       block size, multiple of --lrecl (default 3120)\n"
"  --recfm fb|f        record format (default fb)\n"
"  --stats/--no-stats  ISPF statistics in the directory (default on)\n"
"  --userid NAME       userid recorded in the statistics\n"
"  --stats-date D      fix all statistics to D (YYYY-MM-DD[THH:MM:SS])\n"
"  --member NAME=FILE  add FILE as member NAME (repeatable)\n"
"  --exclude GLOB      skip matching files (repeatable)\n"
"  --tabs N            expand tabs to N columns (default 8; 0 rejects tabs)\n"
"  --latin1            map bytes >= 0x80 through CP037 instead of refusing them\n"
"  --binary            members are raw records (object decks), not text;\n"
"                      ISPF statistics then default to off\n"
"  --alias ALIAS=NAME  add ALIAS as an alias of member NAME (repeatable)\n"
"  --esd-aliases       with --binary: every SD/LD name of a deck becomes an\n"
"                      alias of its member, for IEWL's automatic call\n"
"\n"
"extract options:\n"
"  -C DIR              directory to extract into (default: the current one)\n"
"  --binary            write members as raw records, without translation\n"
"\n"
"all commands:\n"
"  -v, --verbose       list members as they are packed or extracted\n"
"  -h, --help          this text\n"
"  -V, --version       toolchain version + commit\n"
"An option belongs to its command; given to another it is an error.\n", f);
}

static int parse_date(const char *s)
{
    int y, mo, d, h = 0, mi = 0, se = 0;
    int n = sscanf(s, "%d-%d-%d%*[T ]%d:%d:%d", &y, &mo, &d, &h, &mi, &se);
    struct tm t;
    time_t tv;
    if (n < 3) return 0;
    /* refused out of range rather than normalised: 2026-13-45 became 2027/045
     * and T25:00:00 was taken (#804).  ISPF's packed date holds 1900-2099. */
    {
        static const int mdays[12] = { 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
        int leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
        if (y < 1900 || y > 2099 || mo < 1 || mo > 12) return 0;
        if (d < 1 || d > mdays[mo - 1] || (mo == 2 && d == 29 && !leap)) return 0;
        if (h < 0 || h > 23 || mi < 0 || mi > 59 || se < 0 || se > 59) return 0;
    }
    memset(&t, 0, sizeof t);
    t.tm_year = y - 1900; t.tm_mon = mo - 1; t.tm_mday = d;
    t.tm_hour = h; t.tm_min = mi; t.tm_sec = se;
    t.tm_isdst = -1;
    tv = mktime(&t);
    if (tv == (time_t)-1) return 0;
    stats_tm = *localtime(&tv);          /* normalises tm_yday */
    have_stats_date = 1;
    return 1;
}

/* Which command an option belongs to, and whether it takes a value. */
static int option_applies(const char *cmd, const char *a)
{
    static const char *const create_only[] = { "-o", "--dsn", "--lrecl", "--blocksize", "--tabs",
        "--no-tabs", "--latin1", "--stats", "--no-stats", "--userid", "--stats-date", "--recfm",
        "--member", "--exclude", "--alias", "--esd-aliases", NULL };
    if (!strcmp(a, "-v") || !strcmp(a, "--verbose")) return 1;
    if (!strcmp(a, "-C")) return !strcmp(cmd, "extract");
    if (!strcmp(a, "--binary")) return strcmp(cmd, "list") != 0;
    for (int k = 0; create_only[k]; k++)
        if (!strcmp(a, create_only[k])) return !strcmp(cmd, "create");
    return 1;                                   /* unknown: reported as such */
}

static int takes_value(const char *a)
{
    static const char *const v[] = { "-o", "--dsn", "-C", "--lrecl", "--blocksize", "--tabs",
        "--userid", "--stats-date", "--recfm", "--member", "--exclude", "--alias", NULL };
    for (int k = 0; v[k]; k++) if (!strcmp(a, v[k])) return 1;
    return 0;
}

/* A whole non-negative number, or die naming the option. */
static long number_arg(const char *opt, const char *val)
{
    char *end;
    long n = strtol(val, &end, 10);
    if (!*val || *end || n < 0) die("%s takes a number, not '%s'", opt, val);
    return n;
}

int main(int argc, char **argv)
{
    const char *cmd, *arg = NULL;
    int i;

    if (argc < 2) { usage(stderr); return 2; }
    /* --help and --version anywhere, as every other tool takes them; they
     * worked only as the first argument (#804). */
    for (i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--help") || !strcmp(argv[i], "-h")) { usage(stdout); return 0; }
        if (!strcmp(argv[i], "--version") || !strcmp(argv[i], "-V")) { puts(VERSION_STR); return 0; }
    }
    cmd = argv[1];
    if (strcmp(cmd, "create") && strcmp(cmd, "list") && strcmp(cmd, "extract")) {
        fprintf(stderr, "xmit370: unknown command '%s'\n", cmd);
        usage(stderr);
        return 2;
    }

    excl = malloc((size_t)argc * sizeof *excl);
    maps = malloc((size_t)argc * sizeof *maps);
    amaps = malloc((size_t)argc * sizeof *amaps);
    if (!excl || !maps || !amaps) die("out of memory");

    for (i = 2; i < argc; i++) {
        const char *a = argv[i];
        /* One parser serves all three commands, and an option that does not
         * apply was accepted and ignored -- -C on create, --dsn on list (#804). */
        if (a[0] == '-' && !option_applies(cmd, a))
            die("%s does not apply to '%s' (xmit370 --help)", a, cmd);
        if (takes_value(a) && i + 1 >= argc) die("%s needs a value", a);
        if (!strcmp(a, "-o")) opt_out = argv[++i];
        else if (!strcmp(a, "--dsn")) opt_dsn = argv[++i];
        else if (!strcmp(a, "-C")) opt_outdir = argv[++i];
        else if (!strcmp(a, "--lrecl")) opt_lrecl = number_arg(a, argv[++i]);
        else if (!strcmp(a, "--blocksize")) { opt_blksize = number_arg(a, argv[++i]); blksize_given = 1; }
        else if (!strcmp(a, "--tabs")) opt_tabs = (int)number_arg(a, argv[++i]);   /* "abc" was 0 (#804) */
        else if (!strcmp(a, "--no-tabs")) opt_tabs = 0;
        else if (!strcmp(a, "--latin1")) opt_latin1 = 1;
        else if (!strcmp(a, "--stats")) { opt_stats = 1; stats_given = 1; }
        else if (!strcmp(a, "--no-stats")) { opt_stats = 0; stats_given = 1; }
        else if (!strcmp(a, "--binary")) opt_binary = 1;
        else if (!strcmp(a, "--esd-aliases")) opt_esd_aliases = 1;
        else if (!strcmp(a, "--alias")) {
            char *sp = argv[++i];
            char *eq = strchr(sp, '=');
            if (!eq || eq == sp || !eq[1]) die("--alias: expected ALIAS=MEMBER, got '%s'", sp);
            *eq = 0;
            for (char *c = eq + 1; *c; c++) *c = (char)toupper((unsigned char)*c);
            amaps[namaps].name = sp; amaps[namaps].path = eq + 1; namaps++;
        }
        else if (!strcmp(a, "--userid")) {
            const char *u = argv[++i];
            /* cut to 8 without a word (#804) */
            if (strlen(u) < 1 || strlen(u) > 8) die("--userid '%s' is %d characters, a userid is 1-8", u, (int)strlen(u));
            strcpy(opt_userid, u);
        } else if (!strcmp(a, "--stats-date")) {
            if (!parse_date(argv[++i]))
                die("--stats-date: '%s' is not a date YYYY-MM-DD[THH:MM:SS] between 1900 and 2099", argv[i]);
        } else if (!strcmp(a, "--recfm")) {
            const char *v = argv[++i];
            if (!strcasecmp(v, "fb")) opt_recfm = MVS_RECFM_FB;
            else if (!strcasecmp(v, "f")) opt_recfm = MVS_RECFM_F;
            else die("--recfm: only 'f' and 'fb' are supported");
        } else if (!strcmp(a, "--member")) {
            char *sp = argv[++i], *eq = strchr(sp, '=');
            if (!eq) die("--member: expected NAME=FILE, got '%s'", sp);
            *eq = 0;
            maps[nmaps].name = sp; maps[nmaps].path = eq + 1; nmaps++;
        } else if (!strcmp(a, "--exclude")) {
            excl[nexcl++] = argv[++i];
        } else if (!strcmp(a, "-v") || !strcmp(a, "--verbose")) verbose = 1;
        else if (a[0] == '-') { fprintf(stderr, "xmit370: unknown option '%s'\n", a); usage(stderr); return 2; }
        else if (!arg) arg = a;
        else die("unexpected argument '%s'", a);
    }

    if (!strcmp(cmd, "create"))  return do_create(arg);
    if (!strcmp(cmd, "list"))    { if (!arg) die("list: need a file"); return do_list(arg); }
    if (!arg) die("extract: need a file");
    return do_extract(arg);
}
