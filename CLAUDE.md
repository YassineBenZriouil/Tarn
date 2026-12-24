# Tarn

Live video wallpapers for macOS, built to use as little memory and power as possible. Swift, no dependencies, macOS 14+. Some code derives from LiveWall (MIT, see LICENSE).

## Shape

Two processes, one bundle:

| Target | Runs | Job |
|---|---|---|
| `Tarn` (agent) | always | Menu bar item, desktop windows, playback, pause rules, login item. **AppKit only, never SwiftUI.** |
| `TarnPanel` | only while the panel is open | SwiftUI panel: library, import, settings. Exits when closed (after any running import ends). |
| `TarnCore` | both | Models, paths, `Store` (JSON files), `Signal` (Darwin notifications). |
| `TarnLockScreen` | both | The only code that touches macOS's wallpaper files. |

`Tarn.app/Contents/MacOS/Tarn` is the agent; `Tarn.app/Contents/Helpers/TarnPanel.app/Contents/MacOS/TarnPanel` is the panel (bundle ids `com.ybz.tarn`, `com.ybz.tarn.panel`).

### Contract between them
- The panel writes `library.json` and `state.json` (through `Store`), each write posts `Signal.changed`; the agent re-reads and reacts. The agent writes `status.json` (`Signal.status`). The agent changes `state.json` only for menu bar actions (pause).
- The agent starts the panel by running its executable directly with `--anchor x,y,w,h` (the status item's frame in AppKit screen coordinates) and, for opened or dropped videos, `--import <path>` (repeatable). Clicking the status item while the panel runs sends it SIGTERM. If an import is still running the panel hides and finishes it first; SIGUSR1 tells a hidden or open panel to show again.
- If imports arrive while a panel is running, the agent starts a second one with `--import ... --background`, which imports without showing a window.
- `TARN_HOME=<dir>` moves all of Tarn's files, for tests and snapshots.

## Performance rules (measured; see docs/PERFORMANCE.md)
- Memory lives in macOS's `VTDecoderXPCService`, not in our process. Always measure both (`bench/measure.py`).
- Decode with `VTDecompressionSession` into `Lossless_420YpCbCr8` (10-bit: `Lossless_420YpCbCr10Packed`) buffers: it halves the decoder's memory against AVPlayer. Fall back to plain 420v/x420 only if session creation or decoding fails.
- One decode per video however many displays show it. Never two sessions for the same video.
- Hidden means free: after a few seconds hidden, tear down session, reader and queued frames. Never only pause.
- No repeating timers or display links while not playing. React to notifications.

## Rules
- No `@State`, `@Entry` or other macros that need Xcode: it must build with Command Line Tools. Use `ObservableObject`.
- UI follows the YBZ Design System (`~/Documents/Pro/YBZ-Design-System/DESIGN.md`): black, white, grey; `#ff3b30` only for errors.
- Never link to a repository from the UI. The credit links to https://yassine.benzriouil.com.
- Never run anything that writes to macOS's wallpaper files outside tests on copies, unless the person asked.
- Windows opened for checks never take focus or cover the person's work: use `TarnPanel --snapshot <dir>` (offscreen).
- Commits go on `main`, one per task, with no AI attribution.

## Commands
```bash
swift build -c release
./scripts/test.sh
./scripts/build.sh            # build/Tarn.app, then installs to ~/Documents/App (INSTALL=0: build only)
./scripts/release.sh          # dist/Tarn.zip (fixed name, universal, ad hoc) + .sha256; never installs
python3 bench/measure.py <label> <settle s> <sample s> -- <command>
```
