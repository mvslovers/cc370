#!/usr/bin/env python3
"""IEWL oracle for cc370#1052: where does the linkage editor put an EMPTY
private section (an EQU in front of the first CSECT) in the control records,
above all beside a CSECT larger than one text record?

Each case is assembled with as370, linked by IEWL on the target and by ld370
on the host with the same blocksize, and both members are printed as
`@origin length id:length` records.  The IEWL member is read back through
mvsMF in binary, which gives the record stream of the load module.

The target comes from the environment mbt uses for `--target env`
(MBT_TARGET_MVSMF_URL, _USER, _PASSWORD, _HLQ); a throwaway instance is
enough.  The data sets <HLQ>.EPC.* are deleted and allocated again.

Usage: python3 ld370/tests/run_iewl_emptypc_oracle.py [CASE ...]
"""
import base64
import io
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from contextlib import redirect_stdout

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from lmdiff import parse, u16, u24  # noqa: E402

BLKSIZE = 19069

SRC = {
    "main":  ["MAIN     CSECT", "         DC    V(BIG)"],
    "big":   ["R1       EQU   1", "BIG      CSECT", "         DC    40000X'11'"],
    "tail":  ["TAIL     CSECT", "         DC    100X'22'"],
    "biga":  ["BIGA     CSECT", "         DC    40000X'55'"],
    "tailq": ["R1       EQU   1", "TAIL     CSECT", "         DC    100X'22'"],
    "msm":   ["MAIN     CSECT", "         DC    V(SMALL)"],
    "small": ["R1       EQU   1", "SMALL    CSECT", "         DC    100X'33'"],
    "mid":   ["MID      CSECT", "         DC    18400X'44'"],
    "bss":   ["ONLY     CSECT"],
    "com":   ["CBLK     COM", "         DS    100F"],
}

CASES = {                       # name: (entry, objects in link order)
    "BEHIND":  ("MAIN", ["main", "big", "tail"]),
    "BEHEND":  ("MAIN", ["main", "big"]),
    "FRONT":   ("BIG",  ["big", "tail"]),
    "ALONE":   ("BIG",  ["big"]),
    "NEXT":    ("BIGA", ["biga", "tailq"]),
    "TWOBIG":  ("BIGA", ["biga", "big"]),
    "SMALL":   ("MAIN", ["msm", "small", "mid"]),
    "NOTEXT":  ("ONLY", ["bss"]),
    "COMONLY": (None, ["com"]),
}


class Target:
    def __init__(self):
        e = os.environ
        self.url = e["MBT_TARGET_MVSMF_URL"].rstrip("/") + "/zosmf"
        self.user = e["MBT_TARGET_MVSMF_USER"]
        self.password = e["MBT_TARGET_MVSMF_PASSWORD"]
        self.hlq = e.get("MBT_TARGET_HLQ", self.user)

    def call(self, method, path, body=None, headers=None):
        auth = base64.b64encode(("%s:%s" % (self.user, self.password)).encode()).decode()
        h = {"Authorization": "Basic " + auth, "X-CSRF-ZOSMF-HEADER": "true"}
        h.update(headers or {})
        req = urllib.request.Request(self.url + path, data=body, method=method, headers=h)
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.read()

    def delete(self, dsn):
        try:
            self.call("DELETE", "/restfiles/ds/" + dsn)
        except urllib.error.HTTPError:
            pass

    def submit(self, jcl):
        j = json.loads(self.call("PUT", "/restjobs/jobs", jcl.encode(),
                                 {"Content-Type": "text/plain"}))
        base = "/restjobs/jobs/%s/%s" % (j["jobname"], j["jobid"])
        for _ in range(90):
            s = json.loads(self.call("GET", base))
            if s.get("status") == "OUTPUT":
                break
            time.sleep(2)
        spool = []
        for f in json.loads(self.call("GET", base + "/files")):
            spool.append(self.call("GET", "%s/files/%d/records" % (base, f["id"])).decode("latin-1"))
        return j["jobid"], s.get("retcode"), "\n".join(spool)


