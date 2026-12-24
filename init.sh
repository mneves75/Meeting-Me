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
    if [[ "$cmd" == --tla || "${CI:-}" == true ]]; then
      echo "everystate is required to check the TLA+ models" >&2
      return 1
    fi
    echo "everystate not installed; skipping TLA+ checks (brew install mattzcarey/tap/everystate)" >&2
    return 0
  fi
  scripts/tla.py
}

case "$cmd" in
  --test|"")
    check_toolchain
    run_tla
    scripts/test.py
    ;;
  --tla)
    run_tla
    ;;
  --lint)
    # Layout is advisory: enforcing it would only re-wrap long lines. Every other rule must pass.
    layout='\[(LineLength|Indentation|AddLines|RemoveLine|Spacing|SpacingComment|TrailingComma|TrailingWhitespace)\]'
    findings=$(swift format lint --parallel --configuration .swift-format --recursive Sources Tests 2>&1)
    problems=$(grep -vE "$layout" <<<"$findings" || true)
    [[ -z "$problems" ]] || { echo "$problems" >&2; exit 1; }
    echo "lint: no rule violations, $(grep -cE "$layout" <<<"$findings" || true) layout suggestions"
    ;;
  --windows)
    scripts/test.py --windows
    ;;
  --bench)
    scripts/test.py --bench
    ;;
  --build)
    check_toolchain
    run_tla
    scripts/test.py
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
    echo "Usage: ./init.sh [--test|--tla|--lint|--windows|--bench|--build|--clean]" >&2
    exit 2
    ;;
esac
