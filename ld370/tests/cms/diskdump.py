#!/usr/bin/env python3
"""diskdump.py -- decode and encode CMS DISK DUMP card decks (test tooling).

A DISK DUMP deck is a stream of 80-byte EBCDIC cards (see
internals/cms-module-format.md, "DISK DUMP card format").  This module turns
one into the file's records and back again, byte for byte:

    decode(deck)   -> Dump            (fileid, FST bytes, blocks, records)
    Dump.records() -> [bytes]         (F: FSTIC items of FSTIL bytes;
                                       V: FSTIC records, 2-byte length prefix)
    encode(dump)   -> bytes           (the deck again, identical)
    build(...)     -> Dump            (a DISK-LOAD-capable deck from records)

Commands:
    diskdump.py decode DECK [-o RECS]      summary + records (.recs text)
    diskdump.py encode RECS -o DECK        records -> deck for DISK LOAD
    diskdump.py encode --bin OUT [--fileid FN FT FM] [--recfm F] -o DECK
                                           a V-record stream (ld370 --cms-module
                                           output: 2-byte big-endian length +
                                           record, nothing else) -> deck
    diskdump.py recs --bin OUT [--fileid FN FT FM] [--recfm F]
                                           the same stream as .recs text.  --recfm F: the
                                           one record of a headerless transient module
    diskdump.py raw DECK -o FILE           the file's records, one after the other,
                                           as the bytes CMS holds (F records only)
    diskdump.py unraw FILE --fileid FN FT FM -o DECK
                                           the inverse of raw: a file of 80-byte
                                           records (a TXTLIB ar370 wrote) -> deck
                                           for DISK LOAD
    diskdump.py roundtrip DECK...          decode+encode, must be identical
    diskdump.py selftest                   round trips over built-in cases and
                                           every oracle/*.dump next to this file

Spool separator cards that a real punch writes around the file (banner cards
before, a blank card after) are not part of the format; decode() keeps them in
Dump.pre / Dump.post so a punch capture round-trips, encode() emits them only
if asked (keep_spool=True) because DISK LOAD rejects them (error 78E).
"""
import argparse
import glob
import os
import struct
import sys

CARD, DATA, BLK = 80, 50, 800
MAGIC = b'\x02\xc3\xd4\xe2'          # X'02' 'CMS' in EBCDIC, cols 1-4
BLANK = 0x40


def e(s):
    return s.encode('cp037')


def d(b):
    return b.decode('cp037')


class DumpError(Exception):
    pass


class Dump:
    """One dumped file.  cards = [(block number or None, 50 data bytes)]."""

    def __init__(self):
        self.fn = self.ft = self.fm = ''
        self.name_pad = b''            # byte 19 of the FNAME field
        self.fst = b'\0' * 20          # FST bytes 20..39 from the end card
        self.end_pad = e(' ') * 30     # end-card data bytes 20..49
        self.end_blk = None            # block number field of the end card
        self.cards = []
        self.pre = []
        self.post = []

    # FST bytes 20..39 (FSTB macro: FSTWP FSTRP FSTM FSTIC FSTFCL FSTFV
    # FSTFB FSTIL FSTDBC FSTYR)
    @property
    def wp(self): return struct.unpack('>H', self.fst[0:2])[0]
    @property
    def rp(self): return struct.unpack('>H', self.fst[2:4])[0]
    @property
    def fstm(self): return self.fst[4:6]
    @property
    def ic(self): return struct.unpack('>H', self.fst[6:8])[0]
    @property
    def fcl(self): return struct.unpack('>H', self.fst[8:10])[0]
    @property
    def recfm(self): return d(self.fst[10:11])
    @property
    def il(self): return struct.unpack('>I', self.fst[12:16])[0]
    @property
    def dbc(self): return struct.unpack('>H', self.fst[16:18])[0]
    @property
    def year(self): return d(self.fst[18:20])

    def stream(self):
        """The file's data laid out by block number (a skipped null block
        reads back as zeros); old-format cards without a number follow on."""
        out = bytearray()
        pos = 0
        last = None
        for blk, data in self.cards:
            if blk is not None and blk != last:
                pos = (blk - 1) * BLK
                last = blk
            if pos > len(out):
                out.extend(b'\0' * (pos - len(out)))
            out[pos:pos + DATA] = data
            pos += DATA
        return bytes(out)

    def records(self):
        img = self.stream()
        if self.recfm == 'F':
            total = self.ic * self.il
            if len(img) < total:
                raise DumpError('F file: %d bytes of data, FSTIC*FSTIL=%d'
                                % (len(img), total))
            return [img[i * self.il:(i + 1) * self.il] for i in range(self.ic)]
        if self.recfm != 'V':
            raise DumpError('FSTFV is %r, not F or V' % self.recfm)
        recs, pos = [], 0
        for _ in range(self.ic):
            if pos + 2 > len(img):
                raise DumpError('V file: ran out of data at record %d' % len(recs))
            n = struct.unpack('>H', img[pos:pos + 2])[0]
            if pos + 2 + n > len(img):
                raise DumpError('V file: record %d runs past the data' % len(recs))
            recs.append(img[pos + 2:pos + 2 + n])
            pos += 2 + n
        return recs

    def pad(self):
        """Data bytes after the last record (rest of the last block)."""
        used = sum(len(r) for r in self.records())
        if self.recfm == 'V':
            used += 2 * self.ic
        return self.stream()[used:]


