/* txtlib.c -- reader for a CMS TXTLIB.  See txtlib.h. */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "mvs370.h"
#include "txtlib.h"

#define REC 80
#define PER_REC 6                           /* 12-byte directory entries in a record */

static const unsigned char DMSLIB[6] = { 0xC4, 0xD4, 0xE2, 0xD3, 0xC9, 0xC2 };

int txtlib_is(const unsigned char *d, long n)
{
    return n >= 6 && !memcmp(d, DMSLIB, 6);
}

static int fail(char *err, size_t errsz, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(err, errsz, fmt, ap);
    va_end(ap);
    return -1;
}

static void *grow(void *p, int *cap, int need, size_t size)
{
    int nc;
    void *q;
    if (need <= *cap) return p;
    nc = *cap ? *cap * 2 : 64;
    while (nc < need) nc *= 2;
    q = realloc(p, (size_t)nc * size);
    if (!q) { fprintf(stderr, "txtlib: out of memory\n"); exit(1); }
    *cap = nc;
    return q;
}

static int is_card(const unsigned char *r, unsigned c1, unsigned c2, unsigned c3)
{
    return r[0] == 0x02 && r[1] == c1 && r[2] == c2 && r[3] == c3;
}

void txtlib_close(struct txtlib *t)
{
    free(t->mem);
    free(t->ent);
    memset(t, 0, sizeof *t);
}

const unsigned char *txtlib_cards(const struct txtlib *t, int m, long *len)
{
    *len = (t->mem[m].last - t->mem[m].first + 1) * REC;
    return t->rec + t->mem[m].first * REC;
}

/* a directory entry that names a new record starts a member */
static int start_member(struct txtlib *t, const unsigned char *e, long r, long idx, long dir0, long prev,
                        int *memcap, char *err, size_t errsz)
{
    struct txtlib_member *m;
    if (idx < 2 || idx > dir0)
        return fail(err, errsz, "directory entry '%s' (record %ld) names record %ld, outside the members 2..%ld",
                    mvs_nm(e), r + 1, idx, dir0);
    if (idx < prev)
        return fail(err, errsz, "directory entry '%s' (record %ld) names record %ld, before the member at %ld: "
                    "the directory is not in member order", mvs_nm(e), r + 1, idx, prev);
    t->mem = grow(t->mem, memcap, t->nmem + 1, sizeof *t->mem);
    m = &t->mem[t->nmem++];
    strcpy(m->name, mvs_nm(e));
    m->first = idx - 1;
    m->last = -1;
    return 0;
}

/* the directory: entries, grouped into members by the record each names */
static int read_directory(struct txtlib *t, long dir0, char *err, size_t errsz,
                          int *memcap, int *entcap)
{
    long prev = 0;
    long cur = -1;
    for (long r = dir0; r < t->nrec; r++) {
        for (int k = 0; k < PER_REC; k++) {
            const unsigned char *e = t->rec + r * REC + k * 12;
            long idx;
            struct txtlib_entry *en;
            if (!memcmp(e, "\0\0\0\0\0\0\0\0\0\0\0", 11) && !e[11]) break;      /* unused */
            if (e[10] != 0x00 || e[11] != 0x80)
                return fail(err, errsz, "directory entry '%s' (record %ld) has flag X'%02X%02X', not X'0080'",
                            mvs_nm(e), r + 1, e[10], e[11]);
            idx = mvs_be16(e + 8);
            if (idx != cur) {
                if (start_member(t, e, r, idx, dir0, prev, memcap, err, errsz)) return -1;
                prev = idx;
                cur = idx;
            }
            t->ent = grow(t->ent, entcap, t->nent + 1, sizeof *t->ent);
            en = &t->ent[t->nent++];
            strcpy(en->name, mvs_nm(e));
            en->member = t->nmem - 1;
        }
    }
    return 0;
}

/* each member: cards up to END, then an LDT card and a record X'61FFFF61',
 * and the next member (or the directory) at once */
static int check_members(struct txtlib *t, long dir0, char *err, size_t errsz)
{
    int i;
    if (!t->nmem) return fail(err, errsz, "the directory names no member");
    if (t->mem[0].first != 1)
        return fail(err, errsz, "record 2 is not the first member: the directory's first member is at record %ld",
                    t->mem[0].first + 1);
    for (i = 0; i < t->nmem; i++) {
        struct txtlib_member *m = &t->mem[i];
        long r = m->first, next = i + 1 < t->nmem ? t->mem[i + 1].first : dir0;
        while (r < dir0 && !is_card(t->rec + r * REC, 0xC5, 0xD5, 0xC4)) {     /* END */
            if (t->rec[r * REC] != 0x02)
                return fail(err, errsz, "member %s: record %ld is not a card", m->name, r + 1);
            r++;
        }
        if (r >= dir0) return fail(err, errsz, "member %s: no END card before the directory", m->name);
        m->last = r;
        if (r + 2 >= t->nrec || !is_card(t->rec + (r + 1) * REC, 0xD3, 0xC4, 0xE3)        /* LDT */
            || memcmp(t->rec + (r + 2) * REC, "\x61\xff\xff\x61", 4))
            return fail(err, errsz, "member %s: the END card (record %ld) is not followed by an LDT card "
                        "and a record X'61FFFF61'", m->name, r + 1);
        if (r + 3 != next)
            return fail(err, errsz, "member %s: %s at record %ld, not at the record after its trailer (%ld)",
                        m->name, i + 1 < t->nmem ? "the next member starts" : "the directory starts",
                        next + 1, r + 4);
    }
    return 0;
}

