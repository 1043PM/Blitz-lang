<!-- EVIDENCE(readme-performance-page): this page says how the benchmark programs are built, run and measured -->
# Performance

Blitz emits C99 and hands it to GCC or Clang, so runtime performance is the
performance of the generated C.<!-- CLAIM(perf-c99) --> `blz run --release` builds it with `gcc -O3`; without the flag
`blz run` builds at `-O0`, with Clang where it is installed and GCC otherwise, for a fast
edit loop.<!-- CLAIM(perf-flags) --> A release build keeps the checks on integer arithmetic and on `v[i]`, so a
hot loop runs them.<!-- CLAIM(perf-checks) -->

## The programs

[`benchmark/`](../../benchmark/) holds the Blitz programs, in folders under it.<!-- CLAIM(perf-programs) -->
From the root of a checkout, `blz run --release benchmark/trees/trees.blz` builds and
runs one.<!-- CLAIM(perf-run) -->

## What is measured

A nightly run builds each `benchmark/*/*.blz` of the project's own programs at `-O3`,
and the compiler compiling itself, and records peak RSS, page faults and wall time.<!-- CLAIM(perf-nightly) -->
Its results are kept as the `bench-results` artifact of the Nightly benchmarks
workflow, and a regression opens an issue.<!-- CLAIM(perf-results) -->
`benchmark/scaling.py`, run by hand, times two of the programs that use spawn and
channels, `matmul` and `k_nucleotide`, against their serial forms at 1, 2, 4 and 8
workers.<!-- CLAIM(perf-scaling) -->

The comparison with C and Rust comes back with its sources and a recorded run.<!-- INTENT(perf-compare) ref=https://github.com/1043PM/Blitz-lang/issues/2312 -->
