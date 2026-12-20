# Building and releasing

`.github/workflows/build.yml` builds Papyr on GitHub's machines:

| Job | Runs on | Produces |
|---|---|---|
| Analyze and test | macOS | `dart analyze` and `flutter test` must pass before anything is built |
| macOS app | macOS | `Papyr-<version>-macOS.dmg` |
| Windows app | Windows | `Papyr-<version>-Windows-setup.exe` (installer) and `Papyr-<version>-Windows-portable.zip` |
| iPad app | macOS | `Papyr-<version>-iPad.ipa` (signed) or `Papyr-<version>-iPad-unsigned.ipa` |

## Running it

- **Any time:** GitHub › Actions › *Build apps* › *Run workflow*. The files appear under the run's *Artifacts* (kept 90 days).
- **A release:** push a tag that starts with `v` (see the checklist below). This makes a GitHub Release with all the files attached.

How the tag becomes a version:

| Tag | Shown in Settings and file names | Version in the Mac/iPad/Windows app info | GitHub Release |
|---|---|---|---|
| `v0.1.0-beta.1` | 0.1.0-beta.1 | 0.1.0 (Apple allows numbers only) | Pre-release |
| `v0.1.0` | 0.1.0 | 0.1.0 | Release |

The build number is the workflow's run number, so every build counts up. A full run takes about 25–40 minutes. The iOS job is the slowest.

## Releases so far

| Tag | What it is |
|---|---|
| `v1.1.1` | Move and delete text boxes while editing. Recents lists the last document opened first. |
| `v1.1.0` | Dockable toolbar, document previews, update checks and multi-file imports. |
| `v1.0.0` | First stable release. |
| `v0.1.0-beta.1` | First beta: macOS, iPad (sideload) and the first Windows build. |

## Checklist: the next proper release

Do these in order for a real (non-beta) release, for example `1.0.0` after the betas.

1. **Check the betas.** Install the latest beta's downloads on a Mac, an iPad and a Windows PC. Make sure each opens, makes a notebook, draws and exports a PDF. Fix anything found, then tag a new beta (`v1.0.0-beta.2`, …) and check again.
2. **Set the version** in `pubspec.yaml` (`version: 1.0.0+1`) and in `lib/app/config/app_config.dart` (the `defaultValue`). Both are only used for local builds; release builds take the version from the tag, but keep them in step.
3. **Update the docs.**
   - In `docs/ROADMAP.md`, move finished items to *Done* and note new known limitations.
   - In this file, add the release to *Releases so far*.
4. **Signing (strongly recommended for a proper release).** Add the secrets listed below, so that:
   - the Mac app opens without a warning (Developer ID and notarisation);
   - the iPad app installs directly (Ad Hoc profile).

   Without them the release still builds, but people see warnings, and iPad users have to sideload.
5. **Check locally.** Run each command; all must pass.

   ```bash
   dart analyze
   ```

   ```bash
   flutter test
   ```

   ```bash
   flutter build macos --release
   ```

6. **Commit and push** `main`:

   ```bash
   git add -A
   ```

   ```bash
   git commit -m "Release 1.0.0"
   ```

   ```bash
   git push origin main
   ```

7. **Tag and push the tag.** Use no dash, so it is a full release. An annotated tag keeps the date and a message.

   ```bash
   git tag -a v1.0.0 -m "Papyr 1.0.0"
   ```

   ```bash
   git push origin v1.0.0
   ```

8. **Watch the run** on the Actions tab. When it is green, open Releases. Edit the generated notes to say what is new, and check that five files are attached:
   - `.dmg`
   - `-setup.exe`
   - `-portable.zip`
   - `.ipa`
   - the source archives GitHub adds itself

9. **If a job fails,** fix it on `main`, then move the tag to the fixed commit and push it again. Never re-use a tag after people have downloaded it; bump to `v1.0.1` instead.

   ```bash
   git tag -d v1.0.0
   ```

   ```bash
   git push origin :refs/tags/v1.0.0
   ```

   ```bash
   git tag -a v1.0.0 -m "Papyr 1.0.0"
   ```

   ```bash
   git push origin v1.0.0
   ```

   Also delete the failed draft or release on the Releases page, if one was made.

**Version numbers.** After 1.0.0:
- fixes only: `1.0.1`
- new features: `1.1.0`
- betas of the next one: `v1.1.0-beta.1`

