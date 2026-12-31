#!/usr/bin/env python3
"""lint_user_ffi.py [--self-test]: a function of lib/preamble_user_ffi.h that needs a program's type stands behind its own name.

Its C names a type that only a program's C has (`Process`, `Result_FileStat`), so it is compiled where the program calls it and
nowhere else: codegen defines `__BLZ_CALLS_<name>` for each function that is called (CodeGen_say_called), with its types. (C
without `__BLZ_CALLS` is an older compiler's, and has them all.) A guard
on anything else asks another question. `#ifdef Ok_Proc` asked whether some function of std/ returned a `Result<Process>`; once a
program held only what it names, a function that took a `Process` alone had no C. Each block is held to its guard here, so that a new one is.
"""
import os, re, sys
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def own_types(preamble):
    """The types that the runtime has in every program."""
    c = re.sub(r"//.*|/\*.*?\*/", "", preamble)
    return set(re.findall(r"^\}\s*(\w+)\s*;", c, re.M)) | set(re.findall(r"^typedef\s+(?:struct\s+)?[\w\s*]*?\b(\w+)\s*;", c, re.M)) | {"void", "const", "char", "int", "bool", "struct", "unsigned", "long", "double", "float", "size_t"}

def faults(header, known):
    out, stack, seen = [], [], 0
    for n, l in enumerate(header.split("\n"), 1):
        d = re.match(r"\s*#\s*(ifdef|ifndef|if|elif|else|endif)\b(.*)", l)
        if d:
            if d[1] in ("ifdef", "ifndef", "if"): stack.append(d[2] if d[1] != "ifndef" else "")
            elif d[1] == "endif": stack.pop()
            if d[1] in ("ifdef", "if", "elif") and re.search(r"\b(Ok|Error|Result)_\w+", d[2]):
                out.append(f"line {n}: a guard on `{d[2].strip()}`: whether a type is there is not whether the function is called")
            continue
        f = re.match(r"static inline ([\w*\s]+?)\s*\*?\s*(\w+)\(([^)]*)\)\s*\{", l)
        if f is None: continue
        seen += 1
        params = [re.sub(r"\b\w+$", "", p.strip()) for p in f[3].split(",") if p.strip() not in ("", "void")]
        needs = [w for part in [f[1]] + params for w in re.findall(r"[A-Za-z_]\w*", part) if w not in known]
        if needs and not any(f"defined(__BLZ_CALLS_{f[2]}) || !defined(__BLZ_CALLS)" in g for g in stack):
            out.append(f"line {n}: `{f[2]}` needs {', '.join(sorted(set(needs)))} of the program and is not behind `#if defined(__BLZ_CALLS_{f[2]}) || !defined(__BLZ_CALLS)`")
    return out, seen

def main():
    known = own_types(open(REPO + "/lib/preamble.h").read()); real = open(REPO + "/lib/preamble_user_ffi.h").read()
    if "--self-test" in sys.argv:
        ok = "#if defined(__BLZ_CALLS_Foo_shut) || !defined(__BLZ_CALLS)\nstatic inline Result_void Foo_shut(Foo f, const char* where) {\n}\n#endif\n"
        rows = [("its own name", ok, 0), ("no guard", ok.split("\n", 1)[1].replace("#endif\n", ""), 1), ("a type's", ok.replace("__BLZ_CALLS_Foo_shut", "Ok_Foo"), 2), ("one that an older compiler can't pass", ok.replace(" || !defined(__BLZ_CALLS)", ""), 1),
                ("another function's", ok.replace("CALLS_Foo_shut", "CALLS_Foo_open"), 1), ("none needed", "static inline Result_bool Stdin_x(string s) {\n}\n", 0),
                ("a result of the program's", "static inline Result_Foo Foo_make(i64 n) {\n}\n", 1), ("and a platform", ok.replace("#if defined(__BLZ_CALLS_Foo_shut) || !defined(__BLZ_CALLS)", "#if (defined(__BLZ_CALLS_Foo_shut) || !defined(__BLZ_CALLS)) && defined(BLZ_HAS_X)"), 0)]
        bad = [f"{w}: {faults(h, known)[0]}" for w, h, n in rows if len(faults(h, known)[0]) != n]
        if bad: print("\n".join("✗ self-test: " + b for b in bad)); sys.exit(1)
        print(f"self-test: {len(rows)} guards told apart ✓"); return
    out, seen = faults(real, known)
    if seen < 6: out.append(f"{seen} functions read: this lint reads the header wrong")
    if out: print("\n".join("✗ lib/preamble_user_ffi.h: " + o for o in out)); sys.exit(1)
    print(f"✓ lib/preamble_user_ffi.h: {seen} functions, each that needs a program's type behind its own name")
main()
