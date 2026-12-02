#!/usr/bin/env python3
"""txtlib.py -- take member TEXT decks out of a CMS TXTLIB (test tooling).

Only the fixture extraction for ld370/tests/cms: it is not an ar370 TXTLIB
reader.  The layout is what the GCCLIB TXTLIB of the VM/370 CE image shows
(internals/cms-module-format.md, "TXTLIB layout"); the input is its DISK DUMP.

    txtlib.py list DUMP                      directory, one member per line
    txtlib.py split DUMP -o DIR [MEMBER...]  member TEXT decks DIR/MEMBER.text
                                             (all members if none is named)
    txtlib.py check DUMP                     verify the layout assumptions

Layout (F 80):
    record 1       'DMSLIB' header; the halfword at +6 is the number of the first
                   directory record
    members        ESD/TXT/RLD cards (X'02' in column 1) up to and including the
                   END card, then an LDT card and a record X'61FFFF61' + LDT card;
                   the next member follows at once
    directory      from the record named in the header to the last record: 12-byte
                   entries (8-byte name, halfword record number of the member's
                   first card, halfword X'0080'), 6 per record, the last 8 bytes of
                   a record repeat the next record's first name; unused entries are
                   zero.  Entries are in member order: the member's SD name first,
                   then its entry names.
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import diskdump  # noqa: E402

PER_REC = 6


class TxtlibError(Exception):
    pass


def ebc(b):
    return b.decode('cp037').rstrip()


def load(path):
    dp = diskdump.decode(open(path, 'rb').read())
    if dp.recfm != 'F' or dp.il != 80:
        raise TxtlibError('%s: not an F 80 file' % path)
    recs = dp.records()
    if recs[0][:6] != 'DMSLIB'.encode('cp037'):
        raise TxtlibError('%s: no DMSLIB header' % path)
    return recs


def directory(recs):
    first = struct.unpack('>H', recs[0][6:8])[0]
    ents = []
    for r in recs[first - 1:]:
        for k in range(PER_REC):
            e = r[k * 12:k * 12 + 12]
            if e == b'\0' * 12:
                break
            name, idx, flag = e[:8], struct.unpack('>H', e[8:10])[0], e[10:12]
            if flag != b'\x00\x80':
                raise TxtlibError('directory entry %r: flag %s' % (ebc(name), flag.hex()))
            ents.append((ebc(name), idx))
    return first, ents


def members(recs):
    """[(first record number, name, [entry names], cards ESD..END)]"""
    first, ents = directory(recs)
    out, order = {}, []
    for name, idx in ents:
        if idx not in out:
            out[idx] = [name]
            order.append(idx)
        else:
            out[idx].append(name)
    res = []
    for n, idx in enumerate(order):
        end = idx
        while not (recs[end - 1][:4] == b'\x02' + 'END'.encode('cp037')):
            if recs[end - 1][0] != 2:
                raise TxtlibError('member %s: record %d is not a card' % (out[idx][0], end))
            end += 1
        nxt = order[n + 1] if n + 1 < len(order) else first
        if recs[end][:4] != b'\x02' + 'LDT'.encode('cp037') or recs[end + 1][:4] != b'\x61\xff\xff\x61' \
                or end + 3 != nxt:
            raise TxtlibError('member %s: END at %d is not followed by LDT, X\'61FFFF61\' and the next member'
                              % (out[idx][0], end))
        res.append((idx, out[idx][0], out[idx][1:], recs[idx - 1:end]))
    return res


def main(argv):
    if len(argv) < 2 or argv[0] not in ('list', 'split', 'check'):
        sys.exit(__doc__)
    recs = load(argv[1])
    mem = members(recs)
    if argv[0] == 'check':
        print('ok: %d members tile records 2..%d, %d directory entries'
              % (len(mem), directory(recs)[0] - 1, len(directory(recs)[1])))
    elif argv[0] == 'list':
        for idx, name, ents, cards in mem:
            print('%-8s %5d %4d cards  %s' % (name, idx, len(cards), ' '.join(ents)))
    else:
        if '-o' not in argv:
            sys.exit('txtlib: split needs -o DIR')
        d = argv[argv.index('-o') + 1]
        want = [a for a in argv[2:] if a != '-o' and a != d]
        have = {m[1]: m for m in mem}
        for w in want:
            if w not in have:
                sys.exit('txtlib: no member %s' % w)
        os.makedirs(d, exist_ok=True)
        for idx, name, ents, cards in mem:
            if want and name not in want:
                continue
            with open(os.path.join(d, name + '.text'), 'wb') as f:
                f.write(b''.join(cards))


if __name__ == '__main__':
    try:
        main(sys.argv[1:])
    except (TxtlibError, diskdump.DumpError) as ex:
        sys.exit('txtlib: %s' % ex)
