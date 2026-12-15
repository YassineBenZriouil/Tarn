import AppKit

/// Tarn's place in the menu bar. A click opens the panel, a right click a small menu, and videos
/// can be dropped on it.
@MainActor
final class StatusItem: NSObject, NSWindowDelegate, NSDraggingDestination {
    var onClick: (() -> Void)?
    var onOpen: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var onDrop: (([URL]) -> Void)?
    var isPaused = false { didSet { item.button?.appearsDisabled = isPaused } }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    override init() {
        super.init()
        guard let button = item.button else { return }
        button.image = Self.lake
        button.setAccessibilityLabel("Tarn")
        button.target = self
        button.action = #selector(clicked)
        // On mouse down, like a menu: by mouse up the panel would already have closed itself.
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        button.window?.registerForDraggedTypes([.fileURL])
        button.window?.delegate = self
    }

    /// Where the panel should hang from, in screen coordinates.
    var anchor: NSRect { item.button?.window?.frame ?? .zero }

    @objc private func clicked() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) { showMenu() } else { onClick?() }
    }

    /// Built for each use: attaching a menu permanently would take over the left click too.
    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: isPaused ? "Resume" : "Pause", action: #selector(togglePause), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Tarn", action: #selector(openPanel), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Tarn", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func togglePause() { onTogglePause?() }
    @objc private func openPanel() { onOpen?() }

    // MARK: - Dropping videos

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { videos(in: sender).isEmpty ? [] : .copy }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = videos(in: sender)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }

    private func videos(in drag: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.movie", "com.compuserve.gif", "org.webmproject.webm", "org.matroska.mkv"],
        ]
        return drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    // MARK: - Icon

    /// A tarn: a small lake under a peak, with one ripple.
    static let lake: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let lines = NSBezierPath()
            lines.lineWidth = 1.5
            lines.lineCapStyle = .round
            lines.lineJoinStyle = .round
            // The peak, its smaller shoulder, the waterline, the ripple.
            lines.move(to: NSPoint(x: 3.25, y: 7.5))
            lines.line(to: NSPoint(x: 8, y: 15))
            lines.line(to: NSPoint(x: 10.5, y: 11))
            lines.line(to: NSPoint(x: 12, y: 12.75))
            lines.line(to: NSPoint(x: 14.75, y: 7.5))
            lines.move(to: NSPoint(x: 1.5, y: 7.5))
            lines.line(to: NSPoint(x: 16.5, y: 7.5))
            lines.move(to: NSPoint(x: 5, y: 4))
            lines.line(to: NSPoint(x: 13, y: 4))
            lines.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