int txtlib_open(struct txtlib *t, const unsigned char *d, long n, char *err, size_t errsz)
{
    long first, dirrecs, dir0;
    unsigned long hdr_bytes, hdr_recs;
    int memcap = 0, entcap = 0;

    memset(t, 0, sizeof *t);
    if (!txtlib_is(d, n)) return fail(err, errsz, "no DMSLIB header record");
    if (n % REC || n < 2 * REC)
        return fail(err, errsz, "%ld bytes is not a whole number of 80-byte records", n);
    t->rec = d;
    t->nrec = n / REC;

    first = mvs_be16(d + 6);
    if (first < 2 || first > t->nrec)
        return fail(err, errsz, "the header puts the directory at record %ld, outside 2..%ld", first, t->nrec);
    dir0 = first - 1;
    dirrecs = t->nrec - dir0;
    hdr_bytes = mvs_be32(d + 8);
    hdr_recs = mvs_be32(d + 12);
    if (hdr_recs != (unsigned long)dirrecs)
        return fail(err, errsz, "the header counts %lu directory records, the file has %ld from record %ld (truncated?)",
                    hdr_recs, dirrecs, first);

    if (read_directory(t, dir0, err, errsz, &memcap, &entcap) || check_members(t, dir0, err, errsz)) {
        txtlib_close(t);
        return -1;
    }
    if (hdr_bytes != 12UL * (unsigned long)t->nent) {
        fail(err, errsz, "the header counts %lu directory bytes, the directory holds %d entries (%lu bytes)",
             hdr_bytes, t->nent, 12UL * (unsigned long)t->nent);
        txtlib_close(t);
        return -1;
    }
    return 0;
}

/* ---- writer ---------------------------------------------------------- */

#define MAX_REC 0xFFFEL                     /* the header holds the directory's first record, 1-based, in a halfword:
                                             * at most 0xFFFF, so at most 0xFFFE records precede it */
#define MAX_MEMBERS 1000                    /* the limits HELP TXTLIB gives; ar370 does not write beyond them */
#define MAX_NAMES 255

/* the names TXTLIB GEN enters in the directory: the SD and LD items of the ESD
 * cards, in card order; ER, WX, CM, PC and XD items stay out */
static int esd_names(const unsigned char *card, int (*put)(void *, const unsigned char *), void *arg,
                     char *err, size_t errsz)
{
    unsigned cnt = ((unsigned)card[10] << 8) | card[11];
    unsigned k;
    if (cnt % 16 || cnt > 48)
        return fail(err, errsz, "an ESD card has a data length of %u, not 16, 32 or 48", cnt);
    for (k = 0; k < cnt / 16; k++) {
        const unsigned char *e = card + 16 + k * 16;
        unsigned t = e[8] & 0x0f;
        if (t != 0 && t != 1) continue;
        if (!memcmp(e, "\x40\x40\x40\x40\x40\x40\x40\x40", 8))
            return fail(err, errsz, "an SD or LD item has a blank name");
        if (put && put(arg, e)) return -1;
    }
    return 0;
}