def decode(deck):
    if len(deck) % CARD:
        raise DumpError('deck is %d bytes, not a multiple of 80' % len(deck))
    dp = Dump()
    cards = [deck[i:i + CARD] for i in range(0, len(deck), CARD)]
    state = 0                                   # 0 pre, 1 data, 2 post
    seq = 0
    for c in cards:
        is_cms = c[:4] == MAGIC and c[4] in (BLANK, 0xD5)
        if state == 0 and not is_cms:
            dp.pre.append(c)
            continue
        if state == 2 or (state == 1 and not is_cms):
            state = 2
            dp.post.append(c)
            continue
        state = 1
        seq += 1
        if d(c[76:80]) != _seq(seq):
            raise DumpError('card %d: sequence number %r' % (seq, d(c[76:80])))
        blk = None if c[55:57] == b'\x40\x40' else struct.unpack('>H', c[55:57])[0]
        name = c[57:76]
        if dp.cards or c[4] == 0xD5:
            if (d(name[:8]).rstrip(), d(name[8:16]).rstrip(), d(name[16:18])) != \
                    (dp.fn, dp.ft, dp.fm):
                raise DumpError('card %d: FNAME changes inside the file' % seq)
        else:
            dp.fn, dp.ft, dp.fm = d(name[:8]).rstrip(), d(name[8:16]).rstrip(), d(name[16:18])
            dp.name_pad = name[18:19]
        if c[4] == 0xD5:
            dp.fst = c[5:25]
            dp.end_pad = c[25:55]
            dp.end_blk = blk
            state = 2
            dp.ended = True
        else:
            dp.cards.append((blk, c[5:55]))
    if not getattr(dp, 'ended', False):
        raise DumpError('no end card (col 5 = N)')
    return dp


def _seq(n):
    # DMSDSK keeps the counter in a PL2 (3 digits): after 0999 it prints 0000, 0001, ...
    return '%04d' % (n % 1000)


def _card(kind, blk, data, name, seq):
    c = bytearray(MAGIC + kind)
    c += data
    c += b'\x40\x40' if blk is None else struct.pack('>H', blk)
    c += name
    c += e(_seq(seq))
    assert len(c) == CARD
    return bytes(c)


def encode(dp, keep_spool=False):
    name = e(dp.fn.ljust(8) + dp.ft.ljust(8) + dp.fm.ljust(2)) + (dp.name_pad or e(' '))
    out = list(dp.pre) if keep_spool else []
    seq = 0
    for blk, data in dp.cards:
        seq += 1
        out.append(_card(b'\x40', blk, data, name, seq))
    out.append(_card(b'\xd5', dp.end_blk, dp.fst + dp.end_pad, name, seq + 1))
    if keep_spool:
        out += dp.post
    return b''.join(out)


