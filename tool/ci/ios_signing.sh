#!/usr/bin/env bash
# Prepares a CI machine to build a signed iPad .ipa.
#
# Needs:
#   IOS_CERTIFICATE_P12_BASE64      an "Apple Distribution" (or "Apple Development")
#                                   certificate with its private key, exported as .p12, base64
#   IOS_CERTIFICATE_PASSWORD        the .p12 password
#   IOS_PROVISIONING_PROFILE_BASE64 a provisioning profile for app.papyr.papyr, base64
#                                   (Ad Hoc: the iPads listed in it can install the app;
#                                    Development: the same, for development builds;
#                                    App Store: for TestFlight upload, not direct install)
#
# Does: imports the certificate into a temporary keychain, installs the
# profile, switches the Runner target (only) to manual signing with that
# profile, and writes $RUNNER_TEMP/ExportOptions.plist for `flutter build ipa`.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="${RUNNER_TEMP:?RUNNER_TEMP must be set}"
keychain="$tmp/signing.keychain-db"
kc_password="$(uuidgen)"

echo "$IOS_CERTIFICATE_P12_BASE64" | base64 --decode > "$tmp/ios-cert.p12"
security create-keychain -p "$kc_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$kc_password" "$keychain"
security import "$tmp/ios-cert.p12" -k "$keychain" -P "${IOS_CERTIFICATE_PASSWORD:-}" -T /usr/bin/codesign -T /usr/bin/security
rm -f "$tmp/ios-cert.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kc_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')

identity="$(security find-identity -v -p codesigning "$keychain" | grep -m1 -E '"(Apple|iPhone) (Distribution|Development)' | sed -E 's/.*"(.+)"/\1/')"
if [ -z "$identity" ]; then
  echo "::error::No Apple Distribution or Apple Development identity in IOS_CERTIFICATE_P12_BASE64."
  exit 1
fi
echo "Signing identity: $identity"

profile_dir="$HOME/Library/MobileDevice/Provisioning Profiles"
mkdir -p "$profile_dir"
profile="$profile_dir/papyr-ci.mobileprovision"
echo "$IOS_PROVISIONING_PROFILE_BASE64" | base64 --decode > "$profile"
security cms -D -i "$profile" > "$tmp/profile.plist"
# Xcode looks profiles up by UUID in this folder.
uuid="$(/usr/libexec/PlistBuddy -c 'Print :UUID' "$tmp/profile.plist")"
cp "$profile" "$profile_dir/$uuid.mobileprovision"

python3 "$here/tool/ci/ios_prepare_signing.py" \
  --profile-plist "$tmp/profile.plist" \
  --identity "$identity" \
  --pbxproj "$here/ios/Runner.xcodeproj/project.pbxproj" \
  --export-options "$tmp/ExportOptions.plist"
