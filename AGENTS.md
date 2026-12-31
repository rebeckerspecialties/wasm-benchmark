# AGENTS.md — wasm-benchmark project guide

This is a WebAssembly-interpreter benchmark harness targeting Apple Silicon
deployment platforms (App-Store-eligible: no JIT, no MAP_JIT, no
copy-and-patch) — primarily arm64_32-apple-watchos, aarch64-apple-ios,
aarch64-apple-tvos, and aarch64-apple-darwin. The harness compares seven
interpreters: **Pulley** (wasmtime's interpreter), **WAMR** (WebAssembly
Micro Runtime fast-interp), **wasm3** (the m3 pure C interpreter),
**WasmEdge** (`WASMEDGE_USE_LLVM=OFF` with the Apple-mobile patch
stack), **zwasm** (clojurewasm's Zig runtime, interpreter engine only),
**wasmz** (Ray-D-Song's Zig interpreter) and **tinywasm** (a pure-Rust
interpreter). It was set up to drive a per-table-mutability optimization
stack upstream (see
[PR #2](https://github.com/rebeckerspecialties/wasmtime/pull/2)).

## Next session starting points

Pick this up cold without re-deriving state:

- **Latest results**: [`docs/runtime-comparison-2026-09-22.md`](docs/runtime-comparison-2026-09-22.md)
  (every runtime at its 2026-09 release, the Wasm 3.0 feature matrix and
  benchmarks, the femtovg E2E, M4 E-core + iPhone XS N=10, tinywasm's M4
  PMU profile).
  Raw per-rep data is in `docs/runtime-comparison-2026-09-22/`.
- **The app** (`apps/`, 2026-09-25): a leaderboard of the seven engines,
  each an expandable row with the release and short commit it was built
  from and an aggregate score (higher is better; 100 is the typical
  engine on an iPhone XS), ranked best first and re-sorted each time
  every engine has finished a benchmark; inside, each benchmark's score, or a red −10 for a benchmark
  the engine cannot run. The aggregate is the arithmetic mean of those,
  so every missing feature costs. SwiftUI for iOS 17+ / iPadOS,
  watchOS 11+, tvOS 18+ and visionOS 26+ (plus the macOS dev host),
  packaged for the App Store (*App Store packaging* below). It reads the
  engines, cases and score references from benchmark-core
  (`bench_catalog_json`, `src/catalog.rs`). Launched by hand it waits
  for Run; launched by the harness it runs on its own and prints the
  console lines the scripts parse (*Measurement methodology*).
- **Main**: the 2026-09 refresh (PR #6) and the WAMR relaxed-SIMD work
  (PR #4) are merged.
- **Runtime pins** (details, flags and caveats in *Cross-runtime
  comparison* below):

  | runtime | pin | carried patches |
  |---|---|---|
  | Pulley | wasmtime v52.0.1 + 9 commits, fork branch `pulley-bench-stack-v52` | fork commits, `patches/wasmtime/0001` |
  | WAMR | upstream `main` `e2666d71` (2026-12-21) | `patches/wasm-micro-runtime/0001-0013` |
  | wasm3 | v0.9.1-beta.1 `ac3c1dd` | none (built with `-Dd_m3GuardedMemory=0`) |
  | WasmEdge | 0.19.0 `a539f34e` | `patches/wasmedge/` (26) |
  | zwasm | v2.12.2 `f44303465` | `patches/zwasm/0001-0002` |
  | wasmz | v0.2.1 | `patches/wasmz/0002` |
  | tinywasm | `next` `536bc55` (2026-12-28; git dependency) | none |
  | femtovg (E2E guest + host) | fork branch `wire-renderer` `074050a` on upstream master 0.27.0 | fork commits |

- **WAMR on `main`, not the release**: WAMR-2.4.6 (2026-11) sits on
  `release/2.4.x`, 428 commits behind `main`, and none of our patches
  apply to it. 0013 brings the relaxed-SIMD patches up to the head of
  upstream #4950. The WAMR fork branches remain the
  authoritative copies of the patch series (PR #3 relaxed SIMD =
  upstream #4950, PR #4 PROT_NONE linear memory).
- **WASIp2 / component-model WAMR work (2026-06-14)** — a SEPARATE
  airbus-`cm_wasip2`-based lineage, NOT the EH/relaxed-SIMD branches
  above. Fork PRs (all branch from airbus `dev/cm_wasip2_complete @
  2815b698`): [#10](https://github.com/rebeckerspecialties/wasm-micro-runtime/pull/10)
  `feat/wasip2-apple-port` (Apple host-layer port: kqueue/getentropy/
  openat O_NOFOLLOW_ANY/SO_NOSIGPIPE/etc. + 8 base-CI fixes),
  [#9](https://github.com/rebeckerspecialties/wasm-micro-runtime/pull/9)
  `integration/cm-wasip2-all` (everything merged — the integration PR),
  [#8](https://github.com/rebeckerspecialties/wasm-micro-runtime/pull/8)
  conformance traps, [#7](https://github.com/rebeckerspecialties/wasm-micro-runtime/pull/7)
  parser fuzz. **The fork has its own `wasm-micro-runtime/AGENTS.md`
  with the full dev context — read it first.**
  - **CI**: macOS fully green (128/0); ubuntu green except 3 `test aot`
    jobs (one shared `align.wast` "stack size does not match block type"
    wamrc-only quirk from the airbus base). Accepted/deferred 2026-06-14.
  - `scripts/build-cm-tools.sh` builds this lineage's `iwasm`
    (`integration/cm-wasip2-all`, FAST_INTERP + COMPONENT_MODEL +
    LIBC_WASI) as `target/cm-tools/iwasm-cm` for the feature matrix. It
    runs WASIp2 components and rejects every WASIp3 one (exit 255).
  - **Swap WAMR builds for perf testing (non-destructive)**: `build.rs`
    links `libiwasm.a` ONLY (FFI is hand-declared in
    `crates/benchmark-core/src/wamr.rs`, no headers). Build the wanted
    branch in a git worktree, copy its `libiwasm.a` over
    `wasm-micro-runtime/product-mini/platforms/darwin/build/`, then
    rebuild the host CLI (rerun-if-changed relinks). Remove the
    `wasm_c_api.c.o` member first (see *WAMR* below) or zwasm crashes.
- **WAMR tail calls (2026-11-16)** — upstream
  [wasm-micro-runtime/wasm-micro-runtime#5209](https://github.com/wasm-micro-runtime/wasm-micro-runtime/pull/5209)
  (fork PR #29 runs the same branch against an untouched copy of upstream
  main, `base/upstream-main-*`, as a CI control). Branch `tail-calls`, worktree
  `~/src/wamr-worktrees/tc2`, on upstream main, not on the harness pin. Fast
  interpreter: tail-call arguments copied cell by cell without a heap buffer,
  frame kept for a self tail call; AOT: `musttail` when the callee has the
  caller's prototype (x86-64, x86-32, aarch64, arm).
  - Measured (fast interpreter, cycles per call against main): tail-call FSM
    −43 % (A10X), −34 / −31 % (A12 E / P), −37 / −25 % (A14 E / P), −43 % (M4 E);
    self tail call −50 to −72 %. M33 and ESP32 HTTP guest: same peak memory,
    wasm stack 596 → 508 B when the guest is built with `-mtail-call`.
  - `wasm_interp_call_func_bytecode` sits on a register-allocation knife edge:
    an edit anywhere in it moved other opcodes by ±1–3 % (clang, arm64). The
    form in the PR keeps 466 of 473 handlers byte-identical; check an edit there by
    diffing the handlers (disassembly split at `br`, registers normalized), not
    with a benchmark. An x86-64 clang build lands in a different allocation
    whatever the spelling (−3 to +3 % under Rosetta).
  - On the A12's efficiency cores the unchanged interpreter moves by +11 to
    +21 % cycles on single rows when it is shifted by 28–48 bytes: compare
    instructions there.
  - The harness still builds its pin with `patches/wasm-micro-runtime/0001-0012`;
    the change applies to it (same handlers), but is not in the patch series.
- **tinywasm contributions**: a three-PR stack, merged upstream on
  2026-09-24 (squash-merged into `next`):
  [explodingcamera/tinywasm#57](https://github.com/explodingcamera/tinywasm/pull/57)
  (value-stack growth out of line),
  [#58](https://github.com/explodingcamera/tinywasm/pull/58) (inlined fused
  binop / compare helpers, `7af50cc9`) and
  [#59](https://github.com/explodingcamera/tinywasm/pull/59) (per-function
  operand-stack reservation, `c0be6478`). The harness pins `next`
  (`a0ea681` since 2026-09-28), which has them; the 0.11.0 release on crates.io predates
  them. `next` is upstream's default branch (`main` is stale at
  `b45a98a`).
  - It was a manual stack (GitHub's native stacked PRs don't work across
    forks): #58 and #59 contained the commits below them. The branches
    live in the fork `rebeckerspecialties/tinywasm` (fork PRs #1-#3).
  - Measured on `next` `b45a98a`, before the rebase: −4.1 % / −5.3 % /
    −8.0 % cycles on the iPhone 12 E-cores; #3 matches the no-growth
    upper bound. See
    [`docs/tinywasm-iphone12-2026-09-23.md`](docs/tinywasm-iphone12-2026-09-23.md).
  - #59 adds `pub max_stack` to `tinywasm_types::WasmFunction` and bumps
    the archive to `06`.
  - Merged upstream on 2026-09-26 (fork PRs #9 and #10 closed):
    [#71](https://github.com/explodingcamera/tinywasm/pull/71), the
    exception-handling spec tests plus exnref unwinding cases ported from
    the retired WAMR legacy-EH bugs, and
    [#72](https://github.com/explodingcamera/tinywasm/pull/72),
    shared-memory locking out of line with atomics keeping the lock
    inline. #72's shared-memory cost and references to other runtimes
    are in the watch report. The harness pins `a0ea681` (with #71, #72
    and #75) since 2026-09-28.
  - 2026-09-27: the maintainer closed #64 and merged his own version as
    [#75](https://github.com/explodingcamera/tinywasm/pull/75) (`next`
    `a0ea681`, Matt co-author). #75 passes only the instruction slice
    through the handlers. A call, return or exception that changes the
    function returns `ExecFlow::Switch` to a run loop, where #64 compared
    `cf.func_addr` in every control-flow handler. #75 vs #64: −0.9 /
    −1.8 / −1.5 % cycles (A14 / A12 / A13). See the watch report's *After
    upstream #75*.
  - Fork PRs with no upstream counterpart yet, or waiting upstream:
    - #7 and #8 are the fork copies of upstream #63 (inline load offsets;
      closed by the maintainer, who plans his own memory operand
      encoding) and [#64](https://github.com/explodingcamera/tinywasm/pull/64)
      (borrow the instruction stream). #64 was closed on 2026-09-27 in
      favor of #75 (above).
    - [#11](https://github.com/rebeckerspecialties/tinywasm/pull/11)
      (`perf/cheaper-calls`), upstream as
      [explodingcamera/tinywasm#74](https://github.com/explodingcamera/tinywasm/pull/74)
      (rebased onto #75 on 2026-09-27 as `perf/cheaper-calls` `8370a09`:
      −6.0 / −8.3 / −5.2 %; the description is the user's with the table
      updated): the executor borrows the
      executing function and module from the instance, which
      `InterpreterRuntime` holds for the run, so calls and returns inside
      an instance make no refcount updates; leaving the instance (import,
      table, reference, return or exception into another instance) ends
      the run and resumes with an executor for that instance, budgets
      carried over. Also skips unused value-stack lanes on entry. −5.3 /
      −5.3 / −4.5 % cycles on the A14 / A12 / A13 E-cores; call-heavy
      rows −7 to −20 %. Adds `tests/cross_instance_calls.rs`.
    - [#12](https://github.com/rebeckerspecialties/tinywasm/pull/12)
      (`perf/borrow-chain-across-calls`, on the fork branch
      `base/next-pr64-pr72` = `next` + #64 + #72): #11 rebased onto #64,
      plus a commit that keeps #64's borrowed chain across calls within an
      instance. −6.4 / −9.4 / −6.4 % against that base, and the whole stack
      −13.8 / −16.5 / −16.0 % against `next` with every row faster
      (xmrsplayer −16 to −20 %). Closed 2026-09-27: on #75 plus #74 the
      chain is worth only −0.2 to −0.6 %.
    - Plan item 3, frameless handlers: fork
      [#13](https://github.com/rebeckerspecialties/tinywasm/pull/13)
      (`perf/frameless-handlers`, rebased onto #75: −5.8 / −6.0 / −7.6 %,
      every row faster). The
      tail-call handlers `become` their mismatch and fetch panics, and
      impossible value-stack and global accesses stop through
      `invariant_violated` (`core::intrinsics::abort` in release
      tail-call builds). Pushes inside a body are infallible (#59's
      reservation), and the five memory helpers that were out of line are
      now inlined. 444 of 615 handlers are frameless (1 on `next`).
      −4.5 / −5.3 / −7.2 % cycles on the A14 / A12 / A13 E-cores, every
      row faster, on `d1165c2`. Memory, call and return handlers keep
      their frames. Local `rebase/*-on-75` branches hold every rebase.
      Upstream as
      [explodingcamera/tinywasm#77](https://github.com/explodingcamera/tinywasm/pull/77)
      (2026-09-27). On the maintainer's review (2026-09-28) the branch
      gained `bc19bf4` (`core::process::abort_immediate` instead of the
      intrinsic, feature `abort_immediate`) and `763e7b0` (no shared
      `instruction_handler_mismatch`). Every handler compiles to the same
      instructions with fat LTO, thin LTO and a default release build. He
      may later put the abort behind its own feature flag.
    - iPhone 12 PMU of the stack on #75 (watch report): gains are mostly
      instructions. Memory-order flushes grow with each dispatch speedup.
      On audio DSP they are 2.7× as frequent as branch mispredicts. The
      cause is the value stack's length/top round trips between handlers
      (M4 sampling: `BinOpStackConst32`, `I32Add`, `Stack::set` /
      `Vec::push`). That is the evidence for register operands (`acc`).
    - Why (2026-09-27, `scripts/memdep-bench` + a tinywasm pair sweep on
      the M4 E-cores): the memory-dependence predictor saturates once more
      than ~11–19 distinct handler pairs alias through the stack (~25 in
      the model). Past that, loads wait (back-end execution latency, the
      bulk of the cost) or flush. Real loops use 40 (audio DSP), 136
      (xmrsplayer) and 226 (graphql) pairs for 90 % of their dispatches.
    - Discussion [#78](https://github.com/explodingcamera/tinywasm/discussions/78)
      (2026-09-28). The maintainer wants to try the stack pointer, measured
      on its own first. He worries about registers for later accumulators
      and says a top-of-stack cache lost to "the extra branch". He calls
      `exp/acc` a failed experiment: its accumulators sat beside a `Vec`
      stack whose length still round-trips memory.
      - `scripts/tos-bench` on the M4 E-cores: height as a handler
        argument −34 % cycles per dispatch but 4× the flushes; plus a
        written-through top, with parse-time no-reload pops that empty the
        lane, −46 % and a quarter of today's flushes. The flag version
        needs a third register. Adding the stack's slice (two more
        registers) gives −51 % and no flushes.
      - Argument registers (`abi_probe.py`): arm64 8 (all Apple targets,
        arm64_32, Android, Windows); x86-64 System V 6; Windows x64 4.
        tinywasm uses 5 (Unbudgeted) and 4 (Bounded), so Windows x64
        already spills the `Instruction`.
        `extern "rust-preserve-none"` (nightly) gives 12 on every x86-64
        OS and 23–24 on arm64.
      - On the phones (benchmark-core feature `tos-model`,
        `scripts/tos-bench/build-ios.sh`): at 171 handlers the branch-free
        top gains 43 % on the iPhone 12, 22 % on the SE and 6 % on the XS
        Max. The XS Max's Tempest efficiency core (the S4's) is
        dispatch-bound at 18–24 cycles per dispatch.
        - On the iPhone 12 the flag's branch predicts (0.3–0.5
          conditional mispredicts per 1k dispatches), but it costs 1–16 %
          through front-end delivery.
        - From 17 to 53 handlers, 13–18 % of the iPhone 12's dispatches
          mispredict (indirect), against 0.1–0.2 % on the M4.
      - Report: watch report *Registers for the value stack*. The reply
        draft is Matt's to post (CONTRIBUTING).
  - Apple Watch Series 10 analysis:
    [`docs/tinywasm-watch-2026-09-26.md`](docs/tinywasm-watch-2026-09-26.md).
    tinywasm needs 1.9× WAMR's cycles because of instruction count, not
    mispredicts or cache misses. About 47 instructions per op, half of
    them value-stack plumbing, which is the maintainer's `exp/acc` area.
    The upstream discussion draft is Matt's to post.
    - With #64 + #72: −8.8 % cycles on the iPhone 12 E-cores. The report's
      *Action plan* ranks what comes next for xmrsplayer-like guests:
      cheaper wasm calls and returns (done: fork #11 / #12), then frameless
      handlers (done: `perf/frameless-handlers`). None of the scored rows
      imports anything or passes v128 to the host, so host-call fast
      paths cannot move WasmBench. `exp/acc` at `c8cf1ff` measured +24 %
      instructions on xmrsplayer against its base.
  - Local checkout `~/src/tinywasm`: `origin` is upstream, `fork` is
    ours; worktrees in `~/src/tinywasm-worktrees/`. A/B tooling:
    `scripts/tinywasm-ab-build-ios.sh`, `scripts/tinywasm-ab-iphone.sh`,
    `scripts/tinywasm_ab_summary.py`.
  - tinywasm's CONTRIBUTING requires the issue / PR text to be the
    contributor's own. The PR descriptions are the user's.
  - Running tinywasm's CI matrix locally: rustfmt comes from the
    floating `nightly`, clippy from `1.98` (the pinned nightly has
    neither). The matrix needs ~10 GB of target dir per toolchain; build
    one toolchain at a time with `CARGO_INCREMENTAL=0` when disk is
    tight.
- **Open follow-ups** found by the 2026-09 refresh (evidence in the
  report):
  - wasmz v0.1.4 bugs to file upstream: wrong result on extended-const
    initializers; active data segments not re-applied on a second
    instantiation of the same module; typed-table `elem` expression
    segments not applied (`call_ref` then null-traps); `catch_ref` /
    `throw_ref` stack underflow.
  - zwasm v2.7.0: never reclaims GC structs (a `gc_trees` call grows the
    heap by >100 MB, segfault near 2.3 GB); memory per instantiation is
    not returned when the instance is deleted (extended-const: 2.8 GB
    peak over 1663 instantiations, 0.96 GB still held); `return_call` is
    not constant-space (~50 B per call; likely cause: the tail-call
    trampoline allocates callee locals from the per-instance
    `ArenaAllocator`, `src/api/instance.zig`, whose `free` only reclaims
    the latest allocation); and the interpreter has no SIMD-128. On the
    iPhone its xmrsplayer footprint reaches ~1.2 GB.
  - WasmEdge 0.17.2-rc.3 and wasmz never collect GC structs either (the
    gc_trees heap grows ~15 MB / ~4.8 MB per call); Pulley (DRC) and
    tinywasm stay flat.
  - `--cfg=pulley_tail_calls` is still opt-in upstream in v52 (same three
    dispatch modes in `pulley/src/interp.rs`), so it stays.
- **Open fork PRs** (state checked 2026-09-26):
  - [`rebeckerspecialties/wasmtime#2`](https://github.com/rebeckerspecialties/wasmtime/pull/2) — table-mutability tracking (open; `#4`, the phase 1–4 fusion PR, is closed)
  - [`rebeckerspecialties/wasm-micro-runtime#3`–`#4`](https://github.com/rebeckerspecialties/wasm-micro-runtime/pulls) — relaxed SIMD, PROT_NONE linear memory (open; relaxed SIMD also upstream as [bytecodealliance/wasm-micro-runtime#4950](https://github.com/bytecodealliance/wasm-micro-runtime/pull/4950), open). #1 and #2 (fast-interp legacy EH) were closed on 2026-09-26: exnref supersedes legacy EH.
  - Closed on 2026-09-26 because the same branches merged upstream: tinywasm #1–#3 (explodingcamera/tinywasm#57–#59), wasmtime #1 ([bytecodealliance/wasmtime#13259](https://github.com/bytecodealliance/wasmtime/pull/13259)), wasm3 #1 ([wasm3/wasm3#559](https://github.com/wasm3/wasm3/pull/559), in v0.9.0) and target-lexicon #1 ([bytecodealliance/target-lexicon#131](https://github.com/bytecodealliance/target-lexicon/pull/131)). The target-lexicon submodule now tracks upstream `main`; the `[patch]` stays until a release includes #131.
  - Upstream wasmtime [#13445](https://github.com/bytecodealliance/wasmtime/pull/13445) / [#13447](https://github.com/bytecodealliance/wasmtime/pull/13447) and the July split [#13909](https://github.com/bytecodealliance/wasmtime/pull/13909) / [#13910](https://github.com/bytecodealliance/wasmtime/pull/13910) are closed; [#13259](https://github.com/bytecodealliance/wasmtime/pull/13259) (arm64_32 unwinder) is merged.
- **Hot tools**:
  - `./scripts/run-m4-pass.sh <out>` — M4 E-core N=10 (matrix + femtovg E2E + CM async)
  - `./scripts/run-device-pass.sh <out>` — iPhone N=10, one runtime per launch (`E2E=0,1` for the femtovg E2E)
  - `./scripts/run-m4-pmu-pass.sh <out>` — M4 PMU per runtime × workload (`RUNTIMES_LIST=` / `MODES=` narrow it; the 2026-09 report profiles tinywasm only), never alongside a timing pass
  - `./scripts/run-device-pmu.sh <out>` — iPhone 12 PMU + Time Profiler per (runtime, row), xctrace launch mode (deletes each capture's `.ktrace`; `KEEP_XML=1` keeps the counter exports; check `devicectl device info details` for `Transport Type: wired`: over the network each capture takes 2–8 min instead of ~40 s)
  - `scripts/memdep-bench/` — memory-dependence-predictor microbenchmark (K copies of a tinywasm-shaped handler; see its README)
  - `scripts/tos-bench/` — where an interpreter keeps its value stack's height and top between tail-called handlers (13 variants), its E-core sweep and PMU scripts, `asm_regs.py` (the state in machine code per target) and `abi_probe.py` (argument registers per target and ABI); see its README
  - `scripts/pmu_per_call.py <pmu-root> <timing.csv> <steps>` — per-call counter changes between A/B builds (one `run-device-pmu.sh` directory per build + the A/B's `--csv`); `scripts/pmi_by_handler.py <samples.xml> [event]` — a sampling mode's samples (`SamplingModeSamples` export) by tinywasm handler and source line
  - `./scripts/run-m4-memory-pass.sh <out>` — per-case phys_footprint peak, one process per (runtime, case)
  - `./scripts/run-pulley-dispatch-ab.sh <out>` — Pulley `pulley_tail_calls` vs match-loop dispatch
  - `./scripts/tinywasm-ab-build-ios.sh <name> <tinywasm-worktree> <ref> [patch...]` + `./scripts/tinywasm-ab-iphone.sh <out> <names...>` + `./scripts/tinywasm_ab_summary.py <out> <names...> [--metric wall]` — interleaved A/B of tinywasm revisions on the iPhone (`UDID=` / `DEVICE_NAME=` pick the phone; one run per phone can go in parallel)
  - `scripts/tinywasm-runner/` — standalone tinywasm runner on the Mac: per-call instructions and cycles for any `(i32) -> i32` export; with `op-histogram.patch` on a tinywasm checkout, the dispatched opcode-pair histogram; for an exact per-instruction trace of a handler path, single-step it under lldb (`SBThread.StepInstruction`) from a breakpoint on the handler symbol and map each PC to its inlined function
  - `./scripts/summarize-pass.py <pass-root> <data-dir>` — per-rep CSVs into the report's data dir, median/range tables into `<pass-root>/report-tables/`; `./scripts/build-report.py <report.md> <pass-root>/report-tables` fills the report
  - `./scripts/feature-matrix.sh [out]` — runtime × feature smoke matrix
  - `target/release/run_matrix` (`RUNTIMES=`, `WORKLOADS=`, `--case`, `--file`) — any case on any runtime
  - older: `./scripts/run_fusion_n10.sh`, `./scripts/aggregate_4way.py`, `./scripts/run_per_workload_pmu.sh` (iPhone 12 PMU)

## Project goal & current state

**Motivation**: A WatchOS audio app (incumbent: WasmEdge with custom
patches) runs at ~25 % CPU on iPhone XS for a WASI-audio music
player; S8 Apple Watch is 2–3× slower per core. Dispatch density on
narrow E-cores is the binding performance constraint. wasmtime's
Pulley interpreter is the only App-Store-legal runtime in that space.
Goal: identify and ship dispatch optimizations that move the needle
on these targets.

**Status** (2026-09-22): every runtime was moved to its latest release
(WAMR: latest `main`), tinywasm was added as the seventh runtime, the
workload set gained Wasm 3.0 feature benchmarks with featureless twins,
a WASI 0.3 component-model async benchmark and a femtovg-to-wasm E2E
rendered by a Metal host, and the three measurement passes were rerun.
See the report for numbers.

The Pulley stack carried on v52 (v49 until 2026-12) is the July **soundness-fixed split** of
PR #2 plus phase 4 of the fusion work: per-table mutability tracking, the
constant table bound, the signature-check and null-check elisions on
immutable funcref tables, the `call_indirect{1,2,3,4}` arg-bundling ops,
and the LEGACY_EXCEPTIONS known-feature fix. **Not carried**: eager table
init, the constant-index `call_indirect` lowering and fusion phases 1–3
(they only fire with eager init). The split replaced them along with the
deferred-elem-segment soundness fix.

History (2026-05): an IC investigation in `pulley-call-indirect-ic*`
was abandoned after PMU evidence showed the IC's back-end savings cancel
against new front-end / mispredict pressure on Apple E-cores
(`docs/ic-investigation-results.md`, `docs/archived-ic-branches.md`).
Opcode fusion phases 1–4 were measured on iPhone 12, iPhone XS,
Watch SE2 and the M4 E-cores: phase 2 was the first wallclock win
(call_indirect −5.0 %), phase 3 cut Discarded 7–9 %, and phase 4's arg
bundling cut vtable_bi −7.68 % on Watch SE2. See
`docs/opcode-fusion-*.md` and `docs/four-way-baseline-phase3-phase4-wamr.md`.

## Toolchain pinning

| Toolchain | Use for | rustc |
|---|---|---|
| **`nightly-2026-12-14`** (`NIGHTLY_TC` in `scripts/build-lib.sh`) | every harness build: the device libs (`-Z build-std` for arm64_32-apple-watchos / tvOS), the host CLIs (`scripts/build-host-cli.sh`), and the CM-tools wasmtime CLI. Needed for `--cfg=pulley_tail_calls` and tinywasm's `nightly` feature (tail calls, `rust-preserve-none`, abort-immediate) | `1.102.0-nightly (995a63205 2026-12-14)`, LLVM 23.1.7 |
| **`1.100`** (`STABLE_TC`) | non-dispatch-sensitive tooling | |
| **`1.93.1`** | wasm32 guest builds: `build-workloads.sh`, `build-femtovg-guest.sh`, `build-cm-async-bench.sh`. 1.98's rust-lld cannot load its `libLLVM.dylib` on this host, so wasm links abort | `1.93.1 (01f6ddf75 2026-02-11)` |
| `1.100.0` | the machine default on PATH (no harness build uses it) | |

Minimums that forced the re-pin (2026-12): tinywasm's `next` needs
rustc ≥ 1.101 (wasmtime v52: ≥ 1.98). Zig **0.17.1** builds zwasm and
wasmz (both declare it as their minimum). The `explicit_tail_calls`
feature gate in Pulley's `lib.rs` draws an `unused_features` warning on
this nightly, but `become` is still used (removing the gate fails the
build).
Xcode **27.3** (27C47), Apple clang 21.0.0.

**Cross-language LTO is no longer possible.** Every Rust ≥ 1.95 ships
LLVM 22 or newer (the pinned nightly: 23), and Xcode 27's libLTO (LLVM 21) rejects its bitcode ("Unknown
attribute kind (105) (Producer: 'LLVM22.1.8-rust-1.98.0-nightly' Reader:
'LLVM APPLE_1_2100.3.34.2_0')"). `build-lib.sh` therefore drops
`-C linker-plugin-lto -C embed-bitcode=yes` and builds native objects
with Rust-side fat LTO across all Rust crates
(`CARGO_PROFILE_RELEASE_LTO=fat`, `CODEGEN_UNITS=1`). The only way back
to cross-language LTO would be a Rust whose LLVM major matches Xcode's
(≤ 1.94 for LLVM 21), which cannot build wasmtime v52 or tinywasm's `next`.

**Footgun**: `rustup run nightly` resolves to a newer floating nightly.
Always name the dated one (`rustup run nightly-2026-12-14`, or the
scripts' `NIGHTLY_TC`). The PATH `rustc` is 1.100.0, so `rustc +x` does
not switch toolchains here; use `rustup run`.

**Rustup targets**: `aarch64-apple-darwin`, `aarch64-apple-ios`,
`aarch64-apple-ios-sim`, `wasm32-unknown-unknown` and `wasm32-wasip2`
(on 1.93.1, for the guests), `wasm32-wasip1` (wasmtime's own
`cargo test --test disas`). `aarch64-apple-tvos`,
`arm64_32-apple-watchos`, `aarch64-apple-watchos` (Series 9 and later)
and `aarch64-apple-visionos` (and their `-sim` twins) are Tier 3:
`-Z build-std` on the nightly.

## Pulley dispatch loop selection (critical for perf)

Pulley ships three dispatch loop implementations in
`wasmtime/pulley/src/interp/` (unchanged through v52):

| mode | flag | safety | use |
|---|---|---|---|
| 1. Default `match` in `loop {}` | none | safe (stable Rust) | baseline; ~30-50 % slower than (3) on narrow E-cores |
| 2. LLVM-best-effort TCO | `--cfg=pulley_assume_llvm_makes_tail_calls` | **UNSAFE** — stack-overflows on `convolution` workload | do not use |
| 3. nightly `become` guaranteed TCO | `--cfg=pulley_tail_calls` | safe (requires nightly) | **standard** |

`scripts/build-lib.sh` and `scripts/build-host-cli.sh` set
`--cfg=pulley_tail_calls` for every target (before 2026-09 the host CLI
was a plain stable build, i.e. mode 1). Measured wins vs default-loop
dispatch (2026-05): M4 22-34 %, iPhone XS A12 33-46 %, Apple Watch SE2
S8 30-50 % across the workload set. This is the largest single perf
decision in the project. Don't change it without re-measuring across
all three E-core platforms. tinywasm's `nightly-tail-calls` (its own
`become` loop) is enabled with it through the `nightly-dispatch` cargo
feature.

tinywasm's `build.rs` probes the compiler for those features. Under
`-Z build-std` the target has no prebuilt `core`, every probe fails and
tinywasm silently falls back to its match loop, so `build-lib.sh` passes
the probe's cfgs itself and checks the library for the `dispatch_become`
handlers.

## Repo layout

```
apps/                    SwiftUI app: iOS / iPadOS, watchOS, tvOS,
                         visionOS and macOS targets over one Shared/ UI
                         (Metal + QuartzCore linked for the femtovg E2E);
                         Resources/PrivacyInfo.xcprivacy; per-platform
                         Assets.xcassets (scripts/make-app-icons.swift)
crates/benchmark-core/   Rust library — the seven runtime adapters
                         (lib.rs = Pulley, wamr.rs, wasm3.rs, wasmedge.rs,
                         zwasm.rs, wasmz.rs, tinywasm.rs), the case table
                         (cases.rs), the femtovg E2E host (femtovg_e2e.rs),
                         the residency / PMU-counter helpers (residency.rs)
                         and the CLIs in src/bin/
workloads-rs/            one .rs per workload (cdylib, no_std)
workloads-rs-cargo/      cargo-built guests: xmrsplayer-bench,
                         femtovg-guest (E2E), cm-async-bench (WASI 0.3)
workloads-wat/           gen.py (feature-benchmark WAT generator) and
                         reference.py (independent expected results)
workloads/               pre-built *.wasm (checked in — apps don't
                         need a wasm toolchain at build time);
                         workloads/scalar/ (-simd128 twins),
                         workloads/features/ (smoke modules),
                         workloads/femtovg/ (SVG scenes + LICENSES.md)
scripts/                 build-*.sh, the measurement passes, analysis
out/                     experiment outputs (gitignored)
docs/                    project docs and reports
patches/                 out-of-tree patch series per runtime
# --- submodules ---
wasmtime/                rebeckerspecialties/wasmtime, branch
                         pulley-bench-stack-v52. Only wasmtime/target/ is
                         gitignored.
wasm-micro-runtime/      upstream main e2666d71; patches applied at build
wasm3/                   v0.9.1-beta.1
WasmEdge/                0.19.0; patches applied at build
zwasm/                   v2.12.2; patches applied at build
wasmz/                   v0.2.1; patches applied at build
femtovg/                 rebeckerspecialties/femtovg, branch wire-renderer
                         (path dependency of benchmark-core and of the
                         guest — must be initialized even though the
                         `femtovg-e2e` feature is optional)
target-lexicon/          upstream main: arm64_32-apple-watchos support
                         (target-lexicon#131) is in no release yet
sightglass/              workload source (sqlite3)
```

tinywasm is a git dependency on its `next` branch (a pinned `rev` in
`crates/benchmark-core/Cargo.toml`), not a submodule; `build.rs` reads
its version and commit from Cargo.lock for the app's engine list.

The Porffor port of graphql-validation (JS try/catch compiled to legacy
EH) was retired on 2026-09-26 with its submodule, runners and C entry
points; the 2026-09 report still has its rows.

## Building

```sh
# wasm workloads (rustc 1.93.1, wasm32-unknown-unknown). Also runs
# workloads-wat/gen.py and assembles the feature benchmarks, then checks
# with wasm-tools print that each feature's ops survived.
./scripts/build-workloads.sh
./scripts/build-femtovg-guest.sh     # workloads/femtovg-{simd128,relaxed,scalar}.wasm
./scripts/build-cm-async-bench.sh    # workloads/cm_async_bench.wasm (component)

# Cross-runtime static libs (each applies its patches/<runtime>/ series
# idempotently; per-target output dirs under the submodule).
./scripts/build-wamr.sh all          # WAMR libiwasm.a (minus wasm_c_api.c.o)
./scripts/build-wasm3.sh all         # wasm3 libm3.a
./scripts/build-wasmedge.sh all      # WasmEdge libwasmedge.a
./scripts/build-zwasm.sh all         # zwasm libzwasm.a (-Dengine=interp)
./scripts/build-wasmz.sh all         # wasmz libwasmz.a

# benchmark-core static lib for a platform (nightly, pulley_tail_calls,
# nightly-dispatch, fat LTO; femtovg-e2e on macos / ios / ios-sim). Every
# runtime script takes the same target names.
./scripts/build-lib.sh macos | ios | ios-sim | watchos | watchos-arm64 | watchos-sim \
  | tvos | tvos-sim | visionos | visionos-sim | all

# macOS host CLIs, same flags as the device libs
./scripts/build-host-cli.sh --bin run_matrix
./scripts/build-host-cli.sh --bin run_femtovg_e2e --features femtovg-e2e
./scripts/build-host-cli.sh --bin rusage_exec

# Component-aware CLIs for the feature matrix and the WASI 0.3 benchmark
./scripts/build-cm-tools.sh          # target/cm-tools/{wasmtime,zwasm-p3,iwasm-cm}

# iOS app (iPhone XS: DerivedData-xs-ios). It embeds the watch app, so it
# needs the watch libraries too: watchos + watchos-arm64 for a device
# build, watchos-sim for a simulator one.
cd apps && xcodebuild -project WasmBenchmark.xcodeproj \
  -scheme WasmBenchmarkIOS -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath build/DerivedData-xs-ios \
  -allowProvisioningUpdates build

# watchOS app. Release builds both slices (arm64_32 for Series 6-8 / SE,
# arm64 for Series 9 and later); for an SE2-only build pass ARCHS=arm64_32.
xcodebuild -project apps/WasmBenchmark.xcodeproj \
  -scheme WasmBenchmarkWatch -configuration Release \
  -destination "generic/platform=watchOS" \
  -derivedDataPath apps/build/DerivedData-se2-watch \
  -allowProvisioningUpdates build

# tvOS app (tvOS 18+) and visionOS app (visionOS 26+): same shape with
# -scheme WasmBenchmarkTV / WasmBenchmarkVision and
# -destination "generic/platform=tvOS" / "generic/platform=visionOS".
# App Store archives: `xcodebuild archive -scheme <scheme>
# -destination generic/platform=<OS> -archivePath build/<name>.xcarchive`.
```

The Xcode project is generated from `apps/project.yml` (XcodeGen); keep
both in sync.

## App Store packaging

One App Store record, universal purchase:

| target | platform, minimum | bundle ID | libraries |
|---|---|---|---|
| WasmBenchmarkIOS | iOS / iPadOS 17 | `com.rebeckerspecialties.wasmbench` | `aarch64-apple-ios` |
| WasmBenchmarkWatch | watchOS 11, embedded in the iOS app | `…wasmbench.watchkitapp` | `arm64_32-apple-watchos` + `aarch64-apple-watchos` |
| WasmBenchmarkTV | tvOS 18 | `com.rebeckerspecialties.wasmbench` | `aarch64-apple-tvos` |
| WasmBenchmarkVision | visionOS 26 | `com.rebeckerspecialties.wasmbench` | `aarch64-apple-visionos` |
| WasmBenchmarkMac | macOS 26 (dev host, not for the store) | `…wasmbench.mac` | `aarch64-apple-darwin` |

- **CPU baselines** (`scripts/cpu-flags.sh`, sourced by every
  device-library build script; since 2026-09-30). In LLVM 22 the A10 to
  A13 share one tuning, so the iOS and tvOS tuning flags leave the code
  as the baseline alone would:
  - iOS: A12, tuned for the A13. The app requires an A12
    (`iphone-ipad-minimum-performance-a12` in UIRequiredDeviceCapabilities;
    iPadOS 17/18 still run on A10 iPads). The A12 target's LSE atomics made
    tinywasm `next` 4–11 % faster than an A10 target on the phones'
    E-cores, all of it on call-heavy rows (refcount updates).
  - watchOS arm64_32: A13. Every watch runs this slice on watchOS 11, and
    on watchOS 26 the Series 6-8, SE 2nd gen and Ultra 1st gen still do.
    Their S6-S8 are built from the A13's efficiency cores (LLVM and Zig
    define apple-s6..s8 as the A13). The
    A13's own tuning measured best on those cores (iPhone SE, tinywasm
    `next`, five interleaved launches, 2026-09-30). Tuning for the Cortex-A55,
    Cortex-A510 or generic, or padding functions to 32 or 64 bytes, came
    out −0.1 to +0.8 % cycles and +0.7 to +2.0 % energy per call. The
    padding cost sieve, crc32 and bulk_memory 2–3.5 %. The A12 baseline
    was 0.2 % slower.
  - watchOS arm64: A16. The slice's minimum OS is watchOS 26, where only
    Series 9, Ultra 2 and later run it (Xcode's `device_traits.db` and
    App Store thinning agree). Their S9 and later are built from the
    A16's efficiency cores or newer (LLVM and Zig define apple-s9 /
    apple-s10 as the A16).
  - tvOS and its simulator: A10X (the first Apple TV 4K), tuned for the
    A12. Only the
    Apple TV 4K is supported; tvOS 18 still installs the app on the Apple
    TV HD (A8), and no device capability excludes it. The A10 adds only
    CRC32 and RDM over ARMv8.0 (no LSE), so the Apple TV 4K's code barely
    changes.
  - Everything else (macOS, the iOS / watchOS / visionOS simulators,
    visionOS): A12. The Zig
    runtimes take the baseline as `-Dcpu` (no separate tuning) on iOS,
    both watch slices and tvOS, and Zig's default for the target
    elsewhere.
- **watchOS arm64**: App Store Connect has required an arm64 slice next
  to arm64_32 since April 2026; Release builds carry both.
- **Required-reason APIs**: `Resources/PrivacyInfo.xcprivacy` declares
  file timestamps (C617.1: `stat` / `fstat` / `fstatat` / `lstat` from Rust
  std and the runtimes) and system boot time (35F9.1:
  `mach_absolute_time`), no tracking, no collected data. Re-check with
  `nm -u` on the app binary when a runtime or dependency changes.
- **No non-public API**: `proc_pid_rusage` (libproc.h is macOS-only) is
  only linked on macOS; the other platforms read the same counters from
  `task_info` / `task_inspect` (`residency.rs`). The Zig runtimes'
  `_dyld_get_image_header_containing_address` is a local no-op
  definition, not a reference to dyld's.
- **Versions**: `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in
  project.yml (the watch app's must match the iOS app's);
  `ITSAppUsesNonExemptEncryption` is NO.
- **Icons**: `swift scripts/make-app-icons.swift` regenerates every
  platform's icon (tvOS layered App Icon + Top Shelf, visionOS image
  stack) from one drawing.
- Left for App Store Connect: the app record, screenshots, description,
  privacy label ("Data Not Collected"), age rating, and signing with a
  distribution certificate.
- Checked 2026-09-25 in simulators: iPhone 17 Pro (iOS 26.5), iPad Air
  13-inch, Apple TV 4K (tvOS 18.5; Siri Remote navigation driven by an
  XCUITest with `XCUIRemote`), Apple Watch SE 40 mm (watchOS 11.5), and
  the visionOS layout on the only installed runtime, 2.5 (built with
  `XROS_DEPLOYMENT_TARGET=2.5`, generic destination, `simctl install`).
  Unsigned `xcodebuild archive` of the iOS (with the watch app), tvOS
  and visionOS apps. Development builds ran on an iPhone 16 Pro Max, an
  Apple Watch Series 10 and an Apple TV 4K (3rd generation) from
  2026-09-25; the watch app found the WasmEdge signal-handler crash
  (patch 0029).

## Workload registration pattern

Workloads are rows of the runtime-independent case table in
`crates/benchmark-core/src/cases.rs`: `Case { id, label, wasm, func,
arg, expected, shape }`. `expected` is the cross-runtime consensus
result (a runtime that returns anything else fails the row), and
`shape` says how the case is driven: `I32ToI32` (`export(i32) -> i32`,
no imports), `Sqlite3` (Pulley only), or
`InstantiateEach` (a fresh instance per sample, for features whose hot
path runs at instantiation). `run_case` dispatches a case to any
runtime; `KNOWN_CRASHES` lists (runtime, case) pairs that would take
the process down, which become N/A rows with the reason.

To add a workload:
1. Write `workloads-rs/<name>.rs` (see `call_indirect.rs` for the
   `panic_handler` + entry-point pattern), or generate WAT in
   `workloads-wat/gen.py` for feature benchmarks (and add an
   independent expected value to `workloads-wat/reference.py`).
2. Run `./scripts/build-workloads.sh`; add a `FEATURE_OPS` check there
   if the workload exists to exercise particular instructions.
3. In `crates/benchmark-core/src/lib.rs`: `pub const <NAME>_WASM` and
   `EXPECTED_<NAME>`.
4. In `cases.rs`: a `c("<id>", "<label>", ...)` entry. The CLIs
   (`run_matrix`, the passes) pick it up from there.
5. The app lists the case from the catalog without Swift changes; its
   console row label is `"<prefix> <label>"` (prefixes `[Pulley]`,
   `[ WAMR ]`, `[wasm3 ]`, `[WE    ]`, `[zwasm ]`, `[wasmz ]`, `[tinywm]`,
   which the RUNTIMES filter and `scripts/summarize-pass.py` match on).
   Give it a score reference: rerun `scripts/score-reference.py` after
   the next iPhone pass (`tests/catalog.rs` fails for a case without
   one). Add it to `WATCH_EXCLUDED_CASES` in `cases.rs` if a call takes
   seconds on an S8 or it needs a lot of memory, and to `APP_SKIPS` for
   a runtime that keeps the row's memory for the life of the process
   (the app scores that engine −10 there without running it).

The older per-workload `bench_run_<name>` FFI functions still exist for
the original rows; new rows don't need them.

## Measurement methodology

Every adapter's timed loop goes through one `Window` helper (lib.rs):
per-call samples until `BENCH_TARGET_MS` of timed work, reporting min /
median / p99, CPU time, and — from `proc_pid_rusage(RUSAGE_INFO_V6)` —
the window's P-core CPU time (so **measured E-core residency**
`e_share = 1 - P-core time / CPU time`), instructions and cycles (IPC).
The kernel keeps those from the always-on fixed counters, so they work
on every device, including the A12 and S8 where xctrace exposes no PMU.
Teardown of instantiate-per-sample cases runs outside the clock.

### The app's two modes

- **By hand**: the app waits for Run, then goes benchmark by benchmark
  across the engines (so the leaderboard always compares engines on the
  same benchmarks), in `.utility` QoS with the default 200 ms window. It
  runs the device's suite: every case but `APP_EXCLUDED_CASES` (sqlite3;
  the legacy-EH parser; and the canonical builds of factorial, sieve,
  crc32, convolution and bulk_memory, which LLVM auto-vectorizes into
  SIMD, so the app runs their `.scalar` builds, which every engine can
  run). The watch also leaves out `WATCH_EXCLUDED_CASES`. A failed row
  scores −10, and so do the `APP_SKIPS` rows, which it does not attempt.
  It pauses while the app is not in the foreground and measures an
  interrupted benchmark again (as often as it takes), and skips a row
  without penalty when `os_proc_available_memory()` is under 192 MB
  (48 MB on the watch).
- **Harness**: any of WORKLOADS, RUNTIMES, WORKLOADS_EXCLUDE,
  BENCH_TARGET_MS, FEMTOVG_E2E or `BENCH_AUTORUN=1` in the environment
  starts a run at launch over every selected case, engine by engine, with
  no skips, writing the `[[<prefix>] <label>] ...` lines, the
  `WORKLOADS filter:` line and `BENCH_DONE` as before. Outside macOS it
  also pauses out of the foreground; a benchmark interrupted three times
  becomes an ERROR row. `BENCH_REVEAL=<engine>`
  (not a trigger) expands that engine and scrolls to it when the run
  finishes, for screenshots: `devicectl device capture screenshot` works on
  the watch, which cannot be scrolled remotely.
- **Foreground** means the scene is active, or on the watch inactive
  while the run's `WKExtendedRuntimeSession` (mindfulness,
  `ScreenOffSession.swift`) keeps the app frontmost with the screen off,
  at the screen-on clock. A session only starts while the app is active,
  and a devicectl launch does not wake a dark watch screen: an unattended
  watch run waits until someone taps the watch.

### The three passes (2026-09 refresh)

- **M4 E-cores**: `scripts/run-m4-pass.sh <out>` — N reps; in each rep
  one process per runtime (`RUNTIMES=<rt> taskpolicy -b run_matrix`,
  interleaved), then the femtovg E2E per (runtime, scene), then the CM
  async benchmark. Nothing else may run meanwhile (no builds).
  **Caveat**: M4 E-cores are shared with macOS system services and
  per-call wallclock can have 30× outliers from preemption. Report CPU
  time next to wallclock; the iPhone gives tighter ranges.
- **iPhone** (XS Max, A12): `scripts/run-device-pass.sh <out>` — N reps
  × one app launch per runtime (`RUNTIMES=<rt>`), `.utility` QoS,
  `BENCH_TARGET_MS=2000`. The app never exits by itself: the launcher
  streams the console until the `BENCH_DONE` (or `FEMTOVG_E2E done`)
  marker, then terminates it. A launch with no output (tunnel drop) is
  retried; one the OS killed (jetsam SIGKILL) is a result, not retried.
  zwasm's memory-heavy rows run in launches of their own
  (`SPLIT_RUNTIMES` / `HEAVY_ROWS`), so one row's footprint cannot lose
  the rest of the launch. `E2E=0,1` runs the femtovg E2E instead.
- **M4 PMU**: `scripts/run-m4-pmu-pass.sh <out>` — separate from the
  timing passes. The 2026-09 report profiles tinywasm only
  (`RUNTIMES_LIST=tinywasm`). See *PMU on M4* below.
- `scripts/summarize-pass.py <pass-root> <data-dir>` turns the logs into
  the per-rep CSVs that the report's data dir keeps, and the derived
  "median [min–max]" tables (errors become footnoted codes with the error
  text) into `<pass-root>/report-tables/` under `out/`, which
  `scripts/build-report.py` fills into the report. Only the raw per-rep
  data is committed.

### Per-device notes

- **iPhone 12 (A14 Icestorm) / iPhone XS (A12 Tempest)**: launch via
  `devicectl device process launch --console --terminate-existing
  --environment-variables ...`. `.utility` QoS pins to E-cores (set in
  `apps/Shared/BenchmarkSession.swift`). Threads the harness spawns (the Zig
  runtimes' and the E2E's big-stack threads) must carry the caller's
  QoS: `run_on_thread` in lib.rs does that. A bare
  `std::thread::spawn` starts at the default QoS and moved the E2E onto
  the P-cores (e_share 0.004) before the fix.
- **Auto-lock**: a devicectl launch into an awake phone does not reset
  its idle timer, so an unattended run can hit auto-lock mid-launch and
  iOS suspends the app (the launch then waits on one row until the
  launcher times out). The app therefore disables the idle timer for the
  duration of a run (iOS / tvOS).
- **iPhone XS Max** used in 2026-09: devicectl UDID
  `00008020-001C292A2190003A`, iOS 18.7.10 (the A12 is not supported by
  iOS 26). Crash logs: `xcrun devicectl device info files --domain-type
  systemCrashLogs` + `copy from` (libimobiledevice does not see it).
- **iOS memory**: jetsam SIGKILLs the app when its footprint crosses the
  per-app limit (the XS has 4 GB RAM; zwasm rows with a ~1.5 GB peak RSS
  survived, its Porffor row did not). iOS also refuses two 4 GiB virtual
  reservations in one process: Pulley uses 256 MiB memory / GC-heap
  reservations everywhere (`pulley_engine()` in lib.rs), otherwise
  modules with a GC heap or several memories fail to instantiate.
- **Apple TV 4K (A12 / A15)**: same `devicectl` flow, bundle ID
  `com.rebeckerspecialties.wasmbench` (shared with iOS and visionOS).
  tvOS 18+ deployment target; the tvOS libraries target the A10X (first
  Apple TV 4K), tuned for the A12.
- **Apple Watch SE2 (S8)**: same `devicectl` launch flow, bundle ID
  `com.rebeckerspecialties.wasmbench.watchkitapp` (the iOS app's
  companion, installable on its own). `devicectl --environment-variables`
  does **not** propagate to Swift `ProcessInfo` on watchOS, though it
  does propagate to Rust `std::env::var`; the app reads every harness
  variable through `bench_getenv` for that reason, so WORKLOADS /
  RUNTIMES filters work on the watch too (not yet tried on a device). Watch BLE tunnel
  drops mid-session are common; wrap installs in a 5-attempt retry loop
  with `sleep 3`. If a run stalls on `Network.NWError` 60, wake the
  watch and retry. (Not re-measured in 2026-09: no watch attached.)
- **iOS scheduler stickiness**: at every QoS tier tested (`.utility`,
  `.userInitiated`, `.userInteractive`), iPhone 12 keeps sustained
  dispatch loops on E-cores. P-core PMU on iPhone 12 is structurally
  unobtainable from outside the app.

### PMU on M4 (2026-09)

- The M4 Max (t6041) CPU Counters **manual event lists cannot be set
  from xctrace's command line**: `--recording-options` only accepts an
  empty `allEventsAndFormulas`, and every element form of a manual event
  list is rejected. The pass therefore uses the **guided modes**, fixed
  event sets defined per SoC in
  `/System/Library/PrivateFrameworks/Recount.framework/Resources/Analysis/{bottleneck,metrics,characteristics}.json`,
  selected with `selectedCountingMode {analysisMode, countingMode}` in a
  JSON generated from `--show-recording-options`. One capture per
  (runtime, mode).
- The M4 core PMU (kpep database `as6`, `/usr/share/kpep/cpu_100000c_2_17d5b93a.plist`,
  104 events, 8 configurable counters) has **no L2/SLC miss event and no
  prefetch event**. L1D/L1I misses, TLB misses and table walks are the
  proxies.
- Attribution: `run_matrix` with `MATRIX_THREAD_PER_CASE=1` runs each
  case on a thread named `case:<id>` (and `run_on_thread` gives a
  runtime's own big-stack thread the same name), the E2E runs on
  `femtovg-e2e`, and `scripts/pmu_summarize.py` reduces the
  `MetricAggregationForThread` export per thread. That table holds each
  interval twice (precise rows cut at context switches and 10 ms
  imprecise buckets, identical integer totals); ratio metrics are sums
  of per-segment ratios, so bucket shares are normalized per interval
  and cycle-weighted. Per-1k-instruction denominators come from the
  same capture's `case_instructions` (process rusage over the case).
- Traces are exported and deleted immediately (a matrix capture is
  ~0.5 GB); no `.trace` goes into git.
- Not used yet: the guided modes `bottleneck:delivery` (delivery latency
  from icache / iTLB vs bandwidth lost to taken branches),
  `bottleneck:processing` (memory miss vs execution latency) and
  `bottleneck:l1d_miss_sampling` (samples L1D misses) break the
  level-1 buckets down further.

### PMU / xctrace gotchas on iPhone

- **Xcode 27 + iOS 26.5 (iPhone 12, 2026-09): the reverse of 26.5.**
  `--attach` fails ("Cannot find process for provided pid" / "matching
  name") while `--launch -- <bundle id>` with `--env KEY=VALUE` records
  both CPU Counters (guided modes, `MetricAggregationForThread`) and the
  Time Profiler. `scripts/run-device-pmu.sh` uses launch mode, one row
  per capture, and `scripts/profile_summarize.py` reduces Time Profiler
  exports (the Release app keeps its symbol table, so handler names
  resolve).
- **xctrace leaves its raw kernel trace behind**: every recording writes
  `instruments*.ktrace` into `$(getconf DARWIN_USER_TEMP_DIR)` at up to
  ~100 MB/s of recording (system-wide kdebug; worse while devicectl
  streams) and never deletes it. A 2-minute M4 capture reached 11 GB and
  filled the disk mid-pass. Keep captures short and delete the `.ktrace`
  after each export (the PMU scripts do), and keep a free-space
  watchdog on long passes. Other tools record too (Instruments.app, other
  agents' xctrace runs), each leaving 0.5–4 GB traces: the scripts delete
  only the traces no process holds open (`rm_ktraces`), never a live one.
- **Xcode 26.5 (historical)**: `--launch` was broken for iPhone 12 /
  iOS 26.3+ (the trace held only `RunIssues.storedata`, no counter
  data), and `--attach <pid>` worked:
  ```sh
  xcrun devicectl device process launch --device <UDID> \
    --terminate-existing \
    --environment-variables '{"WORKLOADS":"vtable","BENCH_TARGET_MS":"15000"}' \
    com.rebeckerspecialties.wasmbench &
  sleep 3
  PID=$(xcrun devicectl device info processes --device <UDID> \
        | grep -i wasmbench | awk '{print $1}' | head -1)
  xcrun xctrace record --device <DEV-ID> --template "CPU Counters" \
    --output capture.trace --attach $PID --time-limit 15000ms
  ```
- **Two different device IDs**: `devicectl` uses the UDID; `xctrace`
  uses Apple's device ID. Map with `xcrun xctrace list devices`.
- **Template name**: "CPU Bottlenecks" became "CPU Counters" in 26.5.
- **Per-platform counter availability**: A12 Tempest (iPhone XS) and S8
  (Watch SE2) do NOT expose `CounterMetricByThread` — wallclock and the
  rusage counters only. A14 Icestorm (iPhone 12) does (attach mode;
  `scripts/run_per_workload_pmu.sh`). M4: launch mode works.
- **Export quirk**: `xctrace export --xpath '...' > file.xml` may
  silently produce 0-byte output. Use `--output file.xml`.
- **XPath**: `//trace-toc/run/data/table[@schema="..."]` works across
  trace variants; index-based paths do not.

### Bucket analysis tools

- `scripts/analyze_pmu.py LABEL_A a.xml LABEL_B b.xml` — pairwise
  `CounterMetricByThread` diff (iPhone 12 captures).
- `scripts/pmu_summarize.py` + `scripts/summarize-pass.py` — the M4
  guided-mode pass (above).
- `scripts/aggregate_3way.py`, `scripts/aggregate_4way.py`,
  `scripts/parse_n10.py`, `scripts/m4_phase4_bucket_shares.py` — the
  2026-05 fusion-phase analyses.

### Bash launcher gotchas

- `echo` from inside a `nohup`'d bash script is block-buffered to the
  output file; launch with `stdbuf -oL` (`nohup stdbuf -oL ./script ...
  > log 2>&1 &`) or watch the per-rep output files instead.
- macOS bash is 3.2: no `declare -A`, and `"${arr[@]}"` of an empty
  array fails under `set -u` (use `${arr[@]+"${arr[@]}"}`).
- The Bash tool's shell is zsh: run bash-isms through `bash -c`.

## QoS env-var override

The iOS app reads `BENCH_QOS` to override the default `.utility`
dispatch QoS:
- `BENCH_QOS=user-initiated` → `DispatchQoS.userInitiated`
- `BENCH_QOS=user-interactive` → `DispatchQoS.userInteractive`
- unset / anything else → `.utility` (E-core-preferred)

## wasmtime submodule

`./wasmtime/` points at `rebeckerspecialties/wasmtime`, branch
`pulley-bench-stack-v52`: upstream v52.0.1 plus nine commits,
cherry-picked from the July soundness-fixed split of PR #2 and the
phase-4 fusion:

  environ: track which tables can be mutated after instantiation
  cranelift: use a constant table bound when the table can never grow
  tests: runtime coverage for call_indirect over immutable and mutated tables
  cranelift: elide the call_indirect signature check on uniform immutable tables
  cranelift: drop the call_indirect null check when no table slot can be null
  pulley: add call_indirect{1,2,3,4} fused indirect-call ops
  cranelift/pulley: pass first 4 indirect-call args via call_indirectN
  tests: runtime coverage for call_indirectN arg bundling
  config: add LEGACY_EXCEPTIONS to known-features list

Gates on v52.0.1 (2026-12-28): disas 2650/2650 (the expectations the
carried commits touch re-blessed in one trailing commit),
wasmtime-environ table_mutability 16/16 (`--features compile,gc` and
`compile,parallel`); wast not rerun. On v49: disas 2590/2590, wast
1382/1382 (CraneliftNative + Winch) and 691/691 with CraneliftPulley.
Running `cargo test --test disas` here needs
`DYLD_FALLBACK_LIBRARY_PATH=~/.rustup/toolchains/<tc>/lib` (the
toolchains' rust-objcopy / rust-lld look for `libLLVM.dylib` under
`lib/rustlib/<host>/lib`, where it is missing), the toolchain's
`wasm32-wasip1` / `wasm32-wasip2` targets, and ~17 GB of target dir. Pulley cannot compile legacy EH (`try`:
"Unsupported feature: operator Try"), and the harness engine leaves
legacy exceptions off, so the legacy-EH row is N/A on Pulley; exnref
(`try_table`) works. The older branches
(`table-mutability-tracking`, `claude/pulley-fusion-xband-brif`,
`accurate-graphql-needs-legacy-exceptions`) remain on the fork as
history; `patches/pulley-fusion-*` are their format-patch exports.

The harness engine (`pulley_engine()` in lib.rs): `Config::target
("pulley64")`, the DRC collector (`gc-drc`; with only `gc-null` the GC
heap is never reclaimed), 256 MiB memory and GC-heap reservations with
no growth reservation, explicit bounds checks (Pulley never uses guard
pages or signal-based traps).

### Patch-stack discipline across all runtime submodules

Every runtime submodule pins an UPSTREAM SHA (wasmtime and femtovg are
the only ones pointing at our forks). Local
fixes we carry without bumping the pin live as `.patch` files in
`patches/<runtime>/`, applied at build time by each
`scripts/build-<runtime>.sh` via `scripts/apply_patch_series.sh`. The
apply step is idempotent — reset to the pinned gitlink first, then
forward-apply each patch in the series, skipping any that are already
applied. **Never drop a patch silently**: a patch that is upstream gets
retired in a commit that says where it landed.

Current series (2026-12):

  * `wasmtime/0001` (applied by `build-lib.sh`): no native signal handlers
    on tvOS and watchOS. Their SDKs prohibit `sigaltstack`, and libc
    0.2.190, the oldest version wasmtime 52 accepts, stopped declaring it
    there. Retire it when the fork branch has the change.
  * `wasm-micro-runtime/0001-0013` on upstream main `e2666d71`:
    0001-0010 relaxed SIMD (fork PR #3 = upstream #4950), 0011-0012
    opt-in PROT_NONE linear-memory reservation (fork PR #4), generated
    from the fork branches; 0013 brings relaxed SIMD up to the head of
    #4950 (saturating relaxed truncations, unsupported running modes
    rejected in unsupported_combination.cmake). The legacy-EH series
    that used to come first (0001-0017, fork PRs #1 and #2) was retired
    on 2026-09-26.
  * `wasmedge/` (26: 0001-0002, 0006-0029) on 0.19.0 — Apple-mobile
    guarded-memory fallbacks, interpreter super-instructions, arm64_32
    fixes. 0005 retired (upstream); 0003 (optional plugin autoload)
    retired on 0.19.0 because upstream #5405 (`dbc5d5b7f`) removed the
    mock plugin modules it gated, which also cut 0002 down to the option
    and its `WasmEdge_PluginInitWASINN` gate. Each patch's message
    records its conflict resolutions ("Rebased onto 0.19.0: ..."; 0023's
    cached-default-locals fast path only covers functions whose locals
    are all numeric). 0029 compiles out `WasmEdge::Fault`'s fatal-signal
    handlers on watchOS, which kills any app that installs one
    ("sigaction on fatal signals is not supported"): the Apple Watch
    Series 10 app crashed at WasmEdge's first row without it.
    `build-wasmedge.sh` sets `-DWASMEDGE_BUILD_WAT=OFF` (0.19.0's
    text-format loader clones tree-sitter at configure time) and drops
    the archive's `wasm_c.cpp.o` (293 standard `wasm_*` symbols that
    zwasm exports too).
  * `zwasm/0001` compiles the JIT out of the C API when
    `-Dengine=interp` (upstream v2.12.2 still reads the flag only for
    the CLI's `--version`; a stock interp build is 21.3 MB with ~5,600
    JIT symbols and imports `pthread_jit_write_protect_np`, 6.3 MB and
    none with the patch); `zwasm/0002` restores the
    arm64_32-apple-watchos ILP32 static-lib build (Zig 0.17.1 still
    cannot compile `std.Io.Threaded` for ILP32). The old arm64_32 patch
    landed upstream as zwasm#98.
  * `wasmz/0002` arm64_32-apple-watchos support, reworked for v0.2.1:
    it extends upstream's freestanding gates (v0.1.8, `ebee04f`) to
    32-bit-pointer Darwin, so the watch slice leaves out the WASI and
    component C APIs. The static lib is no longer `single_threaded` (the
    old patch set it on every target; 2026-09's wasmz numbers used
    non-atomic reference counts). The Zig 0.16 port (old 0001) landed
    upstream as wasmz#3.
  * wasm3: none — the v128-as-opaque-slot patch is upstream (wasm3#559,
    in v0.9.0). v0.9.1 turns guard-page memories on for 64-bit POSIX
    (8 GiB reservations and SIGSEGV/SIGBUS handlers); `build-wasm3.sh`
    builds with `-Dd_m3GuardedMemory=0`, so wasm3 keeps its bounds
    checks like Pulley and WAMR.
  * `pulley-fusion-*` — historical exports of the 2026-05 fork branches
    (not applied by any build).

CI (`.github/workflows/build.yml`) reproduces a clean checkout +
submodule init + every patch series + cross-target builds.

## Cross-runtime comparison

All seven are built interpreter-only; exact flags:

1. **Pulley** — see *wasmtime submodule*. RUSTFLAGS
   `--cfg=pulley_tail_calls` plus the platform's `-C target-cpu` /
   `-Z tune-cpu` (`scripts/cpu-flags.sh`), nightly-2026-12-14,
   fat LTO, one codegen unit. Cranelift runs at load time as a compiler
   to Pulley *bytecode* (data, not executable pages).
2. **WAMR** fast-interp (`wasm-micro-runtime/`, `libiwasm.a`) — cmake
   Release, `-O3` and the platform's `-mcpu` / `-mtune` (the C
   runtimes all take them from `scripts/cpu-flags.sh`); `WAMR_BUILD_INTERP=1 FAST_INTERP=1
   AOT=0 JIT=0 FAST_JIT=0`, `SIMD=1 RELAXED_SIMD=1 BULK_MEMORY=1
   EXTENDED_CONST_EXPR=1 TAIL_CALL=1 REF_TYPES=1` (no exception
   handling: upstream fast-interp has neither legacy EH nor exnref),
   `LIBC_WASI=0 LIBC_BUILTIN=0 MULTI_MODULE=0 LIB_PTHREAD=0
   MINI_LOADER=0`, `WAMR_DISABLE_HW_BOUND_CHECK=1`,
   `-DWASM_LINMEM_RESERVATION_CAP` 64 MB (16 MB on arm64_32). GC /
   typed function references (`WAMR_BUILD_GC=1`) work in fast-interp but
   cost +17-42 % on call-heavy workloads, so the benchmark build leaves
   them off (GC, function-references, memory64, multi-memory and exnref
   are therefore "no" for WAMR in the matrix). `build-wamr.sh` deletes
   `wasm_c_api.c.o` from every `libiwasm.a`: zwasm v2 exports the same
   standard `wasm_*` names and the linker otherwise binds zwasm's calls
   to WAMR's (SIGBUS on macOS, `bh_vector_destroy` crash on iOS); a weak
   no-op `wasm_trap_delete` keeps WAMR-only links resolving.
3. **wasm3** v0.9.1-beta.1 (`libm3.a`) — `-O3 -std=c99 -DNDEBUG
   -fno-exceptions -Dd_m3GuardedMemory=0`, no WASI sources, plus v0.9's
   `m3_validate.c`. v0.9.1 adds exceptions (exnref), memory64, multiple
   memories, op fusion and `preserve_none` dispatch; still no SIMD (v128
   locals parse, v128 ops don't) and no GC: the SIMD-canonical rows are
   N/A and the `[scalar build]` twins are its comparison rows. Host
   functions find their caller's memory through the raw call's `_mem`
   (`m3_GetMemory` now takes a module).
4. **WasmEdge** 0.19.0 (`libwasmedge.a`) — the incumbent production
   recipe from webgpu-caps: cmake `MinSizeRel`, `-Os -DNDEBUG
   -flto=full -fembed-bitcode`,
   `WASMEDGE_USE_LLVM=OFF`, static lib with
   `WASMEDGE_STATIC_LIB_ENABLE_LTO=ON`, tools / plugins / tests off.
   Host functions have the 4-argument signature
   `(data, calling_frame, params, returns)`. On arm64_32-apple-watchos
   `WasmEdge_VMInstantiate` BRKs (an `assuming()` predicate in
   `lib/executor/instantiate/*`), so the adapter returns a clean error
   there (not re-checked on 0.19.0). 0.19.0 caps the interpreter stack
   at 8 MiB and tables at 10M elements by default, and
   `WasmEdge_ModuleInstanceAddFunction` now returns a result.
5. **zwasm** v2.12.2 (`libzwasm.a`) — Zig 0.17.1, `-Dengine=interp
   -Doptimize=ReleaseFast` (`-Dwasm=3.0`, `-Dwasi=p2` defaults) plus
   `patches/zwasm/0001` (no JIT in the library: 21.3 MB → 6.3 MB, 0
   JIT-named symbols). The adapter creates every instance with
   `zwasm_instance_new_ex(.., ZWASM_ENGINE_INTERP)` and fails if the
   resolved engine is not the interpreter. No interpreter SIMD-128 (since
   v2.12 a module with v128 ops fails to instantiate). Needs an 8
   MiB-stack thread; the weak `_dyld_get_image_header_containing_address`
   stub is no longer referenced by the Zig 0.17 builds.
   Its P3 CLI waits for stdin EOF: run it with `</dev/null`.
6. **wasmz** v0.2.1 (`libwasmz.a`) — Zig 0.17.1, `-Doptimize=ReleaseFast`,
   `zig build static-lib`. No JIT/AOT tier exists. 8 MiB-stack thread.
   v0.2 validates modules by default (`wasmz_engine_new`) and copies the
   module bytes.
7. **tinywasm** `next` `536bc55` — git, `default-features = false`,
   features `std`, `parser`, `validate`, `simd-intrinsics` (its
   `archive` serializer off), plus `nightly` (tail-call dispatch,
   `rust-preserve-none` handlers on 64-bit targets, abort-immediate) via
   `nightly-dispatch`: upstream's default feature set minus `archive`,
   `debug`, `parallel-parser` and `state`. No native codegen at all
   (safe Rust outside its SIMD intrinsics).

Feature support in the shipped builds (smoke modules,
`scripts/feature-matrix.sh`, evidence in
`docs/runtime-comparison-2026-09-22/feature-matrix/`): tail calls on all
seven; extended-const on all but wasmz (wrong result); relaxed SIMD on
Pulley, WAMR, WasmEdge, wasmz, tinywasm; memory64, GC and typed function
references on Pulley, WasmEdge, zwasm, wasmz, tinywasm; multi-memory on
Pulley, WasmEdge, zwasm, tinywasm; exnref on Pulley, WasmEdge, zwasm,
tinywasm (wasmz: basic `try_table` only); legacy EH on wasmz;
component model / WASI 0.3 async on wasmtime-Pulley and zwasm only (both
through their CLIs; the WAMR cm_wasip2 lineage is WASIp2-only). After
the 2026-12 runtime bump (feature matrix not rerun), wasm3 v0.9.1 also
runs the memory64, multi-memory and exnref benchmark rows.

The femtovg E2E ([docs/femtovg-e2e-abi.md](docs/femtovg-e2e-abi.md)):
the wasm guest does femtovg's CPU work per frame and a native host
replays its Renderer command stream through femtovg's wgpu renderer on
Metal. Every runtime runs its best guest build (simd128 on Pulley, WAMR,
WasmEdge, tinywasm; scalar on wasm3, zwasm, wasmz) and every runtime's
frames hash identically.

### Device-side status

2026-09-22, iPhone XS Max (A12, iOS 18.7.10): all seven runtimes init
and complete their rows in per-runtime launches; zwasm's
graphql-validation (Porffor) launch is jetsam-killed (recorded as such).
The watch, Apple TV, iPhone 12 and iPhone 16 were not re-validated with
the 2026-09 builds; their last status (2026-05-16/17, six runtimes):

| device | hardware | runtimes that completed the set (2026-05) |
|---|---|---|
| iPhone 12 | A14 Icestorm | all 6 |
| iPhone XS Max | A12 Tempest | all 6 |
| iPhone 16 Pro Max | A18 Pro | all 6 (fib-only check) |
| Watch SE2 | S8, arm64_32 | Pulley, WAMR, wasm3 full watch filter; wasmz + zwasm init ok; WasmEdge clean ERROR (instantiate BRK) |
| Apple TV 4K | A12, tvOS 26 | all 6 init; wasmz crashed mid-run on a `factorial(20)` miscompile of its old pin |

The 2026-09 builds link all seven runtimes into the watch app
(arm64_32), but that app was not run on a watch in this refresh.

### WAMR gotchas

The fast-interp legacy exception-handling series (fork PRs #1 and #2,
formerly patches 0001-0017) was retired on 2026-09-26: exnref
supersedes legacy EH, so no engine is scored on it. Its fork branches
remain as history. Upstream WAMR implements exnref nowhere (`b70d708d`
has no `TRY_TABLE` / `THROW_REF` in `core/`).

  1. **Loader pass-1 / pass-2 size accounting must match.** Any
     `emit_*` must run in both traverses or pass 2 overruns the
     `code_compiled` buffer sized by pass 1. Gate the *populate* on
     `p_code_compiled != NULL`, never the *emit*.
  2. **IR encoding under `WASM_ENABLE_LABELS_AS_VALUES`**: each opcode
     in the rewritten IR is an 8-byte handler pointer; constants move to
     the per-function const pool. Don't reason about IR layout by
     counting source bytes.
  3. **`scripts/build-wamr.sh` resets the submodule** to the pinned
     gitlink before applying the series, wiping uncommitted WAMR
     changes. Commit on a fork branch, or run cmake/make directly in
     the build dir while iterating.
  4. **`wasm_runtime_load` does not copy the wasm bytes** — keep the
     buffer alive for the module's lifetime.

### Skipped runtimes (App Store / Apple-platform feasibility)

| runtime | reason skipped |
|---|---|
| **wasmer** | All backends (Singlepass, Cranelift, LLVM) are JIT — emit native code at runtime and require MAP_JIT. No pure-interpreter backend. |
| **Silverfir-nano** (`mbbill/Silverfir-nano`) | Self-describes as a "compact optimizing WebAssembly 3.0 **JIT**"; JIT is mandatory, no interpreter mode. |

### Historical: phase-4 Pulley/WAMR wallclock ratios (2026-05, pre-refresh builds)

| workload | iPhone 12 A14 | iPhone XS A12 | Watch SE2 S8 | Apple TV 4K A12 |
|---|---:|---:|---:|---:|
| xmrsplayer | 1.33× | 1.22× | **1.16×** | 1.28× |
| graphql-validation (AS) | 1.56× | 1.58× | 1.24× | 1.91× |
| call_indirect | 1.67× | 1.49× | 1.46× | 1.78× |
| vtable_bi | 1.65× | 1.48× | 1.48× | 1.77× |
| vtable_poly4 | 1.58× | 1.42× | 1.36× | 1.54× |
| vtable_poly6 | 1.61× | 1.48× | 1.42× | 1.65× |
| vtable_mono | 1.74× | 1.45× | 1.54× | 1.81× |

Apple TV 4K runs the same A12 as the iPhone XS Max but sustains higher
clocks (plugged in, no thermal envelope): `fib(30)` on Pulley took 71 ms
on the TV vs 128 ms on the XS. The Pulley-vs-WAMR gap is structural —
WAMR's load-time register IR has fewer dispatches per source wasm op.
The 2026-09 numbers (v49 stack, WAMR main) are in the report.
