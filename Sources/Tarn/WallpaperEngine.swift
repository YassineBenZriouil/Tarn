import AppKit
import TarnCore

/// Owns the wallpaper windows (one per display) and the loops behind them (one per video).
@MainActor
final class WallpaperEngine {
    /// A wallpaper was covered or uncovered, or a video turned out to be unplayable.
    var onChange: (() -> Void)?

    private var windows: [String: WallpaperWindow] = [:]
    private var observers: [String: NSObjectProtocol] = [:]
    private var loops: [UUID: Loop] = [:]

    /// At least one wallpaper can be seen.
    var isVisible: Bool { windows.values.contains { !$0.loops.isEmpty && $0.isUncovered } }
    /// None of the chosen videos can be played.
    var hasFailed: Bool { !loops.isEmpty && loops.values.allSatisfy(\.hasFailed) }

    /// Puts a window on every display that has a video.
    func configure(_ displays: [Display], videoFor: (Display) -> VideoItem?) {
        for (uuid, window) in windows where !displays.contains(where: { $0.uuid == uuid }) {
            window.show(nil)
            close(uuid)
        }
        // Worth another try: the file may be back.
        for (id, loop) in loops where loop.hasFailed { loops[id] = nil; loop.stop() }

        for display in displays {
            guard let video = videoFor(display) else {
                windows[display.uuid]?.show(nil)
                close(display.uuid)
                continue
            }
            let window = windows[display.uuid] ?? open(display)
            window.fit(to: display)
            window.show(loops[video.id] ?? open(video))
        }
        sweep()
    }

    /// Each video moves only while it's allowed to and seen on at least one display.
    func update(mayPlay: Bool, isScreenOff: Bool) {
        for loop in loops.values {
            let seen = !isScreenOff && windows.values.contains { $0.isUncovered && $0.loops.contains { $0 === loop } }
            loop.demand(seen && mayPlay ? .playing : .still(visible: seen))
        }
    }

    func renew() { loops.values.forEach { $0.renew() } }

    func tearDown() {
        windows.values.forEach { $0.orderOut(nil) }
        loops.values.forEach { $0.stop() }
    }

    func breakDecoders() { loops.values.forEach { $0.breakDecoder() } }

    func report(_ print: @escaping (String) -> Void) {
        print("windows \(windows.values.map(\.windowNumber)) uncovered \(isVisible)")
        loops.values.forEach { $0.report(print) }
    }

    private func open(_ video: VideoItem) -> Loop {
        let loop = Loop(video)
        loop.onFailure = { [weak self] in self?.onChange?() }
        loops[video.id] = loop
        return loop
    }

    private func open(_ display: Display) -> WallpaperWindow {
        let window = WallpaperWindow(display)
        window.onSettled = { [weak self] in self?.sweep(); self?.onChange?() }
        windows[display.uuid] = window
        observers[display.uuid] = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.onChange?() } }
        return window
    }

    private func close(_ uuid: String) {
        if let observer = observers.removeValue(forKey: uuid) { NotificationCenter.default.removeObserver(observer) }
        windows.removeValue(forKey: uuid)?.close()
    }

    /// Frees the videos no window uses any more, not even under a cross-fade.
    private func sweep() {
        let used = Set(windows.values.flatMap(\.loops).map(ObjectIdentifier.init))
        for (id, loop) in loops where !used.contains(ObjectIdentifier(loop)) {
            loop.stop()
            loops[id] = nil
        }
    }
}