def build(fn, ft, fm, records, recfm, lrecl=None, fstm=None, year='26', fcl=0):
    """Make a Dump from records, laid out as DISK DUMP lays out a file."""
    if recfm == 'F':
        il = lrecl if lrecl is not None else (len(records[0]) if records else 0)
        if any(len(r) != il for r in records):
            raise DumpError('F records must all be %d bytes' % il)
        body = b''.join(records)
    elif recfm == 'V':
        il = max([len(r) for r in records] + [0]) if lrecl is None else lrecl
        body = b''.join(struct.pack('>H', len(r)) + r for r in records)
    else:
        raise DumpError('recfm must be F or V')
    nblk = (len(body) + BLK - 1) // BLK
    if recfm == 'V':                       # whole 800-byte blocks
        body = body.ljust(nblk * BLK, b'\0')
    else:                                  # full blocks + 50-byte chunks
        full, rem = divmod(len(body), BLK)
        body = body.ljust(full * BLK + ((rem + DATA - 1) // DATA) * DATA, b'\0')
    dp = Dump()
    dp.fn, dp.ft, dp.fm = fn, ft, fm
    dp.name_pad = e(' ')
    for i in range(0, len(body), DATA):
        dp.cards.append((i // BLK + 1, body[i:i + DATA]))
    dp.end_blk = dp.cards[-1][0] if dp.cards else 1
    fstm = fstm if fstm is not None else e('P' + fm[1:2])
    dp.fst = (struct.pack('>HH', len(records) + 1, 1) + fstm +
              struct.pack('>HH', len(records), fcl) + e(recfm) + b'\0' +
              struct.pack('>IH', il, nblk) + e(year))
    return dp


def read_bin(path):
    """A V-record stream: each record a 2-byte big-endian length and its data."""
    b = open(path, 'rb').read()
    recs, p = [], 0
    while p < len(b):
        if p + 2 > len(b):
            raise DumpError('%s: truncated length at byte %d' % (path, p))
        n = struct.unpack('>H', b[p:p + 2])[0]
        if p + 2 + n > len(b):
            raise DumpError('%s: record at byte %d wants %d bytes, %d left' % (path, p, n, len(b) - p - 2))
        recs.append(b[p + 2:p + 2 + n])
        p += 2 + n
    if not recs:
        raise DumpError('%s: no records' % path)
    return recs


def from_bin(path, fileid=('MODULE', 'MODULE', 'A1'), recfm='V'):
    """recfm F: the one record of a headerless transient module (ld370 --genmod system,
    transient, no str); its length is the LRECL of the file."""
    fn, ft, fm = fileid
    recs = read_bin(path)
    if recfm == 'F' and len(recs) != 1:
        raise DumpError('%s: a recfm F module is one record, found %d' % (path, len(recs)))
    return build(fn, ft, fm, recs, recfm)


# ---- .recs text form: header lines '# key value', then one hex record/line

def to_recs(dp):
    L = ['# fileid %s %s %s' % (dp.fn, dp.ft, dp.fm),
         '# recfm %s' % dp.recfm,
         '# lrecl %d' % dp.il,
         '# fst %s' % dp.fst.hex()]
    for r in dp.records():
        L.append(r.hex() if r else '-')
    return '\n'.join(L) + '\n'


def from_recs(text):
    hdr, recs = {}, []
    for line in text.splitlines():
        if line.startswith('#'):
            k, _, v = line[1:].strip().partition(' ')
            hdr[k] = v
        elif line.strip():
            recs.append(b'' if line.strip() == '-' else bytes.fromhex(line.strip()))
    fn, ft, fm = hdr['fileid'].split()
    dp = build(fn, ft, fm, recs, hdr['recfm'], int(hdr['lrecl']))
    if 'fst' in hdr:
        dp.fst = bytes.fromhex(hdr['fst'])
    return dp


def describe(dp):
    return ('%s %s %s  RECFM %s LRECL %d  %d records  %d data blocks  '
            '%d data cards  FSTM %s  FSTFCL %d  FSTYR %s  tail pad %d bytes'
            % (dp.fn, dp.ft, dp.fm, dp.recfm, dp.il, dp.ic, dp.dbc,
               len(dp.cards), d(dp.fstm), dp.fcl, dp.year, len(dp.pad())))


def roundtrip(deck, label=''):
    dp = decode(deck)
    again = encode(dp, keep_spool=True)
    if again != deck:
        for i in range(0, max(len(deck), len(again)), CARD):
            if deck[i:i + CARD] != again[i:i + CARD]:
                raise DumpError('%s: round trip differs at card %d' % (label, i // CARD + 1))
        raise DumpError('%s: round trip differs in length' % label)
    # records -> deck again (layout rebuilt from scratch, not copied)
    if not dp.pad().strip(b'\0'):
        rb = build(dp.fn, dp.ft, dp.fm, dp.records(), dp.recfm, dp.il,
                   fstm=dp.fstm, year=dp.year, fcl=dp.fcl)
        if encode(rb) != encode(dp):
            raise DumpError('%s: rebuilt deck differs from decoded deck' % label)
    return dp


def selftest():
    n = 0
    synth = [build('FOO', 'TEXT', 'A1', [bytes([i]) * 80 for i in range(1, 40)], 'F'),
             build('BAR', 'MODULE', 'A1', [bytes(range(256)) * 3, b'', b'x' * 5], 'V'),
             build('BIG', 'MODULE', 'A1', [b'\x55' * 2000, b'\xaa' * 801], 'V'),
             build('ODD', 'DATA', 'B2', [b'abcdefg'] * 301, 'F'),
             build('WRAP', 'MODULE', 'A1', [b'\x01' * 80, b'\x02' * 65535, b'\x03' * 4473, b'\x04' * 60], 'V')]
    for dp in synth:
        deck = encode(dp)
        got = roundtrip(deck, dp.fn)
        assert got.records() == dp.records(), dp.fn
        roundtrip(encode(dp, keep_spool=True), dp.fn)
        n += 1
    here = os.path.dirname(os.path.abspath(__file__))
    pats = [('fixtures', '*', 'oracle', '*.dump'), ('fixtures', 'probes', '*', '*.dump')]
    for f in sorted(g for p in pats for g in glob.glob(os.path.join(here, *p))):
        dp = roundtrip(open(f, 'rb').read(), f)
        print('ok  %-60s %s' % (os.path.relpath(f, here), describe(dp)))
        n += 1
    print('%d round trips identical' % n)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    sub = ap.add_subparsers(dest='cmd', required=True)
    p = sub.add_parser('decode'); p.add_argument('deck'); p.add_argument('-o')
    p = sub.add_parser('encode'); p.add_argument('recs', nargs='?'); p.add_argument('-o', required=True)
    p.add_argument('--bin'); p.add_argument('--fileid', nargs=3, metavar=('FN', 'FT', 'FM'))
    p.add_argument('--recfm', choices=('V', 'F'), default='V')
    p = sub.add_parser('recs'); p.add_argument('--bin', required=True)
    p.add_argument('--fileid', nargs=3, metavar=('FN', 'FT', 'FM'))
    p.add_argument('--recfm', choices=('V', 'F'), default='V')
    p = sub.add_parser('raw'); p.add_argument('deck'); p.add_argument('-o', required=True)
    p = sub.add_parser('unraw'); p.add_argument('file'); p.add_argument('-o', required=True)
    p.add_argument('--fileid', nargs=3, metavar=('FN', 'FT', 'FM'), required=True)
    p = sub.add_parser('roundtrip'); p.add_argument('deck', nargs='+')
    sub.add_parser('selftest')
    a = ap.parse_args(argv)
    if a.cmd == 'decode':
        dp = decode(open(a.deck, 'rb').read())
        print(describe(dp), file=sys.stderr)
        txt = to_recs(dp)
        if a.o:
            open(a.o, 'w').write(txt)
        else:
            sys.stdout.write(txt)
    elif a.cmd == 'encode':
        if bool(a.bin) == bool(a.recs):
            sys.exit('diskdump: encode takes RECS or --bin OUT')
        dp = from_bin(a.bin, a.fileid or ('MODULE', 'MODULE', 'A1'), a.recfm) if a.bin else from_recs(open(a.recs).read())
        open(a.o, 'wb').write(encode(dp))
    elif a.cmd == 'recs':
        sys.stdout.write(to_recs(from_bin(a.bin, a.fileid or ('MODULE', 'MODULE', 'A1'), a.recfm)))
    elif a.cmd == 'raw':
        dp = decode(open(a.deck, 'rb').read())
        if dp.recfm != 'F':
            sys.exit('diskdump: raw takes a fixed-length file; %s is %s' % (a.deck, dp.recfm))
        open(a.o, 'wb').write(b''.join(dp.records()))
    elif a.cmd == 'unraw':
        data = open(a.file, 'rb').read()
        if not data or len(data) % CARD:
            sys.exit('diskdump: unraw takes whole 80-byte records; %s is %d bytes' % (a.file, len(data)))
        recs = [data[i:i + CARD] for i in range(0, len(data), CARD)]
        open(a.o, 'wb').write(encode(build(*a.fileid, recs, 'F')))
    elif a.cmd == 'roundtrip':
        for f in a.deck:
            print('ok', f, describe(roundtrip(open(f, 'rb').read(), f)))
    else:
        selftest()


if __name__ == '__main__':
    try:
        main(sys.argv[1:])
    except DumpError as ex:
        sys.exit('diskdump: %s' % ex)
