# Sourced, never executed: the driver's half of the chain under a stop
# (R70 R1). The runtime's half is lib/preamble.h, "The chain".
#
# WHY. A stop names its own site, and a signal names nothing: a null dereference
# or a runaway recursion reached the author as the shell's "Segmentation fault"
# against the line of blitz.sh that started the program. The runtime records the
# return addresses of every stop in the side file the driver names
# (BLITZ_CRASH_FILE); naming them is the driver's job, because it needs the
# binary's debug information and nothing a signal handler may call can read it.
#
# WHAT. blz_stop_chain <binary> <side file> [<checkout>] prints, on stderr:
#   - for a signal, the headline — `null dereference at list.blz:8 in
#     second_value` — and then one `  called from <fn> at <file>:<line>` per
#     Blitz frame that reached it;
#   - for a stop that printed its own report (overflow, bounds, a contract, an
#     arena cap), only the `called from` lines: the headline is its owner's.
#     A budget stop's chain is where the cap was crossed, not where that was
#     found (R70 R3), and its record says so (`L <words>`): its first
#     Blitz frame is introduced by those words — `crossed by the allocation in
#     <fn> at <file>:<line>` — instead of `called from`;
#   - for a stop inside a `test`, whose report the harness printed on the
#     test's FAILED line, that report again, headed by the test's name, so each
#     chain says which test it belongs to.
# A frame is a BLITZ frame when its source file is a .blz file — the runtime's
# own frames (lib/preamble.h) and libc's are not the program's and are left out.
# A frame repeated in a row is printed once with its count (×N), and so is a
# cycle of frames (mutual recursion). A cycle is looked for up to the number of
# DISTINCT frames in the chain, so the search is linear in the chain's length.
#
# addr2line gets each distinct address once: `-a` heads every answer with the
# address asked, `-i` adds the frames gcc inlined into it (at -O3), `-f` the
# function. The addresses are the binary's own — the runtime records offsets
# from the image's start, and the start's address in the file is added here —
# which is the only form a position-independent executable resolves.
#
# The tools are binutils' or LLVM's, whichever is installed (blz_chain_tool):
# LLVM's llvm-addr2line, llvm-nm, llvm-objcopy and llvm-objdump read the same
# flags and print the same lines. Without a namer or a symbol reader the
# record is reported as unnamed rather than dropped; without objcopy a frame is
# named by its C symbol. They read an ELF binary (Linux) and a PE one
# (Windows) alike; the one difference is where the image's start is written
# (blz_chain_base). A Mach-O binary (macOS) is named by atos, which every Mac
# with a C compiler has, where neither addr2line is installed (blz_chain_atos),
# and its frame table is read through otool's load commands.

# What a build whose stops the driver will name is compiled with, beside the
# flags every build carries: debug information and the runtime's recorder.
# The debug information is line tables only (-g1; clang reads it as
# -gline-tables-only): the `#line` map, so an address names a .blz line, and
# the functions' names and inlining, which `addr2line -f -i` reads. That is all
# the chain reads — no variable, type or scope, which full -g adds. It changes
# no instruction. Measured on `println("hi")` against a build without them,
# gcc: the binary is 1.47x larger at -O0 and 2.47x at -O3 (full -g: 2.0x and
# 5.0x), and its C compile takes 14% longer at -O0 (full -g: 17%); clang's
# takes 8% (full -g: 11%).
# And the unwinder's input at every instruction (-fasynchronous-unwind-tables):
# a fault stops a function mid-body, and the unwinder walks out of it and
# through the signal's frame only by tables that hold there. gcc emits them by
# default on x86-64, AArch64 and riscv64; clang does not for ARM, MIPS or s390x,
# where without them the handler's unwind ends at its own frame and the record
# has no Blitz frame. They are .eh_frame data: on x86-64 the disassembly of the
# same unit is identical with and without them, under gcc and clang.
BLZ_CCHAIN="-g1 -fasynchronous-unwind-tables -DBLITZ_STOP_CHAIN=1"

# blz_chain_tool <tool>: the program to run as <tool> — binutils' <tool>, else
# LLVM's llvm-<tool> — or nothing when neither is on PATH.
blz_chain_tool() {
    if command -v "$1" >/dev/null 2>&1; then echo "$1"
    elif command -v "llvm-$1" >/dev/null 2>&1; then echo "llvm-$1"
    fi
}

