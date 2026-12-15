import AppKit
import TarnCore
import TarnLockScreen
import os

/// Ties everything together: reads what the person chose, watches the Mac, tells the engine what
/// to show and whether it may move, and writes down what's happening for the panel.
@MainActor
final class Agent: NSObject, NSApplicationDelegate {
    let engine = WallpaperEngine()

    private let conditions = PlaybackConditions()
    private let panel = PanelLauncher()
    private let log = Logger(subsystem: "com.ybz.tarn", category: "agent")
    private var statusItem: StatusItem?
    private var state = TarnState()
    private var library: [VideoItem] = []
    private var displays: [Display] = []
    private var status = Store.status()
    private var loginItemError: String?
    private var screenChange: DispatchWorkItem?
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = StatusItem()
        item.onClick = { [unowned self, unowned item] in panel.toggle(anchor: item.anchor) }
        item.onOpen = { [unowned self, unowned item] in panel.open(anchor: item.anchor) }
        item.onDrop = { [unowned self, unowned item] in panel.importVideos($0, anchor: item.anchor) }
        item.onTogglePause = { [unowned self] in setPaused { !$0 } }
        statusItem = item

        engine.onChange = { [unowned self] in updatePlayback() }
        conditions.onChange = { [unowned self] in updatePlayback() }
        conditions.onWake = { [unowned self] in
            engine.renew()
            repairLockScreen()
        }
        conditions.start()
        _ = Signal.changed.observe { [unowned self] in MainActor.assumeIsolated { reload() } }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [unowned self] _ in MainActor.assumeIsolated { screensChanged() } }

        state = Store.state()
        library = Store.library()
        loginItemError = LoginItem.apply(state.openAtLogin)
        layOut()
        repairLockScreen()
    }

    func applicationWillTerminate(_ notification: Notification) {
        panel.close()
        engine.tearDown()
    }

    /// Videos opened with Tarn are imported; `tarn://pause`, `play` and `toggle` are for Shortcuts.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { panel.importVideos(files, anchor: statusItem?.anchor ?? .zero) }
        for url in urls where url.scheme == "tarn" {
            switch url.host?.lowercased() {
            case "pause": setPaused { _ in true }
            case "play": setPaused { _ in false }
            case "toggle": setPaused { !$0 }
            default: break
            }
        }
    }

    // MARK: - What to show

    private func reload() {
        let newState = Store.state()
        let newLibrary = Store.library()
        guard newState != state || newLibrary != library else { return }
        if newState.openAtLogin != state.openAtLogin { loginItemError = LoginItem.apply(newState.openAtLogin) }
        state = newState
        library = newLibrary
        layOut()
    }

    private func setPaused(_ change: (Bool) -> Bool) {
        do {
            try Store.updateState { $0.isPaused = change($0.isPaused) }
        } catch {
            log.error("Couldn't save the state: \(error.localizedDescription, privacy: .public)")
        }
        reload()
    }

    /// Display changes arrive in bursts; lay out once they settle.
    private func screensChanged() {
        screenChange?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.layOut() } }
        screenChange = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func layOut() {
        displays = Display.current()
        engine.configure(displays, videoFor: video)
        updatePlayback()
    }

    /// A display whose own video is gone shows the shared one.
    private func video(for display: Display) -> VideoItem? {
        let choices = [state.displayOverrides[display.uuid], state.wallpaperID]
        return choices.lazy.compactMap { id in self.library.first { $0.id == id } }.first
    }

    // MARK: - Whether to play it

    private func updatePlayback() {
        var blockReason = conditions.blockReason(pauseOnBattery: state.pauseOnBattery, pauseInLowPower: state.pauseInLowPower)
        if engine.hasFailed { blockReason = blockReason ?? "This video can’t be played" }
        let situation = PlaybackSituation(
            hasWallpaper: displays.contains { video(for: $0) != nil }, isPausedByPerson: state.isPaused,
            blockReason: blockReason, isVisible: engine.isVisible)
        engine.update(mayPlay: situation.mayPlay, isScreenOff: conditions.isScreenOff)
        statusItem?.isPaused = state.isPaused
        keepAwake(situation.activity == .playing)
        publish(AgentStatus(activity: situation.activity, reason: situation.reason,
                            displays: displays.map(\.status), loginItemError: loginItemError))
    }

    private func publish(_ new: AgentStatus) {
        guard new != status else { return }
        if new.activity != status?.activity || new.reason != status?.reason {
            log.notice("Status: \(new.activity.rawValue, privacy: .public) \(new.reason ?? "", privacy: .public)")
        }
        status = new
        do { try Store.save(status: new) } catch { log.error("Couldn't save the status: \(error.localizedDescription, privacy: .public)") }
    }

    /// Keeps App Nap from delaying frames, only while there are any. The Mac and its display may
    /// still go to sleep.
    private func keepAwake(_ playing: Bool) {
        if playing, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Playing a live wallpaper")
        } else if !playing, let running = activity {
            ProcessInfo.processInfo.endActivity(running)
            activity = nil
        }
    }

    private func repairLockScreen() {
        guard state.lockScreenVideoID != nil else { return }
        let library = library, state = state
        Task { await LockScreen.repairIfNeeded(library: library, state: state) }
    }
}
