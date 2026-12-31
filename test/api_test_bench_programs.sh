#!/usr/bin/env bash
# The nightly benchmark measures the repo's own benchmark programs and nothing
# else (.github/scripts/bench.py): the benchmark/*/*.blz that tools/blz_corpus.sh
# calls ours. benchmark/autofix/ is a corpus that must FAIL where its ERROR
# markers say (test/api_test_autofix_corpus.sh holds it to that), so the
# benchmark used to report it as a broken program every night (#326).
#   1. --list names no file of a corpus blz_corpus.sh excludes;
#   2. --list names every benchmark/*/*.blz blz_corpus.sh lists (none dropped);
#   3. a program that reads another's output runs after it (fasta before k_nucleotide).
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO"
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

LIST=$(python3 .github/scripts/bench.py --list)
[ -n "$LIST" ] || fail "bench.py --list printed nothing — the check would be vacuous"
grep -q '^benchmark/autofix/' <<< "$LIST" && fail "the benchmark measures benchmark/autofix/, a corpus that must fail" "$LIST"
[ -e benchmark/autofix/autofix.blz ] || fail "benchmark/autofix/autofix.blz is gone — check (1) no longer tests anything"

WANT=$(tools/blz_corpus.sh | tr '\0' '\n' | sed 's|^\./||' | grep -E '^benchmark/[^/]+/[^/]+\.blz$' | sort)
GOT=$(sort <<< "$LIST")
[ "$WANT" = "$GOT" ] || fail "bench.py --list and tools/blz_corpus.sh disagree about the benchmark programs" "$(diff <(echo "$WANT") <(echo "$GOT") || true)"

F=$(grep -n '^benchmark/fasta/fasta.blz$' <<< "$LIST" | cut -d: -f1)
K=$(grep -n '^benchmark/k_nucleotide/k_nucleotide.blz$' <<< "$LIST" | cut -d: -f1)
[ -n "$F" ] && [ -n "$K" ] && [ "$F" -lt "$K" ] || fail "k_nucleotide must run after fasta, whose output it reads" "$LIST"

echo "OK: the nightly benchmark measures the $(wc -l <<< "$LIST") benchmark programs blz_corpus.sh calls ours, autofix excluded, fasta before k_nucleotide"
