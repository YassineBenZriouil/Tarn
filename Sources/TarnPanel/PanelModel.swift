import AppKit
import SwiftUI
import TarnCore
import TarnLockScreen

/// The lock screen as the panel uses it, so snapshots can stand in for it.
struct LockScreenAccess {
    var isAvailable: () -> Bool
    var install: (VideoItem, Bool) async throws -> Void
    var remove: () async throws -> Void

    static let live = LockScreenAccess(isAvailable: { LockScreen.isAvailable },
                                       install: { try await LockScreen.install($0, animate: $1) },
                                       remove: { try await LockScreen.remove() })
}

/// Everything the panel shows, and every change a person can make from it.
@MainActor
final class PanelModel: ObservableObject {
    enum Page { case library, settings }

    enum Confirmation: Equatable {
        case delete(VideoItem)
        case lockScreen(VideoItem)
    }

    enum LockScreenWork: Equatable {
        case idle
        case working(String)
        case failed(String)
    }

    @Published var library: [VideoItem] = []
    @Published var state = TarnState()
    @Published var status: AgentStatus?
    @Published var page = Page.library
    /// The display the next choice applies to; nil for all of them.
    @Published var targetDisplay: String?
    @Published var renamingID: UUID?
    @Published var confirmation: Confirmation?
    @Published var isDropTargeted = false
    /// The video the arrow keys are on.
    @Published var cursorID: UUID?
    @Published var lockScreenWork = LockScreenWork.idle
    @Published var isLockScreenAvailable = true
    @Published var storageUsed: String?

    let imports: ImportQueue
    /// Made-up data for snapshots: nothing is read from disk.
    var isFixture = false
    var lockScreen = LockScreenAccess.live
    /// Work that must outlive the window has ended.
    var onIdle: () -> Void = {}
    var chooseFiles: () -> Void = {}
    var quitTarn: () -> Void = {}

    private var lockScreenWish: LockScreenWish?
    private var lockScreenWorker: Task<Void, Never>?
    private var observers: [Int32] = []

    init(imports: ImportQueue) { self.imports = imports }

    /// An import or a lock screen change is running: the process must not exit.
    var isBusy: Bool { imports.isBusy || lockScreenWorker != nil }

    // MARK: - Loading

    func load() {
        library = Store.library()
        state = Store.state()
        status = Store.status()
    }

    /// Follows the other processes' changes. Needs only to happen once, after the first frame.
    func startObserving() {
        imports.onIdle = { [weak self] in self?.workEnded() }
        imports.showMissedFailures()
        observers = [
            Signal.changed.observe { [weak self] in MainActor.assumeIsolated { self?.reload() } },
            Signal.status.observe { [weak self] in
                MainActor.assumeIsolated {
                    let status = Store.status()
                    if self?.status != status { self?.status = status }
                    self?.dropMissingDisplay()
                }
            },
        ]
    }

    private func reload() {
        let library = Store.library(), state = Store.state()
        if library != self.library { self.library = library }
        if state != self.state { self.state = state }
        // An import in the background may have failed meanwhile.
        imports.showMissedFailures()
    }

    private func dropMissingDisplay() {
        if let target = targetDisplay, !displays.contains(where: { $0.uuid == target }) { targetDisplay = nil }
    }

    private func workEnded() {
        if !isBusy { onIdle() }
    }

    // MARK: - What's showing

    var displays: [AgentStatus.Display] { status?.displays ?? [] }

    private var mainDisplay: String? { (displays.first { $0.isMain } ?? displays.first)?.uuid }

    /// The video on the chosen display, or on the main one.
    var currentVideo: VideoItem? {
        video((targetDisplay ?? mainDisplay).flatMap { state.videoID(forDisplay: $0) } ?? state.wallpaperID)
    }

    /// With all displays chosen, a video on any of them counts.
    func isShowing(_ video: VideoItem) -> Bool {
        if let targetDisplay { return state.videoID(forDisplay: targetDisplay) == video.id }
        guard !displays.isEmpty else { return state.wallpaperID == video.id }
        return displays.contains { state.videoID(forDisplay: $0.uuid) == video.id }
    }

    private func video(_ id: UUID?) -> VideoItem? { id.flatMap { id in library.first { $0.id == id } } }

