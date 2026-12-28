#!/usr/bin/env bash
# Build zwasm (`libzwasm.a`) for one Apple target — pure interpreter,
# App-Store-eligible.
#
# zwasm v2 ships three engines (interpreter, JIT, AOT). We build with
# `-Dengine=interp`, and patches/zwasm/0001 makes that flag compile the
# JIT out of the C API library (upstream, through v2.12.2, only reads it
# for the CLI's --version line, so libzwasm.a otherwise carries the JIT
# and its pthread_jit_write_protect_np / sys_icache_invalidate imports). The
# adapter additionally forces ZWASM_ENGINE_INTERP per instance and
# checks the resolved engine. arm64_32-apple-watchos is upstream since
# zwasm#98 (Zig triple `aarch64-watchos-ilp32`).
#
# Build flags: -Dengine=interp -Doptimize=ReleaseFast, defaults for
# -Dwasm (3.0) and -Dwasi (p2).
#
# Output: zwasm/build-<triple>/libzwasm.a
#
# Usage: scripts/build-zwasm.sh {macos|ios|ios-sim|watchos|watchos-arm64|watchos-sim|tvos|tvos-sim|visionos|visionos-sim|all}

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ZW="${ROOT}/zwasm"
PATCH_DIR="${ROOT}/patches/zwasm"
WHICH="${1:-macos}"

# Pinned Zig version. zwasm's build.zig.zon declares
# `minimum_zig_version = "0.17.1"`. We expect the binary on PATH OR
# the canonical homebrew install path; override with ZWASM_ZIG to
# point at a specific binary.
ZIG="${ZWASM_ZIG:-/opt/homebrew/bin/zig}"

# Reset to pinned HEAD then apply the zwasm patch series. Same
# pattern as build-wasm3.sh / build-wasmz.sh.
( cd "${ZW}" && git reset --hard HEAD --quiet && git clean -fdq -e 'build*' )
if [[ -d "${PATCH_DIR}" ]]; then
  "${ROOT}/scripts/apply_patch_series.sh" "${ZW}" "${PATCH_DIR}"
fi

# $1 = output dir (e.g. build-aarch64-apple-ios)
# $2 = zig -Dtarget value (e.g. aarch64-ios)
# $3 = extra zig build flags
build_target() {
  local OUTDIR="$1" ZIG_TARGET="$2" EXTRA="${3:-}"
  local DIR="${ZW}/${OUTDIR}"
  rm -rf "${DIR}"
  ( cd "${ZW}" && rm -rf zig-out .zig-cache && \
    "${ZIG}" build static-lib \
      -Dengine=interp \
      -Doptimize=ReleaseFast \
      -Dtarget="${ZIG_TARGET}" \
      ${EXTRA} )
  mkdir -p "${DIR}"
  # Zig's static-lib step (0.16 and 0.17.1) is broken on
  # aarch64-watchos-ilp32 — it generates the .o but doesn't pack it into
  # the .a, leaving an empty archive (88 bytes, only the SYMDEF). Re-pack
  # from the cache if that happens. Harmless on targets where the .a is
  # already populated. Zig 0.16 named the object libzwasm_zcu.o, 0.17
  # zwasm_zcu.o.
  local ZIG_A="${ZW}/zig-out/lib/libzwasm.a"
  if [[ $(wc -c < "${ZIG_A}") -lt 1024 ]]; then
    local ZCU_O
    ZCU_O=$(find "${ZW}/.zig-cache/o" \( -name "zwasm_zcu.o" -o -name "libzwasm_zcu.o" \) -print -quit)
    if [[ -z "${ZCU_O}" ]]; then
      echo "zwasm: empty .a but no zwasm_zcu.o in cache" >&2
      exit 1
    fi
    /usr/bin/ar rcs "${ZIG_A}" "${ZCU_O}"
  fi
  cp "${ZIG_A}" "${DIR}/libzwasm.a"
  ls -la "${DIR}/libzwasm.a"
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
# ziglang/zig PR #20820). Built via patches/zwasm/0002: no
# engine-owned std.Io.Threaded and std.Io.failing as std.debug's io on
# 32-bit-pointer targets, plus explicit u64 -> usize narrowing in the
# interpreter and C API — see the patch header for the full rationale.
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
