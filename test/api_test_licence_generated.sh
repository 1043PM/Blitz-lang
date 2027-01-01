#!/usr/bin/env bash
# LICENSE's second exception is on the C that Blitz writes from a program. Its
# words, and what is in that C, are what docs/ai/LICENSING.md's sentences rest
# on. Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# EVIDENCE(lic-generated): LICENSE lets a program's C go out as source or object under any terms, and that C does hold std's functions
# EVIDENCE(readme-license-generated): LICENSE lets a program's C go out as source or object under any terms, Blitz's files left out, and that C includes headers of lib/
# EVIDENCE(lic-generated-why): the LLVM exception's grant is for an Object form, and names no source form
# EVIDENCE(lic-generated-not): the exception leaves out Blitz's files and the compiler's C, and a program's C includes headers of lib/, preamble.h the first
# EVIDENCE(lic-optional): LICENSE lets the text that the compiler puts in a program's C be changed and passed on without Section 4
# EVIDENCE(contrib-license): LICENSE, the terms of the rest of the repository, holds both exceptions
# EVIDENCE(contrib-s5): section 5 names this License, which LICENSE defines as its Sections 1 to 9, the exceptions not among them
set -euo pipefail
BLITZC=$(realpath "$1")
REPO=$(cd "$(dirname "$0")/.." && pwd)
export BLITZ_HOME="$REPO"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_licence_generated.XXXXXX")
trap 'rm -rf "${DIR:?}"' EXIT
fail() { echo "FAIL: $1"; exit 1; }
flat() { tr -s ' \n' ' ' < "$REPO/LICENSE"; }
says() { case $1 in *"$2"*) ;; *) fail "$3" ;; esac; }

ours=$(flat | sed -n 's/.*---- Blitz Exception for Generated Code ---- \([^=]*[^= ]\) =====.*Software from third parties.*/\1/p')
llvm=$(flat | sed -n 's/.*---- LLVM Exceptions to the Apache 2.0 License ----\(.*\)---- Blitz Exception.*/\1/p')
[ -n "$ours" ] && [ -n "$llvm" ] || fail "LICENSE does not hold the two exceptions, one after the other"
# The whole text, not phrases of it: a condition added beside them would take the grant back.
WORDS='As a further exception, the C code that the Blitz compiler writes when it compiles your program ("Generated Code") is yours to use, change and distribute, in source or object form, under terms of your choice. Where Generated Code contains portions of this Software, such as functions of the standard library translated to C, or text that the compiler itself puts there, you may redistribute those portions, as part of the Generated Code, without complying with the conditions of Section 4 of the License. This exception does not cover the files of this Software themselves, such as those under lib/ and std/, nor C generated from the source code of the Blitz compiler. The License applies to those.'
[ "$ours" = "$WORDS" ] || fail "the exception on generated C is not, word for word, what the documents rest on"
says "$llvm" 'may redistribute such embedded portions in such Object form without complying' "the LLVM exception is not on an Object form"
! grep -qi 'source form' <<<"$llvm" || fail "the LLVM exception speaks of source form"
says "$(flat)" '"License" shall mean the terms and conditions for use, reproduction, and distribution as defined by Sections 1 through 9 of this document.' "the License is not Sections 1 to 9"
says "$(flat)" 'shall be under the terms and conditions of this License' "section 5 is not there"

printf 'fn main()\n    mut v: Vec<i64> = Vec.new(ambient, 4)\n    v.push(7)\n    println(v[0])\nend\n' > "$DIR/p.blz"
(cd "$REPO" && "$BLITZC" run "$DIR/p.blz" "$DIR/p.c") > "$DIR/log" 2>&1 || fail "the program does not compile: $(tail -3 "$DIR/log")"
grep -qE '^#line [0-9]+ "std/vec.blz"$' "$DIR/p.c" || fail "the program's C holds no statement of std/vec.blz"
heads=$(sed -nE 's/^#include [<"](preamble[a-z_0-9]*\.h)[>"].*/\1/p' "$DIR/p.c")
[ "$(head -1 <<<"$heads")" = preamble.h ] || fail "the first header of lib/ in the program's C is not preamble.h"
for h in $heads; do [ -f "$REPO/lib/$h" ] || fail "$h is no file of lib/"; done
echo "OK: LICENSE's exception on generated C is as LICENSING.md says, and that C holds std's functions"
