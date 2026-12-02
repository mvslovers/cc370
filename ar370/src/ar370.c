/* ar370 - object-deck archiver for the host-native MVS toolchain.
 *
 * Packages OS/360 object decks (as produced by as370) into a standard `ar`
 * archive (`!<arch>`, host-inspectable with `ar t`) and writes a symbol table
 * built from each member's ESD -- the static-library / NCALIB equivalent that
 * ld370's automatic library call resolves unresolved ERs against.
 *
 * The symbol table uses the GNU `ar` "/" member layout: a 4-byte count, that
 * many 4-byte big-endian member-header offsets, then the symbol names as a
 * NUL-terminated string table. Names are variable length -- ready for the
 * planned move from 8-char OS/360 externals to long symbols (no format change).
 * The names come from our own ESD scan (SD/CM/LD + named PC); host `ranlib`
 * cannot index OS/360 decks.
 *
 * A member name that does not fit the header's 16 bytes with its "/" goes into
 * the GNU long-name member, and the header names it "/<offset>" -- the layout
 * ld370 already reads (#805).  It used to be cut to 16 bytes silently.
 *
 * A CMS TXTLIB (the DMSLIB file of VM/370, 80-byte records) is read as well:
 * t lists its members and its directory, x writes each member out as the TEXT
 * deck it holds.  rc writes one when the library's name ends in .txtlib: the
 * decks become members in the order given, byte for byte what TXTLIB GEN of
 * the same decks writes on VM/370 CE (cc370#977).
 *
 * Usage: ar370 rc  ARCHIVE.a  OBJ1.o [OBJ2.o ...]   (re)create with symbol table
 *        ar370 rc  LIB.txtlib A.text [B.text ...]     (re)create a CMS TXTLIB
 *        ar370 t   ARCHIVE.a                          list members + symbols
 *        ar370 t   LIB.txtlib                         list members + directory entries
 *        ar370 x   LIB.txtlib [-o DIR] [MEMBER ...]   extract MEMBER.text decks
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "mvs370.h"
#include "txtlib.h"
#include "cc370-version.h"   /* CC370_VERSION, CC370_COMMIT (common/mkversion.sh) */

/* Objects and symbols grow as needed.  They were fixed at 2048 and 16384, and
 * the 2049th object and the 16385th symbol were dropped silently at rc 0
 * (#805). */
struct objf {
    const char *member;        /* base name of the input file */
    unsigned char *data;       /* the object deck */
    long size;
    long lnoff;                /* offset in the long-name member, -1 if short */
};
struct sym {
    char name[64];
    int obj;
};

static struct objf *O;
static int nO;
static int capO;
static struct sym *S;
static int nS;
static int capS;

/* ld370 keeps a member name in 64 bytes; a longer one could never be named by
 * --include, so it is refused rather than stored. */
#define MEMBER_NAME_MAX 63

static void *grow(void *p, int *cap, int need, size_t size)
{
    if (need <= *cap) return p;
    int nc = *cap ? *cap * 2 : 256;
    while (nc < need) nc *= 2;
    void *q = realloc(p, (size_t)nc * size);
    if (!q) { fprintf(stderr, "ar370: out of memory\n"); exit(1); }
    *cap = nc;
    return q;
}

static const char *basename_of(const char *p)
{
    const char *s = p;
    for (const char *q = p; *q; q++)
        if (*q == '/' || *q == '\\') s = q + 1;
    return s;
}

/* One ESD item's name, or 0 for a blank (unnamed private code) one. */
static int esd_name(const unsigned char *e, char *nm)
{
    int blank = 1;
    for (int j = 0; j < 8; j++) {
        nm[j] = mvs_e2a_pr(e[j]);
        if (e[j] != 0x40) blank = 0;
    }
    nm[8] = 0;
    for (int j = 7; j >= 0 && nm[j] == ' '; j--) nm[j] = 0;
    return !blank;
}

/* scan one object deck's ESD cards; record EVERY exported symbol (SD/LD/CM,
 * non-blank name) -- including duplicates across members.  A symbol defined by
 * more than one member (e.g. @@CRT0 by @@crt0/@@crt1/@@crtm, @@EXITA by @@crtm
 * and @@exita) gets one symtab entry per definer, so the linker (ld370) can
 * pick a NON-CONFLICTING definer at autocall time -- pulling @@exita.o for
 * @@EXITA instead of the @@crtm.o startup that also re-defines @@CRT0.  The GNU
 * ar symbol table permits duplicate names. */
