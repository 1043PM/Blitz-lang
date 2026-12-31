"""The runtime's header, precompiled once for a run that compiles many programs' C.

tools/pch.sh says what is precompiled, why it is the unit's prefix and when an entry is valid; this asks it from
Python, once per key and not once per program. The key is everything the entry stands for: the C compiler, its
flags, the text of the headers in the runtime's directory, and the unit's own text up to its include of the runtime.

The caller hands a directory of its own scratch, so an entry is made in the run that reads it and goes with it: no run
trusts one another run left. A unit compiled with the entry must be the unit compiled without it, byte for byte: a tool
that takes a truth from the program says where that was measured, for each compiler it asks for.
"""
import hashlib
import itertools
import os
import shutil
import subprocess
import threading

TOOLS = os.path.dirname(os.path.abspath(__file__))
INCLUDE = "#include <preamble.h>\n"
MADE, LOCK, KEPT = {}, threading.Lock(), itertools.count()


def runtime(lib):
    """What the headers of @lib say: two directories of one path and other text, one after the other, are two runtimes."""
    h = hashlib.sha256()
    for name in sorted(os.listdir(lib)):
        if name.endswith(".h"):
            with open(os.path.join(lib, name), "rb") as fh:
                h.update(name.encode() + b"\0" + hashlib.sha256(fh.read()).digest())
    return h.hexdigest()[:16]


def prefix_of(unit):
    """The unit's text through its include of the runtime, or None: it includes none, or there is no such unit. A
    compiler that wrote no C is for the compile to report: a caller that stopped here would end for another reason."""
    said = []
    try:
        with open(unit, errors="replace") as fh:
            for line in fh:
                said.append(line)
                if line == INCLUDE:
                    return "".join(said)
    except FileNotFoundError:
        pass
    return None


def keep(d, road, cc, lib, unit, flags, includes):
    """The unit and what is asked of it, kept in @d for tools/pch_same.py as tools/pch.sh keeps a shell phase's."""
    k = os.path.join(d, f"py{os.getpid()}.{next(KEPT)}")
    shutil.copy(unit, k + ".c")
    with open(k + ".args", "w") as fh:
        fh.write("\n".join([road, cc, lib, ":".join(includes), *flags]) + "\n")


def args(road, cc, lib, scratch, unit, flags, includes=()):
    """The arguments that make @cc, given @flags, read the prefix of @unit precompiled; put them before the -I of @lib.
    None ([]) where there is nothing to read: the unit is not there or includes no runtime, the header does not compile under @flags
    (then the unit does not either, and says why), or the path cannot be handed over. The compile is then what it was.
    @road: the gate that asks, by its name in tools/pch_same.tsv, where the objects are measured to be the same.
    @includes: the include directories the compile names beside @lib, which only a kept unit needs."""
    prefix = prefix_of(unit)
    if prefix is None or any(c.isspace() for c in scratch):
        return []
    if os.environ.get("BLZ_PCH_UNITS"):
        keep(os.environ["BLZ_PCH_UNITS"], road, cc, lib, unit, flags, includes)
    says = runtime(lib)
    key = (road, cc, tuple(flags), lib, says, prefix, scratch)
    with LOCK:
        if key not in MADE:
            p = subprocess.run(["bash", "-c", '. "$0/cflags.sh" && . "$0/pch.sh" && blz_pch_args "$@"', TOOLS, cc, lib,
                                os.path.join(scratch, says), unit, *flags], capture_output=True, text=True, errors="replace",
                               env=dict(os.environ, BLZ_PCH_UNITS="", BLZ_PCH_ROAD=road))
            MADE[key] = p.stdout.split() if p.returncode == 0 else []
        return MADE[key]
