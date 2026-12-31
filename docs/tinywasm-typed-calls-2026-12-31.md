# tinywasm: exact type check on indirect calls (2026-12-31)

`call_indirect` and `call_ref` compare the callee's canonical type address first
and walk the supertypes only if it differs. The function looked up for its type
is then used to enter it, so the common path has no out-of-line call. The change
is in the executor only: no instruction, operand or archive format changes.

Base: tinywasm `next` `536bc55`. Change: fork PR #21 (`perf/typed-calls`
`d457b92`). Per-rep data: `tinywasm-typed-calls-2026-12-31/`.

## iPhone 12, change against `next` (median of 8 launches each)

| row | instructions | P-core cycles | E-core cycles |
|---|---:|---:|---:|
| vtable_poly4 | −6.0 % | −15.8 % | −6.6 % |
| call_indirect | −6.3 % | −2.0 % | −5.9 % |
| call_ref dispatch | −6.7 % | −1.5 % | −5.7 % |
| call_ref twin | −6.9 % | −0.8 % | −7.1 % |

The other eight rows run within 0.5 % of the same instructions. Their cycles
move by −3.3 to +0.5 % (P) and −2.1 to +3.9 % (E), which is code placement and
launch-to-launch variation: the median spread between launches is 0.5 % on the
P-cores and 7–9 % on the E-cores.

Counters (E-cores, one capture per row and mode): call branches per Mcycle fall
from 3363 to 122 on vtable_poly4 and from 3700 to 120 on call_ref dispatch, and
discarded indirect branches from 7285 to 5159 and from 5093 to 4072. Audio DSP
switches between two states from launch to launch (16 % or 3 % of slots
discarded), so single E-core runs of that row say nothing about a build.

## M4 (performance cores)

tinywasm's `bench-suite`, run in both orders: json −3 to −4 %, compress −2 %,
decompress −1.5 %, nested_tinywasm −1 to −3 %, argon2id +0.4 to +0.9 %. CoreMark
executes the same instructions per iteration with about 1 % more cycles.

Match-loop dispatch: −2.8 % instructions over the harness rows, but calls
through a supertype 62 levels up execute 1.6 % (call_indirect) and 6.9 %
(call_ref) more.

## Costs that grow with the store (`cargo bench-scaling`, fork PR #20)

| operation | growing | slowdown |
|---|---|---:|
| struct.get / struct.set | live objects, 16 → 200,000 | 2.2–3.2× |
| array.get | live objects | 1.7× |
| ref.test | live objects | 1.5× |
| instantiation | types, 500 → 4,000 | 4.5× more than linear |
| instantiation | function types, 500 → 4,000 | 3.7× more than linear |

Same on `next` and with the change.

## Not measured

Apple Vision Pro: the team provisioning profile does not include the headset,
so the app does not install.