static void scan_esd(int oi)
{
    const unsigned char *d = O[oi].data;
    long n = O[oi].size;
    for (long i = 0; i + 80 <= n; i += 80) {
        const unsigned char *c = d + i;
        if (!(c[0] == 0x02 && c[1] == 0xC5 && c[2] == 0xE2 && c[3] == 0xC4)) continue;  /* ESD */
        int cnt = (c[10] << 8) | c[11];
        for (int k = 0; k * 16 < cnt && 16 + (k + 1) * 16 <= 80; k++) {
            const unsigned char *e = c + 16 + k * 16;
            int t = e[8] & 0x0f;
            char nm[9];
            if (!(t == 0x00 || t == 0x01 || t == 0x04 || t == 0x05)) continue;  /* SD/LD/PC/CM */
            if (!esd_name(e, nm)) continue;                                      /* unnamed private code */
            S = grow(S, &capS, nS + 1, sizeof *S);
            strcpy(S[nS].name, nm);
            S[nS].obj = oi;
            nS++;
        }
    }
}

/* write a 60-byte `ar` member header with a verbatim 16-byte name field */
/* The `ar` size field is ten characters wide, so a header cannot express a
 * member of 10**10 bytes or more -- and h[] is exactly the 60-byte header
 * plus its NUL, with no slack for an eleventh digit.  Refusing is the only
 * honest answer: truncating would write a header that looks well-formed for
 * the wrong length, and every member after it is found by walking from that
 * length, so the whole archive past this point would be misread.
 *
 * Narrowing the range is also what silences GCC's -Wformat-truncation here
 * (#452), which on GCC 12 is an error under -Werror and on 16.1 needs
 * -Wformat-truncation=2 to show.  The diagnostic going away is a consequence
 * of the bound, not the reason for it. */
#define AR_SIZE_MAX 9999999999L

static void ar_hdr(FILE *f, const char *namefield, long size)
{
    char h[61];
    if (size < 0 || size > AR_SIZE_MAX) {
        fprintf(stderr, "ar370: member is %ld bytes; an ar header's size field "
                        "holds 10 digits and cannot express it\n", size);
        exit(1);
    }
    snprintf(h, sizeof h, "%-16.16s%-12d%-6d%-6d%-8.8s%-10ld`\n",
             namefield, 0, 0, 0, "100644", size);
    fwrite(h, 1, 60, f);
}

/* Is this an OS/360 object deck: 80-byte cards, each beginning X'02' and
 * carrying a card type, with an END card?  ar370 stored any file it was given,
 * an archive included (#805); ld370 would then fail on it far from the cause. */
static const char *not_a_deck(const unsigned char *d, long n)
{
    int end = 0;
    if (n >= 8 && !memcmp(d, "!<arch>\n", 8)) return "is an archive, not an object deck";
    if (n <= 0 || n % 80) return "is not an object deck (not a multiple of 80-byte cards)";
    for (long i = 0; i < n; i += 80) {
        if (d[i] != 0x02) return "is not an object deck (a card does not begin X'02')";
        if (d[i + 1] == 0xC5 && d[i + 2] == 0xD5 && d[i + 3] == 0xC4) end = 1;   /* END */
    }
    return end ? NULL : "is not an object deck (no END card)";
}

/* Read and check every input, scan its ESD, and place the names that need the
 * long-name member.  Returns the long-name member's length, or -1 on error. */
