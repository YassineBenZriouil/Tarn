import AppKit
import os

/// Starts, shows and closes the panel, which is a separate process so that SwiftUI's memory goes
/// away with it.
@MainActor
final class PanelLauncher {
    private var panel: Process?
    private var launchedAt = Date.distantPast
    private var closedAt = Date.distantPast
    private let log = Logger(subsystem: "com.ybz.tarn", category: "panel")

    private var isRunning: Bool { panel?.isRunning ?? false }

    func toggle(anchor: NSRect) {
        guard isRunning else {
            // The click that made the panel lose focus, and so close, isn't a wish to open it again.
            if Date().timeIntervalSince(closedAt) > 0.3 { start(anchor: anchor) }
            return
        }
        // Signals arriving before the panel listens for them would end it.
        guard Date().timeIntervalSince(launchedAt) > 1 else { return }
        signal(isOnScreen ? SIGTERM : SIGUSR1)
    }

    func open(anchor: NSRect) {
        guard isRunning else { return start(anchor: anchor) }
        if Date().timeIntervalSince(launchedAt) > 1 { signal(SIGUSR1) }
    }

    /// Adds videos. With a panel already up, a second process imports them without a window.
    func importVideos(_ urls: [URL], anchor: NSRect) {
        let files = urls.flatMap { ["--import", $0.path] }
        if isRunning { launch(files + ["--background"], onExit: {}) } else { start(anchor: anchor, files) }
    }

    func close() { if isRunning { signal(SIGTERM) } }

    private func start(anchor: NSRect, _ more: [String] = []) {
        let frame = [anchor.minX, anchor.minY, anchor.width, anchor.height].map { String(Int($0)) }.joined(separator: ",")
        launchedAt = Date()
        panel = launch(["--anchor", frame] + more) { [weak self] in
            self?.panel = nil
            self?.closedAt = Date()
        }
    }

    @discardableResult
    private func launch(_ arguments: [String], onExit: @escaping @MainActor () -> Void) -> Process? {
        let process = Process()
        process.executableURL = Self.executable
        process.arguments = arguments
        process.terminationHandler = { _ in DispatchQueue.main.async { MainActor.assumeIsolated(onExit) } }
        do {
            try process.run()
            return process
        } catch {
            log.error("Couldn't start the panel: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func signal(_ signal: Int32) {
        if let panel { kill(panel.processIdentifier, signal) }
    }

    /// A panel can be running without a window while it finishes an import.
    private var isOnScreen: Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]]
        return windows?.contains { $0[kCGWindowOwnerPID] as? Int32 == panel?.processIdentifier } ?? true
    }

    /// Inside the app, or next to this executable after a plain `swift build`.
    private static var executable: URL {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/TarnPanel.app/Contents/MacOS/TarnPanel")
        if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        return (Bundle.main.executableURL ?? bundled).deletingLastPathComponent().appendingPathComponent("TarnPanel")
    }
}
