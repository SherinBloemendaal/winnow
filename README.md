<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.svg">
  <img alt="Winnow: remove apps and what they leave behind" src="assets/banner-light.svg" width="100%">
</picture>

<br>

<a href="https://github.com/SherinBloemendaal/winnow/actions/workflows/ci.yml"><img src="https://github.com/SherinBloemendaal/winnow/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
<a href="https://github.com/SherinBloemendaal/winnow/releases/latest"><img src="https://img.shields.io/github/v/release/SherinBloemendaal/winnow?style=flat-square&color=0A5FD9" alt="Latest release"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-yellow.svg?style=flat-square" alt="License: MIT"></a>
<img src="https://img.shields.io/badge/swift-6.2%2B-F05138.svg?style=flat-square" alt="Swift 6.2+">
<img src="https://img.shields.io/badge/platform-macOS%2026%2B-555555.svg?style=flat-square" alt="macOS 26+">

**Winnow** is a small, native macOS app that removes an app together with the files it spread over your Library.<br>
Website: [sherin.dev/winnow](https://sherin.dev/winnow/) · Repo: [github.com/SherinBloemendaal/winnow](https://github.com/SherinBloemendaal/winnow)

[Install](#-install) · [Highlights](#-highlights) · [How it works](#-how-it-works) · [What Winnow refuses](#-what-winnow-refuses-and-why) · [Shortcuts](#%EF%B8%8F-shortcuts) · [Building](#-building) · [Releasing](#-releasing)

</div>

<br>

## ✨ Highlights

- **The app and its files, in one go.** Winnow removes an installed app together with the files it spread over `~/Library`.
- **Every part, before anything moves.** Pick an app and Winnow shows each part with its size. Untick what you want to keep.
- **Everything goes to the Trash.** Nothing is deleted for good. Put a removal back with Undo, or later from History while the Trash still holds it.
- **Matched on the bundle identifier only.** A file belongs to an app when its name is built from that app's bundle identifier, never because of a loose name.
- **Three lists.** All apps, large apps, and apps you have not used for a long time. Sort by size, name or last use, search, or drop an app on the window.
- **Leftovers.** What is left of apps you removed with Winnow itself, such as a part you chose to keep. Nothing is ticked for you.
- **Careful by design.** Parts of macOS, running apps and apps you protected are refused. See [what Winnow refuses](#-what-winnow-refuses-and-why).
- **Native.** SwiftUI with Liquid Glass, for Apple Silicon and Intel, in English and Dutch following the language of macOS.

## 📦 Install

```bash
curl -fsSL https://sherin.dev/winnow/install.sh | bash
```

Pin a release with `bash -s`:

```bash
curl -fsSL https://sherin.dev/winnow/install.sh | bash -s v0.1.0
```

The script downloads `Winnow.zip` from the GitHub release, checks it against `SHA256SUMS`, and installs `Winnow.app` into `/Applications` (or `~/Applications` when `/Applications` is not writable; override with `WINNOW_INSTALL`). It needs macOS 26 or later and stops on an older system. Run it again to upgrade in place. To uninstall, move `Winnow.app` to the Trash.

### Download

[Download Winnow for Mac](https://sherin.dev/winnow/download/mac) (`Winnow-<version>.dmg`), open it, and drag Winnow onto the Applications folder. It runs on Apple Silicon and Intel Macs with macOS 26 or later.

<details>
<summary><b>Other downloads</b></summary>

<br>

Every [release](https://github.com/SherinBloemendaal/winnow/releases/latest) also has `Winnow.zip` (the app on its own) and `SHA256SUMS`, which covers both downloads and the update feed.

Winnow is signed with the Developer ID of Vitrion B.V. and notarized by Apple, so macOS opens it without a warning.

</details>

### Updates

Winnow looks for a new release once a day and offers to install it, with **Winnow → Check for Updates…** to look right away. Updates come through [Sparkle](https://sparkle-project.org): each one is signed, and Winnow installs only updates signed with the release key.

## 🧭 How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/how-it-works-dark.svg">
  <img alt="How a removal goes: pick an app, see its parts with their sizes, move them to the Trash, and put them back if needed" src="assets/how-it-works-light.svg" width="100%">
</picture>

1. **Pick an app** from one of the lists, with **File → Choose App…**, or by dropping it on the window.
2. **See its parts.** Winnow lists the app and every file in `~/Library` whose name is built from the app's bundle identifier, each with its size. Untick the parts you want to keep.
3. **Move to Trash.** The app and the ticked parts go to the Trash. Nothing is deleted.
4. **Put back if needed.** Undo puts the last removal back where it was. Later on, History does the same for as long as the Trash still holds the files.

A part you kept shows up under **Leftovers**, where you can remove it after all. Leftovers only lists what is left of apps removed with Winnow itself. It does not hunt for leftovers of apps that were removed some other way.

Settings has five tabs: **General**, **Parts**, **Updates**, **Access** (App Management, and whether Winnow has Full Disk Access) and **History**.

## 🔒 What Winnow refuses, and why

An uninstaller that guesses can break other apps, so Winnow says no whenever it is not sure.

| What                                                    | What Winnow does               | Why                                                                           |
| ------------------------------------------------------- | ------------------------------ | ----------------------------------------------------------------------------- |
| Parts of macOS, such as Safari, Finder and Mail         | Refuses to remove them         | macOS needs them.                                                             |
| Other Apple apps                                        | Removes the app, not its files | Their files in the Library are woven into macOS.                              |
| An app that is running                                  | Refuses until you quit it      | A running app still uses its files, and would write them again.               |
| An app of which only background services run            | Stops them, then removes it    | They restart by themselves. If one keeps running, nothing moves.              |
| Parts of an app in the Library of this Mac              | Lists them, never removes them | Removing them needs an administrator.                                         |
| An app you protected                                    | Refuses to remove it           | You said it must stay.                                                        |
| An app with another copy elsewhere on this Mac          | Removes the app, not its files | The other copy still uses the same files.                                     |
| An app for which macOS cannot say whether a copy exists | Refuses to remove it           | Without that answer the files may still be in use.                            |
| A file whose name only looks like the app's name        | Never offers it                | Only the bundle identifier ties a file to an app. A loose name is not enough. |
| Leftovers of an app that was not removed with Winnow    | Does not list them             | Winnow knows nothing about that app, so it cannot tell whose files they are.  |

## ⌨️ Shortcuts

| Action                          | Shortcut |
| ------------------------------- | -------- |
| Choose an app                   | ⌘O       |
| Show the app in Finder          | ⇧⌘R      |
| Move to Trash                   | ⌘⌫       |
| Undo Move to Trash (put back)   | ⌘Z       |
| Redo Move to Trash              | ⇧⌘Z      |
| Select all parts or leftovers   | ⌘A       |
| Deselect all parts or leftovers | ⌥⌘A      |
| Search the apps                 | ⌘F       |
| Show All apps                   | ⌘1       |
| Show Large apps                 | ⌘2       |
| Show Not used for a long time   | ⌘3       |
| Show Leftovers                  | ⌘4       |
| Show History                    | ⌘5       |
| Refresh the list                | ⌘R       |
| Open this page (Winnow help)    | ⌘?       |

Everything is also in the menu bar: **File** chooses an app, shows it in Finder and moves it to the Trash, **Edit** holds Undo, Redo, the selection and Find, **View** switches between the lists, sorts them and refreshes, and **Help** opens this page, the release notes and the issue form.

Move to Trash, Undo, Redo and the selection work while the main window has the keyboard. While the cursor is in the search field, Undo, Redo and Select All act on the text, as everywhere on the Mac.

## 🔨 Building

Requires macOS 26 or later and Xcode 26 (Swift 6.2 or later). The one dependency is [Sparkle](https://github.com/sparkle-project/Sparkle), for in-app updates; SwiftPM fetches it and `build-app.sh` puts it in the app.

```bash
./build-app.sh               # build/Winnow.app for this Mac
UNIVERSAL=1 ./build-app.sh   # Apple Silicon and Intel in one app
scripts/make-dmg.sh          # build/Winnow-<version>.dmg from build/Winnow.app
swift test                   # run the tests
```

A local build is signed ad hoc, so it runs without an Apple developer certificate; releases are signed with the Developer ID (see below). A build without `SUPublicEDKey` in `Resources/Info.plist` works but cannot update itself; `RELEASE=1 ./build-app.sh` refuses to build without it.

<details>
<summary><b>Project layout</b></summary>

<br>

| Path                      | What it holds                                                                        |
| ------------------------- | ------------------------------------------------------------------------------------ |
| `Sources/WinnowKit`       | Finding apps and their files, moving them to the Trash and back, leftovers, history. |
| `Sources/Winnow`          | The SwiftUI app.                                                                     |
| `Tests/WinnowKitTests`    | Tests for WinnowKit.                                                                 |
| `Tests/WinnowTests`       | Tests for the app.                                                                   |
| `Resources/`              | `Info.plist` and its translations, entitlements, the app icon, the DMG background.   |
| `install.sh`              | The install script.                                                                  |
| `art/`                    | The app icon and the DMG background, as SVG.                                         |
| `assets/`                 | The pictures in this README.                                                         |
| `build-app.sh`            | Builds and signs `build/Winnow.app`.                                                 |
| `scripts/make-art.sh`     | Turns `art/` into `Resources/AppIcon.icns` and the DMG background.                   |
| `scripts/make-dmg.sh`     | Builds `Winnow-<version>.dmg` with [dmgbuild](https://github.com/dmgbuild/dmgbuild). |
| `scripts/make-appcast.sh` | Signs the DMG and writes the signed Sparkle feed `appcast.xml`.                      |
| `release-notes/`          | The notes of every release; the rules are in `.agents/release-notes.md`.             |

</details>

## 🚀 Releasing

Releases are built by GitHub Actions. For version `X.Y.Z`:

1. Write `release-notes/vX.Y.Z.md`, following [.agents/release-notes.md](.agents/release-notes.md).
2. Set `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist` to `X.Y.Z`.
3. Commit both as `chore(release): release X.Y.Z`.
4. Tag that commit `vX.Y.Z` and push the commit and the tag.

```bash
git commit -m "chore(release): release X.Y.Z"
git tag vX.Y.Z
git push origin main vX.Y.Z
```

The [Release workflow](.github/workflows/release.yml) then tests, builds a universal `Winnow.app`, and publishes `Winnow-X.Y.Z.dmg` and `Winnow.zip` with `SHA256SUMS`, plus `appcast.xml`: the update feed the app reads, signed by `scripts/make-appcast.sh`. The feed points at the DMG; `Winnow.zip` is what the install script downloads. The notes file becomes the text of the GitHub release and of the app's update window. A tag with a suffix, like `v1.2.0-beta.1`, is published as a prerelease, which the installed apps do not pick up.

### Update signing key

Winnow installs only updates signed with one EdDSA key, which is never replaced: without it no further update can be published.

| Where                                                                 | What                                                 |
| --------------------------------------------------------------------- | ---------------------------------------------------- |
| `SUPublicEDKey` in `Resources/Info.plist`                             | The public key. A release build fails without it.    |
| Repository secret `SPARKLE_PRIVATE_KEY`                               | A copy of the private key, for the Release workflow. |
| 1Password, vault Employee, item `Sparkle update signing key (Winnow)` | The private key itself, in the password field.       |

`scripts/make-appcast.sh` reads the key from 1Password when it runs on your Mac (set `SPARKLE_KEY_ITEM` to use another reference).

### Developer ID and notarization

With these six repository secrets the Release workflow signs the app and the DMG with the Developer ID of Vitrion B.V., with the hardened runtime, and has Apple notarize the DMG with the team's App Store Connect API key; Apple's ticket is stapled to the DMG and to the app in `Winnow.zip`. Without any of them the release is ad-hoc signed and not notarized. With only some of them it fails.

| Secret                       | What                                                                               |
| ---------------------------- | ---------------------------------------------------------------------------------- |
| `APPLE_CERTIFICATE`          | The Developer ID Application certificate with its key, as a `.p12` file in base64. |
| `APPLE_CERTIFICATE_PASSWORD` | The password of that `.p12` file.                                                  |
| `APPLE_TEAM_ID`              | The team of the certificate. The workflow refuses a certificate of another team.   |
| `APPLE_API_KEY`              | The key ID of the App Store Connect API key that notarizes.                        |
| `APPLE_API_ISSUER`           | The issuer ID of that key.                                                         |
| `APPLE_API_KEY_P8`           | The contents of that key's `.p8` file.                                             |

The certificate (`Developer ID Application: Vitrion B.V.`) and the API key are shared by all apps of the team. A local build signs with the certificate when you pass its name: `SIGN_IDENTITY="Developer ID Application: …" ./build-app.sh`.

## 📄 License

MIT. See [LICENSE](LICENSE).
