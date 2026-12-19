#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

cmd="${1:---test}"

check_toolchain() {
  command -v swift >/dev/null 2>&1 || { echo "Missing swift toolchain" >&2; exit 1; }
  command -v xcodebuild >/dev/null 2>&1 || { echo "Missing xcodebuild" >&2; exit 1; }
  echo "swift: $(swift --version | head -n 1)"
  echo "xcodebuild: $(xcodebuild -version | head -n 1)"
  if command -v cargo >/dev/null 2>&1; then
    echo "cargo: $(cargo --version)"
  else
    echo "cargo: not installed (optional, only for WebRTC AEC3)"
  fi
}

run_tla() {
  if ! command -v everystate >/dev/null 2>&1; then
    echo "everystate not installed; skipping TLA+ formal checks" >&2
    return 0
  fi
  echo "everystate: $(everystate --version 2>&1 | head -n 1 || echo installed)"
  for spec in specs/tla/*.tla; do
    [[ -f "$spec" ]] || continue
    echo "==> everystate $spec"
    everystate -workers auto "$spec"
  done
}

case "$cmd" in
  --test|"")
    check_toolchain
    if [[ -d specs/tla ]] && command -v everystate >/dev/null 2>&1; then
      run_tla
    fi
    swift test --parallel
    ;;
  --tla)
    run_tla
    ;;
  --lint)
    check_toolchain
    if swift format --version >/dev/null 2>&1; then
      swift format lint --configuration .swift-format --recursive Sources Tests
    else
      echo "swift format not available; running strict compile check"
    fi
    swift build
    ;;
  --build)
    check_toolchain
    if [[ -d specs/tla ]] && command -v everystate >/dev/null 2>&1; then
      run_tla
    fi
    swift test --parallel
    scripts/build.sh
    ;;
  --clean)
    swift package clean
    if [[ -d Vendor/AEC3/target ]] && command -v cargo >/dev/null 2>&1; then
      cargo clean --manifest-path Native/aec3/Cargo.toml --target-dir Vendor/AEC3/target
    fi
    if [[ -d Native/aec3/target ]] && command -v cargo >/dev/null 2>&1; then
      cargo clean --manifest-path Native/aec3/Cargo.toml
    fi
    echo "Cleaned Swift and Cargo build caches."
    ;;
  *)
    echo "Usage: ./init.sh [--test|--tla|--lint|--build|--clean]" >&2
    exit 2
    ;;
esac