# blz_chain_base <binary>: the address the binary's image starts at, as the
# linker laid it out — what the runtime's offsets are counted from. In an ELF
# binary it is the linker's symbol __executable_start (0 in a
# position-independent executable, the load address in a fixed one); a PE
# binary's symbol table has no __ImageBase, and the address that symbol names
# is the header's ImageBase. In a Mach-O binary it is the executable's header,
# __mh_execute_header (the runtime's _mh_execute_header: C names take one more
# underscore there). Nothing when the binary has none of them.
# (awk reads its input to the end: leaving early would end nm with SIGPIPE,
# which a caller under pipefail reads as this function failing.)
blz_chain_base() {
    local nm objdump base
    nm=$(blz_chain_tool nm)
    objdump=$(blz_chain_tool objdump)
    base=$("$nm" "$1" 2>/dev/null | awk '$3 == "__executable_start" || $3 == "__mh_execute_header" { v = $1 } END { if (v != "") print v }') || base=""
    if [ -z "$base" ] && [ -n "$objdump" ]; then
        base=$("$objdump" -p "$1" 2>/dev/null | awk '$1 == "ImageBase" { v = $2 } END { if (v != "") print v }') || base=""
    fi
    echo "$base"
}

# blz_chain_namer: the program that names an address — binutils' or LLVM's
# addr2line, else atos — or nothing.
blz_chain_namer() {
    local t
    t=$(blz_chain_tool addr2line)
    if [ -z "$t" ] && command -v atos >/dev/null 2>&1; then t=atos; fi
    echo "$t"
}

# blz_chain_atos <binary> <base>: addr2line -a -f -i's answer, from atos, for
# the addresses on stdin (hex, one per line). atos reads the binary's dSYM —
# which the compiler writes beside a binary it compiles and links in one step
# with -g — and prints, per frame of an address, innermost first,
# `<function> (in <image>) (<file>:<line>)`; asked one address at a time, so
# its frames are that address's. -fullPath keeps the file's directory, which
# names a std/ module.
blz_chain_atos() {
    local bin="$1" base="$2" dwarf="$1" a
    [ -f "$bin.dSYM/Contents/Resources/DWARF/$(basename "$bin")" ] && dwarf="$bin.dSYM/Contents/Resources/DWARF/$(basename "$bin")"
    while read -r a; do
        echo "0x$a"
        atos -o "$dwarf" -l "0x$base" -i -fullPath "0x$a" 2>/dev/null | awk '
            { i = index($0, " (in "); fn = i > 0 ? substr($0, 1, i - 1) : "??"
              loc = "??:0"
              if (match($0, /\([^()]*:[0-9]+\)$/)) loc = substr($0, RSTART + 1, RLENGTH - 2)
              print fn; print loc }'
    done
}

# blz_stop_chain_platform: whether this machine builds the chain and can name
# it — the runtime records one on Linux (any libc), Windows and macOS, and a
# namer and a symbol reader are installed. The tests that read a chain ask
# here, so they and the driver agree on where a chain exists.
blz_stop_chain_platform() (
    local probe
    probe=$(mktemp -d) || return 1
    trap 'rm -rf "$probe"' EXIT
    printf '#include <stdlib.h>\n#if !defined(__linux__) && !defined(_WIN32) && !defined(__APPLE__)\n#error no chain\n#endif\nint main(void){return 0;}\n' > "$probe/probe.c"

    local ok=0
    gcc "$probe/probe.c" -o "$probe/probe" 2>/dev/null || ok=1   # cflags: not Blitz-emitted C
    rm -rf "$probe"
    [ $ok -eq 0 ] && [ -n "$(blz_chain_namer)" ] && [ -n "$(blz_chain_tool nm)" ]
)

