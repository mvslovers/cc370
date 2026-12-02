#!/usr/bin/env python3
"""vmarc.py -- read and write VMARC archives, method STORE only (test tooling).

The format is in internals/vmarc-format.md.  An archive is a stream of 80-byte
cards (a CMS file RECFM F LRECL 80, written as raw bytes).  Each member is

    38-byte head, then each record as a 2-byte big-endian length and its data,
    then X'0000', then zeros up to the next multiple of 80.

This module is independent of ld370: it reads an archive into members, and
builds one from members, so that tests can compare both with the archives the
guest's own VMARC PACK (STORE) wrote.

    vmarc.py list ARCHIVE                   one line per member
    vmarc.py recs ARCHIVE                   the members as .recs text
    vmarc.py check ARCHIVE                  strict read; exit 1 and a message if not
    vmarc.py ldenv ARCHIVE                  LDDATE=YYDDD LDTIME=HHMMSS of the first member
    vmarc.py model ARCHIVE RECS...          strict read, then build the same archive from the
                                            .recs files (dates from the archive); must be identical
    vmarc.py build -o OUT [--date YYMMDDHHMMSS] RECS...
                                            model writer: one member per .recs file
    vmarc.py fromdump DUMP -o OUT           the archive bytes of a DISK DUMP deck
    vmarc.py todeck ARCHIVE FN -o DECK      a DISK LOAD deck of the archive as the F 80 file FN VMARC A1
    vmarc.py selftest                       model checks (no guest archives needed)

Only method STORE is read.  A member of another method (byte 9 of its head is
not 01) is refused with its number and byte offset; the reader cannot skip it,
because a compressed member has no length in its head.
"""
import argparse
import os
import struct
import sys

CARD = 80
HEAD = 38
MAGIC = bytes([0x7A, 0xC3, 0xC6, 0xC6, 0x40, 0x40, 0x40, 0x40])   # ':CFF' + 4 blanks
STORE = 1


class VmarcError(Exception):
    pass


def e(s):
    return s.encode('cp037')


def d(b):
    return b.decode('cp037')


class Member:
    def __init__(self, fn, ft, fm, recfm, lrecl, date, records, offset=0):
        self.fn, self.ft, self.fm = fn, ft, fm
        self.recfm, self.lrecl = recfm, lrecl
        self.date = date                      # (yy, mm, dd, hh, mi, ss)
        self.records = records
        self.offset = offset

    def fileid(self):
        return '%s %s %s' % (self.fn, self.ft, self.fm)


def _bcd(b):
    out = []
    for x in b:
        if (x >> 4) > 9 or (x & 15) > 9:
            raise VmarcError('date byte X\'%02X\' is not two decimal digits' % x)
        out.append((x >> 4) * 10 + (x & 15))
    return tuple(out)