    var statusLine: String {
        if state.isPaused { return "Paused by you" }
        guard let status else { return "Starting" }
        let reason = status.reason.map { " " + Self.lowercasingSentence($0) } ?? ""
        switch status.activity {
        case .playing: return "Playing"
        // The agent hasn't caught up with the button yet.
        case .paused where status.reason == "Paused by you": return "Starting"
        case .resting: return "Resting" + (reason.isEmpty ? "" : "," + reason)
        case .paused: return "Paused" + (reason.isEmpty ? "" : "," + reason)
        case .empty: return "Starting"
        }
    }

    /// "On battery" becomes "on battery"; names such as "Low Power Mode" stay as they are.
    private static func lowercasingSentence(_ text: String) -> String {
        let words = text.split(separator: " ")
        guard words.count > 1, words[1].first?.isUppercase == false else { return text }
        return text.prefix(1).lowercased() + text.dropFirst()
    }

    // MARK: - Choosing a wallpaper

    func use(_ video: VideoItem) {
        let target = targetDisplay
        change {
            if let target {
                $0.displayOverrides[target] = video.id
            } else {
                $0.wallpaperID = video.id
                $0.displayOverrides = [:]
            }
        }
        followWallpaper()
    }

    func togglePause() { change { $0.isPaused.toggle() } }

    /// A setting that saves as soon as it's changed.
    func setting<Value>(_ path: WritableKeyPath<TarnState, Value>) -> Binding<Value> {
        Binding(get: { self.state[keyPath: path] }, set: { value in self.change { $0[keyPath: path] = value } })
    }

    private func change(_ change: (inout TarnState) -> Void) {
        do { state = try Store.updateState(change) } catch { NSSound.beep() }
    }

    // MARK: - Library

    func rename(_ video: VideoItem, to name: String) {
        renamingID = nil
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != video.name else { return }
        do {
            library = try Store.updateLibrary { items in
                if let index = items.firstIndex(where: { $0.id == video.id }) { items[index].name = name }
            }
        } catch { NSSound.beep() }
    }

    func showInFinder(_ video: VideoItem) { NSWorkspace.shared.activateFileViewerSelecting([video.fileURL]) }

    /// Clears what points at the video, then the video, so nothing ever names a missing file.
    func delete(_ video: VideoItem) {
        confirmation = nil
        cursorID = nil
        let next = Store.library().first { $0.id != video.id }
        change {
            $0.displayOverrides = $0.displayOverrides.filter { $0.value != video.id }
            if $0.wallpaperID == video.id { $0.wallpaperID = next?.id }
        }
        do {
            library = try Store.updateLibrary { $0.removeAll { $0.id == video.id } }
        } catch {
            NSSound.beep()
            return
        }
        try? FileManager.default.removeItem(at: video.fileURL)
        try? FileManager.default.removeItem(at: video.thumbnailURL)
        measureStorage()

        guard state.lockScreenVideoID == video.id else { return }
        if state.lockScreenFollowsWallpaper, let current = wallpaper {
            install(current)
        } else {
            changeLockScreen(.remove)
        }
    }

