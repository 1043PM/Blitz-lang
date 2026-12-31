#!/usr/bin/env bash
# `blz run --target=wasm32-wasip1` hands the module its grant and nothing else
# (R73 §3.8).
#
# The module used to be given the launch directory, its whole subtree, whatever
# the program's grant said. The compiler now states the directories the grant
# needs (`// blitz-preopen:` in the emitted C, Grant_host_dirs) and the launcher
# preopens exactly those, under their absolute names, with the module started in
# the launch directory (blz_wasm_preopens, __blitz_wasi_enter_launch_dir).
#
# What the HOST holds is observed through a C function the program binds with
# `@extern`, which opens a path with fopen and so passes no leaf check: a path
# it can open is one the host handed over. Each row has its control — the same
# module under `--dir .` opens what the projection keeps from it — and the
# arguments the launcher gave wasmtime are read back through a wrapper.
#
# Needs the WASI toolchain (tools/wasi_toolchain.sh). Missing, the test is not
# run and says so (tools/unchecked.sh); under CI, which installs it, that is a failure.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/wasi_toolchain.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_wasm_preopen.XXXXXX")"
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

blz_wasi_toolchain 1
if [ -n "$WASI_MISSING" ]; then
    . "$REPO/tools/unchecked.sh"
    blz_unchecked "the wasm32-wasip1 preopens (api_test_wasm_preopen.sh)" "$WASI_MISSING"
fi
REAL_WASMTIME=$(command -v "$WASMTIME")
# The wasmtime the launcher runs records its arguments, one per line.
cat > "$TMP/wasmtime" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$TMP/wasmtime.args"
exec "$REAL_WASMTIME" "\$@"
EOF
chmod +x "$TMP/wasmtime"
export WASMTIME="$TMP/wasmtime"

L="$TMP/launch"
mkdir -p "$L/data" "$L/abs" "$TMP/abs" "$TMP/shared"
printf 'in\n' > "$L/data/in.txt"
printf 'secret\n' > "$L/secret.txt"
printf 'relative\n' > "$L/abs/a.txt"
printf 'absolute\n' > "$TMP/abs/a.txt"
printf 'shared\n' > "$TMP/shared/s.txt"
cat > "$L/probe.h" <<'EOF'
#include <stdio.h>
static inline i64 raw_can_read(string path) {
    char buf[4096];
    if (BLZ_LEN(path) < 0 || BLZ_LEN(path) >= (i64)sizeof buf) return 0;
    memcpy(buf, path.data, (size_t)BLZ_LEN(path));
    buf[BLZ_LEN(path)] = '\0';
    FILE* f = fopen(buf, "r");
    if (f == NULL) return 0;
    fclose(f);
    return 1;
}
EOF
PROBE='@extern(header: "probe.h")
@keeps(none)
fn raw_can_read(path: string) -> i64 performs unsafe
end
'
cd "$L" || fail "cannot cd to the launch directory"

# run <name>: blz run --target, stdout in <name>.out, status in RC.
run() {
    RC=0
    "$REPO/blitz.sh" run "$1.blz" --target=wasm32-wasip1 "${@:2}" > "$1.out" 2> "$1.err" || RC=$?
}
out_is() {
    printf '%s\n' "${@:2}" > "$1.want"
    diff "$1.want" "$1.out" > "$1.diff" 2>&1 || { cat "$1.diff" "$1.err"; fail "$1: stdout is not what the grant admits"; }
}
# The `--dir` arguments wasmtime was given, as HOST::GUEST with the host's side
# directory written <side>, one per line.
dirs_of_last_run() {
    awk 'prev == "--dir" { print } { prev = $0 }' "$TMP/wasmtime.args" | sed -E 's#^[^:]*/blitz_wasm\.[A-Za-z0-9]+/#<side>/#'
}

# ── 1. A subtree grant: data/ is handed over, and nothing else ──────────────
cat > preopen_sub.blz <<EOF
allow fs path("data/*"), stdio, unsafe

$PROBE
fn main()
    println(File.read(ambient, "data/in.txt") ?? "unreadable")
    println(raw_can_read("data/in.txt"))
    println(raw_can_read("secret.txt"))
    println(raw_can_read("$TMP/abs/a.txt"))
end
EOF
run preopen_sub
[ "$RC" -eq 0 ] || { cat preopen_sub.err; fail "subtree: exit status $RC"; }
out_is preopen_sub "in" "" 1 0 0
printf '%s\n' "<side>/preopen0::$L/data" "<side>/launch::$L" > preopen_sub.dirs.want
dirs_of_last_run > preopen_sub.dirs
diff preopen_sub.dirs.want preopen_sub.dirs || fail "subtree: the module was not handed exactly data/ (and an empty stand-in for the launch directory)"
# Control: the same module given the launch directory reads the secret.
"$REAL_WASMTIME" run --dir . "$REPO/build/programs/preopen_sub.wasm" > preopen_sub.ctl 2>&1 || true
[ "$(sed -n 4p preopen_sub.ctl)" = 1 ] || { cat preopen_sub.ctl; fail "control: under --dir . the probe cannot read secret.txt, so the row above proves nothing"; }

# ── 2. No file grant: no preopen at all ─────────────────────────────────────
cat > preopen_none.blz <<EOF
$PROBE
fn main()
    println(raw_can_read("data/in.txt"))
