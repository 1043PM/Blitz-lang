#!/usr/bin/env bash
#
# NO CHECK READS A PIPE WHOSE CONSUMER STOPS EARLY — the gate on this repo's shell.
#
# THE DEFECT. Under `set -o pipefail` a pipeline's status is its last FAILING
# stage, not its last stage. A consumer that stops reading before its input ends
# — `grep -q` on its first match, `head` after N lines — leaves the producer
# writing into a closed pipe, and the producer's next write dies of SIGPIPE
# (status 141). Bash writes a builtin's output a line or a buffer at a time, so
# whether a next write exists is a race the scheduler decides. The check then
# answers the opposite of the truth:
#
#   printf '%s\n' "$slugs" | grep -qx "$slug" || red "not found"   # a FOUND slug reported missing
#   tar -tzf "$T" | grep -qE '\.\.' && die "unsafe path"            # an unsafe tarball ACCEPTED
#   sed 's/^/  /' "$err" | head -5                                  # under set -e: exit 141, silently
#
# The first failed `blz check` once (tools/rosetta.sh's idiom lint), and 17 of
# 600 lint runs under load. The second made `blz install`'s traversal pre-scan
# accept a `../` tarball 20 runs of 20 once its listing was ~4,000 entries, and
# the symlink scan beside it likewise. The third is deterministic once the
# input outgrows one buffer.
#
# THE RULE. A consumer that stops reading early never reads from a pipe whose
# status is read. It reads a here-string, a file, or a process substitution —
#     grep -q PAT <<< "$var"      grep -q PAT < <(cmd)      head -n 5 FILE | sed …
# — none of which makes the producer a stage, so its SIGPIPE is nobody's
# status. Two forms of it are checked:
#
#   A. A `grep` whose only product is its status (-q, --quiet, --silent, or
#      stdout sent to /dev/null, which GNU grep treats as -q) never reads from
#      a pipe. Its status is the whole reason it runs, so it is always read —
#      under this file's pipefail, or under that of whoever sources the file.
#      Every shell file, whatever options it sets: one spelling for "does X
#      contain Y", right under any options.
#   B. Under pipefail, a stage that stops early for its OUTPUT (`head`, `read`,
#      `grep -m/-l/-L`, a `sed` script with a q/Q command, an `awk` program
#      with an `exit`) never reads from a pipe where the pipeline's status can
#      be read: as a statement (errexit, a condition, or a caller testing a
#      function's last command read it — a line cannot see which), or as the
#      value of an assignment that errexit or a condition reads. Inside a
#      command substitution that is an argument the status is dropped, so it is
#      admitted there; so is a statement that drops it on purpose, `|| true` or
#      `|| :`.
#
# A file runs under pipefail (errexit) when it says so with `set`. A file with
# no shebang is SOURCED, runs under its caller's options, and is held to both.
#
# SCOPE. Every tracked shell script — `*.sh`, and any file whose shebang runs
# sh or bash (bin/blz, tools/hooks/*). This file is scanned too: its
# fixtures are heredoc bodies, which the scanner reads as data.
#
# NON-VACUITY. `--self-test` feeds the scanner every shape it must report and
# every shape it must admit (a here-string, a quoted `|`, a heredoc body, a
# comment, a case pattern, a dropped status, …). Over the tree as it stood
# before the rule, it reports 186 [A] sites in 36 files and 13 [B] sites.
#
# Usage:
#   tools/lint_sigpipe.sh [file ...]
#   tools/lint_sigpipe.sh --self-test
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO" || exit 2

