/* txtlib.h -- reader and writer for a CMS TXTLIB (F 80), the layout of
 * internals/cms-module-format.md "TXTLIB layout".
 *
 * The file is the library's records, 80 bytes each, one after the other: a
 * DMSLIB header record, the members (each its object cards ESD..END, an LDT
 * card and a record X'61FFFF61'), and the directory of 12-byte entries.  What
 * does not fit that layout is refused with a message, never read in part.
 *
 * The caller owns the bytes; they must outlive the struct.
 */
#ifndef TXTLIB_H
#define TXTLIB_H

#include <stddef.h>

struct txtlib_member {
    char name[9];               /* the member's first directory entry (its SD name) */
    long first, last;           /* 0-based records of its first card and its END card */
};

struct txtlib_entry {
    char name[9];               /* a name the loader looks up */
    int member;                 /* index into mem[] */
};

struct txtlib_deck {
    const unsigned char *cards;     /* a TEXT deck: 80-byte cards */
    long len;
};

struct txtlib {
    const unsigned char *rec;   /* the records, nrec * 80 bytes */
    long nrec;
    struct txtlib_member *mem; int nmem;
    struct txtlib_entry *ent; int nent;     /* in directory order */
};

/* Does this file begin with the DMSLIB header record? */
int txtlib_is(const unsigned char *d, long n);

/* Read the header and the directory and check every member against the layout.
 * Returns 0, or -1 with the reason in err. */
int txtlib_open(struct txtlib *t, const unsigned char *d, long n, char *err, size_t errsz);

void txtlib_close(struct txtlib *t);

/* member m's cards, ESD up to and including END: what a TEXT file of it holds */
const unsigned char *txtlib_cards(const struct txtlib *t, int m, long *len);

/* Is this one TEXT deck a member that TXTLIB GEN takes and the reader reads back:
 * ESD, TXT, RLD cards and one END card, last, and at least one SD or LD name?
 * Returns 0, or -1 with the reason in err. */
int txtlib_check_deck(const unsigned char *d, long n, char *err, size_t errsz);

/* The TXTLIB of the n decks, in this order, as TXTLIB GEN writes it.  Each deck
 * must pass txtlib_check_deck.  Returns a malloc'd buffer of *len bytes, or NULL
 * with the reason in err (no deck, or more records than the directory can address). */
unsigned char *txtlib_build(const struct txtlib_deck *deck, int n, long *len, char *err, size_t errsz);

#endif