blz_stop_chain() {
    local bin="$1" side="$2" home="${3:-${SCRIPT_DIR:-}}"
    [ -s "$side" ] || return 0
    local addr2line nm objcopy
    addr2line=$(blz_chain_namer)
    nm=$(blz_chain_tool nm)
    objcopy=$(blz_chain_tool objcopy)
    if [ -z "$addr2line" ] || [ -z "$nm" ]; then
        echo "  (the calls that reached this stop were recorded, but neither binutils' addr2line and nm, LLVM's, nor atos and nm are on PATH to name them)" >&2
        return 0
    fi
    # The record holds offsets from the image's start; addr2line wants the
    # binary's own addresses (blz_chain_base).
    local syms="$side.syms" base
    base=$(blz_chain_base "$bin")

    if [ -z "$base" ]; then
        echo "  (the calls that reached this stop were recorded, but $bin has no symbol table to name them from)" >&2
        return 0
    fi
    awk -v base="$base" '
        function hex(h,    i, n) { n = 0; h = tolower(h); for (i = 1; i <= length(h); i++) n = n * 16 + index("0123456789abcdef", substr(h, i, 1)) - 1; return n }
        $1 == "F" { $2 = sprintf("%x", hex($2) + hex(base)) }
        { print }
    ' "$side" > "$side.abs"
    if [ "$addr2line" = atos ]; then
        awk '$1 == "F" && !seen[$2]++ { print $2 }' "$side.abs" | blz_chain_atos "$bin" "$base" > "$syms"
    else
        awk '$1 == "F" && !seen[$2]++ { print $2 }' "$side.abs" | "$addr2line" -a -f -i -e "$bin" > "$syms" 2>/dev/null
    fi
    # addr2line names a frame by its C symbol; the compiler recorded, in the
    # binary, the name its author spells each renamed function by
    # (CodeGen_emit_frame_names): `Vec<i64>.push` for Vec_i64_push, `test
    # <name>` for a test block's function. Without objcopy, or in a binary with
    # no table, a frame keeps its symbol.
    local frames="$side.frames"
    : > "$frames"
    if [ -n "$objcopy" ] && "$objcopy" -O binary --only-section=.blitz.frames "$bin" "$frames.raw" 2>/dev/null; then
        tr -d '\000' < "$frames.raw" > "$frames"
    elif command -v otool >/dev/null 2>&1; then
        # Mach-O: the section __DATA,__blitz_frames, its bytes where its load
        # command says they are in the file (size in hex, offset in decimal).
        local at
        at=$(otool -l "$bin" 2>/dev/null | awk '
            $1 == "sectname" { cur = ($2 == "__blitz_frames") }
            cur && $1 == "size" { size = $2 }
            cur && $1 == "offset" { off = $2 }
            END { if (size != "" && off != "") print size, off }') || at=""
        if [ -n "$at" ]; then
            dd if="$bin" bs=1 skip=$(( ${at#* } )) count=$(( ${at% *} )) 2>/dev/null | tr -d '\000' > "$frames"
        fi
    fi
    rm -f "$frames.raw"
    awk -v cwd="$PWD/" -v home="$home/" -v symfile="$syms" -v framefile="$frames" '
        function norm(h) { sub(/^0x/, "", h); sub(/^0+/, "", h); return h }
        function label(f) {
            # A program built from units (tools/units.sh) names "." as the folder
            # its files are named from: an object is kept for every folder.
            while (index(f, "./") == 1) f = substr(f, 3)
            if (home != "/" && index(f, home "std/") == 1) return substr(f, length(home) + 1)
            if (index(f, cwd) == 1) return substr(f, length(cwd) + 1)
            return f
        }
        function commas(n,    s, out) {
            s = sprintf("%d", n); out = ""
            while (length(s) > 3) { out = "," substr(s, length(s) - 2) out; s = substr(s, 1, length(s) - 3) }
            return s out
        }
        function fname(f,    n) {
            if (!(f in fnames)) return f
            n = fnames[f]
            # A table-driven test runs one function for every row: the row is
            # named by the record (the harness wrote it), not by the function.
            if (crow != "" && n == "test " tname) n = n " case[" crow "]"
            return n
        }
        function times(n) { return n > 1 ? " (\303\227" commas(n) ")" : "" }
        function same(a, b) { return fn[a] == fn[b] && file[a] == file[b] && line[a] == line[b] && cnt[a] == cnt[b] }
        function flush_record(    i, j, m, p, k, ok, distinct, seen, first, lead, intro) {
            if (!open) return
            open = 0
            # The frame a stack overflow faulted in is the newest instance of
            # the recursion: counted with its caller, whose line is the call.
            if (overflow && n >= 2 && fn[1] == fn[2] && cnt[1] == 1) {
                cnt[2] += 1
                for (i = 1; i < n; i++) { fn[i] = fn[i+1]; file[i] = file[i+1]; line[i] = line[i+1]; cnt[i] = cnt[i+1] }
                n--
            }
            # Adjacent frames at one site are one line.
            m = 0
            for (i = 1; i <= n; i++) {
                if (m > 0 && fn[m] == fn[i] && file[m] == file[i] && line[m] == line[i]) { cnt[m] += cnt[i]; continue }
                m++
                fn[m] = fn[i]; file[m] = file[i]; line[m] = line[i]; cnt[m] = cnt[i]
            }
            n = m
            distinct = 0
            for (i = 1; i <= n; i++) if (!((fn[i], file[i], line[i]) in seen)) { seen[fn[i], file[i], line[i]] = 1; distinct++ }
            lead = name != "" ? "test " name ": " : ""
            first = 1
            if (headline != "") {
                if (n == 0) {
                    print lead headline " (no Blitz frame was on the stack)"
                } else if (overflow) {
                    print lead headline ": " fname(fn[1]) " at " file[1] ":" line[1] " in " fname(fn[1]) times(cnt[1])
                } else {
                    print lead headline " at " file[1] ":" line[1] " in " fname(fn[1]) times(cnt[1])
                }
                first = 2
            } else if (text != "") {
                print lead text
            }
            i = first
            intro = lbl
            while (i <= n) {
                k = 1
                for (p = 2; p <= distinct && i + 2 * p - 1 <= n; p++) {
                    k = 1
                    while (i + (k + 1) * p - 1 <= n) {
                        ok = 1
                        for (j = 0; j < p; j++) if (!same(i + j, i + k * p + j)) { ok = 0; break }
                        if (!ok) break
                        k++
                    }
                    if (k >= 2) break
                    k = 1
                }
                if (k < 2) p = 1
                for (j = 0; j < p; j++) {
                    print "  " (intro != "" ? intro : "called from") " " fname(fn[i+j]) " at " file[i+j] ":" line[i+j] times(cnt[i+j] * k)
                    intro = ""
                }
                i += p * k
            }
            if (cut) print "  (the chain is longer than the frame buffer that held it; it was cut here)"
        }
        BEGIN {
            # addr2line -a -f -i: the address, then a function line and a
            # file:line line per frame at it, innermost first.
            want = 0
            while ((getline l < symfile) > 0) {
                if (l ~ /^0x[0-9a-f]+$/) { cur = norm(l); nsym[cur] = 0; want = 0; continue }
                # A function has a symbol of its own at the linker (src/codegen_reach.blz);
                # the frame names are by the C name. (atos takes an underscore off.)
                if (want == 0) { sub(/^__?blitz_own_/, "", l); pending = l; want = 1; continue }
                sub(/ \(discriminator [0-9]+\)$/, "", l)
                k = nsym[cur]++
                sfn[cur, k] = pending
                c = 0
                for (q = length(l); q > 0; q--) if (substr(l, q, 1) == ":") { c = q; break }
                sfile[cur, k] = substr(l, 1, c - 1)
                sline[cur, k] = substr(l, c + 1)
                want = 0
            }
            close(symfile)
            # The frame names: `<symbol>\t<name>` per line.
            while ((getline l < framefile) > 0) {
                t = index(l, "\t")
                if (t > 1) fnames[substr(l, 1, t - 1)] = substr(l, t + 1)
            }
            close(framefile)
        }
        $1 == "R" { flush_record(); open = 1; n = 0; headline = ""; overflow = 0; name = ""; tname = ""; crow = ""; text = ""; cut = 0; lbl = ""; next }
        $1 == "H" { headline = substr($0, 3); next }
        $1 == "L" { lbl = substr($0, 3); next }
        $1 == "O" { overflow = 1; next }
        $1 == "N" { name = substr($0, 3); tname = name; next }
        $1 == "C" { name = name " case[" $2 "]"; crow = $2; next }
        $1 == "T" { text = substr($0, 3); next }
        $1 == "E" { if ($3 == "cut") cut = 1; next }
        $1 == "F" {
            a = norm($2)
            for (k = 0; k < nsym[a]; k++) {
                if (sfile[a, k] !~ /\.blz$/) continue
                n++
                fn[n] = sfn[a, k]; file[n] = label(sfile[a, k]); line[n] = sline[a, k]; cnt[n] = $3
            }
            next
        }
        END { flush_record() }
    ' "$side.abs" >&2
    rm -f "$syms" "$side.abs" "$frames"
}