    func measureStorage() {
        guard !isFixture else { return }
        Task.detached(priority: .utility) {
            let files = [Paths.videos, Paths.thumbnails].flatMap {
                (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            }
            let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
            let text = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            await MainActor.run { self.storageUsed = text }
        }
    }

    // MARK: - Lock screen

    private enum LockScreenWish: Equatable {
        case install(VideoItem, animate: Bool)
        case remove
    }

    /// What the lock screen follows: the wallpaper on the main display.
    private var wallpaper: VideoItem? {
        video(mainDisplay.flatMap { state.videoID(forDisplay: $0) } ?? state.wallpaperID)
    }

    /// On, or being turned on.
    var isLockScreenOn: Bool {
        if case .install = lockScreenWish { return true }
        if case .remove = lockScreenWish { return false }
        return state.lockScreenVideoID != nil
    }

    var canTurnLockScreenOn: Bool { isLockScreenAvailable && wallpaper != nil }

    func setLockScreen(_ isOn: Bool) {
        guard isOn != isLockScreenOn else { return }
        if !isOn {
            changeLockScreen(.remove)
        } else if let wallpaper {
            confirmation = .lockScreen(wallpaper)
        }
    }

    /// From a video's menu. A video other than the wallpaper stays until it's changed, so the
    /// lock screen stops following.
    func useOnLockScreen(_ video: VideoItem) {
        guard lockScreen.isAvailable() else {
            lockScreenWork = .failed("macOS hasn't set up its own video wallpapers yet. Open Wallpaper in System Settings once, then try again.")
            return
        }
        if isLockScreenOn { installOnLockScreen(video) } else { confirmation = .lockScreen(video) }
    }

    func installOnLockScreen(_ video: VideoItem) {
        confirmation = nil
        if video.id != wallpaper?.id { change { $0.lockScreenFollowsWallpaper = false } }
        install(video)
    }

    func setLockScreenFollows(_ follows: Bool) {
        change { $0.lockScreenFollowsWallpaper = follows }
        followWallpaper()
    }

    func setLockScreenAnimates(_ animates: Bool) {
        guard animates != state.lockScreenAnimates else { return }
        change { $0.lockScreenAnimates = animates }
        if isLockScreenOn, let video = video(state.lockScreenVideoID) ?? wallpaper { install(video) }
    }

    private func followWallpaper() {
        guard isLockScreenOn, state.lockScreenFollowsWallpaper, let wallpaper else { return }
        if lockScreenWish == nil, state.lockScreenVideoID == wallpaper.id { return }
        install(wallpaper)
    }

    private func install(_ video: VideoItem) { changeLockScreen(.install(video, animate: state.lockScreenAnimates)) }

    /// One change at a time; only the last of several quick ones is carried out.
    private func changeLockScreen(_ wish: LockScreenWish) {
        lockScreenWish = wish
        showLockScreenWork(wish)
        guard lockScreenWorker == nil else { return }
        lockScreenWorker = Task {
            while let next = lockScreenWish {
                showLockScreenWork(next)
                let failure = await carryOut(next)
                // Another choice came in meanwhile: that one counts.
                if let wish = lockScreenWish, wish != next { continue }
                lockScreenWish = nil
                lockScreenWork = failure.map { .failed($0) } ?? .idle
            }
            lockScreenWorker = nil
            workEnded()
        }
    }

    private func carryOut(_ wish: LockScreenWish) async -> String? {
        do {
            switch wish {
            case .install(let video, let animate):
                try await lockScreen.install(video, animate)
                change { $0.lockScreenVideoID = video.id }
            case .remove:
                try await lockScreen.remove()
                change { $0.lockScreenVideoID = nil }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func showLockScreenWork(_ wish: LockScreenWish) {
        if case .remove = wish {
            lockScreenWork = .working("Putting your old lock screen back")
        } else {
            lockScreenWork = .working(state.lockScreenVideoID == nil ? "Setting up the lock screen" : "Changing the lock screen")
        }
    }

    func openWallpaperSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    // MARK: - Keyboard

    /// Returns false for keys the focused control should get.
    func handle(_ event: NSEvent, close: () -> Void) -> Bool {
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if event.keyCode == 53 {
            if confirmation != nil { confirmation = nil } else { close() }
            return true
        }
        if command, key == "w" { close(); return true }
        if command, key == "q" { quitTarn(); return true }
        if confirmation != nil { return false }
        if command, key == "," { page = page == .library ? .settings : .library; return true }
        guard page == .library else {
            if command, key == "[" { page = .library; return true }
            return false
        }
        if command, key == "o" { chooseFiles(); return true }

        let cursor = library.firstIndex { $0.id == cursorID }
        if let cursor {
            let video = library[cursor]
            switch (event.keyCode, command) {
            case (36, false), (76, false), (49, false): use(video); return true
            case (51, true), (117, _): confirmation = .delete(video); return true
            case _ where command && shift && key == "r": showInFinder(video); return true
            case _ where command && key == "r": renamingID = video.id; return true
            case _ where command && key == "l": useOnLockScreen(video); return true
            case (48, _): cursorID = nil; return false
            default: break
            }
        }
        let steps: [UInt16: Int] = [123: -1, 124: 1, 125: LibraryPage.columns, 126: -LibraryPage.columns]
        guard let step = steps[event.keyCode], !library.isEmpty else { return false }
        if let cursor {
            if library.indices.contains(cursor + step) { cursorID = library[cursor + step].id }
        } else {
            cursorID = (library.first { isShowing($0) } ?? library[0]).id
        }
        return true
    }
}