## Signing (optional)

Everything builds without secrets. Signing makes the downloads open without warnings and lets the iPad app install directly. Add secrets under GitHub › Settings › Secrets and variables › Actions.

### Mac: Developer ID and notarisation

| Secret | What it is |
|---|---|
| `MACOS_CERTIFICATE_P12_BASE64` | A *Developer ID Application* certificate with its private key, exported from Keychain Access as .p12, then `base64 -i cert.p12 \| pbcopy` |
| `MACOS_CERTIFICATE_PASSWORD` | The password you gave the .p12 |
| `APPLE_ID` | The Apple ID email of the developer account |
| `APPLE_APP_PASSWORD` | An app-specific password from account.apple.com |
| `APPLE_TEAM_ID` | Your 10-character team ID |

- **With all five:** the .dmg is signed, notarised and stapled, so it opens with no warning.
- **With only the certificate:** it is signed but not notarised.
- **With none:** the app keeps an ad-hoc signature. The first time, people have to Control-click Papyr › Open, or allow it in System Settings › Privacy & Security.

### iPad: an installable .ipa

| Secret | What it is |
|---|---|
| `IOS_CERTIFICATE_P12_BASE64` | An *Apple Distribution* certificate (or *Apple Development*) with its private key, as .p12, base64 |
| `IOS_CERTIFICATE_PASSWORD` | Its password |
| `IOS_PROVISIONING_PROFILE_BASE64` | A provisioning profile for the App ID `app.papyr.papyr`, base64 |

Use an **Ad Hoc** profile to install on your own iPads. In the Apple Developer site:

1. Register each iPad under Devices, using its UDID (Finder shows it when you click the serial number).
2. Create an App ID for `app.papyr.papyr`.
3. Create an Ad Hoc profile that includes those iPads.

The workflow reads the profile and picks the matching export method: Ad Hoc, Development, Enterprise or App Store. It signs only the Papyr target.

These need a paid Apple Developer account.

## Installing

**Mac.** Open the .dmg: a window shows Papyr, an arrow and the Applications folder; drag Papyr onto Applications. Needs macOS 12 or later.

**Windows.**
- **Installer:** run `…-Windows-setup.exe`. It installs for the current user and needs no administrator rights. To install for everyone on the PC, run it with `/ALLUSERS` from an administrator prompt. It adds Papyr to the Start menu and can add a desktop icon.
- **Portable:** unzip `…-portable.zip` anywhere and run `papyr.exe`.
- **Warning on first run:** the files aren't code-signed, so Windows SmartScreen may say "Windows protected your PC". Choose *More info › Run anyway*.
- **First Windows build:** Windows support is untested; the first CI run is its first build (see ROADMAP).

**iPad (signed .ipa).** Install it on an iPad listed in the profile, using any of these:
- **Finder:** connect the iPad to a Mac, open it in Finder and drag the .ipa onto it.
- **Apple Configurator:** Add › Apps.
- **Xcode:** Window › Devices and Simulators › *+* under Installed Apps.

On iPadOS 16 or later, turn on Settings › Privacy & Security › Developer Mode the first time.

**iPad (unsigned .ipa).** Sign and install it with your own Apple ID using a sideloading tool such as Sideloadly or AltStore. With a free Apple ID, the app has to be refreshed every 7 days.

The app is iPad-only (iPadOS 15 or later). It won't install on an iPhone.

## Maintenance

- **Flutter version:** the workflow pins it in `env.FLUTTER_VERSION`. Raise it together with your local Flutter.
- **Xcode version:** the jobs use the runner's newest stable Xcode.
- **Windows installer:** `windows/installer/papyr.iss` (Inno Setup): a Welcome page with the Papyr panel, the folder, the desktop-icon choice, then a Finished page that can open Papyr. The panel and header images (`wizard-*.bmp`, one per display scale) come from `tool/generate_installer_images.py`; run it from the repository root after changing the icon. Its `AppId` must never change, or upgrades install beside the old version instead of replacing it.
- **Signing scripts:** in `tool/ci/`.
- **Mac installer window:** `tool/ci/dmg_settings.py` (dmgbuild: window size, icon positions) and the background from `tool/generate_dmg_background.py`. Keep the icon positions in both files the same. Try it locally with `tool/ci/macos_package.sh build/macos/Build/Products/Release/Papyr.app test.dmg` after a release build.
