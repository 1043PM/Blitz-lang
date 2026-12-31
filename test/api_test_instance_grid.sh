#!/usr/bin/env bash
# An instance of a generic body gets the verdict the same body gets with the type
# written out (tools/instance_grid.py): every rule of the expression checker, over
# every kind of part of a type parameter's value, at every leaf type — each cell
# compiled both ways and their diagnostics compared. A rule that is not asked in
# an instance accepted `x.f < n` over an i64 and a u64 and answered it wrong.
#
# The cells of one part are also linked and executed both ways; `--run` without
# `--part` does it for all of them (minutes).
#
# Non-vacuous: a compiler that judges nothing answers both spellings alike, so the
# grid itself requires that some cells are accepted and some rejected, and this
# test that it fails such a compiler.
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO"

python3 tools/instance_grid.py "$BLITZC" --self-test
python3 tools/instance_grid.py "$BLITZC"
python3 tools/instance_grid.py "$BLITZC" --part x.f --run

if out="$(python3 tools/instance_grid.py /bin/true --part x.f --leaf i64)"; then
    echo "FAIL: the grid passes a compiler that rejects nothing"
    printf '%s\n' "$out"
    exit 1
fi
echo "ok: and it fails a compiler that judges nothing"

# The lifetime plane (tools/instance_grid_lifetime.py): a generic body that
# copies, moves or hands back a whole `T`, instantiated with a type that is,
# holds or points into an arena, gets the verdict of the same body written out
# — and no cell is accepted only as a generic. An `Arena` copied by `*d = *s`
# over `*T` was (#1125): no cell instantiated a generic with a handle.
#
# Every cell is compiled both ways; the programs accepted for the leaf that
# points at an arena are also built with the address sanitizer and run (`--run`
# with no `--leaf` runs all of them, about two CPU minutes).
#
# Non-vacuous: with L020 dropped, and L021 that then says that such an instance is not judged, the
# instantiations with an `Arena` are accepted, and the grid must fail on them.
python3 tools/instance_grid_lifetime.py "$BLITZC"
python3 tools/instance_grid_lifetime.py "$BLITZC" --leaf '*Arena' --run
if out="$(BLITZ_ABLATE=L015,L018,L020,L021 python3 tools/instance_grid_lifetime.py "$BLITZC" --leaf Arena --run)"; then
    echo "FAIL: the lifetime plane passes a compiler that does not refuse an instantiation with an Arena"
    printf '%s\n' "$out"
    exit 1
fi
echo "ok: and the lifetime plane fails a compiler with L020 and the lifetime model dropped"
if out="$(python3 tools/instance_grid_lifetime.py /bin/true)"; then
    echo "FAIL: the lifetime plane passes a compiler that rejects nothing"
    printf '%s\n' "$out"
    exit 1
fi
echo "ok: and it fails a compiler that judges nothing"

# The grid of type applications (tools/type_app_grid.py): a rule on an
# instantiation — L007 of a `Channel`'s payload, L020 of a type argument that
# holds an `Arena` — is asked at every position a program makes the
# instantiation, and each position's control compiles, links and runs. L007 was
# asked at the root of a parameter, a return and an annotation only (#1148).
#
# Non-vacuous: with L007 dropped every cell of its rows is accepted, and the
# grid must fail on them.
python3 tools/type_app_grid.py "$BLITZC"
if out="$(BLITZ_ABLATE=L007 python3 tools/type_app_grid.py "$BLITZC" --only 'L007 Channel<*S>')"; then
    echo "FAIL: the grid of type applications passes a compiler that does not ask L007"
    printf '%s\n' "$out"
    exit 1
fi
echo "ok: and the grid of type applications fails a compiler with L007 dropped"
if out="$(python3 tools/type_app_grid.py /bin/true --only 'an annotation')"; then
    echo "FAIL: the grid of type applications passes a compiler that judges nothing"
    printf '%s\n' "$out"
    exit 1
fi
echo "ok: and it fails a compiler that judges nothing"
