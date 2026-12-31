#!/usr/bin/env bash
# Build the iOS (or tvOS) benchmark app against a local tinywasm revision, for
# A/Bs of tinywasm changes (scripts/tinywasm-ab-iphone.sh runs them).
#
# Usage: scripts/tinywasm-ab-build-ios.sh <name> <tinywasm-worktree> <ref> [patch...]
#   Checks out <ref> (detached) in <tinywasm-worktree>, applies the patches,
#   builds benchmark-core for aarch64-apple-ios with tinywasm patched to that
#   checkout (same flags as scripts/build-lib.sh), and builds the app into
#   apps/build/DerivedData-tw-<name>. The default iOS lib and Cargo.lock are
#   restored afterwards, and the worktree is left clean at <ref>.
#
#   TW_AB_TARGET_DIR=target/tw-exp  cargo target dir. `target` reuses the
#   default build's dependencies (about 2 GB less disk); the default iOS
#   build then recompiles tinywasm and benchmark-core once.
#   PLATFORM=ios  or tvos / visionos: the Apple TV / Vision Pro app, into
#   apps/build/DerivedData-tw-<name>-tvos / -visionos (they link the other
#   runtimes' libraries for that platform, so build those first; so does ios,
#   whose A/B app leaves out the embedded watch app); or watchos: the watch app with the
#   variant in its arm64_32 slice, into apps/build/DerivedData-tw-<name>-watchos.
#   TW_AB_DEST="platform=visionOS,id=<UDID>"  build for one device, which refreshes
#   its provisioning profile.
#   TW_AB_DISPATCH=match  build tinywasm's default match-loop dispatch
#   (stable Rust's) instead of `nightly-tail-calls`.
#   TW_AB_CPU="-C target-cpu=apple-a12"  codegen flags (default: the
#   platform's from scripts/cpu-flags.sh), e.g.
#   "-C target-cpu=apple-a10 -Z tune-cpu=apple-a14".
#
# Use a dedicated worktree (git worktree add --detach <dir> next): the script
# discards uncommitted changes in it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
name="${1:?usage: tinywasm-ab-build-ios.sh <name> <tinywasm-worktree> <ref> [patch...]}"
wt="$(cd "${2:?tinywasm worktree}" && pwd)"
ref="${3:?git ref}"
shift 3
patches=()
for p in "$@"; do
  patches+=("$(cd "$(dirname "$p")" && pwd)/$(basename "$p")")
done

cd "${ROOT}"
if ! git diff --quiet -- Cargo.lock; then
  echo "Cargo.lock has uncommitted changes; commit or stash them first" >&2
  exit 1
fi
NIGHTLY_TC="$(grep -m1 '^NIGHTLY_TC=' scripts/build-lib.sh | cut -d'"' -f2)"
( cd "${wt}" && git checkout -q -- . && git checkout -q --detach "${ref}" \
    && for p in ${patches[@]+"${patches[@]}"}; do git apply "$p"; done \
    && echo "[${name}] tinywasm $(git log --oneline -1 | cut -c1-70) $(git diff --shortstat)" )

PLATFORM="${PLATFORM:-ios}"
PROJECT=WasmBenchmark.xcodeproj
# shellcheck source=cpu-flags.sh
source scripts/cpu-flags.sh
case "${PLATFORM}" in
  ios)  TRIPLE=aarch64-apple-ios; SCHEME=WasmBenchmarkIOS; DEST="generic/platform=iOS"
        DD="build/DerivedData-tw-${name}"; FEATS="--features nightly-dispatch --features femtovg-e2e"
        BUILD_STD=(); CPU="${TW_AB_CPU:-${RUST_CPU_IOS}}"
        # Without the prebuilt iOS std in the pinned nightly, build it from rust-src.
        [[ -d "$(rustup run "${NIGHTLY_TC}" rustc --print sysroot)/lib/rustlib/${TRIPLE}" ]] \
          || BUILD_STD=(-Z build-std=std,panic_abort)
        # Without the companion, the build needs no watchOS libraries.
        PROJECT=WasmBenchmarkAB.xcodeproj
        python3 - apps/project.yml apps/project-ab.yml <<'PY'