static long read_inputs(int argc, char **argv, int first)
{
    long lndata = 0;
    for (int i = first; i < argc; i++) {
        const char *why;
        O = grow(O, &capO, nO + 1, sizeof *O);
        O[nO].member = basename_of(argv[i]);
        O[nO].lnoff = -1;
        O[nO].data = mvs_read_file(argv[i], &O[nO].size);
        if (!O[nO].data) { perror(argv[i]); return -1; }
        if ((why = not_a_deck(O[nO].data, O[nO].size)) != NULL) {
            fprintf(stderr, "ar370: %s %s\n", argv[i], why);
            return -1;
        }
        size_t len = strlen(O[nO].member);
        if (len > MEMBER_NAME_MAX) {
            fprintf(stderr, "ar370: %s: member name longer than %d characters\n", argv[i], MEMBER_NAME_MAX);
            return -1;
        }
        if (len > 15) {                           /* "name/" does not fit 16 bytes */
            O[nO].lnoff = lndata;
            lndata += (long)len + 2;              /* "name/" and a newline */
        }
        scan_esd(nO);
        nO++;
    }
    return lndata;
}

/* The "/" symbol table: count, member-header offsets, NUL-terminated names. */
static void write_symtab(FILE *f, long symdata, const long *objoff)
{
    unsigned char b[4];
    ar_hdr(f, "/", symdata);
    mvs_put32(b, (unsigned long)nS);
    fwrite(b, 1, 4, f);
    for (int s = 0; s < nS; s++) {
        mvs_put32(b, (unsigned long)objoff[S[s].obj]);
        fwrite(b, 1, 4, f);
    }
    for (int s = 0; s < nS; s++) fwrite(S[s].name, 1, strlen(S[s].name) + 1, f);
    if (symdata & 1) fputc('\n', f);
}

/* The members.  A long name's header is "/" and its offset in the long-name
 * member; the offset is below AR_SIZE_MAX because that member's size is, so
 * it takes at most ten digits (the bound also tells GCC so). */
static int verbose;                       /* the `v' modifier: one line per member written (#811) */
static void write_members(FILE *f)
{
    for (int i = 0; i < nO; i++) {
        if (verbose) printf("a - %s\n", O[i].member);   /* GNU ar's form */
        char nf[17];
        if (O[i].lnoff >= 0 && O[i].lnoff <= AR_SIZE_MAX) snprintf(nf, sizeof nf, "/%ld", O[i].lnoff);
        else snprintf(nf, sizeof nf, "%.15s/", O[i].member);
        ar_hdr(f, nf, O[i].size);
        fwrite(O[i].data, 1, (size_t)O[i].size, f);
        if (O[i].size & 1) fputc('\n', f);
    }
}

static int has_txtlib_suffix(const char *p)
{
    size_t n = strlen(p);
    return n > 7 && !strcasecmp(p + n - 7, ".txtlib");
}

/* The decks become the members of a CMS TXTLIB, in the order given.  Nothing
 * is written unless every deck is accepted and the library fits. */
static int create_txtlib(const char *lib, int argc, char **argv, int first)
{
    int n = argc - first;
    struct txtlib_deck *deck;
    unsigned char *out;
    long len;
    char err[256];
    FILE *f;

    if (n < 1) { fprintf(stderr, "ar370: %s: no TEXT deck given\n", lib); return 2; }
    deck = calloc((size_t)n, sizeof *deck);
    if (!deck) { fprintf(stderr, "ar370: out of memory\n"); return 1; }
    for (int i = 0; i < n; i++) {
        unsigned char *d = mvs_read_file(argv[first + i], &deck[i].len);
        if (!d) { perror(argv[first + i]); return 1; }
        deck[i].cards = d;
        if (txtlib_check_deck(d, deck[i].len, err, sizeof err)) {
            fprintf(stderr, "ar370: %s: %s\n", argv[first + i], err);
            return 1;
        }
    }
    out = txtlib_build(deck, n, &len, err, sizeof err);
    if (!out) { fprintf(stderr, "ar370: %s: %s\n", lib, err); return 1; }
    if (verbose)
        for (int i = 0; i < n; i++) printf("a - %s\n", basename_of(argv[first + i]));
    f = fopen(lib, "wb");
    if (!f) { perror(lib); return 1; }
    if (fwrite(out, 1, (size_t)len, f) != (size_t)len) { perror(lib); fclose(f); return 1; }
    if (fclose(f)) { perror(lib); return 1; }
    return 0;
}