int txtlib_check_deck(const unsigned char *d, long n, char *err, size_t errsz)
{
    long i, ncard = n / REC, names = 0;
    if (n <= 0 || n % REC) return fail(err, errsz, "%ld bytes is not a whole number of 80-byte cards", n);
    for (i = 0; i < ncard; i++) {
        const unsigned char *c = d + i * REC;
        if (c[0] != 0x02) return fail(err, errsz, "card %ld does not begin X'02'", i + 1);
        if (is_card(c, 0xC5, 0xE2, 0xC4)) {                                     /* ESD */
            unsigned cnt = ((unsigned)c[10] << 8) | c[11], k;
            if (esd_names(c, NULL, NULL, err, errsz)) return -1;
            for (k = 0; k < cnt / 16; k++) if ((c[16 + k * 16 + 8] & 0x0f) <= 1) names++;
        } else if (is_card(c, 0xC5, 0xD5, 0xC4)) {                              /* END */
            if (i != ncard - 1)
                return fail(err, errsz, "card %ld is an END card, and cards follow it: a TEXT file of "
                            "several decks is not one member", i + 1);
        } else if (!is_card(c, 0xE3, 0xE7, 0xE3) && !is_card(c, 0xD9, 0xD3, 0xC4)) {   /* TXT, RLD */
            return fail(err, errsz, "card %ld is %02X%02X%02X%02X, not an ESD, TXT, RLD or END card "
                        "(other cards are not measured)", i + 1, c[0], c[1], c[2], c[3]);
        }
    }
    if (!is_card(d + (ncard - 1) * REC, 0xC5, 0xD5, 0xC4)) return fail(err, errsz, "no END card");
    if (!names) return fail(err, errsz, "no SD or LD name: TXTLIB GEN refuses such a deck");
    if (names > MAX_NAMES)
        return fail(err, errsz, "%ld SD and LD names; a TXTLIB member takes at most %d", names, MAX_NAMES);
    return 0;
}

struct dir_out {
    unsigned char *buf;                     /* the entries, 12 bytes each */
    long n, cap;
    long rec;                               /* the member's first record, 1-based */
};

static int add_entry(void *arg, const unsigned char *item)
{
    struct dir_out *o = arg;
    unsigned char *e;
    if (o->n == o->cap) {
        int cap = (int)o->cap;
        o->buf = grow(o->buf, &cap, (int)o->n + 1, 12);
        o->cap = cap;
    }
    e = o->buf + o->n * 12;
    memcpy(e, item, 8);
    e[8] = (unsigned char)(o->rec >> 8);
    e[9] = (unsigned char)o->rec;
    e[10] = 0x00;
    e[11] = 0x80;
    o->n++;
    return 0;
}

static void put_record(unsigned char *p, const void *src, size_t len)
{
    memset(p, 0x40, REC);
    memcpy(p, src, len);
}

unsigned char *txtlib_build(const struct txtlib_deck *deck, int n, long *len, char *err, size_t errsz)
{
    struct dir_out o;
    long nrec = 1, dirrecs, i, r, k;
    unsigned char *out, *p;
    int m;

    memset(&o, 0, sizeof o);
    if (n < 1) { fail(err, errsz, "no deck"); return NULL; }
    if (n > MAX_MEMBERS) {
        fail(err, errsz, "%d decks; a TXTLIB holds at most %d members", n, MAX_MEMBERS);
        return NULL;
    }
    for (m = 0; m < n; m++) nrec += deck[m].len / REC + 2;
    if (nrec > MAX_REC) {
        fail(err, errsz, "the header and the members take %ld records, and the header addresses the "
             "directory, which follows them, by a halfword (at most %ld)", nrec, MAX_REC);
        return NULL;
    }
    nrec = 1;
    for (m = 0; m < n; m++) {
        long c;
        o.rec = nrec + 1;
        for (c = 0; c < deck[m].len / REC; c++) {
            const unsigned char *cd = deck[m].cards + c * REC;
            if (is_card(cd, 0xC5, 0xE2, 0xC4)) esd_names(cd, add_entry, &o, err, errsz);
        }
        nrec += deck[m].len / REC + 2;
    }
    dirrecs = (o.n + PER_REC - 1) / PER_REC;
    out = malloc((size_t)(nrec + dirrecs) * REC);
    if (!out) { fprintf(stderr, "txtlib: out of memory\n"); exit(1); }

    memset(out, 0x40, REC);
    memcpy(out, DMSLIB, 6);
    out[6] = (unsigned char)((nrec + 1) >> 8);
    out[7] = (unsigned char)(nrec + 1);
    mvs_put32(out + 8, (unsigned long)(12 * o.n));
    mvs_put32(out + 12, (unsigned long)dirrecs);
    mvs_put32(out + 16, (unsigned long)(12 * dirrecs));

    p = out + REC;
    for (m = 0; m < n; m++) {
        memcpy(p, deck[m].cards, (size_t)deck[m].len);
        p += deck[m].len;
        put_record(p, "\x02\xD3\xC4\xE3", 4);
        p += REC;
        put_record(p, "\x61\xFF\xFF\x61\x02\xD3\xC4\xE3", 8);
        p += REC;
    }
    for (r = 0; r < dirrecs; r++) {
        memset(p, 0, REC);
        for (k = 0; k < PER_REC && (i = r * PER_REC + k) < o.n; k++) memcpy(p + k * 12, o.buf + i * 12, 12);
        if ((r + 1) * PER_REC < o.n) memcpy(p + PER_REC * 12, o.buf + (r + 1) * PER_REC * 12, 8);
        p += REC;
    }
    free(o.buf);
    *len = (nrec + dirrecs) * REC;
    return out;
}
