#!/usr/bin/env bash
# Build wasmz (`libwasmz.a`) for one Apple target — pure interpreter,
# App-Store-eligible (wasmz has no JIT or AOT tier).
#
# Upstream wasmz builds with Zig 0.17.1 since v0.1.6 (the Zig 0.16 port,
# our wasmz#3, is upstream too), so the only patch left is
# patches/wasmz/0002: arm64_32-apple-watchos (aarch64-watchos-ilp32)
# support, which keeps std.Io.Threaded (it does not compile for
# 32-bit-pointer Darwin) out of the static library.
#
# Build flags: -Doptimize=ReleaseFast, `zig build static-lib` (the
# all-in-one C API, src/capi.zig: engine + WASI; v0.2.x also ships the
# split engine-static / wasi-lib libraries, which the harness does not use).
#
# Output: wasmz/build-<triple>/libwasmz.a
#
# Usage: scripts/build-wasmz.sh {macos|ios|ios-sim|watchos|watchos-arm64|watchos-sim|tvos|tvos-sim|visionos|visionos-sim|all}

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WMZ="${ROOT}/wasmz"
PATCH_DIR="${ROOT}/patches/wasmz"
WHICH="${1:-macos}"

# Pinned Zig version. wasmz's build.zig.zon declares
# `minimum_zig_version = "0.17.1"`.
ZIG="${WASMZ_ZIG:-/opt/homebrew/bin/zig}"

# Reset to pinned HEAD then apply the wasmz patch series. Without
# the reset, apply_patch_series.sh's per-patch reverse-check can't
# handle a series where later patches modify lines added by earlier
# ones (the reverse no longer matches the tree state) — same pattern
# as scripts/build-wasm3.sh.
( cd "${WMZ}" && git reset --hard HEAD --quiet && git clean -fdq -e 'build*' )
if [[ -d "${PATCH_DIR}" ]]; then
  "${ROOT}/scripts/apply_patch_series.sh" "${WMZ}" "${PATCH_DIR}"
fi

# $1 = output dir (e.g. build-aarch64-apple-ios)
# $2 = zig -Dtarget value (e.g. aarch64-ios)
# $3 = extra zig build flags
build_target() {
  local OUTDIR="$1" ZIG_TARGET="$2" EXTRA="${3:-}"
  local DIR="${WMZ}/${OUTDIR}"
  rm -rf "${DIR}"
  ( cd "${WMZ}" && rm -rf zig-out .zig-cache && \
    "${ZIG}" build static-lib \
      -Doptimize=ReleaseFast \
      -Dtarget="${ZIG_TARGET}" \
      ${EXTRA} )
  mkdir -p "${DIR}"
  # Zig's static-lib step (0.16 and 0.17.1) is broken on
  # aarch64-watchos-ilp32 — it generates the .o but doesn't pack it into
  # the .a, leaving an empty archive (88 bytes, only the SYMDEF). Re-pack
  # from the cache if that happens. Harmless on targets where the .a is
  # already populated. Zig 0.16 named the object libwasmz_zcu.o, 0.17
  # wasmz_zcu.o.
  local ZIG_A="${WMZ}/zig-out/lib/libwasmz.a"
  if [[ $(wc -c < "${ZIG_A}") -lt 1024 ]]; then
    local ZCU_O
    ZCU_O=$(find "${WMZ}/.zig-cache/o" \( -name "wasmz_zcu.o" -o -name "libwasmz_zcu.o" \) -print -quit)
    if [[ -z "${ZCU_O}" ]]; then
      echo "wasmz: empty .a but no wasmz_zcu.o in cache" >&2
      exit 1
    fi
    /usr/bin/ar rcs "${ZIG_A}" "${ZCU_O}"
  fi
  cp "${ZIG_A}" "${DIR}/libwasmz.a"
  ls -la "${DIR}/libwasmz.a"
}

# CPU baseline per platform, as on the Rust side (Zig has no separate tuning).
# shellcheck source=cpu-flags.sh
source "${ROOT}/scripts/cpu-flags.sh"

# Apple-target triples for Zig 0.17. Zig accepts native-style `arch-os`;
# for the static-lib output we don't need to pass an SDK explicitly
# (Zig vendors its own libSystem TBD stubs for the apple targets).
build_macos()       { build_target "build"                            aarch64-macos; }
build_ios()         { build_target "build-aarch64-apple-ios"          aarch64-ios "-Dcpu=${ZIG_CPU_IOS}"; }
build_ios_sim()     { build_target "build-aarch64-apple-ios-sim"      aarch64-ios-simulator; }
# arm64_32-apple-watchos is ILP32; the Zig 0.16+ spelling is
# `aarch64-watchos-ilp32` (the older `arm64_32-` triple was removed in
# ziglang/zig PR #20820). patches/wasmz/0002 extends upstream's
# freestanding gates in src/capi.zig to this target so we never pull in
# std.Io.Threaded — which doesn't compile on arm64_32 (32-bit `usize`
# vs Darwin's 64-bit syscall returns). The library carries no WASI C
# API there.
build_watchos()     { build_target "build-arm64_32-apple-watchos"     aarch64-watchos-ilp32 "-Dcpu=${ZIG_CPU_WATCH32}"; }
build_watchos_sim() { build_target "build-aarch64-apple-watchos-sim"  aarch64-watchos-simulator; }
build_tvos()        { build_target "build-aarch64-apple-tvos"         aarch64-tvos "-Dcpu=${ZIG_CPU_TVOS}"; }
build_tvos_sim()    { build_target "build-aarch64-apple-tvos-sim"     aarch64-tvos-simulator "-Dcpu=${ZIG_CPU_TVOS}"; }
# arm64 slice for Apple Watch Series 9 and later (next to arm64_32 above).
build_watchos_arm64() { build_target "build-aarch64-apple-watchos"    aarch64-watchos "-Dcpu=${ZIG_CPU_WATCH64}"; }
build_visionos()    { build_target "build-aarch64-apple-visionos"     aarch64-visionos; }
build_visionos_sim() { build_target "build-aarch64-apple-visionos-sim" aarch64-visionos-simulator; }

case "${WHICH}" in
  macos)        build_macos ;;
  ios)          build_ios ;;
  ios-sim)      build_ios_sim ;;
  watchos)      build_watchos ;;
  watchos-arm64) build_watchos_arm64 ;;
  watchos-sim)  build_watchos_sim ;;
  tvos)         build_tvos ;;
  tvos-sim)     build_tvos_sim ;;
  visionos)     build_visionos ;;
  visionos-sim) build_visionos_sim ;;
  all)          build_macos && build_ios && build_ios_sim && build_watchos && build_watchos_arm64 && build_watchos_sim && build_tvos && build_tvos_sim && build_visionos && build_visionos_sim ;;
  *) echo "unknown target: ${WHICH}" >&2; exit 2 ;;
esac