import sys
spec = open(sys.argv[1]).read()
watch = "      # The watch app, embedded as the iOS app's companion.\n      - target: WasmBenchmarkWatch\n"
assert spec.count(watch) == 1, "apps/project.yml no longer embeds the watch app this way"
open(sys.argv[2], "w").write(spec.replace(watch, "").replace("name: WasmBenchmark\n", "name: WasmBenchmarkAB\n", 1))
PY
        ( cd apps && xcodegen generate -q --spec project-ab.yml ) ;;
  tvos) TRIPLE=aarch64-apple-tvos; SCHEME=WasmBenchmarkTV; DEST="generic/platform=tvOS"
        DD="build/DerivedData-tw-${name}-tvos"; FEATS="--features nightly-dispatch"
        BUILD_STD=(-Z build-std=std,panic_abort); CPU="${TW_AB_CPU:-${RUST_CPU_TVOS}}" ;;
  visionos) TRIPLE=aarch64-apple-visionos; SCHEME=WasmBenchmarkVision; DEST="generic/platform=visionOS"
        DD="build/DerivedData-tw-${name}-visionos"; FEATS="--features nightly-dispatch"
        BUILD_STD=(-Z build-std=std,panic_abort); CPU="${TW_AB_CPU:-${RUST_CPU_DEFAULT}}" ;;
  # The variant goes into the arm64_32 slice (Series 6-8, SE and Ultra 1; any watch on watchOS 11).
  # The scheme also builds the iOS app, so ARCHS cannot be narrowed; the arm64 slice links the
  # default library, and a Series 9 or later on watchOS 26 runs that slice: A/B on an older watch.
  watchos) TRIPLE=arm64_32-apple-watchos; SCHEME=WasmBenchmarkWatch; DEST="generic/platform=watchOS"
        DD="build/DerivedData-tw-${name}-watchos"; FEATS="--features nightly-dispatch"
        BUILD_STD=(-Z build-std=std,panic_abort); CPU="${TW_AB_CPU:-${RUST_CPU_WATCH32}}" ;;
  *) echo "PLATFORM must be ios, tvos, visionos or watchos" >&2; exit 1 ;;
esac
DEST="${TW_AB_DEST:-${DEST}}"
if [ "${TW_AB_DISPATCH:-tail}" = match ]; then FEATS="${FEATS/--features nightly-dispatch/}"; fi
export PATH="${HOME}/.rustup/toolchains/${NIGHTLY_TC}-aarch64-apple-darwin/bin:${PATH}"
export RUSTFLAGS="${CPU} --cfg=pulley_tail_calls"
export CARGO_PROFILE_RELEASE_LTO=fat CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1
export IPHONEOS_DEPLOYMENT_TARGET=17.0 TVOS_DEPLOYMENT_TARGET=18.0 WATCHOS_DEPLOYMENT_TARGET=11.0
export XROS_DEPLOYMENT_TARGET=26.0
TARGET_DIR="${TW_AB_TARGET_DIR:-target/tw-exp}"
LIB="target/${TRIPLE}/release/libbenchmark_core.a"
SAVED="target/tw-exp/libbenchmark_core.${TRIPLE}.default.a"
mkdir -p target/tw-exp
had_default=0
if [ -f "${LIB}" ]; then cp "${LIB}" "${SAVED}"; had_default=1; fi
restore() {
  set +e  # restore everything even if one step fails (a full disk, say)
  git checkout -q -- Cargo.lock
  rm -rf apps/WasmBenchmarkAB.xcodeproj apps/project-ab.yml
  if [ "${had_default}" = 1 ]; then mv "${SAVED}" "${LIB}"; else rm -f "${LIB}"; fi
  ( cd "${wt}" && git checkout -q -- . )
}
trap restore EXIT

start=$(date +%s)
log="target/tw-exp/cargo-${name}-${PLATFORM}.log"
if ! cargo build --release -p benchmark-core --lib ${FEATS} ${BUILD_STD[@]+"${BUILD_STD[@]}"} \
    --target "${TRIPLE}" --target-dir "${TARGET_DIR}" \
    --config "patch.\"https://github.com/explodingcamera/tinywasm\".tinywasm.path=\"${wt}/crates/tinywasm\"" \
    > "${log}" 2>&1; then
  grep -E '^error' -A5 "${log}" >&2
  echo "[${name}] cargo build failed, see ${log}" >&2
  exit 1
fi
grep -E 'Compiling tinywasm|Finished' "${log}" || true
# The patch must have taken: the lock file then points tinywasm at the checkout.
if grep -A2 '^name = "tinywasm"$' Cargo.lock | grep -q '^source'; then
  echo "[${name}] tinywasm still resolves to its pinned source: is the checkout's version the one Cargo.toml pins?" >&2
  exit 1
fi
mkdir -p "$(dirname "${LIB}")"
built="${TARGET_DIR}/${TRIPLE}/release/libbenchmark_core.a"
[ "${built}" -ef "${LIB}" ] || cp "${built}" "${LIB}"
if ( cd apps && xcodebuild -project "${PROJECT}" -scheme "${SCHEME}" -configuration Release \
      -destination "${DEST}" -derivedDataPath "${DD}" \
      -allowProvisioningUpdates build ) > "target/tw-exp/xcodebuild-${name}-${PLATFORM}.log" 2>&1; then
  echo "[${name}] app built in $(( $(date +%s) - start ))s: apps/${DD}"
else
  echo "[${name}] xcodebuild failed, see target/tw-exp/xcodebuild-${name}-${PLATFORM}.log" >&2
  exit 1
fi
