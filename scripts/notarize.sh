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
# notarytool can exit with 0 for a rejected app. Stapling fails unless Apple accepted this exact build.
xcrun notarytool submit "$upload/app.zip" --keychain-profile "$profile" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
# The ticket is stapled to the app, so the ZIP is made after it.
ditto -c -k --keepParent "$app" "$zip"
shasum -a 256 "$zip" | tee "$zip.sha256"