static int create(const char *arch, int argc, char **argv, int first)
{
    if (has_txtlib_suffix(arch)) return create_txtlib(arch, argc, argv, first);

    long stringtab = 0;
    long lndata = read_inputs(argc, argv, first);
    if (lndata < 0) return 1;

    /* symbol-table member ("/"): count(4) + offsets(4*nS) + NUL-term names */
    for (int s = 0; s < nS; s++) stringtab += (long)strlen(S[s].name) + 1;
    long symdata = 4 + 4 * (long)nS + stringtab;
    long symmember = 60 + symdata + (symdata & 1);        /* header + even-padded data */
    long lnmember = lndata ? 60 + lndata + (lndata & 1) : 0;

    /* member-header offsets (symbol table points at these) */
    long *objoff = malloc((size_t)(nO ? nO : 1) * sizeof *objoff);
    if (!objoff) { fprintf(stderr, "ar370: out of memory\n"); return 1; }
    long off = 8 + symmember + lnmember;                  /* after magic, symtab and long names */
    for (int i = 0; i < nO; i++) { objoff[i] = off; off += 60 + O[i].size + (O[i].size & 1); }

    FILE *f = fopen(arch, "wb");
    if (!f) { perror(arch); free(objoff); return 1; }
    fwrite("!<arch>\n", 1, 8, f);
    write_symtab(f, symdata, objoff);
    free(objoff);
    if (lndata) {
        ar_hdr(f, "//", lndata);
        for (int i = 0; i < nO; i++)
            if (O[i].lnoff >= 0) fprintf(f, "%s/\n", O[i].member);
        if (lndata & 1) fputc('\n', f);
    }
    write_members(f);
    if (fclose(f)) { perror(arch); return 1; }
    return 0;
}

/* A member's name as the header gives it: "name/" short, "/NNN" an offset into
 * the long-name member.  Without the trailing "/" either way (#805: `t'
 * printed "name/"). */
static void member_name(const unsigned char *h, const unsigned char *ln, long lnlen, char *out, size_t outsz)
{
    size_t len = 0;
    if (h[0] == '/' && h[1] >= '0' && h[1] <= '9' && ln) {
        long o = atol((const char *)h + 1);
        while (o < lnlen && ln[o] != '/' && ln[o] != '\n' && len + 1 < outsz) out[len++] = (char)ln[o++];
    } else {
        while (len < 16 && h[len] != '/' && h[len] != ' ' && len + 1 < outsz) { out[len] = (char)h[len]; len++; }
    }
    out[len] = 0;
}

/* every symbol with the member that defines it -- the symbol table holds the
 * member's header offset, which is what ties them */
static void list_symbols(const unsigned char *a, long n, const unsigned char *symtab,
                         const unsigned char *ln, long lnlen)
{
    unsigned long cnt = ((unsigned long)symtab[0] << 24) | ((unsigned long)symtab[1] << 16)
                      | ((unsigned long)symtab[2] << 8) | symtab[3];
    const char *names = (const char *)(symtab + 4 + 4 * cnt);
    printf("symbol table: %lu symbol(s)\n", cnt);
    for (unsigned long s = 0; s < cnt; s++) {
        const unsigned char *o4 = symtab + 4 + 4 * s;
        long mo = ((long)o4[0] << 24) | ((long)o4[1] << 16) | ((long)o4[2] << 8) | o4[3];
        char name[MEMBER_NAME_MAX + 1] = "?";
        if (mo >= 8 && mo + 60 <= n) member_name(a + mo, ln, lnlen, name, sizeof name);
        printf("  %-8s  %s\n", names, name);
        names += strlen(names) + 1;
    }
}

/* The file as a TXTLIB, or NULL with the reason on stderr. */
static int open_txtlib(struct txtlib *t, const char *path, const unsigned char *a, long n)
{
    char why[256];
    if (txtlib_open(t, a, n, why, sizeof why)) {
        fprintf(stderr, "ar370: %s: a CMS TXTLIB this reader does not take: %s\n", path, why);
        return -1;
    }
    return 0;
}

static int list_txtlib(const char *path, const unsigned char *a, long n)
{
    struct txtlib t;
    int i;
    if (open_txtlib(&t, path, a, n)) return 1;
    printf("members:\n");
    for (i = 0; i < t.nmem; i++) {
        long len;
        txtlib_cards(&t, i, &len);
        printf("  %-16s %ld bytes\n", t.mem[i].name, len);
    }
    printf("directory: %d entry(ies)\n", t.nent);
    for (i = 0; i < t.nent; i++) printf("  %-8s  %s\n", t.ent[i].name, t.mem[t.ent[i].member].name);
    txtlib_close(&t);
    return 0;
}

