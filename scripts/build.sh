#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${CONFIGURATION:-release}
if [[ ! -f Vendor/AEC3/MeetingMeAEC3.xcframework/Info.plist ]] && command -v cargo >/dev/null 2>&1; then
  scripts/build-aec3.sh
fi
# SwiftPM may reuse a cached Package.swift that predates Vendor/AEC3 and leave the echo canceller out.
swift build -c "$mode" -j 6 --manifest-cache none --product MeetingMe
bin=$(swift build -c "$mode" --show-bin-path)
target="$PWD/dist/Meeting Me.app"
mkdir -p "$PWD/dist"
stage=$(mktemp -d "$PWD/dist/.stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Meeting Me.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Resources/{mlx_worker.py,mlx-requirements.txt,download_qwen.py,qwen-models.json,Launch.icns} scripts/install-mlx.sh "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
cp "$bin/MeetingMe" "$app/Contents/MacOS/"
if [[ "$mode" == release ]]; then
  # The debug map lists object files by full path, which would publish the name of this folder.
  strip -S "$app/Contents/MacOS/MeetingMe"
fi
swift scripts/icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
if [[ -d Vendor/FluidAudio ]]; then
  cp -R Vendor/FluidAudio/{LICENSE,ThirdPartyLicenses} "$app/Contents/Resources/"
fi
sign_identity="${SIGN_IDENTITY:-}"
if [[ -z "$sign_identity" ]]; then
  identities=$(security find-identity -v -p codesigning 2>/dev/null || true)
  for pattern in "Developer ID Application:" "Meeting Me Dev" "Apple Development:"; do
    match=$(printf '%s\n' "$identities" | grep -m1 "$pattern" | sed -E 's/.*"([^"]+)".*/\1/' || true)
    if [[ -n "$match" ]]; then
      sign_identity="$match"
      break
    fi
  done
  sign_identity="${sign_identity:--}"
fi
echo "Signing with: $sign_identity"
# Notarization needs a secure timestamp, which only a Developer ID certificate can use.
timestamp=--timestamp=none
[[ "$sign_identity" == "Developer ID Application:"* ]] && timestamp=--timestamp
codesign --force --sign "$sign_identity" "$timestamp" --options runtime \
  --entitlements Resources/MeetingMe.entitlements "$app"
codesign --verify --strict "$app"
# Under the hardened runtime, macOS refuses the microphone without asking if this entitlement is missing.
codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -extract 'com\.apple\.security\.device\.audio-input' raw - | grep -qx true || {
  echo "The signature has no microphone entitlement." >&2
  exit 1
}
if [[ -d "$target" ]]; then
  # Atomic exchange avoids modifying a signed executable in place.
  python3 - "$app" "$target" <<'PY'
import ctypes, os, sys
lib = ctypes.CDLL(None, use_errno=True)
if lib.renamex_np(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 2):
    err = ctypes.get_errno()
    raise OSError(err, os.strerror(err))
PY
else
  mv "$app" "$target"
fi
echo "$target"
