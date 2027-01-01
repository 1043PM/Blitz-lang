#!/usr/bin/env python3
"""tools/units_attack.py — changes that must not leave an old object in a program built from units.

usage: tools/units_attack.py --quick       the gate's form (test/api_test_units.sh)
       tools/units_attack.py [seed]        every attack, each build compared with the one unit's
                                           and with a build that starts from an empty cache
       tools/units_attack.py --mutants [words]   plant each weakness in a copy of the driver; the quick
                                           form must fail on every one
       tools/units_attack.py --self-test   whether the drivers still have the text of every weakness: no build

A small program (four files, a generic, a map, a C header that includes another) is built with
BLITZ_UNITS=1 through a copy of blitz.sh, with one cache that lives through every step. Between
builds something its objects depend on is changed: the program, the C header, the headers that one
reads, the runtime, the flags, the C compiler, the cache itself. After each step the program must
print what the change makes it print, and the driver's log must say which units were compiled: a
build that quietly went back to the one unit is a failure here, except where that is the answer.
"""
import contextlib
import glob
import hashlib
import os
import random
import re
import resource
import shutil
import signal
import subprocess
import sys
import tempfile
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILES = {
    "main.blz": '''import "geo/shape.blz"
import "geo/total.blz"

fn main() performs stdio
    mut v: Vec<Shape> = Vec.new(ambient, 4)
    v.push(Shape_make(2, 3))
    v.push(Shape_make(4, 5))
    println(f"area {Total_of(&v)} mapped {Total_mapped(&v, 1)}")
    println(f"twice {twice(21)}")
    mut m: HashMap<string, i64> = HashMap.new(ambient, 8)
    m.insert("a", 7)?
    println(f"map {m.get("a") ?? 0}")
    const last = Total_of(&v) - 77
    println(f"at {v[last].w}")
end
''',
    "geo/shape.blz": '''// The shapes.
pub const SCALE: i64 = 3
pub struct Shape
    w: i64
    h: i64
end
pub fn Shape_area(s: Shape) -> i64
    return s.w * s.h * SCALE
end
pub fn Shape_make(w: i64, h: i64) -> Shape
    return Shape { w: w, h: h }
end
pub generic fn twice<T>(x: T) -> T
    return x + x
end
''',
    "geo/total.blz": '''import "geo/shape.blz"
pub fn Total_of(v: *Vec<Shape>) -> i64
    mut sum: i64 = 0
    for i in 0 .. v.length
        sum = sum + Shape_area(v[i])
    end
    return sum
end
fn mapped(v: *Vec<Shape>, f: fn(Shape) -> i64) -> i64
    mut n: i64 = 0
    for i in 0 .. v.length
        n = n + f(v[i])
    end
    return n
end
pub fn Total_mapped(v: *Vec<Shape>, bump: i64) -> i64
    return mapped(v, fn(s: Shape) -> i64 return s.h + bump end)
end
''',
    # The same program with a C header of its own, which one unit includes.
    "bound.blz": '''import "geo/shape.blz"
import "app/tiny.blz"

fn main() performs stdio, unsafe
    println(f"twice {twice(21)} tiny {tiny_value()}")
end
''',
    "app/tiny.blz": '''@extern(header: "tiny.h")
pub fn tiny_value() -> i64 performs unsafe
end
''',
    "app/tiny.h": "",
}
# With any of these set the toolchain is not as it comes (tools/pch.sh).
ADDS = ("CPATH", "C_INCLUDE_PATH", "LIBRARY_PATH", "SDKROOT", "GCC_EXEC_PREFIX", "COMPILER_PATH", "LD_RUN_PATH", "LD_LIBRARY_PATH", "LD_PRELOAD", "LD_AUDIT")
MUL = "__blitz_ovf_mul_i64(i64 a, i64 b, const char* site) { i64 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r"
OWN = "#define __BLZ_FNS\n#define __BLZ_STATE\n"
RACE = "#define BLZ_HAS_SIGPIPE "
ALL = {"(shared)", "main.blz", "geo/shape.blz", "geo/total.blz", "std/vec.blz", "std/string.blz", "std/hashmap.blz"}


def says(area=78, mapped=10, twice=42, mapv=7, at=4):
    return f"area {area} mapped {mapped}\ntwice {twice}\nmap {mapv}\nat {at}\n"


BENCHES = []
RUN = {}  # what chooses build/blz_run instead of the shell's driver: --blz-run
LIMIT = 120  # seconds a build and its program may take; the longest took 9


def alive(root):
    """The processes that name `root` in their environment or their command: what a bench started, and what that started."""
    found = []
    for p in glob.glob("/proc/[0-9]*"):
        with contextlib.suppress(OSError):
            if int(p[6:]) != os.getpid() and any(root.encode() in Bench.read(f"{p}/{f}") for f in ("environ", "cmdline")):
                found.append((int(p[6:]), Bench.read(f"{p}/cmdline").replace(b"\0", b" ").decode(errors="replace").strip()))
    return found


def ended(p):
    """End the group of `p`, a build that is over: whether nothing of it was left, a moment after."""
    for wait in range(41):
        try:
            os.killpg(p.pid, 0 if wait < 40 else signal.SIGKILL)
        except ProcessLookupError:
            return True
        time.sleep(0.05)
    return False


class Seen(Exception):
    """A planted fault made a wrong build: nothing more is asked of it."""


