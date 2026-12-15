<div align="center">
<img src="docs/icon.png" width="140" alt="Tarn icon">

# Tarn

**Live video wallpapers for macOS that use very little memory.**

</div>

- Plays any video on your desktop, on a loop and without sound, on every display and Space.
- About half the memory of a player-based wallpaper while playing, and about 21 MB when windows cover it. [How it's measured](docs/PERFORMANCE.md).
- Can play on the lock screen too, and puts your own back when you turn it off.
- No accounts, no analytics, no network access.

Needs macOS 14 or later. WebM, MKV and GIF need `ffmpeg` installed.

## Build

```bash
./scripts/build.sh            # builds and installs
INSTALL=0 ./scripts/build.sh  # only builds build/Tarn.app
./scripts/test.sh
```

## License

MIT. Portions derive from LiveWall, © 2026 Yassine ben zriouil. See [LICENSE](LICENSE).