end
EOF
run preopen_none
[ "$RC" -eq 0 ] || { cat preopen_none.err; fail "no grant: exit status $RC"; }
out_is preopen_none 0
[ "$(dirs_of_last_run)" = "<side>/launch::$L" ] || { dirs_of_last_run; fail "no grant: the module was handed a directory"; }

# ── 3. The whole filesystem: relative and absolute paths keep their meaning ──
# wasi-libc resolves every path against one root, so `abs/a.txt` and
# `/…/abs/a.txt` would be one file there; natively they are two.
cat > preopen_whole.blz <<EOF
fn main()
    println(File.read(ambient, "abs/a.txt") ?? "unreadable")
    println(File.read(ambient, "$TMP/abs/a.txt") ?? "unreadable")
    println(File.read(ambient, "../shared/s.txt") ?? "unreadable")
end
EOF
run preopen_whole
[ "$RC" -eq 0 ] || { cat preopen_whole.err; fail "whole filesystem: exit status $RC"; }
out_is preopen_whole "relative" "" "absolute" "" "shared" ""
[ "$(dirs_of_last_run)" = "<side>/preopen0::/" ] || { dirs_of_last_run; fail "whole filesystem: the module was not handed the root alone"; }

# ── 4. A write grant: its directory is made, and the file lands there ───────
cat > preopen_write.blz <<EOF
allow fs path("out/**"), stdio
allow fs path("journal.txt")

fn main()
    File.write("out/r.txt", "written")?
    File.write("journal.txt", "kept")?
    println("done")
end
EOF
run preopen_write
[ "$RC" -eq 0 ] || { cat preopen_write.err; cat "$TMP/wasmtime.args"; ls -la . out 2>&1; fail "write grant: exit status $RC"; }
[ -d out ] || fail "write grant: out/ was not made for the module"
[ "$(cat out/r.txt 2>/dev/null)" = written ] || fail "write grant: out/r.txt was not written"
[ "$(cat journal.txt 2>/dev/null)" = kept ] || fail "write grant: journal.txt was not written"
# One path is held at the directory it is in: the launch directory itself.
printf '%s\n' "<side>/preopen0::$L/out" "<side>/preopen1::$L" > preopen_write.dirs.want
dirs_of_last_run > preopen_write.dirs
diff preopen_write.dirs.want preopen_write.dirs || fail "write grant: the preopens are not out/ and the directory journal.txt is in"

# ── 5. A grant beside the launch directory, spelled with `..` ───────────────
cat > preopen_up.blz <<EOF
allow fs path("../shared/*"), stdio, unsafe

$PROBE
fn main()
    println(File.read(ambient, "../shared/s.txt") ?? "unreadable")
    println(raw_can_read("../abs/a.txt"))
end
EOF
run preopen_up
[ "$RC" -eq 0 ] || { cat preopen_up.err; fail "../ grant: exit status $RC"; }
out_is preopen_up "shared" "" 0

# ── 6. The trace file is the driver's: written, and no grant widened for it ─
cat > preopen_traced.blz <<EOF
fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    println("traced")
end
EOF
run preopen_traced --trace=arenas --trace-file=trace.jsonl
[ "$RC" -eq 0 ] || { cat preopen_traced.err; fail "trace: exit status $RC"; }
[ -s trace.jsonl ] || fail "trace: the trace file is empty"
grep -q "::$L/" <<< "$(dirs_of_last_run)" && fail "trace: a directory beneath the launch directory was handed over for the trace file"

# ── 7. A name wasmtime cannot take: refused, never a different directory ────
mkdir -p "$TMP/a::b"
cp preopen_sub.blz probe.h "$TMP/a::b/"
RC=0
(cd "$TMP/a::b" && "$REPO/blitz.sh" run preopen_sub.blz --target=wasm32-wasip1) > colon.out 2> colon.err || RC=$?
[ "$RC" -ne 0 ] || fail "a launch directory with '::' was run"
grep -q "E_TARGET_PREOPEN" colon.err || { cat colon.err; fail "a launch directory with '::': no E_TARGET_PREOPEN"; }

# ── 8. A run executes its own module ────────────────────────────────────────
# Every run of a program named app installs build/programs/app.wasm. Two of them at once,
# from two directories, each ran whichever module was installed last (15 of 15
# tries before a run kept a name of its own, $BIN_RUN). Each must print its own.
mkdir -p "$TMP/twin_a" "$TMP/twin_b"
printf 'fn main()\n    println("twin a")\nend\n' > "$TMP/twin_a/preopen_twin.blz"
printf 'fn main()\n    for i in 0 .. 3000\n        print("")\n    end\n    println("twin b")\nend\n' > "$TMP/twin_b/preopen_twin.blz"
for i in 1 2 3 4 5; do
    (cd "$TMP/twin_a" && "$REPO/blitz.sh" run preopen_twin.blz --target=wasm32-wasip1 > out 2>&1) &
    (cd "$TMP/twin_b" && "$REPO/blitz.sh" run preopen_twin.blz --target=wasm32-wasip1 > out 2>&1) &
    wait
    [ "$(tail -1 "$TMP/twin_a/out")" = "twin a" ] && [ "$(tail -1 "$TMP/twin_b/out")" = "twin b" ] \
        || fail "two runs of programs of one name: a printed '$(tail -1 "$TMP/twin_a/out")', b '$(tail -1 "$TMP/twin_b/out")'"
done

echo "ok: a wasm32-wasip1 module is handed exactly its grant's directories, under their own names"
