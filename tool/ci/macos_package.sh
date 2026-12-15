#!/usr/bin/env bash
# Packages the macOS release app as a .dmg.
#
#   tool/ci/macos_package.sh <path/to/Papyr.app> <output.dmg>
#
# With MACOS_CERTIFICATE_P12_BASE64 + MACOS_CERTIFICATE_PASSWORD set (a
# "Developer ID Application" certificate exported as .p12), the app and the
# .dmg are signed with it, with the hardened runtime. With APPLE_ID,
# APPLE_APP_PASSWORD (an app-specific password) and APPLE_TEAM_ID as well,
# the .dmg is notarised and stapled, so it opens without a Gatekeeper warning.
# Without them the app keeps the ad-hoc signature from the build.
set -euo pipefail

app="$1"
dmg="$2"
here="$(cd "$(dirname "$0")/../.." && pwd)"
entitlements="$here/macos/Runner/Release.entitlements"
tmp="${RUNNER_TEMP:-$(mktemp -d)}"
keychain="$tmp/macos-signing.keychain-db"

cleanup() {
  if [ -f "$keychain" ]; then security delete-keychain "$keychain" || true; fi
}
trap cleanup EXIT

identity=""
if [ -n "${MACOS_CERTIFICATE_P12_BASE64:-}" ]; then
  echo "Importing the Developer ID certificate"
  kc_password="$(uuidgen)"
  echo "$MACOS_CERTIFICATE_P12_BASE64" | base64 --decode > "$tmp/macos-cert.p12"
  security create-keychain -p "$kc_password" "$keychain"
  security set-keychain-settings -lut 21600 "$keychain"
  security unlock-keychain -p "$kc_password" "$keychain"
  security import "$tmp/macos-cert.p12" -k "$keychain" -P "${MACOS_CERTIFICATE_PASSWORD:-}" -T /usr/bin/codesign
  rm -f "$tmp/macos-cert.p12"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kc_password" "$keychain" >/dev/null
  security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
  identity="$(security find-identity -v -p codesigning "$keychain" | grep -m1 'Developer ID Application' | sed -E 's/.*"(.+)"/\1/')"
  if [ -z "$identity" ]; then
    echo "::error::The certificate is not a 'Developer ID Application' certificate."
    exit 1
  fi
  echo "Signing as: $identity"

  # Inside out: frameworks and dylibs first, then the app with its entitlements.
  find "$app/Contents/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0 |
    while IFS= read -r -d '' item; do
      codesign --force --timestamp --options runtime --sign "$identity" "$item"
    done
  codesign --force --timestamp --options runtime --entitlements "$entitlements" --sign "$identity" "$app"
  codesign --verify --deep --strict --verbose=2 "$app"
else
  echo "No Developer ID certificate: keeping the ad-hoc signature (people will need to right-click › Open the first time)."
fi

echo "Making $dmg"
# dmgbuild lays out the installer window (background, icon positions) without
# Finder; it is installed into a throwaway virtualenv so no system Python
# is touched.
venv="$tmp/dmgbuild-venv"
if [ ! -x "$venv/bin/dmgbuild" ]; then
  python3 -m venv "$venv"
  "$venv/bin/python" -m pip install --quiet --disable-pip-version-check "dmgbuild==1.6.5"
fi
rm -f "$dmg"
"$venv/bin/dmgbuild" -s "$here/tool/ci/dmg_settings.py" \
  -D app="$app" -D background="$here/assets/dmg/background.tiff" \
  "Papyr" "$dmg"

if [ -n "$identity" ]; then
  codesign --force --timestamp --sign "$identity" "$dmg"
  if [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ]; then
    echo "Notarising (this usually takes a few minutes)"
    xcrun notarytool submit "$dmg" --apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$APPLE_TEAM_ID" --wait
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
  else
    echo "Signed but not notarised: set APPLE_ID, APPLE_APP_PASSWORD and APPLE_TEAM_ID to notarise."
  fi
fi

echo "Done: $dmg ($(du -h "$dmg" | cut -f1))"
