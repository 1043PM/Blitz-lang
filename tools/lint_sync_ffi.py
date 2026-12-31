#!/usr/bin/env python3
"""tools/lint_sync_ffi.py — C that shares an arena with a running task does it under the arena's lock, and a free joins the task first.

usage: tools/lint_sync_ffi.py [repo-root]    exit 1 on a declaration whose C does more
       tools/lint_sync_ffi.py --self-test

WHY. An arena's allocation moves its end and links its pages with no lock, so two
threads may not allocate in one at a time (#1571). The lifetime model accepts a
task that hands the arena it is joined at to C while its spawner allocates there,
if that C only looks at the arena under the arena's own lock: `Arena_checkCancelled`, the
check point of a long loop (#1861). It reads that off the declaration in std/:
the one effect is `sync`, and `@keeps(none)` and `@frees(none)` are stated
(Lcm_c_locks, src/lc_model.blz). Nothing else in the compiler reads the C.

WHAT. For each such declaration that takes a `*Arena`, its C in lib/preamble*.h
  - reads or writes a field of the arena only between __blitz_rt_lock and
    __blitz_rt_unlock, and
  - reaches no function that allocates in an arena, through any call.
A function that never returns (a runtime stop) is not followed.

And a free of the arena waits for the task before it reads what the task may be
writing: in Arena_reset and Arena_destroy, what is above the call that joins the
arena's tasks asks of the arena only whether it is live and whether its free is
running already. The move of an Error's text out of the arena stood there, and
walked the chunks a task was adding to.
"""
import glob
import os
import re
import sys

DECL = re.compile(r"((?:^(?:@|    |\)).*\n)*)^(?:pub )?fn (\w+)\(([^)\n]*)\)[^\n]*? performs ([^\n]*)\nend", re.M)
DEF = re.compile(r"^(?:__attribute__\(\((.*?)\)\)[ \t]*)?__BLZ_FNS?\b[^\n;(]*?\(?\b(\w+)\)?\(([^;{}]*?)\)[ \t]*\{", re.M)
ALLOCATES = re.compile(r"arena_alloc|Arena_allocBytes|_arena_grow|Arena_tryAllocBytes")
CALL = re.compile(r"\(?\b([A-Za-z_]\w*)\)?\s*\(")


def declared(std):
    """(name, the C names of its `*Arena` parameters' positions) of each declaration in the text @std the model takes to lock."""
    out = []
    for marks, name, params, effects in DECL.findall(std):
        at = [i for i, p in enumerate(params.split(",")) if re.search(r":\s*\*Arena\b", p)]
        if at and effects.strip() == "sync" and "@keeps(none)" in marks and "@frees(none)" in marks:
            out.append((name, at))
    return out


def defined(c):
    """{name: (its parameters, its body, does it return)} of the runtime's functions in the text @c."""
    # (All in one pass, so that none of the three is read inside another.)
    c = re.sub(r"\"(?:[^\"\\\n]|\\.)*\"|'(?:[^'\\\n]|\\.)*'|//[^\n]*|/\*.*?\*/", lambda m: '""' if m[0][0] in "\"'" else "", c, flags=re.S)
    out = {}
    for m in DEF.finditer(c):
        depth, at = 1, m.end()
        while depth and at < len(c):
            depth += {"{": 1, "}": -1}.get(c[at], 0)
            at += 1
        out.setdefault(m[2], (m[3], c[m.end():at - 1], "noreturn" not in (m[1] or "")))
    return out


def faults(std, c):
    fns, bad, seen = defined(c), [], 0
    for name, at in declared(std):
        seen += 1
        if name not in fns:
            bad.append(f"{name}: no definition in lib/preamble*.h")
            continue
        params, body, _ = fns[name]
        for i in at:
            a = re.search(r"(\w+)\s*$", params.split(",")[i])[1]
            free = re.sub(rf"__blitz_rt_lock\(&{a}->meta_mutex\);.*?__blitz_rt_unlock\(&{a}->meta_mutex\);", "", body, flags=re.S)
            if re.search(rf"\b{a}\s*->", free):
                bad.append(f"{name}: reads or writes a field of its arena outside the arena's lock")
            if free == body:
                bad.append(f"{name}: does not take its arena's lock")
        todo, been = [name], {name}
        while todo:
            for callee in CALL.findall(fns[todo.pop()][1]):
                if ALLOCATES.search(callee):
                    bad.append(f"{name}: reaches {callee}, which allocates in an arena")
                    todo = []
                    break
                if callee in fns and callee not in been and fns[callee][2]:
                    been.add(callee)
                    todo.append(callee)
    return seen, bad


# A free: the call that joins the arena's tasks, and what it may ask of the arena above that.
FREES = {"Arena_reset": "_blitz_arena_cancel_and_join", "Arena_destroy": "_blitz_arena_await_tasks"}
# (__BLZ_ARENA_IN checks the tag of its address: it reads the page's, and nothing of the arena.)
ABOVE = {"__blitz_arena_live", "__blitz_arena_freeing", "__BLZ_ARENA_IN"}