/* A member name becomes a file name: anything that could leave the directory,
 * or hide there, is refused. */
static int safe_file_name(const char *nm)
{
    return *nm && *nm != '.' && !strpbrk(nm, "/\\:");
}

static int find_member(const struct txtlib *t, const char *name)
{
    int i;
    for (i = 0; i < t->nmem; i++)
        if (!strcmp(name, t->mem[i].name)) return i;
    return -1;
}

/* mark the selected members; a name that is not in the library is an error */
static int select_members(const struct txtlib *t, const char *path, int nsel, char **sel, unsigned char *want)
{
    int j, rc = 0;
    for (j = 0; j < nsel; j++) {
        int i = find_member(t, sel[j]);
        if (i < 0) { fprintf(stderr, "ar370: %s: no member %s\n", path, sel[j]); rc = 1; }
        else want[i] = 1;
    }
    return rc;
}

/* every member becomes a file of its own name: refuse names that collide or cannot be file names */
static int check_member_names(const struct txtlib *t, const char *path)
{
    int i, j;
    for (i = 0; i < t->nmem; i++) {
        for (j = 0; j < i; j++)
            if (!strcmp(t->mem[i].name, t->mem[j].name)) {
                fprintf(stderr, "ar370: %s: two members are named %s, and would be written to one file\n",
                        path, t->mem[i].name);
                return 1;
            }
        if (!safe_file_name(t->mem[i].name)) {
            fprintf(stderr, "ar370: %s: member name '%s' is not usable as a file name\n", path, t->mem[i].name);
            return 1;
        }
    }
    return 0;
}

static int write_member(const struct txtlib *t, int i, const char *dir)
{
    char fn[1024];
    long len;
    const unsigned char *c = txtlib_cards(t, i, &len);
    int w = snprintf(fn, sizeof fn, "%s%s%s.text", dir, *dir ? "/" : "", t->mem[i].name);
    FILE *f;
    if (w < 0 || (size_t)w >= sizeof fn) {
        fprintf(stderr, "ar370: output path for member %s is too long\n", t->mem[i].name);
        return 1;
    }
    f = fopen(fn, "wb");
    if (!f) { perror(fn); return 1; }
    if (fwrite(c, 1, (size_t)len, f) != (size_t)len || fclose(f)) { perror(fn); return 1; }
    if (verbose) printf("x - %s\n", t->mem[i].name);
    return 0;
}

static int extract_txtlib(const char *path, const char *dir, int nsel, char **sel)
{
    unsigned char *a;
    long n;
    struct txtlib t;
    int i, rc;
    unsigned char *want;

    a = mvs_read_file(path, &n);
    if (!a) { perror(path); return 1; }
    if (!txtlib_is(a, n)) {
        fprintf(stderr, "ar370: %s: x takes a CMS TXTLIB, and this has no DMSLIB header record\n", path);
        free(a);
        return 1;
    }
    if (open_txtlib(&t, path, a, n)) { free(a); return 1; }
    want = calloc((size_t)t.nmem + 1, 1);
    if (!want) { fprintf(stderr, "ar370: out of memory\n"); exit(1); }
    rc = select_members(&t, path, nsel, sel, want);
    if (!rc) rc = check_member_names(&t, path);
    for (i = 0; i < t.nmem && !rc; i++)
        if (!nsel || want[i]) rc = write_member(&t, i, dir);
    free(want);
    txtlib_close(&t);
    free(a);
    return rc;
}

