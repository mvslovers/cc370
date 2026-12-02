#!/usr/bin/env python3
"""Drive a throwaway VM/370 CE guest (vm370-target) for the CMS MODULE oracle.

    guest.py NAME setup                      reader to EBCDIC, operator starts 00C/00D, log on MAINTC
    guest.py NAME cms COMMAND...             one CMS command, prints the console lines up to Ready
    guest.py NAME put FN FT FILE             send FILE (80-byte cards) to the reader, READCARD FN FT A
    guest.py NAME dump FN FT [FM] -o FILE    DISK DUMP of FN FT FM, written to FILE (the punch deck)

NAME is the instance of `vm370-target up NAME`; the tool is found on PATH or in
$VM370_TARGET.  Procedure and background: internals/vm-cms.md ("Spool, reader, punch,
printer, console"), ld370/tests/cms/README.md.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

TOOL = os.environ.get("VM370_TARGET") or shutil.which("vm370-target") or "vm370-target"
READY = r"^Ready(\([0-9]+\))?;"


class Guest:
    def __init__(self, name):
        self.name = name
        self.container = "vm370-" + name
        self.n_dump = 0

    def hc(self, command, wait, t=60):
        """A Hercules console line (`/...` goes to the guest console); output up to WAIT."""
        r = subprocess.run([TOOL, "cmd", self.name, command, "-w", wait, "-t", str(t)],
                           capture_output=True, text=True)
        return r.stdout + r.stderr

    def cms(self, command, t=120, wait=READY):
        return self.hc("/" + command, wait, t)

    def send(self, data):
        subprocess.run(["docker", "exec", "-i", self.container, "nc", "-q", "0", "localhost", "3505"],
                       input=data, check=True)

    def setup(self):
        for _ in range(5):
            out = self.hc("devinit 00c localhost:3505 sockdev ebcdic eof", r"HHCPN09[78]", 20)
            if "initialized" in out:
                break
            time.sleep(2)
        else:
            raise SystemExit("devinit 00c failed:\n" + out)
        self.hc("/logon operator operator", r"RECONNECTED|LOGON AT", 30)
        self.hc("/cp start c", "STARTED", 15)
        self.hc("/cp start d class a", "STARTED", 15)
        self.hc("/#cp disc", "^VM/370 Online", 20)
        self.hc("/logon maintc maintc", r"^VM Community Edition|^Ready", 60)

    def put(self, fn, ft, deck, fm="A"):
        card = "USERID  MAINTC".encode("cp037").ljust(80, b"\x40")
        self.send(card + deck)
        time.sleep(1)
        return self.cms("readcard %s %s %s" % (fn, ft, fm))

    def dump(self, fn, ft, fm="A"):
        """DISK DUMP deck (bytes) of FN FT FM."""
        self.n_dump += 1
        tag = "d%d_%d" % (os.getpid(), self.n_dump)
        self.hc("devinit 00d io/%s.ebc ebcdic" % tag, "HHCPN098I", 20)
        self.cms("cp spool pun class a")
        out = self.cms("disk dump %s %s %s" % (fn, ft, fm))
        self.cms("cp close pun")
        self.hc("devinit 00d io/null.ebc ebcdic", "HHCPN098I", 20)
        with tempfile.TemporaryDirectory() as d:
            subprocess.run(["docker", "cp", "%s:/opt/hercules/vm370/io/%s.ebc" % (self.container, tag),
                            d + "/x"], check=True, capture_output=True)
            data = open(d + "/x", "rb").read()
        return data, out


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    g = Guest(argv[1])
    cmd, rest = argv[2], argv[3:]
    if cmd == "setup":
        g.setup()
    elif cmd == "cms":
        sys.stdout.write(g.cms(" ".join(rest)))
    elif cmd == "put":
        sys.stdout.write(g.put(rest[0], rest[1], open(rest[2], "rb").read()))
    elif cmd == "dump":
        o = rest.index("-o")
        pos = [a for i, a in enumerate(rest) if i != o and i != o + 1]
        data, out = g.dump(*pos)
        open(rest[o + 1], "wb").write(data)
        sys.stdout.write(out)
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
