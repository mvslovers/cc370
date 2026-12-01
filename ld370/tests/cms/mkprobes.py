#!/usr/bin/env python3
"""mkprobes.py : build the control-card probe decks (TEXT, 80-byte EBCDIC
records) next to the fixtures.  Inputs are TEXT decks made by as370."""
import os
here = os.path.dirname(os.path.abspath(__file__))
fx = os.path.join(here, 'fixtures')


def card(s, obj=False):
    """One 80-byte card; obj=True puts X'02' in column 1 (loader card)."""
    return (b'\x02' if obj else b'') + s.encode('cp037').ljust(80 - (1 if obj else 0), b'\x40')


def cards(deck):
    return [deck[i:i + 80] for i in range(0, len(deck), 80)]


def write(name, recs):
    with open(os.path.join(fx, 'probes', name + '.text'), 'wb') as f:
        f.write(b''.join(recs))


rc12 = cards(open(os.path.join(fx, 'rc12', 'rc12.text'), 'rb').read())
body, end = rc12[:-1], rc12[-1]

# a control card before the deck (plain EBCDIC, scanned by DMSSCN)
write('centry', [card('ENTRY E3')])
write('cplain', [card('ZZZ UNKNOWN CONTROL CARD')])
# object-type cards (X'02' + 3 letters) ahead of the rc12 deck
write('csym', [card('SYM', True)] + rc12)
write('czzz', [card('ZZZ', True)] + rc12)
write('cspb', [card('SPB', True)])
write('cslc', [card('SLC  030000', True)])
# an LDT card in a TEXT file (name at column 17)
write('cldt', [card('LDT' + ' ' * 12 + 'E3', True)])
# REP inside the deck: change LA 15,12 to LA 15,13 (address col 7, ESID col 15, data col 17)
write('crep', body + [card('REP  000000  0141F0,000D', True)] + [end])

# ICS: reserve a 16-byte control section RESV ahead of the rc12 deck (name col 17, length col 25, ',' col 16)
write('cics', [card('ICS' + ' ' * 11 + ',' + 'RESV    ' + '0010', True)] + rc12)
