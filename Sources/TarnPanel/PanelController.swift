import AppKit
import SwiftUI
import TarnCore

/// The panel's window and the process's life: the process ends with the window, unless an
/// import or a lock screen change still has to finish.
@MainActor
final class PanelController: NSObject, NSApplicationDelegate {
    private let anchor: CGRect?
    private let files: [URL]
    private let model = PanelModel(imports: ImportQueue())
    private var panel: PanelWindow!
    private var signals: [DispatchSourceSignal] = []
    private var monitors: [Any] = []
    private var isChoosingFiles = false
    private var mouseDown: NSPoint?

    /// For checks only: the panel opens far outside every display, never takes the keyboard and
    /// ignores clicks elsewhere.
    static let isOffscreen = ProcessInfo.processInfo.environment["TARN_PANEL_OFFSCREEN"] != nil

    init(anchor: CGRect?, files: [URL]) {
        self.anchor = anchor
        self.files = files
    }

    /// Builds and shows the window before the run loop starts, so nothing comes first.
    func start() {
        watchSignals()
        model.load()
        model.chooseFiles = { [weak self] in self?.chooseFiles() }
        model.quitTarn = { [weak self] in self?.quitTarn() }
        model.onIdle = { [weak self] in self?.workEnded() }

        panel = PanelWindow(model: model) { [weak self] in self?.close() }
        show()
        panel.displayIfNeeded()
        Timing.report("first frame drawn")

        DispatchQueue.main.async { [self] in
            model.startObserving()
            watchClicks()
            if !files.isEmpty { model.imports.add(files) }
            Timing.report("ready")
        }
    }

    // MARK: - Showing

    private func show() {
        guard !Self.isOffscreen else {
            panel.setFrame(CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: PanelLayout.size), display: false)
            panel.orderFrontRegardless()
            return
        }
        panel.setFrame(frame(), display: false)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Centred under the menu bar item, inside its screen.
    private func frame() -> CGRect {
        let middle = anchor.map { CGPoint(x: $0.midX, y: $0.midY) }
        let screen = middle.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } }
            ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let gap = YBZ.Space.s2
        let size = CGSize(width: PanelLayout.size.width, height: min(PanelLayout.size.height, visible.height - gap * 2))
        let top = min(anchor?.minY ?? visible.maxY, visible.maxY) - YBZ.Space.s1
        let x = (anchor?.midX ?? visible.maxX) - size.width / 2
        return CGRect(x: min(max(x, visible.minX + gap), visible.maxX - size.width - gap).rounded(),
                      y: max(top - size.height, visible.minY + gap).rounded(),
                      width: size.width, height: size.height)
    }

    private func showAgain() {
        model.page = .library
        show()
    }

    // MARK: - Closing

    private func close() {
        model.confirmation = nil
        model.renamingID = nil
        panel.orderOut(nil)
        if !model.isBusy { leave() }
    }

    private func workEnded() {
        if !panel.isVisible { leave() }
    }

    /// Anything that went wrong while nobody was looking is kept for the next panel.
    private func leave() {
        var failures = model.imports.missedFailures
        if case .failed(let message) = model.lockScreenWork {
            failures.append(MissedFailure(name: "Lock screen", message: message))
        }
        failures.forEach(MissedFailure.record)
        exit(0)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        panel.orderOut(nil)
        return model.isBusy ? .terminateCancel : .terminateNow
    }

    private func watchSignals() {
        for (number, action) in [(SIGTERM, { [weak self] in self?.close() }), (SIGUSR1, { [weak self] in self?.showAgain() })] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { action() } }
            source.resume()
            signals.append(source)
        }
    }

    /// Closes on a click outside, but not at the start of a drag: that may be a video on its way
    /// here. Clicks on the menu bar item are the agent's to handle.
    private func watchClicks() {
        guard !Self.isOffscreen else { return }
        let down = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown = NSEvent.mouseLocation }
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let start = self.mouseDown else { return }
                self.mouseDown = nil
                let end = NSEvent.mouseLocation
                guard hypot(end.x - start.x, end.y - start.y) < 5 else { return }
                if let anchor = self.anchor, anchor.insetBy(dx: -2, dy: -2).contains(end) { return }
                self.closeUnlessChoosing()
            }
        }
        monitors = [down, up].compactMap { $0 }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                // Switched with the keyboard; a click is judged when the button comes up.
                guard activated != .current, NSEvent.pressedMouseButtons == 0, self?.mouseDown == nil else { return }
                self?.closeUnlessChoosing()
            }
        }
    }

    private func closeUnlessChoosing() {
        if panel.isVisible, !isChoosingFiles { close() }
    }

    // MARK: - Actions

    private func chooseFiles() {
        guard !isChoosingFiles else { return }
        isChoosingFiles = true
        let open = NSOpenPanel()
        open.allowsMultipleSelection = true
        open.canChooseDirectories = false
        open.allowedContentTypes = [.movie, .video, .gif] + ["webm", "mkv"].compactMap { .init(filenameExtension: $0) }
        open.message = "Choose videos for your desktop"
        open.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        panel.level = .normal
        open.begin { [self] response in
            MainActor.assumeIsolated {
                isChoosingFiles = false
                panel.level = .statusBar
                if response == .OK { model.imports.add(open.urls) }
                if panel.isVisible { panel.makeKeyAndOrderFront(nil) }
            }
        }
    }

    /// Asks the agent to quit, only if the parent really is the Tarn this panel is bundled in.
    private func quitTarn() {
        let parent = getppid()
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(parent, &buffer, UInt32(buffer.count))
        // Tarn.app/Contents/Helpers/TarnPanel.app
        let contents = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let agent = contents.appendingPathComponent("MacOS/Tarn").resolvingSymlinksInPath().path
        if length > 0, URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path == agent {
            kill(parent, SIGTERM)
        }
        close()
    }
}

