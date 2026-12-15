<div align="center">
<img src="docs/icon.png" width="140" alt="Tarn icon">

# Tarn

**Live video wallpapers for macOS that use very little memory.**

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

There is no download yet, so build it from source. You need Swift (`xcode-select --install`).

```bash
git clone https://github.com/YassineBenZriouil/Tarn.git
cd Tarn
./scripts/build.sh            # builds and installs
INSTALL=0 ./scripts/build.sh  # only builds build/Tarn.app
./scripts/test.sh
```

It installs into `/Applications` and opens. Click the Tarn icon in the menu bar and add a video.

## How it works

Tarn is two processes. A small AppKit agent always runs: it decodes video straight on the hardware decoder into compressed frames, once per video however many displays show it, and frees the decoder a few seconds after windows cover the desktop. The SwiftUI panel runs only while it's open, so its memory goes away when you close it.

The lock screen option edits two of macOS's own wallpaper files. Tarn backs them up first and restores your previous choice when you turn it off. It's tested on copies of those files, and still new on live systems.

## License

MIT. Portions derive from LiveWall, © 2026 Yassine ben zriouil. See [LICENSE](LICENSE).