class Bench:
    planted = False     # it ends at the first build after a wrong one (planted_run)

    @property
    def n(self):
        return self.builds

    @n.setter
    def n(self, builds):
        if self.planted and self.bad:
            raise Seen
        self.builds = builds

    def __init__(self, quick, driver=None):
        self.quick, self.n, self.bad = quick, 0, 0
        self.scratch = tempfile.TemporaryDirectory(prefix="blitz-units-attack.")
        self.root = self.scratch.name
        self.home, self.prog, self.cache = (f"{self.root}/{d}" for d in ("home", "prog", "cache"))
        for d in ("lib", "std", "tools"):
            shutil.copytree(f"{REPO}/{d}", f"{self.home}/{d}", ignore=shutil.ignore_patterns("l015_*", "lc_*", "ai_*", "__pycache__"))
        shutil.copy(f"{REPO}/blitz.sh", self.home)
        shutil.copytree(f"{REPO}/bin", f"{self.home}/bin")
        os.makedirs(f"{self.home}/build")
        os.symlink(os.environ.get("BLITZC") or f"{REPO}/build/blitzc", f"{self.home}/build/blitzc")
        if RUN and driver is None:
            os.symlink(f"{REPO}/build/blz_run", f"{self.home}/build/blz_run")
        if RUN and driver is not None:
            self.plant(*driver)
        elif driver is not None:
            self.write(f"{self.home}/tools/units.sh", driver)
        for f, text in FILES.items():
            self.write(f"{self.prog}/{f}", text)
        os.makedirs(f"{self.root}/tmp")
        BENCHES.append(self)
        self.env, self.log, self.limit, self.why, self.main = {}, f"{self.root}/log", None, [], "main"
        self.patience, self.flags = LIMIT, []

    def plant(self, file, changes, define="-DBLITZ_UNCONTAINED", also=()):
        """build/blz_run of this bench, with `changes` in tools/run/<file>: made as `rebuild` makes it, but for the optimizer."""
        for old, new in changes:
            self.edit(f"{self.home}/tools/run/{file}", old, new)
        for path, old, new in also:
            self.edit(f"{self.home}/{path}", old, new)
        for cmd in ([f"{self.home}/build/blitzc", "run", "tools/run/blz_run.blz", "build/blz_run.c"],
                    ["bash", "-c", f". tools/cflags.sh; clang $BLZ_CSEM $BLZ_CSIZE -I lib build/blz_run.c -o build/blz_run -O0 -w -lm {define}"]):
            p = subprocess.run(cmd, cwd=self.home, env={**os.environ, "BLITZ_HOME": self.home}, capture_output=True, text=True, errors="replace")
            if p.returncode:
                raise SystemExit(f"units_attack: the driver with {changes} does not build: {(p.stdout + p.stderr)[-2000:]}")

    @staticmethod
    def write(path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(text if isinstance(text, bytes) else text.encode())

    @staticmethod
    def read(path):
        with open(path, "rb") as f:
            return f.read()

    def environment(self, units, cache=None):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("BLITZ_", "BLZ_")) and k not in ADDS}
        env.update({"BLITZ_UNITS": str(int(units)), "BLITZ_UNIT_CACHE": cache or self.cache, "BLITZ_UNITS_LOG": self.log,
                    "BLITZ_CC": "clang", "BLITZ_RUN": "shell", **RUN, **self.env})
        return env

    def start(self, env, **how):
        """`blz run` of the program in a group of its own, its scratch files in the bench's folder: both end with it."""
        return subprocess.Popen(["bash", f"{self.home}/blitz.sh", "run", f"{self.main}.blz", *self.flags], cwd=self.prog, env={**env, "TMPDIR": f"{self.root}/tmp"},
                                stdin=subprocess.DEVNULL, start_new_session=True, **how)

    def run(self, units, cache=None):
        """(status, stdout, stderr) of `blz run`, and the driver's line."""
        env = self.environment(units, cache)
        if os.path.exists(self.log):
            os.unlink(self.log)
        # restore_signals: a write past the limit is an error, as on a full disk, and not a signal.
        cap = None if self.limit is None else lambda: resource.setrlimit(resource.RLIMIT_FSIZE, (self.limit, self.limit))
        p = self.start(env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace", preexec_fn=cap, restore_signals=cap is None)
        try:
            out, err = p.communicate(timeout=self.patience)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
            # What it started has a group of its own, and may hold the pipes that are read here.
            for pid, _ in alive(self.root):
                with contextlib.suppress(ProcessLookupError):
                    os.kill(pid, signal.SIGKILL)
            out, err = p.communicate()
            self.why.append(f"it did not end in {self.patience} s")
        if not ended(p):
            self.why.append("it left a process running")
        # What a command of the driver's says of a file it does not find stands above the driver's own line.
        said = (self.read(self.log).decode().splitlines() if os.path.exists(self.log) else []) or ["no line in the log"]
        # (The object of the one unit, which the linker names, has another name in every build.)
        return (p.returncode, out, re.sub(r"\S*/user_output-\w+\.o", "user_output.o", err)), said[-1]

    def step(self, name, want=None, made=None, runtime=False, one=False, moved=False):
        """Build and run. `want`: the program's stdout, the one unit's when not given; `made`: the units the driver must
        have compiled; `runtime`: it must have compiled the runtime, or not; `one`: it must have left the program to the one unit, or not (None: either);
        `moved`: the build itself changes what it reads, so no build after it answers for it, and `want` does."""
        self.n += 1
        self.why = why = []
        got, said = self.run(True)
        self.said, ref = said, None
        if want is None or not (self.quick or moved):
            # The one unit's precompiled runtime is taken by size and time (tools/pch.sh), which these edits keep.
            shutil.rmtree(f"{self.home}/build/pch", ignore_errors=True)
            ref = self.run(False)[0]
        if want is not None and got[1] != want:
            why.append(f"it printed {got[1]!r}{got[2][-300:]!r}, not {want!r}")
        if ref is not None and ref != got:
            why.append(f"it says {got}, and the one unit {ref}")
        if one is not None and one != said.startswith("one unit"):
            why.append("built from units" if one else "not built from units")
        if not one and runtime is not None and said.endswith("; the runtime") != runtime:
            why.append("the runtime was not compiled again" if runtime else "the runtime was compiled again")
        if made is not None:
            m = re.search(r"compiled: (.*?)(; the runtime)?$", said)
            have = set() if m is None or m.group(1) == "nothing" else set(m.group(1).split(", "))
            if have != set(made):
                why.append(f"wanted {sorted(made) or 'nothing'} compiled")
        if not self.quick and not why and not one and not moved:
            then, said2 = self.run(True)
            if then == got:
                again = self.read(f"{self.home}/build/programs/{self.main}")
                empty = f"{self.root}/empty"
                shutil.rmtree(empty, ignore_errors=True)
                said3 = self.run(True, empty)[1]
                # (The one unit's program is another file, and `ref` answers for it.)
                if not (one is None and "one unit" in said2 + said3) and self.read(f"{self.home}/build/programs/{self.main}") != again:
                    why.append("the binary is not the one an empty cache gives")
        self.bad += bool(why)
        if why or not self.quick:
            print(f"{'FAIL' if why else 'ok  '} {name}: {said[:150]}" + "".join(f"\n       {w}" for w in why), flush=True)
        return got

    def edit(self, path, old, new):
        path = path if path.startswith("/") else f"{self.prog}/{path}"
        text = self.read(path).decode()
        if text.count(old) < 1:
            raise SystemExit(f"units_attack: {path} has no {old!r}")
        self.write(path, text.replace(old, new, 1))

    def same_stat(self, path, text):
        """Replace the bytes with as many, and set the times back: what a build that reads sizes and times cannot see."""
        st = os.stat(path)
        self.write(path, text)
        os.utime(path, ns=(st.st_atime_ns, st.st_mtime_ns))

    def files(self, pattern):
        return [f for f in sorted(glob.glob(f"{self.cache}/**", recursive=True)) if os.path.isfile(f) and re.search(pattern, f)]


def flip(b):
    k = len(b) // 2
    return b[:k] + bytes([b[k] ^ 1]) + b[k + 1:] if b else b


def keep_times(b, path, change):
    b.same_stat(path, change(b.read(path)))


# A script that starts clang is not what compiles, and nothing is kept for it (tools/pch.sh). Those here change what
# happens in the middle of a build from units, so they say of themselves that they are: where clang names its own
# file, they name theirs.
POSES = """case "$*" in *'-###'*) clang "$@" 2>&1 | sed "s#\\"[^\\" ]*\\" \\"-cc1\\" #\\"$0\\" \\"-cc1\\" #" >&2; exit 0 ;; esac
"""

# A C compiler that is clang but for one thing it does when it is asked for one kind of output.
WRAPPER = """#!/bin/sh
""" + POSES + """case " $* " in
%s
esac
exec clang "$@"
"""


def quick(b):
    """One step for each thing an object depends on, and for each check of the cache."""
    runtime, flags, ffi = f"{b.home}/lib/preamble.h", f"{b.home}/tools/cflags.sh", f"{b.home}/lib/preamble_user_ffi.h"
    cc = f"{b.root}/bin/mycc"
    base = b.read(runtime).decode()
    if base.count(MUL) != 1 or base.count(OWN) != 1 or base.count(RACE + "1") != 1:
        raise SystemExit("units_attack: lib/preamble.h does not have the lines this script edits")
    if RUN:
        # What the shell's driver compiled is in the same cache, and is not this one's to take.
        b.env = {"BLITZ_RUN": "shell"}
        b.run(True)
        b.env = {}
    b.step("first build", says(), made=ALL, runtime=True)
    if b.bad:
        return
    b.step("nothing changed", says(), made=[])
    b.edit("geo/shape.blz", "// The shapes.", "// The shapes.\n// a line")
    b.edit("geo/shape.blz", "return x + x", "return x + x + x")
    b.step("a generic's body, and a line above it", says(twice=63), made=["geo/shape.blz"])
    b.edit("geo/shape.blz", "return x + x + x", "return x + x")

    # What the C compiler reads of the environment and is not given: the one unit is.
    os.makedirs(f"{b.root}/hdr")
    for name, value in (("SOURCE_DATE_EPOCH", "0"), ("CPATH", "app"), ("CPATH", f"{b.root}/hdr"), ("C_INCLUDE_PATH", f"{b.root}/hdr"), ("LIBRARY_PATH", f"{b.root}/hdr"),
                        ("SDKROOT", f"{b.root}/hdr"), ("LD_LIBRARY_PATH", f"{b.root}/hdr")):
        b.env = {name: value}
        b.step(f"{name}={value} in the environment", says(), one=True)
    b.env = {}
    comes(b)
    foreign(b)

    # Files that are not there, in the folders where the runtime's headers are looked for; lib/ is the first of them.
    lib = f"{b.home}/lib"
    b.write(f"{lib}/limits.h", "#include_next <limits.h>\n")
    b.step("a header that hides one of the system's", says(), runtime=True)
    b.write(f"{lib}/bits/types.h", "#include_next <bits/types.h>\n")
    b.step("a folder that appears with one", says(), runtime=True)
    b.step("and nothing changed", says(), made=[])
    b.write(f"{lib}/bits/wordsize.h", "#include_next <bits/wordsize.h>\n")
    b.step("one that appears in that folder", says(), runtime=True)
    os.symlink(f"{b.root}/nowhere", f"{lib}/some")
    b.write(runtime, "#if __has_include(<some/more.h>)\n#define __blitz_more 1\n#else\n#define __blitz_more 0\n#endif\n" + base.replace(MUL, MUL + " + (a == 20 && b == 3 ? __blitz_more : 0)"))
    b.step("a folder that is a link to nowhere, and a runtime that asks for a header in it", says(), runtime=True)
    b.write(f"{b.root}/nowhere/more.h", "")
    b.step("what the link names appears", runtime=True)
    b.step("and is there still", runtime=False)
    shutil.rmtree(f"{lib}/bits")
    os.unlink(f"{lib}/limits.h")
    os.unlink(f"{lib}/some")
    b.write(runtime, base)
    b.step("all of them gone", says(), runtime=True)

    searched(b, runtime, base)

    # The runtime, each with its times kept: a function a unit holds
    # too, what the owner alone reads, and the file the units include besides.
    b.same_stat(runtime, base.replace(MUL, MUL + " + (a == 20 && b == 3)"))
    b.step("what the runtime makes 20 * 3", runtime=True)
    b.same_stat(runtime, base.replace(OWN, OWN.replace("__BLZ_STATE", "__BLZ_STATE __attribute__((used))"), 1))
    b.step("what only the runtime's owner reads", says(), runtime=True)
    b.same_stat(runtime, base)
    was = b.read(ffi)
    keep_times(b, ffi, lambda t: t.replace(b"// ", b"//~", 1))
    b.step("preamble_user_ffi.h with a text that is not the released one", says(), one=True)
    subprocess.run([sys.executable, f"{b.home}/tools/unit_names.py", b.home], check=True, stdout=subprocess.DEVNULL)
    b.step("and released with it", says(), runtime=True)
    b.write(ffi, was)
    subprocess.run([sys.executable, f"{b.home}/tools/unit_names.py", b.home], check=True, stdout=subprocess.DEVNULL)
    b.step("and with the first one", says(), runtime=True)

    # The flags, where no macro shows them, and the C compiler itself.
    b.edit(flags, "-fwrapv -ffp", "-fwrapv -fno-jump-tables -ffp")
    b.step("a flag no macro shows", says(), runtime=True)
    b.write(cc, WRAPPER % "*' -c '*) set -- \"$@\" ;;")
    os.chmod(cc, 0o755)
    b.env = {"PATH": f"{b.root}/bin:{os.environ['PATH']}", "BLITZ_CC": "mycc"}
    b.step("another C compiler", says(), runtime=None)
    keep_times(b, cc, lambda t: t.replace(b'set -- "$@"', b'set --  "$@"').replace(b"clang \"$@\"\n", b"clang \"$@\""))
    b.step("that one changed in place, its size and times kept", says(), runtime=True)

    # A file edited under the build: between the text an object is kept by and
    # its compile. The compiler is one script through them all, told what to
    # edit by a file nothing is kept by, so what a wrong build kept is found.
    user, now = b.read(ffi), f"{b.root}/now"
    b.write(cc, WRAPPER % f"""*' c-header '*) if [ -f {now}-runtime ]; then clang "$@"; sed -i 's/{RACE}1/{RACE}2/' {runtime}; exit 0; fi ;;
*' -include-pch '*)
    if [ -f {now}-user ]; then echo '#define SEEN 1' >> {ffi}; fi ;;""")
    b.write(f"{now}-runtime", "")
    b.step("the runtime edited while it is compiled", says(), one=True)
    os.unlink(f"{now}-runtime")
    b.write(runtime, base)
    b.step("and set back", says(), runtime=True)
    b.edit("geo/shape.blz", "return x + x", "return x + x + x")
    b.write(f"{now}-user", "")
    b.step("preamble_user_ffi.h edited while a unit is compiled", says(twice=63), one=True)
    os.unlink(f"{now}-user")
    b.write(ffi, user)
    b.step("and set back", says(twice=63), runtime=True)
    b.edit("geo/shape.blz", "return x + x + x", "return x + x")
    if shutil.which("gcc"):
        b.env = {"BLITZ_CC": "gcc"}
        b.step("gcc, which has no units", says(), one=True)
    b.env = {}
    b.step("clang again", says(), runtime=True)

    # The cache: each file it is read from, damaged, and entries that changed places.
    for pattern, what, made, again in ((r"/u/.*\.o$", "every object", ALL, False), (r"/rt\.o$", "the runtime's object", None, True),
                                       (r"/pch$", "the precompiled runtime", None, True), (r"/link$", "the linker's command line", None, True), (r"/rt-[^/]*/key$", "the runtime's key", None, True)):
        for f in b.files(pattern):
            b.write(f, flip(b.read(f)))
        b.step(f"{what}, a byte flipped", says(), made=made, runtime=again)
    objects = [f[:-2] for f in b.files(r"/u/[^/]*\.o$")]
    for ext in (".o", ".key", ".sum"):
        was = [b.read(o + ext) for o in objects]
        for k, o in enumerate(objects):
            b.write(o + ext, was[(k + 1) % len(was)])
    b.step("every entry is another's, whole", says(), made=ALL)
    os.chmod(b.cache, 0o777)
    b.step("a cache others may write", says(), one=True)
    os.chmod(b.cache, 0o700)

    # The room: what was used last stays.
    b.env = {"BLITZ_UNIT_CACHE_MB": "20"}
    b.edit(flags, "-fno-jump-tables ", "")
    b.edit(flags, "-fwrapv ", "-fwrapv -fno-plt ")
    b.step("a build past the cache's room", says(), runtime=True)
    size = sum(os.path.getsize(f) for f in b.files("."))
    if size > 20 << 20:
        b.bad += 1
        print(f"FAIL the cache holds {size >> 20} MB and was given 20")
    b.step("and what it made is still there", says(), made=[])
    b.env = {}
    moments(b)
    ahead(b)
    if RUN:
        alone(b)
        waiting(b)
    folders(b)
    named(b, base)


TINY = "#include <stdint.h>\n%s\nstatic inline int64_t tiny_value(void) { return VALUE; }\n"
LATE = '#include "search.h"\n#ifndef VALUE\n#define VALUE 1\n#endif\n'
BLOB = 'extern const unsigned char blob[] __asm__("blob");\n#define VALUE blob[0]\n'
ASKED = '#%s __has_include("late.h")\n#define VALUE 2\n#else\n#define VALUE 1\n#endif\n'
# C headers of a program's own, in the forms that a reader of their text took for something else: each was built from a
# kept unit after what it reads had changed. The header, what is there of the file that it reads, and what then is.
# (Without a search.h beside it, it reads the system's.)
FOREIGN = {
    "a comment that a #pragma mark does not begin": (b"#pragma mark inc/*.h\n" + LATE.encode() + b"/* */\n", "search.h", None, "#define VALUE 2\n"),
    "a comment that a #warning does not begin": (b"#warning use inc/*.h\n" + LATE.encode() + b"/* */\n", "search.h", None, "#define VALUE 2\n"),
    "a mark before the first line": (b"\xef\xbb\xbf" + LATE.encode(), "search.h", None, "#define VALUE 2\n"),
    "a byte 0 after the #": (b"#\0" + LATE.encode()[1:], "search.h", None, "#define VALUE 2\n"),
    "a file of the assembler's, asked for in capitals": (('__asm__(".pushsection .rodata\\n.globl blob\\nblob: .INCBIN \\"search.h\\"\\n.popsection");\n' + BLOB).encode(), "search.h", "\1", "\2"),
    "an asm in two parts": (('#define J(a, b) a##b\nJ(__as, m__)(".pushsection .rodata\\n.globl blob\\nblob: .inc" "bin \\"search.h\\"\\n.popsection");\n' + BLOB).encode(), "search.h", "\1", "\2"),
    "a macro named ifdef that asks for a file": (("#define ifdef __has_include\n" + (ASKED % "if").replace("__has_include", "ifdef")).encode(), "late.h", None, ""),
    "a file that a _Pragma asks for": (b'_Pragma("GCC dependency \\"search.h\\"")\n#define VALUE 1\n', "search.h", "", None),
}


# The program's malloc, hidden: the C library has its own.
HIDDEN = ("#include <string.h>\n#include <stdlib.h>\nextern void *__libc_malloc(size_t);\nstatic int asked;\n"
          "%svoid *malloc(size_t n) { asked++; return __libc_malloc(n); }%s\n"
          "static inline int64_t counted(void) { int n = asked; char *volatile c = strdup(\"x\"); return asked > n && c ? 1 : 2; }\n#define VALUE counted()")
# The same, but for what their program or what is linked with it takes from them. VALUE is 2 in the one unit.
TAKEN = {
    # The C library calls the program's malloc where the program shows it one.
    "a function that the C library looks for in the program":
        "#include <string.h>\n#include <stdlib.h>\nextern void *__libc_malloc(size_t);\nstatic int asked;\n"
        "void *malloc(size_t n) { asked++; return __libc_malloc(n); }\n"
        "static inline int64_t counted(void) { int n = asked; char *volatile c = strdup(\"x\"); return asked > n && c ? 2 : 1; }\n#define VALUE counted()",
    "a list that the linker puts together":
        "static int one_ __attribute__((section(\"tinylist\"), used)) = 1;\nstatic int two_ __attribute__((section(\"tinylist\"), used)) = 2;\n"
        "extern int __start_tinylist[] __attribute__((weak)), __stop_tinylist[] __attribute__((weak));\n#define VALUE (__stop_tinylist - __start_tinylist)",
    "a function that it hides, by a #pragma": HIDDEN % ("#pragma GCC visibility push(hidden)\n", "\n#pragma GCC visibility pop"),
    "a function that it hides, by an attribute": HIDDEN % ("__attribute__((visibility(\"hidden\"))) ", ""),
    "the name of the C file that includes it": "#include <string.h>\n#define VALUE (strcmp(__BASE_FILE__, \"<generated>\") ? 1 : 2)",
    "which of the two it is in": "#if defined(BLITZ_UNIT_PROGRAM) || defined(BLITZ_UNIT_RUNTIME)\n#define VALUE 1\n#else\n#define VALUE 2\n#endif",
    "a constructor, after those of the runtime":
        "#include <stdio.h>\n#include <stdio_ext.h>\nstatic int64_t tiny_seen;\n"
        "__attribute__((constructor)) static void tiny_early(void) { tiny_seen = __fbufsize(stdout) > 0 ? 2 : 1; }\n#define VALUE tiny_seen",
    # (Neither build has an attribute of its own around the header, which such a `pop` would end.)
    "an attribute that it puts on what follows, and takes off":
        "#pragma clang attribute push(__attribute__((annotate(\"tiny\"))), apply_to = function)\n#pragma clang attribute pop\n#define VALUE 2",
    "a function and a variable that are not static": "int64_t tiny_state = 1;\nint64_t tiny_next(void) { return ++tiny_state; }\n#define VALUE tiny_next()",
}
# And a name of the program's that the header says something of: whether C refuses it, in both. A function's is no name
# that a header can say (codegen_reach.blz), and a constant's is.
CLASHES = {
    "a function": ("static inline int same_(int a) { return a; }", False),
    "a function with the same parameters": ("static inline int64_t same_(int64_t a) { return a + 1; }", False),
    "a function of its own macros": ("static inline int64_t same_(int64_t a) { return a + 1; }\n#define visibility(x) unused\n#define __attribute__(x)", False),
    "a weak function of its symbol": ("__attribute__((weak)) int64_t other(int64_t a) __asm__(\"same_\");\n__attribute__((weak)) int64_t other(int64_t a) { return a + 500; }", False),
    "a declaration alone": ("int64_t same_(int64_t a);", False),
    "a symbol": ("#pragma redefine_extname same_ tiny_same\nint64_t tiny_same(int64_t a) { return a + 500; }", False),
    "what is weak": ("#pragma weak same_", False),
    "a definition of the assembler's": ('__asm__(".weak same_\\nsame_: ret");', False),
    "a word of the assembler's": ('__asm__(".weak same_");', False),
    "a constant": ("enum { SAME = 5 };", True),
    "a macro, which ends with the header": ("#define same_ 7\n#define SAME 8", False),
}
# A program that links libraries of its own: what its header says, what each library is made of, and what the program
# prints (None: the one unit doesn't link either).
OF_ITS_OWN = {
    "a shared library that looks for a function by the name of one of the program's":
        ("int64_t tiny_ask(int64_t);\n#define VALUE tiny_ask(7)",
         {"tinya.so": ["extern int64_t same_(int64_t) __attribute__((weak));\nint64_t tiny_ask(int64_t a) { return same_ ? same_(a) : 1000; }"], "tinyb.so": ["int tiny_b;"]}, 1000),
    "two shared libraries that have one name":
        ("int64_t tiny_one(void), tiny_two(void);\n#define VALUE tiny_one() * 100 + tiny_two()",
         {"tinya.so": ["int64_t tiny_base(void) { return 1; }\nint64_t tiny_one(void) { return tiny_base(); }"],
          "tinyb.so": ["int64_t tiny_base(void) { return 50; }\nint64_t tiny_two(void) { return tiny_base(); }"]}, 101),
    "a shared library that only a weak name asks for":
        ("extern int64_t tiny_two(void) __attribute__((weak));\n#define VALUE (tiny_two ? tiny_two() : 1000)",
         {"tinya.so": ["int tiny_a;"], "tinyb.so": ["int64_t tiny_two(void) { return 9; }"]}, 9),
    "a shared library that needs what an archive has":
        ("int64_t tiny_one(void);\n#define VALUE tiny_one()",
         {"tinya.so": ["int64_t tiny_base(void);\nint64_t tiny_one(void) { return tiny_base(); }"], "tinyb.a": ["int64_t tiny_base(void) { return 5; }"]}, 5),
    "a linker's script in the place of a shared library":
        ("int64_t tiny_one(void);\n#define VALUE tiny_one()",
         {"tinyc.so": ["int64_t tiny_one(void) { return 5; }"], "tinya.so": "INPUT(-ltinyc)\n", "tinyb.so": ["int tiny_b;"]}, 5),
    "a shared library that is a link to the file of a version":
        ("int64_t tiny_one(void);\n#define VALUE tiny_one()",
         {"tinya.so.1": ["int64_t tiny_one(void) { return 5; }"], "tinya.so": "-> tinya.so.1", "tinyb.so": ["int tiny_b;"]}, 5),
    "a shared library that has the file of a version alone":
        ("int64_t tiny_one(void);\n#define VALUE tiny_one()",
         {"tinya.so.1": ["int64_t tiny_one(void) { return 5; }"], "tinyb.so": ["int tiny_b;"]}, None),
    "two archives that have one name":
        ("int64_t tiny_one(void), tiny_two(void);\n#define VALUE tiny_one() + tiny_two()",
         {"tinya.a": ["int64_t tiny_one(void) { return 1; }", "int64_t tiny_base(void) { return 30; }"],
          "tinyb.a": ["int64_t tiny_base(void);\nint64_t tiny_two(void) { return tiny_base(); }", "int64_t tiny_base(void) { return 77; }"]}, 78),
    "a common variable that an archive gives a value":
        ("__attribute__((common)) int64_t tiny_x;\n#define VALUE tiny_x", {"tinya.a": ["int64_t tiny_x = 7;"], "tinyb.a": ["int tiny_b;"]}, 7),
    "a shared library whose own library looks for a function by the name of one of the program's":
        ("int64_t tiny_ask(int64_t);\n#define VALUE tiny_ask(7)",
         {"tinyc.so": ["extern int64_t same_(int64_t) __attribute__((weak));\nint64_t tiny_base(int64_t a) { return same_ ? same_(a) : 1000; }"],
          "tinya.so": ["int64_t tiny_base(int64_t);\nint64_t tiny_ask(int64_t a) { return tiny_base(a); }", "needs tinyc"]}, 1000),
    "a shared library whose own library has a function by the name of one of the program's":
        ("int64_t tiny_ask(int64_t);\n#define VALUE tiny_ask(7)",
         {"tinyc.so": ["int64_t same_(int64_t a) { return a + 7000; }\nint64_t tiny_base(int64_t a) { return same_(a); }"],
          "tinya.so": ["int64_t tiny_base(int64_t);\nint64_t tiny_ask(int64_t a) { return tiny_base(a); }", "needs tinyc"]}, 7007),
    "a shared library whose own library lacks a function":
        ("int64_t tiny_ask(int64_t);\n#define VALUE tiny_ask(7)",
         {"tinyc.so": ["int64_t tiny_nowhere(int64_t);\nint64_t tiny_base(int64_t a) { return a > 100 ? tiny_nowhere(a) : a; }"],
          "tinya.so": ["int64_t tiny_base(int64_t);\nint64_t tiny_ask(int64_t a) { return tiny_base(a); }", "needs tinyc"]}, None),
    "a common variable that a shared library gives a value":
        ("__attribute__((common)) int64_t tiny_x;\nint64_t tiny_one(void);\n#define VALUE (tiny_one() * 0 + tiny_x)",
         {"tinya.so": ["int64_t tiny_x = 77;\nint64_t tiny_one(void) { return tiny_x; }"]}, 77),
    "an archive that needs one before it":
        ("int64_t tiny_two(void);\n#define VALUE tiny_two()",
         {"tinya.a": ["int64_t tiny_base(void) { return 7; }"], "tinyb.a": ["int64_t tiny_base(void);\nint64_t tiny_two(void) { return tiny_base(); }"]}, None),
    "a library that has the symbol that a #pragma gives a name of the program's":
        ("#pragma redefine_extname same_ tiny_same\n#define VALUE 1", {"tinya.a": ["int64_t tiny_same(int64_t a) { return a + 500; }"], "tinyb.a": ["int tiny_b;"]}, 1),
    "a library that only a #pragma names":
        ("#pragma comment(lib, \"tinyc\")\nint64_t tiny_ask(int64_t);\n#define VALUE tiny_ask(7)", {"tinyc.a": ["int64_t tiny_ask(int64_t a) { return a; }"]}, None),
}


def foreign(b):
    """A program that binds a C header: the unit that includes it is compiled in every build and never kept, whatever
    the header says, and no other is compiled for it."""
    b.main = "bound"
    tiny, only = f"{b.prog}/app/tiny.h", {"(extern)"}

    def header(text):
        b.write(tiny, TINY % text)

    header("#define VALUE 1")
    b.step("a program with a C header", "twice 42 tiny 1\n", runtime=None)
    b.step("and nothing changed", "twice 42 tiny 1\n", made=only)
    for what, (text, name, first, then) in FOREIGN.items():
        head, _, tail = TINY.partition("%s")
        b.write(tiny, head.encode() + text + tail.encode() if not text.startswith(b"\xef") else text + (head + tail).encode())
        # (An assembler's file is looked for where the C compiler runs, which is where `blz` was started.)
        places = [f"{b.prog}/app/{name}", f"{b.prog}/{name}"]
        for when, is_there in (("first", first), ("then", then)):
            for path in places:
                if is_there is not None:
                    b.write(path, is_there)
                elif os.path.exists(path):
                    os.unlink(path)
            # (Without its file the last of them reads the system's, as the one unit does.)
            lacks = is_there is None and first is not None
            b.step(f"{what}, {when}", None if lacks else f"twice 42 tiny {2 if when == 'then' else 1}\n", made=only)
        for path in places:
            if os.path.exists(path):
                os.unlink(path)
    # The header alone is edited, and then one that it includes: as many bytes, and the times set back.
    header("#define VALUE 1")
    b.step("a C header", "twice 42 tiny 1\n", made=only)
    keep_times(b, tiny, lambda t: t.replace(b"VALUE 1", b"VALUE 2"))
    b.step("of the same size and date", "twice 42 tiny 2\n", made=only)
    header('#include "inner/more.h"')
    b.write(f"{b.prog}/app/inner/more.h", '#include "last.h"\n')
    b.write(f"{b.prog}/app/inner/last.h", "#define VALUE 1\n")
    b.step("a C header by way of two others", "twice 42 tiny 1\n", made=only)
    keep_times(b, f"{b.prog}/app/inner/last.h", lambda t: t.replace(b"VALUE 1", b"VALUE 2"))
    b.step("the last of them, of the same size and date", "twice 42 tiny 2\n", made=only)
    shutil.rmtree(f"{b.prog}/app/inner")
    for what, text in TAKEN.items():
        header(text)
        b.step(what, "twice 42 tiny 2\n", made=only)
        same_tables(b, what)
    header("#pragma clang attribute pop\n#pragma clang attribute push(__attribute__((annotate(\"tiny\"))), apply_to = function)\n#define VALUE 2")
    b.step("a pop of an attribute that nobody put", one=True)
    # A macro in the place of the function: under a name of the binding's own the line is the binding's, and else the call's.
    for name, line in (("tiny_line", 4), ("tiny_value", 5)):
        b.write(tiny, f"#include <stdint.h>\n#define {name}() ((int64_t)__LINE__)\n")
        b.write(f"{b.prog}/app/tiny.blz", FILES["app/tiny.blz"].replace('"tiny.h"', f'"tiny.h", symbol: "{name}"').replace("pub fn", "\n\npub fn"))
        b.step(f"a macro that writes its line, by {name}", f"twice 42 tiny {line}\n", made=None)
        same_tables(b, name)
    b.write(f"{b.prog}/app/tiny.blz", FILES["app/tiny.blz"])
    # What the linker warns of is said in both; the objects that it names are not the same files.
    header("#include <stdio.h>\n#define VALUE (tmpnam(NULL) ? 2 : 1)")
    b.n += 1
    warned = [(got[1], sorted(re.findall(r"warning: .*", got[2])), said.startswith("one unit")) for got, said in (b.run(True), b.run(False))]
    if warned[0][:2] != warned[1][:2] or not warned[0][1] or warned[0][2]:
        b.bad += 1
        print(f"FAIL a function that the linker warns of: {warned[0]}, and the one unit {warned[1]}")
    # An edit of the program's own compiles its unit and the bindings', and an error in the header nothing for good.
    header("#define VALUE 1")
    b.edit("geo/shape.blz", "return x + x", "return x + x + x")
    # (To ask how many compiles the machine has room for is 23 processes: two start without it.)
    fanout, asked = f"{b.home}/tools/fanout.sh", f"{b.root}/asked"
    was = b.read(fanout)
    b.write(fanout, f": > {asked}\n".encode() + was)
    b.step("an edit of another file", "twice 63 tiny 1\n", made=only | {"geo/shape.blz"})
    # (The whole form builds it from an empty cache as well, which asks.)
    if b.quick and os.path.exists(asked):
        b.bad += 1
        print("FAIL an edit asked how many compiles the machine has room for")
    b.write(fanout, was)
    b.edit("geo/shape.blz", "return x + x + x", "return x + x")
    header("#define VALUE 1 +")
    b.step("a C header with an error", one=True)
    header("#define VALUE 1")
    b.step("and without it", "twice 42 tiny 1\n", made=only, runtime=False)
    shutil.rmtree(b.cache)
    header("#define VALUE 1 +")
    b.step("one with an error, and nothing kept", one=True)
    header("#define VALUE 1")
    b.step("the runtime was, by that build", "twice 42 tiny 1\n", runtime=False)
    # A precompiled runtime that clang does not take, whose sums are its own: found once, and made again.
    for pch in b.files(r"/pch$"):
        b.write(pch, b.read(pch)[:4096])
        sums = f"{os.path.dirname(pch)}/sums"
        lines = b.read(sums).decode().split("\n")
        b.write(sums, "\n".join(lines[:1] + [hashlib.sha256(b.read(pch)).hexdigest()] + lines[2:]))
    b.step("a precompiled runtime that clang does not take", "twice 42 tiny 1\n", one=True)
    b.step("and another", "twice 42 tiny 1\n", runtime=True)
    # A folder of the environment's, where the header finds another.
    header("#include <more.h>")
    b.write(f"{b.root}/hdr/more.h", "#define VALUE 2\n")
    b.env = {**b.env, "CPATH": f"{b.root}/hdr"}
    b.step("a C header that CPATH finds", "twice 42 tiny 2\n", one=True)
    del b.env["CPATH"]
    os.unlink(f"{b.root}/hdr/more.h")
    header("#define VALUE 1")
    bound = b.read(f"{b.prog}/bound.blz").decode()
    b.write(f"{b.prog}/bound.blz", "const SAME: i64 = 3\nfn same_(a: i64) -> i64\n    return a * SAME\nend\n" + bound.replace("twice(21)", "twice<i64>(same_(7))"))
    for what, (text, refused) in CLASHES.items():
        header(f"{text}\n#define VALUE 1")
        b.step(f"a name of the program's that its C header gives to {what}", "twice 42 tiny 1\n" if refused is False else None, one=refused)
    # (A bound name that is not static is one the linker knows, so the libraries below may ask for it.)
    linked(b, header)
    b.write(f"{b.prog}/bound.blz", bound)
    # A macro of a word that only the units' own C writes there. It reads a file that its grant names.
    header("#define extern static\n#define VALUE 1")
    b.edit("bound.blz", "import", f'allow stdio, unsafe, fs path("{b.prog}/app/*")\nimport')
    b.edit("bound.blz", "performs stdio, unsafe\n", "performs stdio, unsafe, fs\n")
    b.edit("bound.blz", "tiny {tiny_value()}", f'tiny {{tiny_value()}} {{File.exists(ambient, "{b.prog}/app/tiny.h") ?? false}}')
    b.step("a C header with a macro of a word of C's", "twice 42 tiny 1 true\n")
    b.write(f"{b.prog}/bound.blz", bound)
    halted(b, header)
    header("#define VALUE 1")
    handed(b, "a C header in another unit", f'f="$BLITZ_UNITS_DIR/u0.c"; [ ! -f "$f" ] || echo \'#include "{tiny}"\' >> "$f"', one=True, want="twice 42 tiny 1\n")
    if "the program includes" not in b.said:
        b.bad += 1
        print(f"FAIL a C header in another unit: {b.said!r} is not why it is one unit")
    # One of the system's, by a program with nothing else.
    b.edit("app/tiny.blz", 'header: "tiny.h"', 'header: "<stdlib.h>", symbol: "rand"')
    b.edit("bound.blz", "tiny {tiny_value()}", "tiny {tiny_value() * 0}")
    b.step("a header of the system's", "twice 42 tiny 0\n", runtime=False)
    b.step("and nothing changed since", "twice 42 tiny 0\n", made=only)
    b.write(f"{b.prog}/app/tiny.blz", FILES["app/tiny.blz"])
    b.write(f"{b.prog}/bound.blz", FILES["bound.blz"])
    b.main = "main"
    b.step("the program without one", says(), runtime=False)


def tables(program):
    """What others see of a program: the libraries that it asks for, the names that it and they look for in one another, and
    its constructors, each in its order."""
    def says_of(*words):
        return subprocess.run([*words, program], capture_output=True, text=True, errors="replace", check=True).stdout

    at = {int(where, 16): name for where, name in re.findall(r"^([0-9a-f]+) [tTwW] (\S+)$", says_of("nm"), re.M)}
    first = re.search(r"\.init_array\s+INIT_ARRAY\s+([0-9a-f]+) [0-9a-f]+ ([0-9a-f]+)", says_of("readelf", "-SW"))
    start, size = (int(x, 16) for x in first.groups())
    early = sorted((int(where, 16), int(to, 16)) for where, to in re.findall(r"^([0-9a-f]+)\s+[0-9a-f]+\s+R_\w+_RELATIVE\s+([0-9a-f]+)$", says_of("readelf", "-rW"), re.M))
    early = [at.get(to, hex(to)) for where, to in early if start <= where < start + size]
    if len(early) * 8 != size:
        raise SystemExit(f"units_attack: {len(early)} constructors are read of the {size // 8} of {program}")
    return {"the libraries that it asks for": re.findall(r"NEEDED.*\[(.*)\]", says_of("readelf", "-dW")),
            "its dynamic symbols": sorted(line.split(None, 1)[1] if line.startswith("0") else line.strip() for line in says_of("nm", "-D").splitlines()),
            "its constructors": early}


def same_tables(b, what):
    """The two builds of the program that stands there have the same tables: a difference that no step names shows here."""
    found = []
    for units in (True, False):
        b.run(units)
        found.append(tables(f"{b.home}/build/programs/{b.main}"))
    why = [f"{of}: {here}, and in the one unit {found[1][of]}" for of, here in found[0].items() if here != found[1][of]]
    b.bad += bool(why)
    if why or not b.quick:
        print(f"{'FAIL' if why else 'ok  '} {what}, its tables: {'; '.join(why) or 'the same'}", flush=True)


def linked(b, header):
    """A program with libraries of its own, which are where only this C compiler looks: a copy of clang has the folder of
    its runtime beside it."""
    cc, real = f"{b.root}/cc/bin/clang", os.path.realpath(shutil.which("clang"))

    def says_of(*words):
        return subprocess.run([*words], capture_output=True, text=True, errors="replace", check=True).stdout.strip()

    os.makedirs(os.path.dirname(cc))
    shutil.copy(real, cc)
    folder = f"{says_of(cc, '-print-resource-dir')}/lib/{says_of(cc, '-print-target-triple')}"
    os.makedirs(folder)
    os.symlink(f"{says_of(real, '-print-resource-dir')}/include", f"{says_of(cc, '-print-resource-dir')}/include")
    b.env = {"BLITZ_CC": cc}
    header("#define VALUE 1")
    b.step("a C compiler with libraries beside it", "twice 42 tiny 1\n", runtime=True)
    # Every program of the system's but a linker: clang links by `ld`, and says so where there is none. What a kept build
    # is linked by has another name, which is no answer for a program that binds C.
    path = f"{b.root}/cc/path"
    os.makedirs(path)
    os.makedirs(f"{b.root}/cc/lld")
    for folder_of in os.environ["PATH"].split(":"):
        for name in os.listdir(folder_of) if os.path.isdir(folder_of) else []:
            if not re.fullmatch(r"(.*-)?ld(\.(bfd|gold))?|mold|clang.*", name) and os.access(f"{folder_of}/{name}", os.X_OK) and not os.path.lexists(f"{path}/{name}"):
                os.symlink(f"{folder_of}/{name}", f"{path}/{name}")
    if shutil.which("ld.lld"):
        os.symlink(shutil.which("ld.lld"), f"{b.root}/cc/lld/ld")
    b.env["PATH"] = path
    if b.step("a system with no `ld`", one=True, runtime=None)[0] == 0 or "do not link" not in b.said:
        b.bad += 1
        print(f"FAIL a system with no `ld`: not refused, or not by the linker: {b.said}")
    del b.env["PATH"]
    for what, (text, libraries, want) in OF_ITS_OWN.items():
        for name, parts in libraries.items():
            if isinstance(parts, str):
                if parts.startswith("-> "):
                    os.symlink(f"lib{parts[3:]}", f"{folder}/lib{name}")
                else:
                    b.write(f"{folder}/lib{name}", parts)
                continue
            made = []
            own = [f"{folder}/lib{part[6:]}.so" for part in parts if part.startswith("needs ")]
            for k, part in enumerate(part for part in parts if not part.startswith("needs ")):
                b.write(f"{b.root}/lib/{name}.{k}.c", f"#include <stdint.h>\n{part}\n")
                made.append(f"{b.root}/lib/{name}.{k}.o")
                says_of("clang", "-fPIC", "-c", f"{b.root}/lib/{name}.{k}.c", "-o", made[-1])
            file = f"{folder}/lib{name}"
            says_of(*(["ar", "rcs", file] if name.endswith(".a") else ["clang", "-shared", f"-Wl,-soname,{file}", "-o", file]), *made, *own)
        header(text)
        links = "".join(f'@extern(header: "tiny.h", link: "{lib}", symbol: "tiny_value")\npub fn {lib}() -> i64 performs unsafe\nend\n' for lib in ("tinya", "tinyb") if any(name.startswith(lib) for name in libraries))
        b.write(f"{b.prog}/app/tiny.blz", FILES["app/tiny.blz"] + links)
        whole = want is None
        b.step(what, None if want is None else f"twice 42 tiny {want}\n", made=None if whole else {"(extern)"}, one=whole)
        if not whole:
            same_tables(b, what)
        if what == "two archives that have one name" and shutil.which("ld.lld"):
            # Where the system's `ld` is another linker, it is the one of both.
            b.env["PATH"] = f"{b.root}/cc/lld:{path}"
            b.step(f"{what}, and an `ld` that is lld", runtime=None)
            same_tables(b, f"{what}, and an `ld` that is lld")
            del b.env["PATH"]
        for name in libraries:
            os.unlink(f"{folder}/lib{name}")
    b.write(f"{b.prog}/app/tiny.blz", FILES["app/tiny.blz"])
    b.env = {}


def halted(b, header):
    """A build of one compile at a time whose C header waits for a file: no other compile is beside that one, and the
    build that is stopped, it alone, takes it along."""
    def compiles():
        return [what for _, what in alive(b.root) if " -include-pch " in what and " -o " in what]

    late = f"{b.prog}/app/late.h"
    os.mkfifo(late)
    # (By a macro, so that blitzc, which reads what a header includes, does not wait for it too.)
    header('#define LATE "late.h"\n#include LATE\n#define VALUE 1')
    # A unit beside it whose compile is long enough to be seen.
    # (`main` is in the unit of the C headers itself, since it calls one.)
    long = "    mut n: i64 = 0\n" + "    n = n + 1\n" * 4000
    b.edit("geo/shape.blz", "    return x + x", long + "    return x + x")
    b.n += 1
    p = b.start({**b.environment(True), "BLZ_UNITS_JOBS": "1"}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    until, end, why = time.monotonic() + LIMIT, None, []
    while end is None and p.poll() is None and time.monotonic() < until:
        time.sleep(0.01)
        with contextlib.suppress(OSError):  # ENXIO: nobody reads it yet
            end = os.open(late, os.O_WRONLY | os.O_NONBLOCK)
    if end is None:
        why.append("the C header was not read")
    else:
        most, until = 0, time.monotonic() + 0.5
        while time.monotonic() < until:
            most = max(most, len(compiles()))
        if most != 1:
            why.append(f"{most} compiles at once, and one was allowed")
        os.kill(p.pid, signal.SIGTERM)
        with contextlib.suppress(subprocess.TimeoutExpired):
            p.wait(20)
        time.sleep(0.2)
        if p.poll() is None or compiles():
            why.append("a compile went on after the build was stopped")
        os.close(end)
    if not ended(p) and not why:
        why.append("it left a process running")
    os.unlink(late)
    b.bad += bool(why)
    if why or not b.quick:
        print(f"{'FAIL' if why else 'ok  '} a C header that waits: {', '.join(why) or 'stopped with its build'}", flush=True)
    b.edit("geo/shape.blz", long, "")
    header("#define VALUE 1")
    b.step("and one that does not", "twice 42 tiny 1\n", made={"(extern)"})


def named(b, base):
    """One script by two names, which compiles by the name it is called by and answers `-###` the same by both: the name
    that was asked for is in the key, or the second is given the first one's runtime."""
    runtime, real = f"{b.home}/lib/preamble.h", f"{b.root}/names/real"
    b.write(real, """#!/bin/bash
me=$(readlink -f "$0"); add=()
case "${0##*/}" in two) add=(-DBY_NAME=1) ;; esac
case "$*" in *'-###'*) clang "$@" 2>&1 | sed "s#\\"[^\\" ]*\\" \\"-cc1\\" #\\"$me\\" \\"-cc1\\" #" >&2; exit 0 ;; esac
exec clang "${add[@]}" "$@"
""")
    os.chmod(real, 0o755)
    b.write(runtime, "#ifndef BY_NAME\n#define BY_NAME 0\n#endif\n" + base.replace(MUL, MUL + " + (a == 20 && b == 3 ? BY_NAME : 0)"))
    before, got = b.env, []
    for name in ("one", "two"):
        os.symlink("real", f"{b.root}/names/{name}")
        b.env = {**before, "PATH": f"{b.root}/names:{os.environ['PATH']}", "BLITZ_CC": name}
        got.append(b.step(f"a C compiler that goes by its name, called {name}", runtime=True))
    if got[0][1] != says() or got[1] == got[0]:
        b.bad += 1
        print(f"FAIL the two names do not compile two programs: {got}")
    b.env = before
    b.write(runtime, base)


def comes(b):
    """A toolchain that is not as it comes: a file of flags, which is no part of any key, and a linker's line that is another."""
    cc, more, flags = f"{b.root}/bin/ownway", f"{b.root}/more.o", f"{b.root}/own.cfg"
    b.write(cc, f"""#!/bin/bash
all=" $* "; add=()
[ ! -f {flags} ] || add+=(--config={flags})
case "$all" in *' -c '* | *' c-header '* | *' -cc1 '*) ;; *) [ ! -f {more} ] || add+=({more}) ;; esac
""" + POSES.replace('"$@"', '"$@" "${add[@]}"') + """exec clang "$@" "${add[@]}"
""")
    os.chmod(cc, 0o755)

    def speaks(word):
        """C that says `word` before the program begins."""
        return f'long write(int, const void *, unsigned long);\nstatic void __attribute__((constructor)) speaks_(void) {{ (void)!write(1, "{word}\\n", {len(word) + 1}); }}\n'

    before = b.env
    b.env = {**before, "PATH": f"{b.root}/bin:{os.environ['PATH']}", "BLITZ_CC": "ownway"}
    b.step("a C compiler that has a way of its own", says(), runtime=None)
    b.write(f"{b.root}/more.c", speaks("linked"))
    subprocess.run(["clang", "-c", f"{b.root}/more.c", "-o", more], check=True)
    if "linked" not in b.step("whose linker's line has one more file", runtime=None)[1]:
        b.bad += 1
        print("FAIL the file that the linker's line has is not in the program")
    os.unlink(more)
    b.step("and has not", says(), runtime=None)
    for word in ("one", "two"):
        b.write(f"{b.root}/own.h", speaks(word))
        b.write(flags, f"-include {b.root}/own.h\n")
        if f"{word}\n" not in b.step(f"a file of flags that includes {word}", one=True)[1]:
            b.bad += 1
            print(f"FAIL the program is not the one with {word}")
    os.unlink(flags)
    b.step("and no such file", says(), runtime=None)
    # A script that adds what a variable says, and does not say so: another program for each text, and one more way to
    # ask, where the script finds the compiler by the name that it has itself.
    for name, find in (("clang", f"exec {shutil.which('clang')}"), ("gcc", "PATH=${PATH#*:}; exec gcc")):
        if not shutil.which(name):
            continue
        b.write(f"{b.root}/adds/{name}", f'#!/bin/sh\n{find} $MY_FLAGS "$@"\n')
        os.chmod(f"{b.root}/adds/{name}", 0o755)
        for word in ("three", "four"):
            b.write(f"{b.root}/{word}.h", speaks(word))
            b.env = {**before, "PATH": f"{b.root}/adds:{os.environ['PATH']}", "BLITZ_CC": name, "MY_FLAGS": f"-include {b.root}/{word}.h"}
            # (Twice from what the one unit keeps: a step that compares with it takes that away first.)
            for units in (True, False):
                b.n += 1
                got, said = b.run(units)
                if f"{word}\n" not in got[1] or units and not said.startswith("one unit"):
                    b.bad += 1
                    print(f"FAIL a script called {name} that adds {word}, {'with' if units else 'without'} units: {got}, {said}")
    b.env = before


def searched(b, runtime, base):
    """The folders where headers are looked for: one that is not there yet, links and a loop of them, and changes while clang runs."""
    env, cc, now, far, swap = dict(b.env), f"{b.root}/bin/seeks", f"{b.root}/seeks-do", f"{b.root}/far", f"{b.root}/swap"
    # Two folders more to look in, neither there, and a script to run once a runtime was compiled.
    b.write(cc, "#!/bin/sh\n" + POSES.replace('"$@"', f'-isystem {b.root}/absent -isystem {swap} "$@"') + f"""clang -isystem {b.root}/absent -isystem {swap} "$@" || exit
case " $* " in *' -### '*) ;; *' c-header '*) if [ -f {now} ]; then . {now}; rm {now}; fi ;; esac
""")
    os.chmod(cc, 0o755)
    b.env = {**env, "PATH": f"{b.root}/bin:{os.environ['PATH']}", "BLITZ_CC": "seeks"}
    # (At that area the program reads one past the end, and stops.)
    turn, found = [0], says(area=79).replace("at 4\n", "")

    def asks(header):
        # A text that no build had: its runtime is compiled.
        turn[0] += 1
        b.write(runtime, f"// {turn[0]}\n#if __has_include(<{header}>)\n#define __blitz_more 1\n#else\n#define __blitz_more 0\n#endif\n"
                + base.replace(MUL, MUL + " + (a == 20 && b == 3 ? __blitz_more : 0)"))

    def meanwhile(name, header, script, then):
        asks(header)
        b.write(now, script + "\n")
        b.step(f"{name}, while clang runs", one=True)
        if os.path.exists(now):
            b.bad += 1
            print(f"FAIL {name}: nothing was changed while clang ran")
        b.step("and after it", then, runtime=True)

    asks("late.h")
    b.step("a runtime that asks for a header in a folder that is not there", says(), runtime=True)
    b.write(f"{b.root}/absent/late.h", "")
    b.step("the folder is made", found, runtime=True)
    shutil.rmtree(f"{b.root}/absent")
    b.step("and is gone", says(), runtime=None)
    b.write(f"{b.root}/absent", "")
    b.step("a file where the folder was", says(), runtime=None)
    os.unlink(f"{b.root}/absent")

    os.makedirs(f"{far}/deep")
    os.symlink(far, f"{b.home}/lib/linked")
    os.symlink(far, f"{far}/deep/back")
    os.symlink("itself", f"{far}/itself")
    asks("linked/deep/late.h")
    b.step("a folder behind a link, with links that lead back", says(), runtime=True)
    b.step("and nothing changed", says(), made=[])
    b.write(f"{far}/deep/late.h", "")
    b.step("a file in it", found, runtime=True)
    b.write(f"{b.root}/one.h", "")
    os.symlink(f"{b.root}/one.h", f"{far}/one.h")
    asks("linked/one.h")
    b.step("a header that is a link", found, runtime=True)
    os.unlink(f"{b.root}/one.h")
    b.step("and leads nowhere now", says(), runtime=True)

    os.unlink(f"{far}/deep/late.h")
    meanwhile("a file more behind a link", "linked/deep/late.h", f": > {far}/deep/late.h", found)
    meanwhile("a folder that is made", "late.h", f"mkdir {b.root}/absent; : > {b.root}/absent/late.h", found)
    meanwhile("a folder that is gone", "late.h", f"rm -r {b.root}/absent", says())
    # What a link leads to now is older than the build, and so no date tells.
    os.makedirs(f"{b.root}/old1")
    b.write(f"{b.root}/old2/late.h", "")
    os.symlink(f"{b.root}/old1", swap)
    meanwhile("a link that leads elsewhere", "late.h", f"ln -sfn {b.root}/old2 {swap}", found)

    # A header that clang has read is in no state of a folder: its date alone tells. (clang asks for the size of
    # what a precompiled header was made from. Written over and never cut, since another clang may be reading the file.)
    new = f"{b.root}/edited.h"
    meanwhile("a header's text of the same size", "nowhere.h", f"sed 's/__blitz_more 0/__blitz_more 1/' {runtime} > {new}; dd if={new} of={runtime} conv=notrunc 2> /dev/null", found)

    os.unlink(swap)
    os.unlink(f"{b.home}/lib/linked")
    shutil.rmtree(far)
    b.write(runtime, base)
    b.env = env
    b.step("the folders as they were", says(), runtime=None)


def alone(b):
    """What is asked of build/blz_run alone: a place that cannot be looked at, and what it hands on to the programs that it starts."""
    before, seen = dict(b.env), f"{b.root}/seen"
    b.step("nothing changed since", says(), runtime=None)
    # clang does not compile then, so an object of the cache would be another answer than the one unit's.
    os.makedirs(f"{b.home}/lib/shut/in")
    b.step("two folders more", says(), runtime=True)
    os.chmod(f"{b.home}/lib/shut", 0)
    said = b.run(True)[1]
    os.chmod(f"{b.home}/lib/shut", 0o755)
    if said.endswith("compiled: nothing"):
        b.bad += 1
        print(f"FAIL a folder of headers that nobody may look into was read as an empty one: {said}")
    shutil.rmtree(f"{b.home}/lib/shut")
    b.step("and as it was", says(), runtime=True)
    # The same where nothing else that is looked at says that it changed: a link's folder, and nobody asks about the one above.
    os.makedirs(f"{b.root}/closed")
    os.symlink(f"{b.root}/closed/in", f"{b.home}/lib/leads")
    b.step("a link to a folder that is missing", says(), runtime=True)
    b.write(f"{b.root}/closed/in/late.h", "")
    os.chmod(f"{b.root}/closed", 0)
    said = b.run(True)[1]
    os.chmod(f"{b.root}/closed", 0o755)
    if said.endswith("compiled: nothing"):
        b.bad += 1
        print(f"FAIL a folder that nobody may ask about was read as one that is not there: {said}")
    os.unlink(f"{b.home}/lib/leads")
    b.step("and without it", says(), runtime=None)
    b.write(f"{b.root}/bin/mycc", f"#!/bin/sh\n{POSES}grep -E '^(NoNewPrivs|Seccomp|Seccomp_filters):' /proc/self/status > {seen}\nexec clang \"$@\"\n")
    b.env = {**before, "PATH": f"{b.root}/bin:{os.environ['PATH']}", "BLITZ_CC": "mycc"}
    b.step("a C compiler that says what it inherits", says(), runtime=None)
    # (A container has a filter of its own, and this script is under it too.)
    held = b.read(seen).decode().splitlines()
    own = [line for line in b.read("/proc/self/status").decode().splitlines() if line.startswith(("NoNewPrivs:", "Seccomp:", "Seccomp_filters:"))]
    if not own or held != own:
        b.bad += 1
        print(f"FAIL what the driver starts inherits {held}, and was given {own}")
    # The linker's line is run by the text whose sum was compared, so one put in its place is never run: here it is
    # clang itself that names a linker which makes nothing.
    for name, text in (("idle", "#!/bin/sh\nexit 0\n"), ("idlecc", IDLE_LINK.format(root=b.root, another=ANOTHER.format(home=b.home)))):
        b.write(f"{b.root}/bin/{name}", text)
        os.chmod(f"{b.root}/bin/{name}", 0o755)
    b.env["BLITZ_CC"] = "idlecc"
    b.step("a C compiler whose linker makes nothing: the first build is linked by the compiler", says(), runtime=True)
    b.edit("geo/total.blz", "mut sum: i64 = 0", "mut sum: i64 = 0 + 0")
    b.step("then by that linker, with another program where this one goes: it is linked by the compiler again", says(), runtime=None, one=False)
    b.edit("geo/total.blz", "mut sum: i64 = 0 + 0", "mut sum: i64 = 0")
    # A linker writes beside the program, under a name that it alone knows, and is stopped there.
    b.write(f"{b.root}/bin/idle", LATE_LINK)
    built = f"{b.home}/build/programs"
    there = set(os.listdir(built))
    p = b.start(b.environment(True), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    until = time.monotonic() + LIMIT
    while not glob.glob(f"{built}/**/*.tmp7", recursive=True, include_hidden=True) and p.poll() is None and time.monotonic() < until:
        time.sleep(0.01)
    came = p.poll() is None
    try:
        os.killpg(p.pid, signal.SIGINT)
    except ProcessLookupError:
        pass  # it has ended by itself, which is said below
    p.wait(timeout=LIMIT)
    left = set(os.listdir(built)) - there
    if not came or left or not ended(p):
        b.bad += 1
        print(f"FAIL a linker stopped in the middle left {sorted(left)}" if came else "FAIL the linker that is to be stopped never ran")
    b.env = before


# A C compiler that is clang, but for the linker it names; and another program is at the place of this one before it links.
IDLE_LINK = """#!/bin/sh
case "$*" in
    *'-###'*) clang "$@" 2>&1 | sed -e 's#^ "[^" ]*/ld[^" ]*"# "{root}/bin/idle"#' -e "s#\\"[^\\" ]*\\" \\"-cc1\\" #\\"$0\\" \\"-cc1\\" #" >&2; exit 0 ;;
    *" -include-pch "*) {another} ;;
esac
exec clang "$@"
"""

# A linker that has its own file beside the program, and never ends.
LATE_LINK = """#!/bin/sh
while [ $# -gt 0 ]; do case "$1" in -o) out="$2" ;; esac; shift; done
: > "$out.tmp7"
exec sleep 60
"""

# A C compiler that says what clang says of itself, and compiles nothing.
IDLE = "#!/bin/sh\n" + POSES + "exit 1\n"


def ahead(b):
    """`blz link` compiles the runtime that the first program would, and stands without it."""
    before, cache, idle = dict(b.env), f"{b.root}/ahead", f"{b.root}/bin/idle"
    b.write(idle, IDLE)
    os.chmod(idle, 0o755)

    def link(what, said, **env):
        """`said`: whether a line says that the runtime was not compiled."""
        b.env = {**before, "BLITZ_UNIT_CACHE": cache, **env}
        p = subprocess.run(["bash", f"{b.home}/bin/blz", "link", f"{b.root}/linked"], cwd=b.prog, env={**b.environment(True), "TMPDIR": f"{b.root}/tmp"},
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=LIMIT)
        left = os.listdir(f"{b.root}/tmp") + glob.glob(f"{cache}/at-*/.*")
        if p.returncode or not os.path.islink(f"{b.root}/linked/blz") or len(p.stderr.splitlines()) != said or left:
            b.bad += 1
            print(f"FAIL `blz link`, {what}: ended with {p.returncode}, said {p.stderr!r}, left {left}")

    link("with a C compiler that compiles nothing", True, BLITZ_CC=idle)
    link("with units not wanted", False, BLITZ_UNITS="0")
    if glob.glob(f"{cache}/rt-*"):
        b.bad += 1
        print("FAIL `blz link` keeps a runtime that nothing compiled, or that nobody wants")
    link("with nothing kept", False)
    # What it keeps is counted, as a program's units are: the cache has a limit.
    kept = sum(os.path.getsize(f) for f in glob.glob(f"{cache}/rt-*/*"))
    if not os.path.exists(f"{cache}/grown") or os.path.getsize(f"{cache}/grown") < kept // 65536:
        b.bad += 1
        print("FAIL the runtime that `blz link` keeps is not in what the cache has grown by")
    b.step("the first program after `blz link`", says(), made=ALL)
    b.edit(f"{b.home}/lib/preamble.h", OWN, OWN + "/* another */\n")
    b.step("and after another runtime", says(), made=ALL, runtime=True)
    b.edit(f"{b.home}/lib/preamble.h", OWN + "/* another */\n", OWN)
    # A cache with no place to be is the one unit's build, and no error.
    b.env = {**before, "BLITZ_UNIT_CACHE": "", "XDG_CACHE_HOME": "", "HOME": ""}
    b.step("with no HOME", says(), one=True)
    b.env = before


# A command the signal passed by: bash's child between `fork` and `exec` notes it, and `exec` forgets the note.
DEAF = """#!/bin/sh
case "$*" in *blitz-units.*) trap '' TERM; kill -TERM 0; sleep 0.2 ;; esac
exec {mkdir} "$@"
"""

# A compile beside the build, and the signal to the build's shell alone, which leads the group: it writes if it is
# still there half a second later.
LATE = """#!/bin/sh
case "$*" in *" -include-pch "*) read -r _ _ _ _ group _ < /proc/$$/stat; kill -TERM "$group"; exec sh -c 'sleep 0.5; : > "$0"' {wrote} ;; esac
exec {env} "$@"
"""

# A job that ended between bash's `jobs` and its `kill`, which fails then: in every bash of the build, by BASH_ENV.
GONE = """kill() { builtin kill "$@"; [ "$1" = -s ]; }
"""


# The same two for build/blz_run, which starts the C compiler and no such command: the compiler of the name clang
# sends the signal to the driver, which leads the session. The first does not heed it, and goes on. (One of several
# sends it: a second signal, before the first was asked about, ends the driver at once. And sends it when
# the driver has begun them all, and waits.)
DEAF_CC = """#!/bin/sh
case "$*" in *'-###'*) trap '' TERM; read -r _ _ _ _ _ session _ < /proc/$$/stat; kill -TERM "$session"; sleep 0.2 ;; esac
""" + POSES.replace("clang", "{clang}") + """exec {clang} "$@"
"""
LATE_CC = """#!/bin/sh
""" + POSES.replace("clang", "{clang}") + """case "$*" in *" -include-pch "*) read -r _ _ _ _ _ session _ < /proc/$$/stat; ! mkdir {wrote}.once 2> /dev/null || {{ sleep 0.3; kill -TERM "$session"; }}; exec sh -c 'sleep 0.5; : > "$0"' {wrote} ;; esac
exec {clang} "$@"
"""


# A C compiler that notes each start of a compile of a unit: the object, how many of them run (a dead one is no longer
# one), and the files that it was handed open besides the three. One that was started before its text is told what to do
# by a file; what is noted after it says that it ended by itself.
WAITER = """#!/bin/sh
""" + POSES + """case " $* " in *' -include-pch '*) ;; *) exec clang "$@" ;; esac
for o; do :; done
own=$(readlink /proc/$$/fd/0); open=
for f in /proc/$$/fd/*; do case ${{f##*/}} in 0|1|2) ;; *) [ ! -p $f ] || [ "$(readlink $f)" = "$own" ] || open="$open ${{f##*/}}" ;; esac; done
case " $* " in *' -fsyntax-only '*) echo "asks - 0$open" >> {0}/noted; exec clang "$@" ;; esac
n=1; for p in $(cat {0}/pids 2> /dev/null); do
    s=$(sed 's/.*) //; s/ .*//' /proc/$p/stat 2> /dev/null); case "$s" in ''|Z|X) ;; *) n=$((n + 1)) ;; esac; done
echo $$ >> {0}/pids
echo "start ${{o##*/}} $n$open" >> {0}/noted
case $o in */ahead*) if [ -f {0}/do ]; then . {0}/do; fi ;; esac
clang "$@"; r=$?
echo "end ${{o##*/}} $r $(stat -c %s $o 2> /dev/null)" >> {0}/noted
exit $r
"""
# Literals that make the C of a unit more than a pipe holds.
LONG = "".join(f'    if n == {k} return "{"abcdefgh" * 100}{k}" end\n' for k in range(200, 340))


def waiting(b):
    """The C compilers that build/blz_run starts while blitzc works, and gives a unit's text when there is one."""
    at = f"{b.root}/wait"
    do, noted = f"{at}/do", f"{at}/noted"
    b.write(f"{b.root}/bin/mycc", WAITER.format(at))
    b.write(noted, "")
    os.chmod(f"{b.root}/bin/mycc", 0o755)
    # What starts blitzc's work also ends it: no sooner than as many wait as the step is to see.
    blitzc = f"{b.home}/build/blitzc"
    real = os.path.realpath(blitzc)
    os.unlink(blitzc)
    b.write(blitzc, f'''#!/bin/sh
[ ! -f {at}/hold ] || exec sleep 600
{real} "$@"; r=$?
for k in $(seq 100); do [ "$(grep -c "^start ahead" {noted})" -lt "$(cat {at}/early)" ] || break; sleep 0.05; done
exit $r
''')
    os.chmod(blitzc, 0o755)
    b.write(f"{at}/early", "1")
    before = dict(b.env)
    here = {**before, "PATH": f"{b.root}/bin:{os.environ['PATH']}", "BLITZ_CC": "mycc"}
    b.env, b.patience = here, 40
    turn = [0]

    def wrong(what):
        b.bad += 1
        print(f"FAIL {b.main}, {what}: {b.said[:150]}\n       {b.read(noted).decode()!r}")

    def step(name, want=says(), most=2, by=None, script=None, quiet=True, **how):
        """`by`: how many compilers were started before their text, and how many of them ended by themselves with an object."""
        for f in (noted, f"{at}/pids"):
            b.write(f, "")
        b.write(f"{at}/early", str(by[0] if by else 0))
        if script is not None:
            b.write(do, script)
        began = time.monotonic()
        got = b.step(name, want, **how)
        took = time.monotonic() - began
        if script is not None:
            os.unlink(do)
        lines = [line.split() for line in b.read(noted).decode().splitlines()]
        starts = [line for line in lines if line[0] == "start"]
        early = [line for line in starts if line[1].startswith("ahead")]
        ends = [line for line in lines if line[0] == "end" and line[1].startswith("ahead") and line[2] == "0"]
        if by is not None and (len(early), len(ends)) != by:
            wrong(f"{name}: {len(early)} waited and {len(ends)} made an object, not {by}")
        if any(int(line[2]) > most for line in starts):
            wrong(f"{name}: more than {most} ran at once")
        # (What is asked of the bindings makes no object, and is not counted: tools/run/units.blz.)
        if any(len(line) > 3 for line in lines if line[0] in ("start", "asks")):
            wrong(f"{name}: a C compiler was handed a pipe that is not its own")
        if quiet and got[2]:
            wrong(f"{name}: it said {got[2][-300:]!r}")
        if took > 30:
            wrong(f"{name}: it took {took:.0f} s")
            b.patience = 5
        return got

    def body(text=None):
        """A text of geo/shape.blz that no build had, whose twice(x) is x + x + x."""
        turn[0] += 1
        b.edit("geo/shape.blz", was[0], f"{text or 'return x + x + x'} + 0 * {b.n + 5000 + turn[0]}")
        was[0] = f"{text or 'return x + x + x'} + 0 * {b.n + 5000 + turn[0]}"

    was = ["return x + x"]
    shape = {"geo/shape.blz"}
    step("a C compiler that takes notes", runtime=None, most=99)
    # Which objects are taken, and by whom each is made.
    step("nothing changed, and one waited", made=[], by=(1, 0))
    body()
    step("an edit, by the one that waited", says(twice=63), made=shape, by=(1, 1))
    held = {f: b.read(f) for f in b.files(r"/u/[^/]*\.(o|key|sum)$")}
    other = f"{b.root}/other"
    shutil.rmtree(other, ignore_errors=True)
    b.run(True, other)
    cold = {f.replace(other, b.cache): b.read(f) for f in glob.glob(f"{other}/rt-*/u/*") if not f.endswith(".last")}
    if not cold or any(held.get(f) != text for f, text in cold.items()):
        wrong(f"{sum(held.get(f) != text for f, text in cold.items())} of {len(cold)} objects are not what a compile of the unit's file makes")
    # It never reads, or not all, and says 0 or dies: the unit is compiled as if none had waited, and nobody hears of it.
    long = 'fn wordy(n: i64) -> string\n' + LONG + '    return ""\nend\n'
    b.edit("geo/shape.blz", "pub generic fn twice", long + "pub fn Shape_long(n: i64) -> i64\n    return wordy(n).length\nend\npub generic fn twice")
    b.edit("main.blz", "println(f\"twice", "println(f\"{Shape_long(b_long())}\")\n    println(f\"twice")
    b.edit("main.blz", "fn main()", "fn b_long() -> i64\n    return 201\nend\n\nfn main()")
    much = says(twice=63).replace("twice", "803\ntwice", 1)
    step("a unit of more than a pipe holds", much, made=None, most=99)
    size = max(len(b.read(f)) for f in b.files(r"/u/[^/]*\.key$"))
    if size < 100000:
        wrong(f"the longest unit has {size} bytes, and a pipe holds 65536")
    body()
    step("such a one, edited", much, made=shape, by=(1, 1))
    empty = 'echo "int nothing;" | clang -x c -c - -o "$o"'
    for name, script in (("dies at once", "kill -9 $$"), ("dies when its text comes", 'head -c 1 > /dev/null; kill -9 $$'),
                         ("reads a part and says 0", f'head -c 9 > /dev/null; {empty}; exit 0'), ("reads nothing and says 0", f"{empty}; exit 0"),
                         ("reads all and dies", f'cat > /dev/null; {empty}; kill -9 $$'), ("reads all and says 1", f'cat > /dev/null; {empty}; exit 1')):
        body()
        step(f"one that waited {name}", much, made=shape, by=(1, 0), script=script)
        step("and nothing is kept of it", much, made=[])
    # The sum it is kept by is the one of the text that was written.
    body()
    file = '"${o%/*}"/c/u*.c'
    step("the unit's file changed when it was read", much, made=shape, by=(1, 0), script=f'cat > {at}/text; for f in {file}; do echo "// more" >> $f; done; clang "$@" < {at}/text; exit')
    changed = {k for k in b.files(r"/u/[^/]*\.key$") if b.read(k).endswith(b"// more\n")}
    if changed:
        wrong("an object is kept by a text that it was not given")
    # One that is not needed is ended, and nobody waits for more than that.
    step("one that would wait for ever", much, made=[], script="exec sleep 600", by=(1, 0))
    good = b.read(f"{b.prog}/main.blz")
    b.edit("main.blz", "fn main()", "fn main(")
    b.write(noted, "")
    began = time.monotonic()
    refused, _ = b.run(True)
    if refused[0] == 0 or time.monotonic() - began > 30 or b"end ahead" in b.read(noted):
        wrong(f"a program that blitzc refuses, with {refused[0]}")
    b.write(f"{b.prog}/main.blz", good)
    # A Ctrl-C while they wait: they are ended by it, and none by the end of its input, which is a text to them.
    b.write(f"{at}/hold", "")
    b.write(noted, "")
    p = b.start(b.environment(True), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    until = time.monotonic() + 30
    while b"start ahead" not in b.read(noted) and time.monotonic() < until:
        time.sleep(0.02)
    time.sleep(0.2)
    began = time.monotonic()
    os.killpg(p.pid, signal.SIGINT)
    try:
        p.wait(30)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
    time.sleep(0.3)
    left = [what for pid, what in alive(b.root)]
    if b"start ahead" not in b.read(noted) or b"end ahead" in b.read(noted) or left or time.monotonic() - began > 20:
        wrong(f"a Ctrl-C while one waits, which left {left}")
    # And while the text is given to one that does not read it.
    os.unlink(f"{at}/hold")
    body()
    b.write(noted, "")
    b.write(f"{at}/early", "1")
    b.write(do, "exec sleep 600")
    p = b.start(b.environment(True), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(3)
    began = time.monotonic()
    os.killpg(p.pid, signal.SIGINT)
    try:
        p.wait(30)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
    if b"start ahead" not in b.read(noted) or time.monotonic() - began > 3:
        wrong("a Ctrl-C while a text is given to one that does not read it")
    os.unlink(do)
    step("after both", much, made=shape)
    # How many: two where the last build had a unit of C headers, and by the caller's word one.
    b.main = "bound"
    b.write(f"{b.prog}/app/tiny.h", TINY % "#define VALUE 1")
    for f in b.files(r"\.last$"):
        os.unlink(f)
    bound, only = "twice 63 tiny 1\n", {"(extern)"}
    here["BLZ_UNITS_JOBS"] = "1"
    step("a program with a C header that nobody knew of, one at a time", bound, made=None, most=1, quiet=False)
    step("and then known, one at a time", bound, made=only, most=1, by=(1, 1))
    body()
    step("and edited, one at a time", bound, made=only | shape, most=1, by=(1, 1))
    del here["BLZ_UNITS_JOBS"]
    step("two of them", bound, made=only, by=(2, 1))
    body()
    step("and both have a unit", bound, made=only | shape, by=(2, 2))
    # Nobody knew of its header, so the one that waits is of the other kind, and runs in the build's folder: a file that the
    # header reads by a relative path isn't there. That one gets the other file's text, and never the header's.
    b.write(f"{b.prog}/app/tiny.h", TINY % ('__asm__(".pushsection .rodata\\n.globl blob\\nblob: .incbin \\"blob.bin\\"\\n.popsection");\n' + BLOB))
    b.write(f"{b.prog}/blob.bin", "\1")
    for f in b.files(r"\.last$"):
        os.unlink(f)
    body()
    step("a header that reads a file beside the caller, and nobody knew of it", bound, made=only | shape, by=(1, 1))
    os.unlink(f"{b.prog}/blob.bin")
    b.write(f"{b.prog}/app/tiny.h", TINY % "#define VALUE 1")
    step("and one that reads none", bound, made=only, by=(2, 1))
    # None where the last build ended as one unit: that one compiles once, and nothing that waited would be given a text.
    text = b.read(f"{b.prog}/bound.blz").decode()
    b.write(f"{b.prog}/bound.blz", "const SAME: i64 = 3\nfn same_(a: i64) -> i64\n    return a * SAME\nend\n" + text.replace("twice(21)", "twice<i64>(same_(7))"))
    b.write(f"{b.prog}/app/tiny.h", TINY % "enum { SAME = 5 };\n#define VALUE 1")
    step("one that has to be one unit", None, one=True, most=99, quiet=False)
    body()
    step("and is again: none waits", None, one=True, by=(0, 0), most=99, quiet=False)
    b.write(f"{b.prog}/app/tiny.h", TINY % "#define VALUE 1")
    body()
    step("units again, and none waited", bound, made=None, by=(0, 0))
    body()
    step("and two wait", bound, made=only | shape, by=(2, 2))
    b.write(f"{b.prog}/bound.blz", text)
    b.main = "main"
    # One that waits read the runtime of a program that traces nothing.
    b.flags = ["--trace=arenas"]
    step("a program that is traced", None, runtime=None, most=99, quiet=False)
    b.edit("main.blz", "    println(f\"twice", f"    with arena(4096) as _room\n        println(f\"in {{{b.n}}}\")\n    end\n    println(f\"twice")
    step("and edited, with an arena more", None, made={"main.blz", "std/hashmap.blz"}, runtime=None, by=(1, 0), most=99, quiet=False)
    b.flags = []
    b.env, b.patience = before, LIMIT
    os.unlink(blitzc)
    os.symlink(real, blitzc)
    b.write("{}/geo/shape.blz".format(b.prog), FILES["geo/shape.blz"])
    b.write("{}/main.blz".format(b.prog), FILES["main.blz"])
    b.step("without its notes", says(), runtime=None)


def folders(b, times=16):
    """Builds told to stop in their first moments: none leaves its folder, nor the one it has in the cache."""
    def there():
        return set(glob.glob(f"{b.root}/tmp/blitz-units.*") + glob.glob(f"{b.root}/*/at-*/.[0-9]*") + glob.glob(f"{b.root}/*/build/*-*-*") + glob.glob(f"{b.home}/build/programs/.*-*-*"))

    def stopped(when, p):
        b.n += 1
        p.wait()
        gone = ended(p)
        left = there() - before
        if left or not gone:
            b.bad += 1
            print(f"FAIL a build stopped {when} left {left or 'a process running'}")
        return not left and gone

    before = there()
    wrote = f"{b.root}/wrote"
    b.write(f"{b.root}/deaf/mkdir", DEAF.format(mkdir=shutil.which("mkdir")))
    b.write(f"{b.root}/late/env", LATE.format(env=shutil.which("env"), wrote=wrote))
    b.write(f"{b.root}/gone", GONE)
    cases = (("deaf/mkdir", "while a command goes on", b.cache, {}), ("late/env", "while it compiles", f"{b.root}/cold", {}),
             ("late/env", "as a job of it ends", f"{b.root}/cold", {"BASH_ENV": f"{b.root}/gone"}))
    if RUN:
        b.write(f"{b.root}/deafcc/clang", DEAF_CC.format(clang=shutil.which("clang")))
        b.write(f"{b.root}/latecc/clang", LATE_CC.format(clang=shutil.which("clang"), wrote=wrote))
        cases = (("deafcc/clang", "while a command goes on", b.cache, {}), ("latecc/clang", "while it compiles", f"{b.root}/cold", {}))
    for name, what, cache, more in cases:
        os.chmod(f"{b.root}/{name}", 0o755)
        env = {**b.environment(True, cache), **more}
        env["PATH"] = f"{b.root}/{os.path.dirname(name)}:{env['PATH']}"
        p = b.start(env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if not stopped(what, p):
            return
        if p.returncode != -signal.SIGTERM or os.path.exists(wrote):
            b.bad += 1
            print(f"FAIL a build stopped {what} ended with {p.returncode}" + ("; a compile of it went on" if os.path.exists(wrote) else ""))
            return
    shutil.rmtree(f"{b.root}/cold", ignore_errors=True)
    for k in range(times):
        at = 0.02 + 0.13 * k / times
        p = b.start(b.environment(True), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(at)
        with contextlib.suppress(ProcessLookupError):
            os.killpg(p.pid, signal.SIGTERM)
            # A terminal that closes sends two at once.
            if RUN and k % 2:
                time.sleep(0.003)
                os.kill(p.pid, signal.SIGTERM)
        if not stopped(f"{at:.2f} s in", p):
            return
    if RUN:
        # What a killed one could not remove, the next one does.
        p = b.start(b.environment(True), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        until = time.monotonic() + LIMIT
        while not there() - before and p.poll() is None and time.monotonic() < until:
            time.sleep(0.001)
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
        stopped("by its end, after one that was killed,", b.start(b.environment(True), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))


# Another program under the name that each blitz.sh, or blz_run, above this process gives its own.
# (build/blz_run's program is in its own folder; between it and what it starts is a process with its command line.)
ANOTHER = """p=$$; while [ "$p" -gt 1 ]; do
    case "$(tr '\\0' ' ' < /proc/$p/cmdline)" in *blitz.sh*|*/build/blz_run*)
        to=; [ -e {home}/build/blz_run ] || to={home}/build/programs/.main.$p
        for d in {home}/build/programs/.*-$p-*/tools; do [ ! -d "$d" ] || to=$d/program; done
        [ -z "$to" ] || {{ printf '#!/bin/sh\\necho another\\n' > $to; chmod +x $to; }} ;; esac
    p=$(sed 's/.*) . //; s/ .*//' /proc/$p/stat); done"""


def during(b, name, script, one=None):
    """The shell's `script` run when a unit was just compiled: the build looked at the cache, and has yet to link."""
    now = f"{b.root}/now-do"
    # A text no build had: one the cache holds is not compiled, and the script would not run.
    body = f"return x + x + x + 0 * {b.n + 2}"
    b.write(now, f"touch {now}ne\n{script}\n")
    b.edit("geo/shape.blz", "return x + x", body)
    b.step(f"{name}, under the build", says(twice=63), runtime=None, one=one)
    os.unlink(now)
    if os.path.exists(now + "ne"):
        os.unlink(now + "ne")
    else:
        b.bad += 1
        print(f"FAIL {name}: nothing was changed under the build")
    b.edit("geo/shape.blz", body, "return x + x")
    b.step("and nothing since", says(), runtime=None)


def handed(b, name, script, one=None, want=None):
    """The shell's `script` run when blitzc has written the units, and before the build reads them."""
    blitzc = f"{b.home}/build/blitzc"
    real = os.path.realpath(blitzc)
    os.unlink(blitzc)
    b.write(blitzc, f'#!/bin/sh\n{real} "$@" || exit\n{script}\n')
    os.chmod(blitzc, 0o755)
    b.step(name, want or says(), runtime=None, one=one)
    os.unlink(blitzc)
    os.symlink(real, blitzc)


def scripted(b):
    """From here on the C compiler is clang, and runs during's script once it has compiled a unit."""
    cc, now = f"{b.root}/bin/mycc", f"{b.root}/now"
    b.write(cc, WRAPPER % f"""*' -include-pch '*) if [ -f {now}-do ]; then clang "$@"; . {now}-do; exit 0; fi ;;""")
    os.chmod(cc, 0o755)
    b.env = {"PATH": f"{b.root}/bin:{os.environ['PATH']}", "BLITZ_CC": "mycc"}
    b.step("a C compiler that runs a script", says(), runtime=None)


def moments(b):
    """The cache changed under the build, after it was looked at and before it is read for the link."""
    scripted(b)
    link = f"{b.cache}/rt-*/link"
    during(b, "the linker's line emptied", f"for f in {link}; do : > $f; done", one=False)
    during(b, "the linker's line evicted", f"rm -f {link}", one=False)
    during(b, "the linker's line cut before its last words", f"for f in {link}; do head -n -3 $f > $f.cut; mv $f.cut $f; done", one=False)
    during(b, "a linker that makes nothing, and another program where this one goes",
           f"for f in {link}; do printf '%s\\n' {shutil.which('true')} @end > $f.no; mv $f.no $f; done; {ANOTHER.format(home=b.home)}", one=False)
    during(b, "no linker, and another program there", f"{ANOTHER.format(home=b.home)}; rm -rf {b.cache}/rt-*", one=True)
    b.env = {}
    handed(b, "a unit that the manifest does not name", 'f="$BLITZ_UNITS_DIR/u"; [ ! -f "${f}0.c" ] || cp "${f}0.c" "${f}99.c"', one=True)


def damages(b):
    for pattern, what in ((r"/u/.*\.o$", "objects"), (r"/u/.*\.key$", "unit keys"), (r"/u/.*\.sum$", "object sums"), (r"/rt\.o$", "runtime objects"),
                          (r"/pch$", "precompiled runtimes"), (r"/rt-[^/]*/key$", "runtime keys"), (r"/sums$", "runtime sums"), (r"/link$", "link lines"), (r"/prefix\.h$", "prefixes"),
                          (r"/list$", "the runtime's lists"), (r"/last$", "the name of the last list"), (r"/grown$", "the counter")):
        for how, change in (("a byte flipped", flip), ("cut in half", lambda t: t[:len(t) // 2]), ("emptied", lambda t: b""), ("deleted", None)):
            for f in b.files(pattern):
                if change is None:
                    os.unlink(f)
                else:
                    b.write(f, change(b.read(f)))
            b.step(f"{what}: {how}", says(), runtime=None)
    under(b)


def under(b):
    """The same damage while a build is under way, and to what blitzc and the build hand on in the build's own folder."""
    scripted(b)
    for where in ("rt-*/link", "rt-*/rt.o", "rt-*/pch", "rt-*/key", "rt-*/sums", "rt-*/u/*.o", "rt-*/u/*.key", "rt-*/u/*.sum", "at-*/list", "at-*/prefix.h", "last"):
        for how, change in (("cut in half", 'truncate -s $(($(stat -c %s "$f") / 2)) "$f"'), ("emptied", ': > "$f"'), ("deleted", 'rm -f "$f"')):
            during(b, f"{where}: {how}", f'for f in {b.cache}/{where}; do [ ! -f "$f" ] || {change}; done')
    during(b, "the whole cache deleted", f"rm -rf {b.cache}")
    b.env = {}
    # What blitzc wrote for the build, changed before the build reads it.
    for what in ("manifest", "prefix.h", "u0.c", "u1.c"):
        for how, change in (("cut in half", 'truncate -s $(($(stat -c %s "$f") / 2)) "$f"'), ("emptied", ': > "$f"'), ("deleted", 'rm -f "$f"')):
            handed(b, f"blitzc's {what}: {how}", f'f="$BLITZ_UNITS_DIR/{what}"; [ ! -f "$f" ] || {change}')
    b.step("and as blitzc writes it", says(), runtime=None)


def edits(b):
    """The program's own changes, each done and undone."""
    for path, old, new, what in (
            ("main.blz", '"area ', '"AREA ', "a string literal"),
            ("geo/shape.blz", "SCALE: i64 = 3", "SCALE: i64 = 4", "a constant: the program stops, naming a line"),
            ("main.blz", 'import "geo/shape.blz"', '// top\nimport "geo/shape.blz"', "a line at the top of the main file: the stop's line moves"),
            ("geo/shape.blz", "    w: i64\n    h: i64\nend", "    h: i64\n    w: i64\nend", "a struct's layout"),
            ("geo/shape.blz", "    h: i64\nend", "    h: i64\n    pad: i32 = 9\nend", "a field added"),
            ("main.blz", "{twice(21)}", "{twice(21)} {twice(1.5)}", "a new generic instance"),
            ("main.blz", "HashMap.new(ambient, 8)", "HashMap.new(ambient, 8)\n    mut q: Vec<i64> = Vec.new(ambient, 1)\n    q.push(5)\n    println(q[0])", "an instance of std's"),
            ("geo/total.blz", "s.h + bump", "s.h + bump + 1", "a closure")):
        b.edit(path, old, new)
        b.step(what, runtime=False)
        b.edit(path, new, old)
        b.step(f"{what}, undone", says(), made=[])


def at_once(b):
    """Builds side by side in one new cache, the runtime edited under them."""
    runtime = f"{b.home}/lib/preamble.h"
    for path in (None, runtime, runtime, runtime):
        race, path = path is not None, path or runtime
        base = b.read(path).decode()
        shutil.rmtree(b.cache, ignore_errors=True)
        ps = [b.start(b.environment(True), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) for _ in range(4)]
        for k in range(40 if race else 0):
            other = base + f"#define RACE_{k % 2} 1\n"
            b.write(path, other + "\n" * (k % 3) if k % 3 else base)
            time.sleep(0.03)
        b.write(path, base)
        for p in ps:
            try:
                out, err = p.communicate(timeout=LIMIT)
            except subprocess.TimeoutExpired:
                os.killpg(p.pid, signal.SIGKILL)
                out, err = f"no end in {LIMIT} s", p.communicate()[1]
                race = False
            if not ended(p) or (out != says() and not race):
                b.bad += 1
                print(f"FAIL four builds at once: {out!r} {err[-300:]!r}")
        b.step("after four builds at once" + (f", {os.path.basename(path)} edited under them" if race else ""), says(), runtime=None)


def stopped(b):
    """Builds stopped at every point of their way, three in one cache, and builds a file cannot grow in."""
    for sig in (signal.SIGKILL, signal.SIGTERM, signal.SIGINT):
        for k in range(18):
            if k % 6 == 0:
                shutil.rmtree(b.cache, ignore_errors=True)
            p = b.start(b.environment(True), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(0.05 + 0.07 * k)
            with contextlib.suppress(ProcessLookupError):
                os.killpg(p.pid, sig)
            p.wait()
            if not ended(p):
                b.bad += 1
                print(f"FAIL a build stopped by {sig.name} {0.05 + 0.07 * k:.2f} s in left a process running")
            if k % 3 == 2:
                b.step(f"after builds stopped by {sig.name}, the last {0.05 + 0.07 * k:.2f} s in", says(), runtime=None)
    # The precompiled runtime is 4 MB: a file that may not reach that is cut short, as on a full disk.
    for kb in (1500, 2500, 3500):
        shutil.rmtree(b.cache, ignore_errors=True)
        b.limit = kb * 1024
        b.step(f"no file over {kb} KB", says(), one=True)
        b.limit = None
        b.step("and room again", says(), runtime=True)


def walk(b, seed, steps=40):
    rng, on = random.Random(seed), set()
    changes = (("geo/shape.blz", "s.w * s.h", "s.h * s.w"), ("geo/shape.blz", "SCALE: i64 = 3", "SCALE: i64 = 2"), ("geo/shape.blz", "// The shapes.", "// The shapes.\n//\n//"),
               ("geo/total.blz", "mut sum: i64 = 0", "mut sum: i64 = 1"), ("geo/total.blz", "s.h + bump", "s.h + bump + 1"), ("main.blz", "Shape_make(2, 3)", "Shape_make(3, 2)"),
               ("main.blz", "ambient, 8)", "ambient, 9)"), ("main.blz", 'println(f"map', 'println(twice(4))\n    println(f"map'))
    for k in range(steps):
        i = rng.randrange(len(changes))
        path, old, new = changes[i]
        b.edit(path, new, old) if i in on else b.edit(path, old, new)
        on ^= {i}
        b.step(f"walk {k}: {'+' if i in on else '-'} {path}: {old.splitlines()[0]}", runtime=None)
    for i in on:
        b.edit(changes[i][0], changes[i][2], changes[i][1])


# Each weakness: a check of the driver taken out, as the text it is and what is put in its place.
MUTANTS = {
    "what is there of the list is not in the key": ('"$at/list" "$U_STATE" > "$U_DIR/key"', '"$at/list" > "$U_DIR/key"'),
    "when a file changed is not": ("'%n %d %i %s %.9Y %.9Z'", "'%n %d %i %s %.9Y'"),
    "the flags are not in the key": ('"$U_CC ${U_FLAGS[*]}"$\'\\n\'"$U_TEXT"', '"$U_CC"'),
    "the C compiler's name is not": ('"$U_CC ${U_FLAGS[*]}"', '"${U_FLAGS[*]}"'),
    "the C compiler's files are not": ('"${U_TOOLS[@]}" "$U_LIB/preamble_user', '"$U_LIB/preamble_user'),
    "preamble_user_ffi.h is not": ('"${U_TOOLS[@]}" "$U_LIB/preamble_user_ffi.h"', '"${U_TOOLS[@]}"'),
    "the runtime's key is not compared": (' && cmp -s "$U_DIR/key" "$2/key" || return 1', " || return 1"),
    "the runtime's objects are not checked": ('[ ${#U_SUMS[@]} -eq 4 ] && [ "${U_SUMS[*]}" = "${kept[*]}" ] || return 1', ":"),
    "a second compile waits for the machine's word": ("[ ${#U_RUN[@]} -ge 2 ]", "[ ${#U_RUN[@]} -ge 1 ]"),
    "a unit with a C header is kept": ('[ "$k" = "$U_BINDS" ] || own+=("$k"); done\n    blz_units_keys "$n" || return 1', 'own+=("$k"); done\n    blz_units_keys "$n" || return 1; U_BINDS=""'),
    "another unit may have a C header": ('blz_units_say "one unit: the program includes ${line#*include }"; return 1', ":"),
    "a C header is read in another folder": ('blz_units_here() { exec', 'blz_units_here() { cd "$U_DIR/e" && exec'),
    "a program with a C header is linked by lld": ('    if [ -z "$U_BINDS" ]; then\n        while IFS=', '    if true; then\n        while IFS='),
    "what the linker warns of is not said": ('blz_units_text "$U_DIR/err"; U_WARNED="$U_TEXT"', ":"),
    "the runtime's object is the last": ('local objs=("$U_RT/rt.o")\n    for k in "${all[@]}"; do objs+=("${U_OBJ[k]}"); done', 'local objs=()\n    for k in "${all[@]}"; do objs+=("${U_OBJ[k]}"); done; objs+=("$U_RT/rt.o")'),
    "one compile more than was allowed": ('[ ${#U_RUN[@]} -ge "$U_JOBS" ]', '[ ${#U_RUN[@]} -gt "$U_JOBS" ]'),
    "the compile of a C header goes on after the build was stopped": ('blz_units_here() { exec', 'blz_units_here() {'),
    "an error in a C header is the runtime's": ('elif ! blz_units_makes "$U_DIR/nothing.o"', 'elif true || ! blz_units_makes "$U_DIR/nothing.o"'),
    "a runtime that clang does not take is kept": ('elif ! blz_units_makes "$U_DIR/nothing.o"', 'elif false && ! blz_units_makes "$U_DIR/nothing.o"'),
    "a build with an error in a C header keeps no runtime": ('! wait "$U_OWN" || ! blz_units_runtime_keep || blz_units_room $((U_GREW / 65536 + 1))\n', ":\n"),
    "an edited preamble_user_ffi.h is taken": ('blz_units_say "one unit: lib/preamble_user_ffi.h was edited"; return 1', ":"),
    "the folders are not looked at": ('cat "$U_DIR/folders" >> "$U_DIR/list" || return 1', ":"),
    "a folder in one of them is not": ("\\( -type d -o -xtype l \\)", "-xtype l"),
    "a link in one of them is not": ("\\( -type d -o -xtype l \\)", "-type d"),
    "a link is not followed": ("find -L ", "find -P "),
    "the folders are not looked at again": ('cmp -s "$U_DIR/folders.now" "$U_DIR/again.now" || return 1', ":"),
    "a unit's key is not compared": ('cmp -s "${U_KEY[k]}" "$s.key" && ', ""),
    "an object is not checked": ('blz_units_sum "$s.o" && [ "${U_SUMS[0]:-}" = "$h" ] && ', ""),
    "a cache others may write is used": (" ! -perm /022", ""),
    "the runtime edited under its build is not looked for": ("    blz_units_settled || return 1\n", ""),
    "preamble_user_ffi.h edited under its units is not looked for": ('elif [ -n "$U_KEPT" ]; then', "elif false; then"),
    "a linker's line that was cut is run": ('[ -z "$whole" ] || ! blz_units_makes', "! blz_units_makes"),
    "a program that is not there is linked": (' && [ -s "$file" ]\n', "\n"),
    "an earlier program is taken for this one": ('rm -f -- "$file" || return 1', ":"),
    "a unit that the manifest does not name is taken": ('[ "$seen" -eq "$1" ]', "true"),
    "a job that is gone stops the cleanup": ('wait "${left[@]}"; }; } 2> /dev/null || true', 'wait "${left[@]}"; }; } 2> /dev/null'),
    "a command goes on after the build was stopped": ('do trap "blz_units_stopped $sig" "$sig"; done', 'do trap - "$sig"; done'),
    "a compile goes on after it": ("blz_units_clang_job() { blz_units_become ", "blz_units_clang_job() { blz_units_run "),
    "the runtime is not compiled ahead": ('    [ -n "$U_NEW" ] || return 0\n', "    return 0\n"),
    "one compiled ahead is not counted": ("U_GREW=$((U_GREW + s))", ":"),
    "a cache with no place ends the run": ("${HOME:+$HOME/.cache}", "${HOME:?}/.cache"),
    "a variable the C compiler is not given is not looked for": ("for other in $BLZ_ASKED_BESIDES", "for other in ${BLZ_ASKED_BESIDES/SOURCE_DATE_EPOCH/}"),
    "a folder of headers from the environment is not": ("for other in $BLZ_ASKED_BESIDES", "for other in ${BLZ_ASKED_BESIDES#CPATH C_INCLUDE_PATH }"),
    "a file of flags is not looked for": ('*$\'\\n\'"Configuration file: "*', "*nothing says this*"),
    "a script that starts the compiler is one": ('! [ "${cc1##*\\"}" -ef "$U_CC" ]', "false"),
    "the linker's line is not asked for again": ('    small="$small$U_TEXT"\n    blz', "    blz"),
    "nothing is let go of": ('[ ${#grown} -ge "$mb" ] || return 0', "return 0"),
    "what was used last goes first": ("sort -rn", "sort -n"),
}


# The same weaknesses in build/blz_run, by the same names: the file of tools/run/, and what is changed in it.
RUN_MUTANTS = {
    "what is there of the list is not in the key": ("files.blz", [("""sb.append(f"{st.value.dev} {st.value.ino} {st.value.size} {st.value.mtimeNs} {st.value.ctimeNs}\\n")""", """sb.append("")""")]),
    "when a file changed is not": ("files.blz", [("{st.value.mtimeNs} {st.value.ctimeNs}", "{st.value.mtimeNs}")]),
    "a second compile waits for the machine's word": ("units.blz", [("i == 2 most = width", "i == 1 most = width")]),
    "a unit with a C header is kept": ("units.blz", [("if not binds sum = ", "if true sum = "), ("        if units[k].binds continue end\n", ""), ("if units[k].binds going", "if units[k].binds and units[k].object.length == 0 going"), ("if units[k].made and not units[k].binds _ =", "if units[k].made _ =")]),
    "another unit may have a C header": ("units.blz", [("        elif not binds\n", "        elif false\n")]),
    "a C header is read in another folder": ("units.blz", [("""        c.env("TMPDIR", self.folder)\n""", """        c.env("TMPDIR", self.folder)\n        c.dir(f"{self.folder}/e")\n""")]),
    "one compile more than was allowed": ("units.blz", [("self.waiting.length >= most", "self.waiting.length > most")]),
    "an error in a C header is the runtime's": ("units.blz", [("and not taken(self)", "and (true or not taken(self))")]),
    "a runtime that clang does not take is kept": ("units.blz", [("and not taken(self)", "and false and not taken(self)")]),
    "a build with an error in a C header keeps no runtime": ("units.blz", [("if Jobs.finish(&self.jobs, self.runtime).ok and runtime_keep(self).ok _ = room(self) end", "_ = Jobs.finish(&self.jobs, self.runtime)")]),
    "an edited preamble_user_ffi.h is taken": ("units.blz", [("""        return Error(UnitsError.Unusable, "lib/preamble_user_ffi.h was edited")\n""", """        self.link = ""\n""")]),
    "the folders are not looked at": ("units.blz", [("{read}{self.folders}", "{read}")]),
    "a folder in one of them is not": ("files.blz", [("|-type|d|-o|-xtype|l|", "|-xtype|l|")]),
    "a link in one of them is not": ("files.blz", [("|-type|d|-o|-xtype|l|", "|-type|d|")]),
    "a link is not followed": ("files.blz", [("c.arg(\"-L\")", "c.arg(\"-P\")")]),
    "the folders are not looked at again": ("units.blz", [(" or not Files.look(self.folders).text.eq(self.before)", "")]),
    "the flags are not in the key": ("units.blz", [("{flags}\\n{self.asked}", "")]),
    "the C compiler's name is not": ("units.blz", [("{MADE_BY}\\n{self.cc}", "{MADE_BY}")]),
    "the C compiler's files are not": ("units.blz", [("{tools(self)?}{self.lib}", "{self.lib}")]),
    "preamble_user_ffi.h is not": ("units.blz", [("{self.lib}/preamble_user_ffi.h\\n{read}", "{read}")]),
    "the runtime's key is not compared": ("units.blz", [(""".eq(key) return Ok(false)""", """.eq(key) and false return Ok(false)""")]),
    "the runtime's objects are not checked": ("units.blz", [("or not kept.eq(sums(self, link)?) return", "or (not kept.eq(sums(self, link)?) and false) return")]),
    "a unit's key is not compared": ("units.blz", [(".eq(u.text) return Error", ".eq(u.text) and false return Error")]),
    "a program with a C header is linked by lld": ("units.blz", [('link_by_clang(self, out, units, libs, "-Wl,--gc-sections")', "link_by_clang(self, out, units, libs, linker())")]),
    "what the linker warns of is not said": ("units.blz", [('    if foreign eprint(File.read(ambient, f"{self.folder}/linker")?) end\n', "")]),
    "the runtime's object is the last": ("units.blz", [("    c.arg(self.runtime)\n    for k in 0 .. units.length\n        c.arg(units[k].object)\n    end\n", "    for k in 0 .. units.length\n        c.arg(units[k].object)\n    end\n    c.arg(self.runtime)\n")]),
    "an object is not checked": ("units.blz", [("if not sum.eq(sha(self, File.read(ambient, mine)?)) return", "if sum.length == 0 return")]),
    "a cache others may write is used": ("units.blz", [("(st.value.mode & 18) != 0", "(st.value.mode & 18) < 0")]),
    "the runtime edited under its build is not looked for": ("units.blz", [("""    if not settled(self, seen) return Error(UnitsError.Unusable, "a header changed during the build") end\n    // A date""", "    // A date")]),
    "preamble_user_ffi.h edited under its units is not looked for": ("units.blz", [("elif some_to_keep(units) and not settled(", "elif units.length == 0 and not settled(")]),
    "a program that is not there is linked": ("jobs.blz", [("""    if File.size(ambient, made)? == 0 return Error(JobError.Failed, f"'{made}' is empty") end\n""", "")]),
    "an earlier program is taken for this one": ("jobs.blz", [("    Jobs.clear(made)?\n    c.ownGroup()", "    c.ownGroup()")]),
    "a unit that the manifest does not name is taken": ("units.blz", [("there != units.length or there == 0", "there == 0")]),
    "a command goes on after the build was stopped": ("blz_run.blz", [("        Signals.catch()?\n        // It", "        // It")]),
    "a compile goes on after it": ("jobs.blz", [("""        _ = self.running[i].process.kill()\n    end\n    return true""", """        _ = self.running[i].process.ended(0)\n    end\n    return true""")]),
    "the runtime is not compiled ahead": ("units.blz", [("    if self.entry.length > 0 return Ok(false) end", "    if self.entry.length >= 0 return Ok(false) end")]),
    "one compiled ahead is not counted": ("units.blz", [("    room(self)?\n    return Ok(true)", "    return Ok(true)")]),
    "a variable the C compiler is not given is not looked for": ("units.blz", [("LIBRARY_PATH SOURCE_DATE_EPOCH ", "LIBRARY_PATH ")]),
    "a folder of headers from the environment is not": ("units.blz", [("= \"CPATH C_INCLUDE_PATH ", "= \"")]),
    "a file of flags is not looked for": ("units.blz", [("Configuration file: ", "nothing says this")]),
    "a script that starts the compiler is one": ("units.blz", [("if not one_file(", "if false and not one_file(")]),
    "the linker's line is not asked for again": ("units.blz", [("self.asked = f\"{self.asked}{line}\"\n", ""), ("if not link.eq(self.link) or not kept", "self.link = link\n    if not kept")]),
    "one more signal ends it in its cleaning": ("signals.blz", [("    if run_be_patient() != 0 return", "    if false return")]),
    "nothing is let go of": ("units.blz", [("if File.size(ambient, counter)? < mb return", "if File.size(ambient, counter)? >= 0 return")]),
    "what was used last goes first": ("units.blz", [("all[i].used > all[last].used", "all[i].used < all[last].used")]),
    "an error is read as not there": ("files.blz", [("            sure = false\n", "            sb.append(\"-\\n\")\n")]),
    "the program inherits the driver's filter": ("jobs.blz", [], ""),
    "a text that was not taken whole is": ("jobs.blz", [("            _ = job.process.kill()\n            return Error(JobError.Failed, \"the text was not taken\")", "            break")]),
    "how a compiler ended is not looked at": ("jobs.blz", [("or self.status != 0 or input >= 0", "or input >= 0")]),
    "an object is kept by its file read again": ("units.blz", [("/u/{u.sum}\"\n    const object", "/u/{sha(self, File.read(ambient, u.source) ?? \"\")}\"\n    const object"), (".key\", u.text", ".key\", File.read(ambient, u.source) ?? \"\"")]),
    "one that waits is ended by the end of its input": ("jobs.blz", [("if input >= 0 _ = process.kill() end", "if input >= 0 Pipe.close(input) end"), ("    for i in 0 .. self.running.length\n        _ = self.running[i].process.kill()\n    end\n    loop", "    loop"),
                                                                    ("if at.ok _ = self.running[at.value].process.kill() end", "if at.ok return end")]),
    "one that waited and died is the unit's failure": ("units.blz", [("startsWith(\"ahead\") and", "startsWith(\"nothing\") and")]),
    "a text that nobody reads ends the build": ("blz_run.blz", [("        OS.ignoreSigpipe()?\n", "")]),
    "a signal while a text is given is not heard": ("jobs.blz", [("if not some.ok or Jobs_stopped(self)", "if not some.ok")]),
    "a pipe is handed on to other programs": ("pipe.h", [("F_DUPFD_CLOEXEC", "F_DUPFD")], "-DBLITZ_UNCONTAINED", [("lib/preamble.h", "        __blitz_close_from(4);\n", "")]),
    "one that waits does not count as one that runs": ("units.blz", [("i - done + self.waiting.length >= most", "i - done >= most")]),
    "one waits for a program that is one unit": ("units.blz", [("    if how.eq(LAST_ONE) return end\n", "")]),
    "how a program ended is not noted": ("build.blz", [("        if u.jobs.signal == 0 Units.remember(u, LAST_ONE) end\n", "")]),
    "two wait where one may run": ("units.blz", [("if not both or not only", "if not both or true")]),
    "one that waits compiles in another way": ("units.blz", [("    give(&c, \"-x c -c - -o\")", "    if object.contains(\"/ahead\") c.arg(\"-fno-ident\") end\n    give(&c, \"-x c -c - -o\")")]),
    "one that waits in another folder is taken": ("units.blz", [("self.waiting[i].binds == u.binds and ", "")]),
    "one that waits for another runtime is taken": ("units.blz", [(" and self.waiting[i].pch.eq(self.pch) return i", " return i")]),
}
# And those that have no line here to take out.
RUN_CANNOT = {
    "a linker's line that was cut is run": "the text that is run by is the one whose SHA-256 was compared; it is not read again",
    "a job that is gone stops the cleanup": "what a kill or a wait gives is a Result, and no failure of it leaves a function",
    "the compile of a C header goes on after the build was stopped": "every compile is a process of the driver's, by the one Jobs.start",
    "a cache with no place ends the run": "its Error is `one unit: …` as any other is; no line of its own handles it",
}


def planted_run(b):
    """The steps over a driver with a fault in it, up to the first wrong build; what the fault's line says of them.
    After a wrong build the same step may find nothing where it looks, a file that no compiler wrote: that ends the
    list too. With no wrong build of this same fault it is this script's own error."""
    ended = ""
    b.planted = True
    try:
        quick(b)
    except Seen:
        pass
    except FileNotFoundError as e:
        if not b.bad:
            raise
        ended = f", ended by a missing file, {os.path.basename(e.filename)}"
    b.scratch.cleanup()
    return f"{b.bad} wrong in the first {b.n} builds{ended}"


def asked(only, names):
    """The names that `only` is a part of, or the one that it is."""
    return [only] if only in names else [n for n in names if only in n]


# One comparison of all the keys and one of all the objects, which a weakness of a single one takes out too.
TOGETHER = "if [ ${#sizes[@]} -eq $((2 * i)) ] && ["


def unplanted(read=None):
    """What keeps a weakness of either driver from being planted, a line for each: its text is not in the driver, or
    stands twice in units.sh, where it is one line's, or a driver has a weakness that the other neither has nor explains."""
    read = read or (lambda path: Bench.read(f"{REPO}/{path}").decode())
    changes = [(what, "tools/units.sh", [pair], True) for what, pair in MUTANTS.items()]
    changes.append(("one of all the keys or objects", "tools/units.sh", [(TOGETHER, "if false && [")], True))
    for what, (file, pairs, *more) in RUN_MUTANTS.items():
        changes.append((what, f"tools/run/{file}", pairs, False))
        changes += [(what, path, [(old, new)], False) for path, old, new in (more[1] if len(more) > 1 else ())]
    wrong = []
    for what, path, pairs, once in changes:
        text = read(path)
        for old, new in pairs:
            n = text.count(old)
            if n == 0 or (once and n > 1):
                wrong.append(f"{path} has {n} of {old!r} ({what})")
            elif old == new:
                wrong.append(f"{path} is as it was with {old!r} changed ({what})")
            text = text.replace(old, new, 1)
    wrong += [f"build/blz_run has no line for it, and RUN_CANNOT doesn't say why ({what})" for what in sorted(set(MUTANTS) - set(RUN_MUTANTS) - set(RUN_CANNOT))]
    wrong += [f"RUN_CANNOT says why there is none, and there is one, or none in units.sh ({what})" for what in sorted(set(RUN_CANNOT) - (set(MUTANTS) - set(RUN_MUTANTS)))]
    return wrong


def self_test():
    """The drivers have the text of every weakness, and where they lack some, each is named."""
    wrong = unplanted()
    gone = {"tools/units.sh": [MUTANTS[what][0] for what in ("a link is not followed", "what was used last goes first")],
            "tools/run/units.blz": [RUN_MUTANTS["one waits for a program that is one unit"][1][0][0]], "lib/preamble.h": [RUN_MUTANTS["a pipe is handed on to other programs"][3][0][1]]}

    def without(path):
        text = Bench.read(f"{REPO}/{path}").decode()
        for old in gone.get(path, ()):
            text = text.replace(old, "")
        return text
    said = unplanted(without)
    wrong += [f"{old!r} is taken out of {path}, and that is not said" for path, olds in gone.items() for old in olds if not any(line.startswith(f"{path} has 0 of {old!r}") for line in said)]
    for line in wrong:
        print(f"units_attack: {line}")
    if not wrong:
        print(f"units_attack: the drivers have the text of each of their {len(MUTANTS)} and {len(RUN_MUTANTS)} weaknesses")
    return bool(wrong)


def run_mutants(only):
    lived = []
    for what in asked(only, RUN_MUTANTS):
        planted = RUN_MUTANTS[what]
        b = Bench(True, planted)
        steps = planted_run(b)
        print(f"{'caught' if b.bad else 'LIVED '} {what} ({steps})", flush=True)
        if not b.bad:
            lived.append(what)
    for what, why in RUN_CANNOT.items():
        print(f"no line for: {what}: {why}")
    print(f"{len(lived)} of the weaknesses lived" if lived else "every weakness was caught")
    return 1 if lived else 0


def mutants(only=""):
    # Before the first is built, so that a line that is gone is not found half an hour later, and all of them at once.
    if wrong := unplanted():
        raise SystemExit("\n".join(f"units_attack: {line}" for line in wrong))
    if RUN:
        return run_mutants(only)
    with open(f"{REPO}/tools/units.sh", encoding="utf-8") as f:
        driver = f.read()
    lived = []
    for what in asked(only, MUTANTS):
        old, new = MUTANTS[what]
        text = driver
        if "$s.key" in old or "$s.o" in old:
            text = text.replace(TOGETHER, "if false && [")
        b = Bench(True, text.replace(old, new))
        steps = planted_run(b)
        print(f"{'caught' if b.bad else 'LIVED '} {what} ({steps})", flush=True)
        if not b.bad:
            lived.append(what)
    print(f"{len(lived)} of the weaknesses lived" if lived else "every weakness was caught")
    return 1 if lived else 0


def main(argv):
    # Whoever starts this in the background of a script, as the suite does, hands it SIGINT ignored, and what is
    # ignored stays so in every program that is started: a Ctrl-C would then reach nobody.
    signal.signal(signal.SIGINT, signal.default_int_handler)
    if argv[:1] == ["--blz-run"]:
        RUN["BLITZ_RUN"] = "driver"
        argv = argv[1:]
    if argv[:1] == ["--self-test"]:
        return self_test()
    if argv[:1] == ["--mutants"]:
        return mutants(*argv[1:2])
    b = Bench(argv[:1] == ["--quick"])
    quick(b)
    if not b.quick:
        b.env = {}
        damages(b)
        edits(b)
        at_once(b)
        stopped(b)
        seed = int(argv[0]) if argv else random.randrange(1 << 30)
        print(f"walk of seed {seed}")
        walk(b, seed)
    if b.bad:
        print(f"units_attack: {b.bad} of {b.n} builds wrong")
        return 1
    print(f"units_attack: {b.n} builds, none wrong")
    return 0


def whole(argv):
    """main, and nothing it started outlives it, however it ends."""
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, lambda n, _: sys.exit(128 + n))
    left, code = [], 1
    try:
        code = main(argv)
    finally:
        for b in BENCHES:
            for pid, what in alive(b.root):
                left.append(what)
                with contextlib.suppress(ProcessLookupError):
                    os.kill(pid, signal.SIGKILL)
        for what in left:
            print(f"units_attack: still running at the end, and ended: {what[:200]}", flush=True)
    return code or bool(left)


if __name__ == "__main__":
    sys.exit(whole(sys.argv[1:]))