def records(member):
    """The ID/length list is the END of a control record: IEWL puts the RLD
    data of a combined record (byte 0 = 03) in front of it."""
    with redirect_stdout(io.StringIO()):
        recs = parse(member)
    out = []
    for r in recs:
        if r["kind"] != "CTRL":
            continue
        at = r["off"] + 16 + r["rldlen"]
        ids = ",".join("%d:%d" % (u16(member, at + i), u16(member, at + i + 2))
                       for i in range(0, r["idlen"], 4))
        out.append("@%06X %d %s" % (u24(member, r["off"] + 9), r["textlen"], ids))
    return out


def main():
    t = Target()
    work = tempfile.mkdtemp(prefix="emptypc-")
    names = sys.argv[1:] or list(CASES)
    for name, lines in SRC.items():
        src = os.path.join(work, name + ".s")
        with open(src, "w") as f:
            f.write("\n".join(lines + ["         END"]) + "\n")
        subprocess.run([os.path.join(REPO, "as370", "as370"), "-o",
                        os.path.join(work, name + ".o"), src], check=True)

    load = t.hlq + ".EPC.LOAD"
    t.delete(load)
    jcl = ["//EPC      JOB (1),'IEWL EMPTY PC',CLASS=A,MSGCLASS=H,",
           "//             USER=%s,PASSWORD=%s" % (t.user, t.password),
           "//ALLOC    EXEC PGM=IEFBR14",
           "//LOAD     DD DSN=%s,DISP=(NEW,CATLG),UNIT=SYSDA," % load,
           "//            SPACE=(CYL,(3,1,20)),",
           "//            DCB=(RECFM=U,BLKSIZE=%d,DSORG=PO)" % BLKSIZE]
    for name in names:
        obj = "%s.EPC.%s" % (t.hlq, name)
        deck = b"".join(open(os.path.join(work, o + ".o"), "rb").read() for o in CASES[name][1])
        t.delete(obj)
        t.call("POST", "/restfiles/ds/" + obj,
               json.dumps({"dsorg": "PS", "recfm": "FB", "lrecl": 80, "blksize": 3120,
                           "alcunit": "TRK", "primary": 10, "secondary": 5}).encode(),
               {"Content-Type": "application/json"})
        t.call("PUT", "/restfiles/ds/" + obj, deck,
               {"Content-Type": "application/octet-stream", "X-IBM-Data-Type": "binary"})
        jcl += ["//%-8s EXEC PGM=IEWL,PARM='LIST,MAP,NCAL',COND=EVEN" % name,
                "//SYSLIN   DD DSN=%s,DISP=SHR" % obj,
                *(["//         DD *", " ENTRY %s" % CASES[name][0]] if CASES[name][0] else []),
                "//SYSLMOD  DD DSN=%s(%s),DISP=SHR" % (load, name),
                "//SYSUT1   DD UNIT=SYSDA,SPACE=(CYL,(5,2))",
                "//SYSPRINT DD SYSOUT=*"]
    jobid, rc, spool = t.submit("\n".join(jcl) + "\n//\n")
    with open(os.path.join(work, "spool.txt"), "w") as f:
        f.write(spool)
    print("job %s %s, listing and members in %s" % (jobid, rc, work))

    for name in names:
        entry, objs = CASES[name]
        lm = os.path.join(work, name + ".ld")
        ld = subprocess.run([os.path.join(REPO, "ld370", "ld370"), "-o", lm, "--name", name,
                             "--blocksize", str(BLKSIZE)] + (["-e", entry] if entry else [])
                            + [os.path.join(work, o + ".o") for o in objs],
                            capture_output=True, text=True)
        print("\n=== %s: %s" % (name, " ".join(objs)))
        try:
            iewl = t.call("GET", "/restfiles/ds/%s(%s)" % (load, name), None,
                          {"X-IBM-Data-Type": "binary"})
            with open(os.path.join(work, name + ".iewl"), "wb") as f:
                f.write(iewl)
            print("  IEWL  (%5d bytes)  %s" % (len(iewl), " / ".join(records(iewl))))
        except urllib.error.HTTPError as err:
            print("  IEWL  no member (%s)" % err)
        if ld.returncode:
            print("  ld370 rc %d: %s" % (ld.returncode, ld.stderr.strip()))
        else:
            mine = open(lm, "rb").read()
            print("  ld370 (%5d bytes)  %s" % (len(mine), " / ".join(records(mine))))


if __name__ == "__main__":
    main()
