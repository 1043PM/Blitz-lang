#!/usr/bin/env bash
# Deterministic fleet worker for the orchestrator self-test — no LLM, no cost.
# Emits hardcoded payloads keyed off the target id in the prompt (stdin).
# The fn:stats_mode payload is BROKEN (a while-loop, rejected at parse) on the first call and
# correct on the retry, so the self-test exercises the full refinement loop:
# rejected → feedback prompt → round 2 → applied.
set -euo pipefail
prompt=$(cat)

case "$prompt" in
*fn:stats_median*)
cat <<'EOF'
@doc(
    purpose: "Median of a non-empty vector (lower median for even length)."
    why: "Selection-sorts an arena copy; returns the element at (len-1)/2. Input untouched. @require"
)
fn stats_median(arena: *Arena, v: Vec<i64>) -> Result<i64>
    require v.length > 0
    mut c: Vec<i64> = Vec_new<i64>(arena, v.length)
    for i in 0 .. v.length
        Vec_push<i64>(&c, v[i])
    end
    for i in 0 .. c.length
        mut m: i64 = i
        for j in i + 1 .. c.length
            if c[j] < c[m]
                m = j
            end
        end
        const t: i64 = c[i]
        c[i] = c[m]
        c[m] = t
    end
    return Ok<i64>(c[(c.length - 1) / 2])
end
EOF
;;
*fn:stats_mode*)
    if [ -f chaos_mode_first_call_done ]; then
cat <<'EOF'
@doc(
    purpose: "Most frequent value of a non-empty vector; ties break to the smallest value."
    why: "O(n^2) count-per-element with counted for scans; smaller value wins equal counts. @require"
)
fn stats_mode(arena: *Arena, v: Vec<i64>) -> Result<i64>
    require v.length > 0
    mut best_value: i64 = v[0]
    mut best_count: i64 = 0
    for i in 0 .. v.length
        mut count: i64 = 0
        for j in 0 .. v.length
            if v[j] == v[i]
                count = count + 1
            end
        end
        if count > best_count or (count == best_count and v[i] < best_value)
            best_value = v[i]
            best_count = count
        end
    end
    return Ok<i64>(best_value)
end
EOF
    else
        touch chaos_mode_first_call_done
cat <<'EOF'
@doc(
    purpose: "Most frequent value of a non-empty vector; ties break to the smallest value."
    why: "Deliberately broken first draft: uses while, which Blitz does not have. @require"
)
fn stats_mode(arena: *Arena, v: Vec<i64>) -> Result<i64>
    require v.length > 0
    mut best_value: i64 = v[0]
    mut best_count: i64 = 0
    mut i: i64 = 0
    while i < v.length
        mut count: i64 = 0
        mut j: i64 = 0
        while j < v.length
            if v[j] == v[i]
                count = count + 1
            end
            j = j + 1
        end
        if count > best_count or (count == best_count and v[i] < best_value)
            best_value = v[i]
            best_count = count
        end
        i = i + 1
    end
    return Ok<i64>(best_value)
end
EOF
    fi
;;
*fn:stats_range*)
cat <<'EOF'
@doc(
    purpose: "Spread of a non-empty vector: max - min. Never negative."
    why: "Single pass tracking min and max; max >= min guarantees the ensure. @require @ensure"
)
fn stats_range(arena: *Arena, v: Vec<i64>) -> Result<i64>
    require v.length > 0
    ensure result >= 0
    mut lo: i64 = v[0]
    mut hi: i64 = v[0]
    for i in 1 .. v.length
        if v[i] < lo
            lo = v[i]
        end
        if v[i] > hi
            hi = v[i]
        end
    end
    return Ok<i64>(hi - lo)
end
EOF
;;
*)
    echo "chaos_worker: unrecognized target in prompt" >&2
    exit 1
;;
esac
