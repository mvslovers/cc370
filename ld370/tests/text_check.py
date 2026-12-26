#!/usr/bin/env python3
"""Check that the text records of a load-module member carry every section.

For each control/text record pair one line is printed, `@ORIGIN LENGTH
ID:LEN,...`, so that a test can pin the block layout.  The check fails when a
section (SD or PC) with a length is not covered completely, when a byte is
written twice, or when a text record has length 0.  The member is read with
lmdiff.parse -- not by ld370 (cc370#1052).

NAME=HH additionally requires every byte of section NAME to hold X'HH'.
--sparse accepts gaps, which is what ld370 --sparse-text leaves where no TXT
card ever was; a NAME=HH for such a section still checks the bytes present.

Usage: text_check.py [--sparse] MEMBER [NAME=HH ...]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lmdiff import e2a, parse, u24  # noqa: E402

SD, PC = 0x00, 0x04


def cesd(b):
    """Every CESD record: a module with more than 15 entries has several."""
    ent, p = [], 0
    while p + 8 <= len(b) and b[p] & 0xF0 == 0x20:
        cnt = (b[p + 6] << 8) | b[p + 7]
        for e in range(p + 8, p + 8 + cnt, 16):
            ent.append((e2a(b[e:e + 8]).rstrip(), b[e + 8], u24(b, e + 9), u24(b, e + 13)))
        p += 8 + cnt
    return ent


def main():
    args = sys.argv[1:]
    sparse = "--sparse" in args
    args = [a for a in args if a != "--sparse"]
    b = open(args[0], "rb").read()
    fill = {n: int(v, 16) for n, v in (a.split("=") for a in args[1:])}
    recs = parse(b)
    image, bad = {}, []
    for i, r in enumerate(recs):
        if r["kind"] != "CTRL":
            continue
        load, n = u24(b, r["off"] + 9), r["textlen"]
        print("@%06X %d %s" % (load, n, ",".join("%d:%d" % x for x in r["idlist"])))
        if n == 0:
            bad.append("text record of length 0 at %06X" % load)
        t = recs[i + 1]
        twice = sum(1 for k in range(n) if load + k in image)
        if twice:
            bad.append("%d byte(s) at %06X written twice" % (twice, load))
        for k in range(n):
            image[load + k] = b[t["off"] + k]
    for name, typ, org, length in cesd(b):
        if typ not in (SD, PC) or not length:
            continue
        miss = sum(1 for a in range(org, org + length) if a not in image)
        if miss and not sparse:
            bad.append("section %s at %06X: %d of %d byte(s) in no text record"
                       % (name or "(private)", org, miss, length))
        if name in fill:
            want = fill.pop(name)
            wrong = sum(1 for a in range(org, org + length) if a in image and image[a] != want)
            if wrong:
                bad.append("section %s: %d byte(s) are not X'%02X'" % (name, wrong, want))
    for name in fill:
        bad.append("no section %s" % name)
    for m in bad:
        print("BAD: " + m, file=sys.stderr)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
