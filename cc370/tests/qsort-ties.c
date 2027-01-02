/* A qsort() to preload into cc1 (see qsort-ties.sh).

   qsort() leaves the order of entries that compare equal to the C library.
   This one fixes that order from outside: a merge sort that keeps such
   entries as they came, or, with QSORT_TIES=reverse, turns them around.
   cc1 must generate the same code both ways.

   With QSORT_TIES_LOG set, the number of calls is appended to that file at
   exit, so that the test can tell that this function was really used.  */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int (*cmp_fn) (const void *, const void *);

static unsigned long calls;

static void __attribute__ ((destructor))
report (void)
{
  const char *name = getenv ("QSORT_TIES_LOG");
  FILE *f;

  if (!name || !calls || !(f = fopen (name, "a")))
    return;
  fprintf (f, "%lu\n", calls);
  fclose (f);
}

static void
msort_ptrs (char **p, char **tmp, size_t n, cmp_fn cmp)
{
  size_t half = n / 2, i = 0, j = half, k = 0;

  if (n < 2)
    return;
  msort_ptrs (p, tmp, half, cmp);
  msort_ptrs (p + half, tmp, n - half, cmp);
  while (i < half && j < n)
    tmp[k++] = cmp (p[j], p[i]) < 0 ? p[j++] : p[i++];
  while (i < half)
    tmp[k++] = p[i++];
  memcpy (p, tmp, k * sizeof (*p));
}

void
qsort (void *base, size_t n, size_t size, cmp_fn cmp)
{
  const char *mode = getenv ("QSORT_TIES");
  int reverse = mode && !strcmp (mode, "reverse");
  char *copy, **p;
  size_t i;

  calls++;
  if (n < 2 || !size)
    return;
  copy = malloc (n * size);
  p = malloc (2 * n * sizeof (*p));
  if (!copy || !p)
    abort ();
  memcpy (copy, base, n * size);
  for (i = 0; i < n; i++)
    p[i] = copy + (reverse ? n - 1 - i : i) * size;
  msort_ptrs (p, p + n, n, cmp);
  for (i = 0; i < n; i++)
    memcpy ((char *) base + i * size, p[i], size);
  free (p);
  free (copy);
}