/* list the members, then the symbol table */
static int list(const char *arch)
{
    long n;
    unsigned char *a = mvs_read_file(arch, &n);
    const unsigned char *symtab = NULL;
    const unsigned char *ln = NULL;
    long lnlen = 0;
    if (!a) { perror(arch); return 1; }
    if (txtlib_is(a, n)) { int r = list_txtlib(arch, a, n); free(a); return r; }
    if (n < 8 || memcmp(a, "!<arch>\n", 8)) { fprintf(stderr, "ar370: %s: not an archive, and no DMSLIB header record: not a CMS TXTLIB\n", arch); free(a); return 1; }
    for (long q = 8; q + 60 <= n; ) {             /* find the symbol table and the long names first */
        long size = atol((const char *)a + q + 48);
        if (a[q] == '/' && a[q + 1] == ' ') symtab = a + q + 60;
        else if (a[q] == '/' && a[q + 1] == '/') { ln = a + q + 60; lnlen = size; }
        q += 60 + size + (size & 1);
    }
    printf("members:\n");
    for (long p = 8; p + 60 <= n; ) {
        long size = atol((const char *)a + p + 48);
        if (a[p] != '/' || (a[p + 1] >= '0' && a[p + 1] <= '9')) {
            char name[MEMBER_NAME_MAX + 1];
            member_name(a + p, ln, lnlen, name, sizeof name);
            printf("  %-16s %ld bytes\n", name, size);
        }
        p += 60 + size + (size & 1);
    }
    if (symtab) list_symbols(a, n, symtab, ln, lnlen);
    free(a);
    return 0;
}

static void usage(FILE *f)
{
    fprintf(f, "usage: ar370 rc ARCHIVE.a OBJ...   (re)create ARCHIVE.a from the object decks,\n"
               "                                    with a symbol table; an existing archive\n"
               "                                    is replaced, not added to (rcv: name each\n"
               "                                    member as it is written)\n"
               "       ar370 rc LIB.txtlib DECK...  a library name ending in .txtlib: write a CMS\n"
               "                                    TXTLIB, one member per TEXT deck in the order\n"
               "                                    given, as TXTLIB GEN writes it\n"
               "       ar370 t  ARCHIVE.a           list the members and which defines each symbol\n"
               "       ar370 t  LIB.txtlib          a CMS TXTLIB: list its members and directory\n"
               "       ar370 x  LIB.txtlib [-o DIR] [MEMBER...]\n"
               "                                    write each member (or the ones named) as\n"
               "                                    DIR/MEMBER.text, the TEXT deck it holds\n"
               "                                    (xv: name each one as it is written)\n"
               "       ar370 --version | -V         toolchain version + commit\n"
               "       ar370 --help | -h            this text\n"
               "The operation is r, c, rc or cr (create), t (list) or x (extract), optionally\n"
               "after a '-'; a create or extract takes a trailing v for verbose.\n");
}

int main(int argc, char **argv)
{
    const char *op;
    if (argc >= 2 && (!strcmp(argv[1], "--version") || !strcmp(argv[1], "-V"))) {
        printf("ar370 %s (%s)\n", CC370_VERSION, CC370_COMMIT);
        return 0;
    }
    if (argc >= 2 && (!strcmp(argv[1], "--help") || !strcmp(argv[1], "-h"))) { usage(stdout); return 0; }
    if (argc < 3) { usage(stderr); return 2; }
    /* The operation is matched whole.  It was matched letter by letter, so
     * `ar370 --version x' -- which contains an r -- created an empty archive
     * named x at rc 0 (#805). */
    op = argv[1];
    if (*op == '-') op++;
    if (!strcmp(op, "t")) return list(argv[2]);
    if (!strcmp(op, "x") || !strcmp(op, "xv")) {
        const char *dir = "";
        int first = 3;
        verbose = op[1] == 'v';
        if (argc >= 5 && !strcmp(argv[3], "-o")) { dir = argv[4]; first = 5; }
        return extract_txtlib(argv[2], dir, argc - first, argv + first);
    }
    {
        char base[4] = "";
        size_t n = strlen(op);
        if (n >= 2 && n <= 3 && op[n - 1] == 'v') { memcpy(base, op, n - 1); base[n - 1] = 0; verbose = 1; }
        else if (n <= 2) memcpy(base, op, n + 1);
        if (!strcmp(base, "r") || !strcmp(base, "c") || !strcmp(base, "rc") || !strcmp(base, "cr"))
            return create(argv[2], argc, argv, 3);
    }
    fprintf(stderr, "ar370: unknown operation '%s' (r, c, rc, cr, t or x)\n", argv[1]);
    return 2;
}
