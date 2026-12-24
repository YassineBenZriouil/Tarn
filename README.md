<div align="center">
<img src="docs/icon.png" width="140" alt="Tarn icon">

# Tarn

**Live video wallpapers for macOS that use very little memory.**

**[Website](https://tarn.benzriouil.com)** · [Install](#install) · [Build from source](#build-from-source) · [How it works](#how-it-works) · [License](#license)

</div>

<p align="center">
<picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/01-library-light.png"><img src="docs/screenshots/01-library-dark.png" width="260" alt="The library: the current wallpaper on top, your videos below"></picture>
<picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/02-displays-light.png"><img src="docs/screenshots/02-displays-dark.png" width="260" alt="Choosing a different video for each display"></picture>
<picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/03-importing-light.png"><img src="docs/screenshots/03-importing-dark.png" width="260" alt="Adding videos, with progress and a plain error"></picture>
<picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/04-empty-light.png"><img src="docs/screenshots/04-empty-dark.png" width="260" alt="The panel before the first video"></picture>
<picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/05-settings-light.png"><img src="docs/screenshots/05-settings-dark.png" width="260" alt="Settings: pause rules, quality and lock screen"></picture>
<picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/06-lock-screen-light.png"><img src="docs/screenshots/06-lock-screen-dark.png" width="260" alt="Putting a video on the lock screen"></picture>
</p>

- Plays any video on your desktop, on a loop and without sound, on every display and Space.
- About half the memory of a player-based wallpaper while playing, and about 21 MB when windows cover it. [How it's measured](docs/PERFORMANCE.md).
- Can play on the lock screen too, and puts your own back when you turn it off.
- No accounts, no analytics, no network access.

Needs macOS 14 or later. WebM, MKV and GIF need `ffmpeg` installed.

## Install

macOS 14 or later, Apple silicon and Intel. One command downloads Tarn, puts it in `~/Applications` and opens it:

```bash
curl -fL https://github.com/YassineBenZriouil/Tarn/releases/latest/download/Tarn.zip -o /tmp/Tarn.zip \
  && mkdir -p ~/Applications && ditto -xk /tmp/Tarn.zip ~/Applications && open ~/Applications/Tarn.app
```

To check the download first, compare it with the release's checksum:

```bash
cd /tmp && curl -fLO https://github.com/YassineBenZriouil/Tarn/releases/latest/download/Tarn.zip.sha256 \
  && shasum -a 256 -c Tarn.zip.sha256
```

Or download **[Tarn.zip](https://github.com/YassineBenZriouil/Tarn/releases/latest/download/Tarn.zip)** in your browser. Tarn is signed ad hoc and isn't notarized by Apple yet. Installed with the command above, it opens right away. From a browser download, unzip it, move it to Applications, open it once, then click **Open Anyway** in **System Settings › Privacy & Security**.

Or get it from the **[website](https://tarn.benzriouil.com)**.

Tarn lives in the menu bar: click its icon and add a video.

## Build from source

You need Swift (`xcode-select --install`). There are no package dependencies.

```bash
git clone https://github.com/YassineBenZriouil/Tarn.git
cd Tarn
./scripts/build.sh            # builds, installs and opens it
INSTALL=0 ./scripts/build.sh  # only builds build/Tarn.app
./scripts/test.sh
```

`build.sh` installs into `~/Documents/App` if that folder exists, otherwise `/Applications`, quitting a running Tarn first.

To make a release:

```bash
./scripts/release.sh          # dist/Tarn.zip (Apple silicon and Intel) and dist/Tarn.zip.sha256
```

Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist` first, then attach both files to a GitHub release under exactly those names: the install command and the website link to them. It only builds; it never installs. With `TARN_IDENTITY` set to a Developer ID it signs for distribution, and with `TARN_NOTARY_PROFILE` too it notarizes and staples.

## How it works

Tarn is two processes. A small AppKit agent always runs: it decodes video straight on the hardware decoder into compressed frames, once per video however many displays show it, and frees the decoder a few seconds after windows cover the desktop. The SwiftUI panel runs only while it's open, so its memory goes away when you close it.

The lock screen option edits two of macOS's own wallpaper files. Tarn backs them up first and restores your previous choice when you turn it off. It's tested on copies of those files, and still new on live systems.

## License

MIT. Portions derive from LiveWall, © 2026 Yassine ben zriouil. See [LICENSE](LICENSE).