def _unbcd(t):
    return bytes(((v // 10) << 4) | (v % 10) for v in t)


def parse(data, strict=False):
    """Archive bytes -> [Member].  strict adds: V LRECL is the longest record."""
    if len(data) % CARD:
        raise VmarcError('archive is %d bytes, not a multiple of %d' % (len(data), CARD))
    if not data:
        raise VmarcError('archive is empty')
    members, p, n = [], 0, 0
    while p < len(data):
        n += 1
        if data[p:p + 8] != MAGIC:
            raise VmarcError('member %d at byte %d: head does not start with :CFF' % (n, p))
        if data[p + 8] != 1:
            raise VmarcError('member %d at byte %d: byte 8 is X\'%02X\', not 01' % (n, p, data[p + 8]))
        if data[p + 9] != STORE:
            raise VmarcError('member %d at byte %d: method byte (byte 9) is X\'%02X\', not X\'01\' (STORE); '
                             'only STORE members are read' % (n, p, data[p + 9]))
        if p + HEAD > len(data):
            raise VmarcError('member %d at byte %d: head runs past the end' % (n, p))
        h = data[p:p + HEAD]
        if h[37] != 0x60:
            raise VmarcError('member %d at byte %d: byte 37 is X\'%02X\', not 60' % (n, p, h[37]))
        fn, ft, fm = d(h[10:18]).rstrip(), d(h[18:26]).rstrip(), d(h[26:28])
        lrecl = struct.unpack('>H', h[28:30])[0]
        date = _bcd(h[30:36])
        recfm = d(h[36:37])
        if recfm not in ('F', 'V'):
            raise VmarcError('member %d at byte %d: record format byte X\'%02X\' is neither F nor V' % (n, p, h[36]))
        q, recs = p + HEAD, []
        while True:
            if q + 2 > len(data):
                raise VmarcError('member %d at byte %d: no 0000 terminator' % (n, p))
            ln = struct.unpack('>H', data[q:q + 2])[0]
            q += 2
            if ln == 0:
                break
            if q + ln > len(data):
                raise VmarcError('member %d at byte %d: record %d (%d bytes) runs past the end'
                                 % (n, p, len(recs) + 1, ln))
            if recfm == 'F' and ln != lrecl:
                raise VmarcError('member %d at byte %d: record %d is %d bytes, F LRECL is %d'
                                 % (n, p, len(recs) + 1, ln, lrecl))
            if recfm == 'V' and ln > lrecl:
                raise VmarcError('member %d at byte %d: record %d is %d bytes, over LRECL %d'
                                 % (n, p, len(recs) + 1, ln, lrecl))
            recs.append(data[q:q + ln])
            q += ln
        if not recs:
            raise VmarcError('member %d at byte %d: no records' % (n, p))
        if strict and recfm == 'V' and lrecl != max(len(r) for r in recs):
            raise VmarcError('member %d at byte %d: V LRECL %d is not the longest record (%d)'
                             % (n, p, lrecl, max(len(r) for r in recs)))
        end = -(-q // CARD) * CARD
        if end > len(data):
            raise VmarcError('member %d at byte %d: padding runs past the end' % (n, p))
        if any(data[q:end]):
            raise VmarcError('member %d at byte %d: padding after the terminator is not zero' % (n, p))
        members.append(Member(fn, ft, fm, recfm, lrecl, date, recs, p))
        p = end
    return members


def build_member(m):
    """One member -> bytes.  The model of what ld370 and VMARC PACK (STORE) write."""
    if not m.records:
        raise VmarcError('%s: no records' % m.fileid())
    for i, r in enumerate(m.records, 1):
        if not r:
            raise VmarcError('%s: record %d is empty (VMARC cannot store it)' % (m.fileid(), i))
        if len(r) > 65535:
            raise VmarcError('%s: record %d is %d bytes, over 65535' % (m.fileid(), i, len(r)))
        if m.recfm == 'F' and len(r) != m.lrecl:
            raise VmarcError('%s: record %d is %d bytes, F LRECL is %d' % (m.fileid(), i, len(r), m.lrecl))
    lrecl = m.lrecl
    out = bytearray(MAGIC)
    out += bytes([1, STORE])
    out += e(m.fn.ljust(8) + m.ft.ljust(8) + m.fm.ljust(2))
    out += struct.pack('>H', lrecl)
    out += _unbcd(m.date)
    out += e(m.recfm)
    out += b'\x60'
    assert len(out) == HEAD
    for r in m.records:
        out += struct.pack('>H', len(r)) + r
    out += b'\0\0'
    out += b'\0' * (-len(out) % CARD)
    return bytes(out)


def build(members):
    return b''.join(build_member(m) for m in members)


def parse_recs(text, date=(0, 0, 0, 0, 0, 0)):
    """The .recs text of tests/cms (# fileid, # recfm, # lrecl, one hex record per line)."""
    hdr, recs = {}, []
    for line in text.splitlines():
        if line.startswith('#'):
            k, _, v = line[1:].strip().partition(' ')
            hdr[k] = v
        elif line.strip():
            recs.append(b'' if line.strip() == '-' else bytes.fromhex(line.strip()))
    fn, ft, fm = hdr['fileid'].split()
    return Member(fn, ft, fm, hdr['recfm'], int(hdr['lrecl']), date, recs)


def to_recs(m):
    L = ['# fileid %s' % m.fileid(), '# recfm %s' % m.recfm, '# lrecl %d' % m.lrecl]
    L += [r.hex() if r else '-' for r in m.records]
    return '\n'.join(L) + '\n'


def fmt_date(t):
    return '%02d/%02d/%02d %02d:%02d:%02d' % (t[0], t[1], t[2], t[3], t[4], t[5])


def ldenv(m):
    yy, mo, dd, hh, mi, ss = m.date
    import datetime
    doy = datetime.date(2000 + yy, mo, dd).timetuple().tm_yday
    return 'LDDATE=%02d%03d LDTIME=%02d%02d%02d' % (yy, doy, hh, mi, ss)


def from_dump(deck):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import diskdump
    dp = diskdump.decode(deck)
    if dp.recfm != 'F' or dp.il != CARD:
        raise VmarcError('%s %s %s is RECFM %s LRECL %d, not F 80' % (dp.fn, dp.ft, dp.fm, dp.recfm, dp.il))
    return b''.join(dp.records())


def to_deck(data, fn):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import diskdump
    if len(data) % CARD:
        raise VmarcError('archive is %d bytes, not a multiple of %d' % (len(data), CARD))
    cards = [data[i:i + CARD] for i in range(0, len(data), CARD)]
    return diskdump.encode(diskdump.build(fn, 'VMARC', 'A1', cards, 'F', CARD))


def selftest():
    n = 0

    def mk(fn, recfm, recs, lrecl=None):
        return Member(fn, 'DATA', 'A1', recfm,
                      lrecl if lrecl is not None else max(len(r) for r in recs),
                      (26, 12, 2, 8, 56, 0), recs)

    cases = [mk('F1', 'F', [b'a' * 80]),
             mk('F3', 'F', [bytes([i]) * 80 for i in range(1, 4)]),
             mk('V38', 'V', [b'x' * 38]),          # head+record+0000 = 80: no padding card
             mk('V39', 'V', [b'x' * 39]),          # 81 bytes: one more card
             mk('VBIG', 'V', [b'y' * 65535, b'z']),
             mk('VMIX', 'V', [b'a' * 10, b'b' * 300, b'c' * 5])]
    for m in cases:
        b = build_member(m)
        assert len(b) % CARD == 0
        got = parse(b, strict=True)
        assert len(got) == 1 and got[0].records == m.records and got[0].fileid() == m.fileid(), m.fn
        assert got[0].date == m.date and got[0].recfm == m.recfm and got[0].lrecl == m.lrecl
        assert build(got) == b
        n += 1
    assert len(build_member(cases[2])) == 80 and len(build_member(cases[3])) == 160
    two = build(cases[:3])
    assert [x.fn for x in parse(two)] == ['F1', 'F3', 'V38'] and parse(two)[2].offset == 160 + 320
    n += 1
    bad = [(bytearray(build_member(cases[0])), 9, 0, 'method byte'),
           (bytearray(build_member(cases[0])), 0, 0, 'does not start'),
           (bytearray(build_member(cases[0])), 37, 0, 'byte 37'),
           (bytearray(build_member(cases[0])), 159, 1, 'padding')]
    for b, at, v, word in bad:
        b[at] = v
        try:
            parse(bytes(b))
        except VmarcError as ex:
            assert word in str(ex), (word, str(ex))
        else:
            raise AssertionError('accepted a bad archive: ' + word)
        n += 1
    try:
        parse(two + build_member(cases[0])[:40])
    except VmarcError as ex:
        assert 'multiple of' in str(ex)
    else:
        raise AssertionError('accepted a short archive')
    try:
        build_member(mk('EMPTY', 'V', [b'a', b''], 1))
    except VmarcError as ex:
        assert 'empty' in str(ex)
    else:
        raise AssertionError('wrote an empty record')
    print('%d model checks ok' % (n + 2))


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    sub = ap.add_subparsers(dest='cmd', required=True)
    for c in ('list', 'recs', 'check', 'ldenv'):
        p = sub.add_parser(c)
        p.add_argument('archive')
    p = sub.add_parser('model')
    p.add_argument('archive')
    p.add_argument('recs', nargs='+')
    p = sub.add_parser('build')
    p.add_argument('recs', nargs='+')
    p.add_argument('-o', required=True)
    p.add_argument('--date', default='000000000000')
    p = sub.add_parser('fromdump')
    p.add_argument('dump')
    p.add_argument('-o', required=True)
    p = sub.add_parser('todeck')
    p.add_argument('archive')
    p.add_argument('fn')
    p.add_argument('-o', required=True)
    sub.add_parser('selftest')
    a = ap.parse_args(argv)
    if a.cmd == 'selftest':
        selftest()
    elif a.cmd == 'model':
        data = open(a.archive, 'rb').read()
        ms = parse(data, strict=True)
        if len(ms) != len(a.recs):
            raise VmarcError('%s has %d member(s), %d .recs file(s) given' % (a.archive, len(ms), len(a.recs)))
        built = build([parse_recs(open(f).read(), m.date) for f, m in zip(a.recs, ms)])
        if built != data:
            at = next((i for i in range(min(len(built), len(data))) if built[i] != data[i]), min(len(built), len(data)))
            raise VmarcError('%s: the model writer differs from the archive at byte %d (%d bytes against %d)'
                             % (a.archive, at, len(built), len(data)))
        print('ok: %s, %d member(s), %d bytes, identical to the model' % (a.archive, len(ms), len(data)))
    elif a.cmd == 'build':
        if len(a.date) != 12 or not a.date.isdigit():
            raise VmarcError('--date is YYMMDDHHMMSS')
        date = tuple(int(a.date[i:i + 2]) for i in range(0, 12, 2))
        ms = [parse_recs(open(f).read(), date) for f in a.recs]
        open(a.o, 'wb').write(build(ms))
    elif a.cmd == 'todeck':
        open(a.o, 'wb').write(to_deck(open(a.archive, 'rb').read(), a.fn.upper()))
    elif a.cmd == 'fromdump':
        open(a.o, 'wb').write(from_dump(open(a.dump, 'rb').read()))
    else:
        ms = parse(open(a.archive, 'rb').read(), strict=(a.cmd == 'check'))
        if a.cmd == 'list':
            for m in ms:
                print('%-8s %-8s %-2s  %s %5d  %d records  %d bytes  %s'
                      % (m.fn, m.ft, m.fm, m.recfm, m.lrecl, len(m.records),
                         sum(len(r) for r in m.records), fmt_date(m.date)))
        elif a.cmd == 'recs':
            sys.stdout.write('\n'.join(to_recs(m) for m in ms))
        elif a.cmd == 'ldenv':
            print(ldenv(ms[0]))
        else:
            print('ok: %d member(s)' % len(ms))


if __name__ == '__main__':
    try:
        main(sys.argv[1:])
    except VmarcError as ex:
        sys.exit('vmarc: %s' % ex)