# scan <file> <pipefail 0|1> <errexit 0|1> — print "file:line: [A|B] text" per site.
# LC_ALL=C: bytes, so substr() is constant-time on files that hold UTF-8.
scan() {
    LC_ALL=C awk -v fname="$1" -v pipefail="$2" -v errexit="$3" -v sq="'" '
    # ── pass 1: mask everything that is not shell code ───────────────────────
    # Quoted text, ${...}, arithmetic, case patterns, comments and heredoc
    # bodies become "_" (or vanish), so a `|` or a `grep -q` in them is not
    # code. Code in a command substitution — one inside double quotes too — is
    # kept, and every kept byte carries its substitution depth.
    function push(k) { sp++; K[sp] = k; P[sp] = 0; if (k == "C" || k == "K") dep++ }
    function pop()   { if (K[sp] == "C" || K[sp] == "K") dep--; sp-- }
    function out(s,    x) { m = m s; for (x = 1; x <= length(s); x++) dd = dd (dep > 9 ? 9 : dep) }
    function wordstart(c) { return c == "" || c ~ /[ \t;&|()<>]/ }
    function cmdpos(i,    pre) {           # does a command word start at i?
        pre = substr(line, 1, i - 1); sub(/[ \t]+$/, "", pre)
        return pre == "" || pre ~ /[;&|({]$/ || pre ~ /(^|[ \t;])(then|do|else)$/
    }
    BEGIN { sp = 1; K[1] = "T"; P[1] = 0; dep = 0; nh = 0; hdoc = ""; cn = 0 }
    {
        n++; SRC[n] = $0; m = ""; dd = ""
        if (hdoc != "") {                       # a heredoc body is data
            t = $0; if (hstrip) sub(/^\t+/, "", t)
            if (t == hdoc) { hq++; if (hq <= nh) { hdoc = HD[hq]; hstrip = HS[hq] } else { hdoc = ""; nh = 0 } }
            M[n] = ""; D[n] = ""; DE[n] = dep; Q[n] = 0; next
        }
        line = $0; L = length(line)
        for (i = 1; i <= L; i++) {
            c = substr(line, i, 1); c2 = substr(line, i, 2); k = K[sp]
            if (k == "S") { if (c == sq) { out(c); pop() } else out("_"); continue }
            if (k == "A") { if (c == "\\") { out("__"); i++ } else if (c == sq) { out(c); pop() } else out("_"); continue }
            if (k == "B") {
                if (c == "\\") { out("__"); i++ } else if (c == "{") { P[sp]++; out("_") }
                else if (c == "}") { if (P[sp] == 0) { out(c); pop() } else { P[sp]--; out("_") } }
                else out("_")
                continue
            }
            if (k == "R") {                     # $(( )) / (( )): P counts to the last )
                if (c == "(") P[sp]++
                if (c == ")") { P[sp]--; if (P[sp] < 0) { out(c); pop(); continue } }
                out("_"); continue
            }
            if (k == "D") {
                if (c == "\\") { out("__"); i++; continue }
                if (c == "\"") { out(c); pop(); continue }
                if (substr(line, i, 3) == "$((") { out("$(("); i += 2; push("R"); P[sp] = 1; continue }
                if (c2 == "$(") { out(c2); i++; push("C"); continue }
                if (c2 == "${") { out(c2); i++; push("B"); continue }
                if (c == "`") { out(c); push("K"); continue }
                out("_"); continue
            }
            # code: top level (T), a $( ) substitution (C) or a backtick one (K)
            prev = (i > 1) ? substr(line, i - 1, 1) : ""
            if (c == "\\") { if (i == L) out("\\"); else { out("__"); i++ }; continue }
            if (c == "#" && wordstart(prev)) break
            if (c ~ /[a-z]/ && wordstart(prev) && match(substr(line, i), /^[a-z]+/)) {
                w = substr(line, i, RLENGTH)
                if (w == "case" && cmdpos(i)) { cn++; CST[cn] = 1 }
                else if (cn && CST[cn] == 1 && w == "in") CST[cn] = 2
                else if (cn && CST[cn] >= 2 && w == "esac") cn--
                else if (cn && CST[cn] == 2) { for (x = 0; x < RLENGTH; x++) out("_"); i += RLENGTH - 1; continue }
            }
            if (cn && CST[cn] == 2) {           # a case pattern: its | is alternation
                if (c ~ /[ \t]/) { out(c); continue }
                if (c == "(" && CPAT[cn] == 0) { out(c); CPAT[cn] = 1; continue }
                if (c == ")") { out(c); CST[cn] = 3; CPAT[cn] = 0; continue }
                if (c == "|") { out("_"); CPAT[cn] = 1; continue }
                CPAT[cn] = 1
            }
            if (cn && CST[cn] == 3 && c2 == ";;") { out(c2); i++; CST[cn] = 2; CPAT[cn] = 0; if (substr(line, i + 1, 1) == "&") { out("&"); i++ }; continue }
            if (cn && CST[cn] == 3 && c2 == ";&") { out(c2); i++; CST[cn] = 2; CPAT[cn] = 0; continue }
            if (c == sq) { out(c); push("S"); continue }
            if (c == "\"") { out(c); push("D"); continue }
            if (c2 == "$" sq) { out(c2); i++; push("A"); continue }
            if (substr(line, i, 3) == "$((") { out("$(("); i += 2; push("R"); P[sp] = 1; continue }
            if (c2 == "((" && wordstart(prev)) { out("(("); i++; push("R"); P[sp] = 1; continue }
            if (c2 == "$(") { out(c2); i++; push("C"); continue }
            if (c2 == "${") { out(c2); i++; push("B"); continue }
            if (c == "`") { if (k == "K") { pop(); out(c) } else { out(c); push("K") }; continue }
            if (c == "(") { P[sp]++; out(c); continue }
            if (c == ")") {
                if (k == "C" && P[sp] == 0) { pop(); out(c) } else { if (P[sp] > 0) P[sp]--; out(c) }
                continue
            }
            if (c2 == "<<" && substr(line, i + 2, 1) != "<" && prev != "<") {
                j = i + 2; strip = 0
                if (substr(line, j, 1) == "-") { strip = 1; j++ }
                while (substr(line, j, 1) ~ /[ \t]/) j++
                rest = substr(line, j)
                if (match(rest, "^[\"" sq "]?[A-Za-z_][A-Za-z0-9_]*[\"" sq "]?")) {
                    w = substr(rest, 1, RLENGTH); gsub("[\"" sq "]", "", w)
                    nh++; HD[nh] = w; HS[nh] = strip
                    out(substr(line, i, j - i)); for (x = 1; x <= RLENGTH; x++) out("_")
                    i = j + RLENGTH - 1; continue
                }
            }
            out(c)
        }
        M[n] = m; D[n] = dd; DE[n] = dep; Q[n] = (K[sp] == "S" || K[sp] == "D" || K[sp] == "A" || K[sp] == "B")
        if (nh > 0 && hdoc == "") { hq = 1; hdoc = HD[1]; hstrip = HS[1] }
    }
    # ── pass 2: find each pipe, read its consumer, decide ────────────────────
    function ch(pos) { return substr(T, pos, 1) }
    function dp(pos) { return substr(DT, pos, 1) + 0 }
    function word(pos,    s) { s = ""; while (pos <= TL && ch(pos) !~ /[ \t\n\001;&|()<>]/) { s = s ch(pos); pos++ } WEND = pos; return s }
    function contd(pos,    q) {            # does the newline at pos continue the line?
        q = pos - 1; while (q > 0 && ch(q) ~ /[ \t]/) q--
        return (q > 0 && ch(q) ~ /[\\|&]/)
    }
    function skipws(pos) {
        while (pos <= TL && (ch(pos) ~ /[ \t\001]/ || (ch(pos) == "\n" && contd(pos)) || (ch(pos) == "\\" && ch(pos + 1) == "\n"))) pos++
        return pos
    }
    # The rest of the and-or list from pos, at depth d: DISC when it drops the
    # status (`|| true`, `|| :`), CONT when another && / || operand reads it.
    function listrest(pos, d,    c, w) {
        DISC = 0; CONT = 0
        for (; pos <= TL; pos++) {
            if (dp(pos) < d) return
            if (dp(pos) > d) continue
            c = ch(pos)
            if (c == ";") return
            if (c == "&" && ch(pos + 1) != "&" && ch(pos + 1) != ">" && ch(pos - 1) != "&" && ch(pos - 1) != ">") return
            if (c == ")" && dp(pos - 1) <= d) return        # not the closer of a $( )
            if (c == "}" && ch(pos - 1) ~ /[ \t;]/) return   # a group, not a ${ }
            if (c == "\n" && !contd(pos)) return
            if (substr(T, pos, 2) == "&&") { CONT = 1; pos++; continue }
            if (substr(T, pos, 2) == "||") {
                w = word(skipws(pos + 2))
                if (w == "true" || w == ":") DISC = 1; else CONT = 1
                pos++; continue
            }
        }
    }
    function report(pos) { printf "%s:%d: [%s] %s\n", fname, LNUM[pos], RULE, SRC[LNUM[pos]] }
    # The SOURCE text of the stage that starts at pos, at depth d: masking keeps
    # every code byte at its column, so the unmasked script of a sed or awk
    # stage is read back from the line it came from.
    function stagesrc(pos, d,    s, c) {
        s = ""
        for (; pos <= TL; pos++) {
            if (dp(pos) < d) break
            c = ch(pos)
            if (dp(pos) == d && (c ~ /[|;&)]/ || (c == "\n" && !contd(pos)))) break
            s = s ((c == "\n" || c == "\001") ? " " : substr(SRC[LNUM[pos]], pos - LSTART[LNUM[pos]] + 1, 1))
        }
        return s
    }
    END {
        T = ""; DT = ""
        for (i = 1; i <= n; i++) { LSTART[i] = length(T) + 1; T = T M[i] (Q[i] ? "\001" : "\n"); DT = DT D[i] (DE[i] > 9 ? 9 : DE[i]) }
        TL = length(T); ln = 1
        for (p = 1; p <= TL; p++) { LNUM[p] = ln; if (ch(p) == "\n" || ch(p) == "\001") ln++ }
        for (p = 1; p <= TL; p++) {
            if (ch(p) != "|" || ch(p + 1) == "|" || ch(p - 1) == "|" || ch(p - 1) == ">") continue
            q = p + 1; if (ch(q) == "&") q++
            q = skipws(q); cmd = word(q); d = dp(q)
            while (cmd ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || cmd == "command" || cmd == "env") { q = skipws(WEND); cmd = word(q) }
            status_only = 0; early = 0
            if (cmd == "head" || cmd == "read") early = 1
            else if (cmd == "sed" || cmd == "gsed") {      # a q or Q command quits
                if (stagesrc(WEND, d) ~ /[;{}"[:space:]\047]([0-9]+|\$|\/[^\/]*\/)?[qQ][0-9]*[[:space:]]*([;}"\047]|$)/) early = 1
            }
            else if (cmd ~ /^[gm]?awk$/) { if (stagesrc(WEND, d) ~ /(^|[^A-Za-z0-9_])exit([^A-Za-z0-9_]|$)/) early = 1 }
            else if (cmd == "grep" || cmd == "egrep" || cmd == "fgrep") {
                r = WEND; optsdone = 0; takesarg = 0
                while (1) {
                    r = skipws(r)
                    if (r > TL || dp(r) < d) break
                    if (dp(r) > d) { r++; continue }
                    c = ch(r)
                    if (c == "&" && match(substr(T, r), /^&>>?[ \t]*\/dev\/null/)) { status_only = 1; r += RLENGTH; continue }
                    if (c ~ /[;&|)\n]/) break
                    if (c == ">") {                    # a redirection: of stdout, to /dev/null?
                        if (match(substr(T, r), /^>>?[ \t]*\/dev\/null/) && ch(r - 1) !~ /[0-9]/) status_only = 1
                        match(substr(T, r), /^>>?&?[ \t]*/); r += RLENGTH; word(r); r = WEND; continue
                    }
                    w = word(r); if (WEND == r) { r++; continue }; r = WEND
                    if (takesarg) { takesarg = 0; continue }
                    if (optsdone || w !~ /^-/) continue
                    if (w == "--") { optsdone = 1; continue }
                    if (w ~ /^--(quiet|silent)$/) status_only = 1
                    if (w ~ /^--(max-count|files-with-matches|files-without-match)/) early = 1
                    if (w ~ /^--/) continue
                    for (x = 2; x <= length(w); x++) {
                        f = substr(w, x, 1)
                        if (f == "q") status_only = 1
                        if (f == "l" || f == "L") early = 1
                        if (f ~ /[efmABCdD]/) { if (f == "m") early = 1; if (x == length(w)) takesarg = 1; break }
                    }
                }
            }
            if (status_only) { RULE = "A"; report(p); continue }
            if (!early || !pipefail) continue
            RULE = "B"; d = dp(p)
            if (d == 0) { listrest(p, 0); if (!DISC) report(p); continue }
            # In a substitution: is the outermost one the value of an assignment?
            s = p; while (s > 1 && dp(s - 1) > 0) s--         # first byte inside it
            s -= (ch(s - 1) == "`") ? 1 : 2                  # its "$(" or "`"
            b = s; while (b > 1 && dp(b - 1) == 0 && ch(b - 1) !~ /[\n;&|({]/) b--
            pre = substr(T, b, s - b); sub(/^[ \t]+/, "", pre)
            cond = (ch(b - 1) == "|" || ch(b - 1) == "&")   # an operand of || or &&
            while (match(pre, /^(if|elif|while|until|!|then|do|else)[ \t]+/)) {
                if (pre !~ /^(then|do|else)/) cond = 1
                pre = substr(pre, RLENGTH + 1)
            }
            if (pre !~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?="?$/) continue
            e = p; while (e <= TL && dp(e) > 0) e++           # its closing ) or `
            listrest(e + 1, 0)
            if ((errexit || cond || CONT) && !DISC) report(p)
        }
    }
    ' "$1"
}

# options <file> — print "<pipefail> <errexit>" as this file runs.
options() {
    local first pf=0 ee=0
    IFS= read -r first < "$1" || true
    if [[ "$first" != '#!'* ]]; then echo "1 1"; return; fi
    grep -qE '^[[:space:]]*set[[:space:]]+-[A-Za-z]*o[[:space:]]+pipefail' "$1" && pf=1
    grep -qE '^[[:space:]]*set[[:space:]]+(-[A-Za-z]*e[A-Za-z]*([[:space:]]|$)|-o[[:space:]]+errexit)' "$1" && ee=1
    echo "$pf $ee"
}

scan_file() { local o; o="$(options "$1")"; scan "$1" "${o% *}" "${o#* }"; }

if [ "${1:-}" = "--self-test" ]; then
    WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
    # Every pipe in must.sh (errexit + pipefail) is reported: seven [A], seven [B].
    cat > "$WORK/must.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$slugs" | grep -qx "$slug" || red missing
if tar -tzf "$T" | grep -qE '(^/|\.\.)'; then die; fi
echo "$x" | grep -Fq -- "$y" && fail
find "$X" -type l | grep . > /dev/null && die
cmd | grep --quiet foo || fail
git diff --cached \
    | grep -Eq '^src/' || exit 0
sed 's/^/  /' "$err" | head -5
diff a b | head -n 3 | sed 's/^/ /'
x=$(producer | head -n 1)
y="$(producer | grep -m1 foo)"
first=$(producer | sed -n '1p;q')
producer | awk 'NR == 1 { print; exit }' > first.txt
producer | read -r first
LC_ALL=C producer | LC_ALL=C grep -q x || fail
EOF
    # pipefail, no errexit: the statement and the TESTED assignment are read,
    # the untested assignment is not.
    cat > "$WORK/pf.sh" <<'EOF'
#!/usr/bin/env bash
set -uo pipefail
sed 's/^/  /' "$err" | head -5
v=$(producer | head -n 1) || exit 1
w=$(producer | head -n 1)
EOF
    # No shebang: sourced, so held to its caller's errexit + pipefail.
    printf '%s\n' '# shellcheck shell=bash' 'x=$(producer | head -n 1)' > "$WORK/lib.sh"
    cat > "$WORK/admit.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
grep -qx "$slug" <<< "$slugs" || red missing
grep -qE '\.\.' < <(tar -tzf "$T") && die
grep -q foo file.txt || fail
grep -qE 'a|b' <<< "$x"
echo "a | grep -q b" 'c | grep -q d' $'e | grep -q f'
# a comment: x | grep -q y
cat <<'DOC'
producer | grep -q x
DOC
echo "tail: $(producer | head -n 3)"
f() { local v="$(producer | head -n 1)"; echo "$v"; }
diff a b | head -n 3 | sed 's/^/ /' || true
producer | head -c 1 >/dev/null || :
producer | head -n 1 > "${out}" || true
producer | head -n 1 >> "$(dirname "$f")/o" || true
head -n 5 "$err" | sed 's/^/  /'
producer | grep -c x
producer | grep -o x > "$out" 2>/dev/null
producer | sed 's/q/x/; s/ q / r /' > out
producer | awk '{ print $1 }' > out
producer | while read -r l; do :; done
case "$w" in grep|head) ;; *|x) ;; esac
n=$(( a | b ))
EOF
    printf '%s\n' '#!/usr/bin/env bash' 'set -u' "sed 's/^/  /' \"\$err\" | head -5" \
        'x=$(producer | head -n 1) || exit 1' > "$WORK/nopf.sh"
    ok=1
    expect() {   # expect <file> <count>
        local got; got="$(scan_file "$WORK/$1")"
        [ "$(grep -c . <<< "$got")" -eq "$2" ] && return 0
        echo "✗ lint_sigpipe self-test: expected $2 site(s) in $1, got:" >&2
        sed 's/^/    /' <<< "$got" >&2; ok=0
    }
    expect must.sh 14; expect pf.sh 2; expect lib.sh 1; expect admit.sh 0; expect nopf.sh 0
    [ "$ok" -eq 1 ] || exit 1
    echo "✅ lint_sigpipe self-test: 17 pipes into an early-stopping consumer reported; here-strings, process substitution, quotes, comments, heredocs, case patterns, arguments and dropped statuses admitted"
    exit 0
