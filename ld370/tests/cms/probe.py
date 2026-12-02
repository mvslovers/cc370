#!/usr/bin/env python3
"""Run one LOAD/GENMOD probe on the guest and keep the oracle files.

    from probe import Guest, run_probe
    g = Guest("name")
    run_probe(g, "outdir", "x1", ["e1.text", "e2.text"], load="(clear map", genmod="x1 (nomap",
              txtlibs={"LIBA": ["pa.text"]}, globals_=["LIBA"])

Writes outdir/NAME.module.dump (DISK DUMP of the MODULE), NAME.module.recs (decoded),
NAME.map (LOAD MAP A), NAME.modmap and NAME.log (the console transcript of the commands).
fixtures: one TEXT deck is one CMS file `FN TEXT A`, FN = the upper-cased deck name.
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from guest import Guest  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
DD = os.path.join(HERE, "diskdump.py")


def fn_of(path):
    return os.path.splitext(os.path.basename(path))[0].upper()


def run_probe(g, outdir, name, decks, load, genmod, txtlibs=None, globals_=None,
              dump_module=True, run=None, pre_genmod=None):
    """decks: TEXT files; load: LOAD options after the file names (or full command tail);
    genmod: the GENMOD command tail (module name first); txtlibs: {LIB: [member decks]};
    globals_: libraries for GLOBAL TXTLIB; run: command to run the MODULE, console kept."""
    os.makedirs(outdir, exist_ok=True)
    log = []

    def c(cmd, **kw):
        out = g.cms(cmd, **kw)
        log.append(">> " + cmd + "\n" + re.sub(r"^/\(0009\) .*\n", "", out))
        return out

    for d in decks:
        c("erase %s text a" % fn_of(d))
        log.append(g.put(fn_of(d), "TEXT", open(d, "rb").read()))
    for lib, members in (txtlibs or {}).items():
        c("erase %s txtlib a" % lib)
        for d in members:
            c("erase %s text a" % fn_of(d))
            log.append(g.put(fn_of(d), "TEXT", open(d, "rb").read()))
        c("txtlib gen %s %s" % (lib, " ".join(fn_of(d) for d in members)))
    c("global txtlib" + (" " + " ".join(globals_) if globals_ else ""))
    modname = genmod.split()[0].upper()
    c("erase %s module a" % modname)
    out = c("load %s %s" % (" ".join(fn_of(d) for d in decks), load))
    if pre_genmod:
        for cmd in pre_genmod:
            c(cmd)
    gm = c("genmod " + genmod)
    c("listfile %s module a (fo" % modname)
    if dump_module and ("Ready;" in gm or "Ready(00004)" in gm):
        data, o = g.dump(modname, "MODULE", "A")
        log.append(">> disk dump %s module a\n%s" % (modname, o))
        p = os.path.join(outdir, name + ".module.dump")
        open(p, "wb").write(data)
        r = subprocess.run([sys.executable, DD, "decode", p, "-o", os.path.join(outdir, name + ".module.recs")],
                           capture_output=True, text=True)
        log.append(r.stdout + r.stderr)
    mp = c("type load map a")
    open(os.path.join(outdir, name + ".map"), "w").write(mp)
    mm = c("modmap %s" % modname)
    open(os.path.join(outdir, name + ".modmap"), "w").write(mm)
    if run:
        c(run)
    open(os.path.join(outdir, name + ".log"), "w").write("\n".join(log))
    return out
