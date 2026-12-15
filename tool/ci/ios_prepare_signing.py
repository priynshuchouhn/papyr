#!/usr/bin/env python3
"""Points the iOS Runner target at one provisioning profile, for CI builds.

Changes only the build configurations of the app target (bundle id
app.papyr.papyr), so CocoaPods targets keep signing themselves as usual,
and writes the ExportOptions.plist `flutter build ipa` needs. The export
method follows the profile: devices + get-task-allow = development,
devices = ad hoc ("release-testing"), all devices = enterprise, otherwise
App Store.
"""

import argparse
import plistlib
import re

BUNDLE_ID = "app.papyr.papyr"
REPLACED = ("CODE_SIGN_STYLE", "DEVELOPMENT_TEAM", "PROVISIONING_PROFILE_SPECIFIER", "CODE_SIGN_IDENTITY")


def export_method(profile):
    entitlements = profile.get("Entitlements", {})
    if profile.get("ProvisionsAllDevices"):
        return "enterprise"
    if profile.get("ProvisionedDevices"):
        return "debugging" if entitlements.get("get-task-allow") else "release-testing"
    return "app-store-connect"


def patch_pbxproj(text, team, profile_uuid, identity):
    block = re.compile(r"(\{\s*isa = XCBuildConfiguration;.*?buildSettings = \{)(.*?)(\n\t\t\t\};)", re.S)
    count = 0

    def fix(m):
        nonlocal count
        settings = m.group(2)
        if not re.search(r"PRODUCT_BUNDLE_IDENTIFIER = %s;" % re.escape(BUNDLE_ID), settings):
            return m.group(0)
        lines = [
            line
            for line in settings.split("\n")
            if not any(re.match(r'\s*"?%s(\[[^]]*\])?"? =' % key, line) for key in REPLACED)
        ]
        indent = "\t\t\t\t"
        added = [
            f"{indent}CODE_SIGN_STYLE = Manual;",
            f"{indent}DEVELOPMENT_TEAM = {team};",
            f'{indent}PROVISIONING_PROFILE_SPECIFIER = "{profile_uuid}";',
            f'{indent}"CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "{identity}";',
        ]
        count += 1
        return m.group(1) + "\n" + "\n".join(added) + "\n".join(lines) + m.group(3)

    out = block.sub(fix, text)
    if count == 0:
        raise SystemExit(f"No build configuration with PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID} found")
    return out, count


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile-plist", required=True)
    ap.add_argument("--identity", required=True)
    ap.add_argument("--pbxproj", required=True)
    ap.add_argument("--export-options", required=True)
    args = ap.parse_args()

    with open(args.profile_plist, "rb") as f:
        profile = plistlib.load(f)
    team = profile["TeamIdentifier"][0]
    app_id = profile.get("Entitlements", {}).get("application-identifier", "")
    if app_id not in (f"{team}.{BUNDLE_ID}", f"{team}.*"):
        raise SystemExit(f"The provisioning profile is for {app_id!r}, not {team}.{BUNDLE_ID}")
    method = export_method(profile)
    print(f"Profile {profile.get('Name')!r} ({profile['UUID']}), team {team}, export method {method}")
    if profile.get("ProvisionedDevices"):
        print(f"Installs on {len(profile['ProvisionedDevices'])} registered device(s)")

    with open(args.pbxproj) as f:
        text = f.read()
    text, count = patch_pbxproj(text, team, profile["UUID"], args.identity)
    with open(args.pbxproj, "w") as f:
        f.write(text)
    print(f"Runner target: manual signing in {count} configuration(s)")

    options = {
        "method": method,
        "teamID": team,
        "signingStyle": "manual",
        "signingCertificate": args.identity,
        "provisioningProfiles": {BUNDLE_ID: profile["UUID"]},
        "compileBitcode": False,
        "stripSwiftSymbols": True,
        "thinning": "<none>",
    }
    with open(args.export_options, "wb") as f:
        plistlib.dump(options, f)


if __name__ == "__main__":
    main()
