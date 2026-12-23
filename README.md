# Tidemark

**English** · [Türkçe](README.tr.md)

Tidemark is a free and open-source macOS app that checks whether the apps on your Mac are up to date. It shows what changed, updates what it can right away, and only says "up to date" after a check has actually proven it.

Tidemark is based on [Latest][1] by Max Langer. See [Credits](#credits) below.

![Tidemark showing the available updates, grouped by who installs them, and what is new in one app](docs/screenshot-en.png)

## What it checks

- **Sparkle apps** – reads the app's own Sparkle feed (stable channels only) and can install the update in place.
- **Apps with their own updater** – VS Code–based apps (`product.json`) and Electron apps built with electron-builder (`app-update.yml`, generic and GitHub providers). Tidemark shows the new version and opens the app to update itself.
- **Homebrew casks** – checks casks that Homebrew actually manages and can run the update through Homebrew.
- **Mac App Store apps** – compared with Apple's public lookup service; the App Store installs their updates, so the arrow next to an app opens its App Store page and one link opens the App Store's updates page for all of them. Tidemark also shows whether the App Store's own automatic updates are on.
- **GitHub releases** – any other app can be linked to a GitHub repository. When a release has one clear Mac download (a disk image, zip or tar archive), Tidemark installs it in place; otherwise it opens the release page.

Apps none of these can check are compared with the public Homebrew catalog, whether you use Homebrew or not. If the catalog has a newer version, the app appears under "Probably Outdated". That is only a hint: Tidemark never installs anything because of it, and it only downloads the list, so the names of your apps never leave your Mac.

## What is different from Latest

- Vendor update feeds for VS Code, Cursor and Electron apps.
- Menu bar item, scheduled background checks and notifications.
- Updates through Homebrew, not just checks.
- Installs GitHub releases in place, after checking that the download is the same app, a newer version and signed by the same developer.
- A backup before an update if there is room for it, an update history, and "Undo" to restore the previous version.
- Optional automatic installs: off, only the apps you choose, or every eligible app except the ones you leave out.
- "Up to date" is shown only after a scan that proves it. Failed or partial scans are reported as such, and a scan or Homebrew update can never hang forever.
- Version-scheme guard: a Homebrew cask that numbers versions differently from the app (for example by release year) does not produce a false update.
- Skip This Version, first-seen dates when no release date exists, and GitHub release notes matched to the shown version.
- A calm SwiftUI interface: updates grouped by who installs them, what is new right below the versions, an overview of what is easily overlooked, light and dark mode, better contrast and VoiceOver labels.
- Installing App Store updates from inside the app and the privileged install helper were removed.
- Asks before an open app has to quit, and can update it once you quit it yourself.
- Skipped versions, snoozed updates and ignored apps are listed in the settings and can be brought back.
- Updates itself, after verifying the signature of the download.
- Over 500 unit tests.

## Installation

Tidemark requires macOS 26 or later and runs on Apple silicon and Intel Macs.

Download the latest version from [Releases][5], open the disk image and drag Tidemark to your Applications folder. Tidemark is signed with a Developer ID and notarized by Apple.

You can also build Tidemark from source.

### Build from source

Xcode 26 or newer is required.

```bash
git clone https://github.com/tnalbant/tidemark.git
```

Open `Latest.xcodeproj`, select the `Latest` scheme, choose your own development team under *Signing & Capabilities*, and hit *Build and Run*. The project and module keep the name `Latest` so the history of the original project stays easy to follow; the built app is `Tidemark.app`.

## Troubleshooting

If an app fails to update, Tidemark logs the reason to the system log under the `com.tnalbant.Tidemark` subsystem. You can read it in Console.app or on the command line:

```bash
log show --last 1h --predicate 'subsystem == "com.tnalbant.Tidemark"'
```

## Translations

English and Turkish are complete. The other languages come from the Latest community translations on [Weblate][2]; text added in Tidemark appears in English there until it is translated.

## Contributing

Bug reports and pull requests are welcome in the [Issues][3] section.

## Credits

Tidemark is a modified version of [Latest][1], created and maintained by Max Langer since 2017, with code and translations from many contributors. Thank you!

Tidemark uses [Sparkle][4] to read the update feeds of other apps.

## License

Tidemark is licensed under the [GNU General Public License v3.0](LICENSE.md), the same license as Latest.

- Copyright © 2017–2026 Max Langer and the Latest contributors
- Copyright © 2026 tnalbant (changes made in Tidemark)

[1]:	https://github.com/mangerlahn/Latest
[2]:	https://hosted.weblate.org/engage/latest/
[3]:	https://github.com/tnalbant/tidemark/issues
[4]:	https://sparkle-project.org
[5]:	https://github.com/tnalbant/tidemark/releases/latest
