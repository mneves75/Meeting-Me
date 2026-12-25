#!/bin/bash
# Notarizes "dist/Meeting Me.app" and writes the release ZIP and its SHA-256 to dist/.
# Create the credentials once: xcrun notarytool store-credentials meeting-me
set -euo pipefail
cd "$(dirname "$0")/../dist"
profile=${NOTARY_PROFILE:-meeting-me}
app="Meeting Me.app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
zip="MeetingMe-v$version-arm64.zip"
if [[ -e "$zip" ]]; then
  echo "dist/$zip already exists. Move it before notarizing again." >&2
  exit 1
fi
upload=$(mktemp -d)
trap 'rm -rf "$upload"' EXIT
ditto -c -k --keepParent "$app" "$upload/app.zip"
# If Apple rejects the app, stapling stops the script. Read the reason with: xcrun notarytool log <id>
xcrun notarytool submit "$upload/app.zip" --keychain-profile "$profile" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
# spctl also accepts an app that is only signed, so look for the notarized source.
verdict=$(spctl --assess --type execute --verbose=2 "$app" 2>&1) || true
if [[ "$verdict" != *"source=Notarized Developer ID"* ]]; then
  echo "Gatekeeper does not see this app as notarized." >&2
  exit 1
fi
# Zip after stapling. Without --sequesterRsrc, plain unzip leaves extra files that break the signature.
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
shasum -a 256 "$zip" | tee "$zip.sha256"