def free_faults(c):
    fns, bad = defined(c), []
    for free, join in FREES.items():
        if free not in fns:
            bad.append(f"{free}: no definition in lib/preamble*.h")
            continue
        params, body, _ = fns[free]
        a = re.search(r"(\w+)\s*$", params.split(",")[0])[1]
        above, joins, _ = body.partition(join)
        if not joins:
            bad.append(f"{free}: does not call {join}")
            continue
        if re.search(rf"\b{a}\s*->", above):
            bad.append(f"{free}: reads or writes a field of the arena before {join}")
        for m in re.finditer(rf"\(?\b(\w+)\)?\s*\((?=[^()]*\b{a}\b)", above):
            if m[1] not in ABOVE and m[1] != "if":
                bad.append(f"{free}: hands the arena to {m[1]} before {join}")
    return bad


STD = "@keeps(none) @frees(none)\npub fn look(arena: *Arena) -> Result<void> performs sync\nend\n"
C = """__BLZ_FN int32_t help(int32_t x) { return x; }
__attribute__((noreturn)) __BLZ_FN void stop(void) { arena_alloc(0, 1); }
__BLZ_FN Result_void look(Arena* a, const char* where) {
    if (where == NULL) stop();
    __blitz_rt_lock(&a->meta_mutex);
    int on = a->cancelling;
    __blitz_rt_unlock(&a->meta_mutex);
    return help(on) ? Ok_void() : Ok_void();
}
"""


def self_test():
    want = {
        "as it should be": (STD, C, 0),
        "a field outside the lock": (STD, C.replace("    return help", "    a->offset = 0;\n    return help"), 1),
        "no lock": (STD, C.replace("__blitz_rt_lock(&a->meta_mutex);", "").replace("a->cancelling", "0").replace("__blitz_rt_unlock(&a->meta_mutex);", ""), 1),
        "an allocation": (STD, C.replace("return help(on)", "return (arena_alloc_aligned)(a, 8, 8, where)"), 1),
        "an allocation a call down": (STD, C.replace("{ return x; }", "{ arena_alloc(0, 8); return x; }"), 1),
        "no definition": (STD, "", 1),
    }
    for what, (std, c, n) in want.items():
        seen, bad = faults(std, c)
        if seen != 1 or len(bad) != n:
            sys.exit(f"✗ lint_sync_ffi self-test: {what}: {seen} declarations read, {bad}")
    for std in (STD.replace("sync", "fs"), STD.replace("@keeps(none) ", ""), STD.replace("*Arena", "i64")):
        if faults(std, C)[0]:
            sys.exit(f"✗ lint_sync_ffi self-test: a declaration the model doesn't take to lock is read: {std}")
    free = "".join(f"__BLZ_FN void {f}(Arena* a, const char* where) {{\n    if (a == NULL) return;\n    __blitz_arena_live(a, where);\n    ({j})(a, where);\n    rescue(a);\n    a->offset = 0;\n}}\n" for f, j in FREES.items())
    live = "    __blitz_arena_live(a, where);\n"
    for what, c, n in (("as it should be", free, 0), ("its address checked before the join", free.replace(live, "    __BLZ_ARENA_IN(a, where);\n" + live), 0), ("a walk before the join", free.replace(live, live + "    if (holds) rescue(a);\n", 1), 1),
                       ("a field before the join", free.replace(live, live + "    if (a->budget) x();\n", 1), 1), ("no join", free.replace("(_blitz_arena_await_tasks)(a, where);", ""), 1)):
        if len(free_faults(c)) != n:
            sys.exit(f"✗ lint_sync_ffi self-test: a free, {what}: {free_faults(c)}")


def main(argv):
    if "--self-test" in argv:
        return self_test()
    root = argv[0] if argv else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    read = lambda pattern: "\n".join(open(p, encoding="utf-8").read() for p in sorted(glob.glob(os.path.join(root, pattern))))
    c = read("lib/preamble*.h")
    seen, bad = faults(read("std/*.blz"), c)
    if not seen:
        bad.append("no declaration of std/ is one: `Arena_checkCancelled` was, and this check or the declaration has changed")
    if bad:
        print("✗ C of std/ whose declaration says that it uses an arena under the arena's lock alone (`performs sync`, `@keeps(none)`, `@frees(none)`):")
        for b in bad:
            print("    " + b)
        print("  The lifetime model lets a task call it while another thread allocates in that arena (Lcm_c_locks): lock, or declare what it does.")
    late = free_faults(c)
    if late:
        print("✗ A free of an arena uses it before the tasks that may still allocate in it are joined:")
        for b in late:
            print("    " + b)
    if bad or late:
        sys.exit(1)


if __name__ == "__main__":
    main(sys.argv[1:])