/// Borderless, but takes the keyboard without making Tarn the active app.
final class PanelWindow: NSPanel {
    private let model: PanelModel
    private let onClose: () -> Void

    init(model: PanelModel, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        super.init(contentRect: CGRect(origin: .zero, size: PanelLayout.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = "Tarn"
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: PanelView(model: model))
        host.sizingOptions = []
        contentView = host
    }

    override var canBecomeKey: Bool { !PanelController.isOffscreen }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, model.cursorID != nil { model.cursorID = nil }
        guard event.type == .keyDown else { return super.sendEvent(event) }
        if let editor = firstResponder as? NSTextView, editor.isFieldEditor {
            // There's no Edit menu to give a text field its shortcuts.
            guard event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers else {
                return super.sendEvent(event)
            }
            switch key {
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "v": editor.pasteAsPlainText(nil)
            case "x": editor.cut(nil)
            case "z": editor.undoManager?.undo()
            case "Z": editor.undoManager?.redo()
            default: super.sendEvent(event)
            }
            return
        }
        guard !model.handle(event, close: onClose) else { return }
        // SwiftUI adds and removes controls without telling the window, so Tab looks again.
        guard event.keyCode == 48, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
            return super.sendEvent(event)
        }
        recalculateKeyViewLoop()
        if event.modifierFlags.contains(.shift) { selectPreviousKeyView(nil) } else { selectNextKeyView(nil) }
    }
}

/// How long it took to get here since the process started, when TARN_PANEL_TIMING is set.
enum Timing {
    static func report(_ what: String) {
        guard ProcessInfo.processInfo.environment["TARN_PANEL_TIMING"] != nil else { return }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return }
        let start = info.kp_proc.p_starttime
        var now = timeval()
        gettimeofday(&now, nil)
        let elapsed = Double(now.tv_sec - start.tv_sec) * 1000 + Double(now.tv_usec - start.tv_usec) / 1000
        FileHandle.standardError.write(Data(String(format: "%@: %.0f ms\n", what, elapsed).utf8))
    }
}