fi

if [ "$#" -gt 0 ]; then
    FILES=("$@")
else
    # The files a commit could contain — tracked, or untracked and not
    # ignored (the set tools/blz_corpus.sh reads): a new script is checked
    # before `git add`, not only by CI after the push.
    FILES=()
    while IFS= read -r -d '' f; do
        [ -f "$f" ] || continue
        case "$f" in *.sh) FILES+=("$f"); continue ;; esac
        IFS= read -r first < "$f" || true
        [[ "$first" =~ ^\#!.*[/[:space:]](ba)?sh([[:space:]]|$) ]] && FILES+=("$f")
    done < <(git ls-files -z --cached --others --exclude-standard)
    if [ "${#FILES[@]}" -lt 20 ]; then
        echo "✗ lint_sigpipe found only ${#FILES[@]} shell files — the file list broke, which would scan nothing silently" >&2
        exit 1
    fi
fi

BAD=""
for f in "${FILES[@]}"; do BAD+="$(scan_file "$f")"$'\n'; done
BAD="$(sed '/^$/d' <<< "$BAD")"
if [ -n "$BAD" ]; then
    echo "✗ a pipe into a consumer that stops reading early, where the pipeline's status is read:" >&2
    sed 's/^/    /' <<< "$BAD" >&2
    echo "  Under pipefail the producer's SIGPIPE (141) becomes the pipeline's status once the" >&2
    echo "  consumer stops reading: a found match reads as missing, and \`… | grep -q bad && die\`" >&2
    echo "  passes. Feed the consumer without a pipe —" >&2
    echo "      grep -q PAT <<< \"\$var\"    grep -q PAT < <(cmd)    head -n 5 FILE | sed …" >&2
    echo "  — or, for [B] only, drop the status on purpose: \`… | head -n 5 || true\`." >&2
    exit 1
fi
echo "✅ no check reads a pipe whose consumer stops early (${#FILES[@]} shell files)."
