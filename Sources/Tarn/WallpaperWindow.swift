import AppKit

/// A borderless window covering one display at desktop level: above the system
/// wallpaper, below the desktop icons, on every Space, and never clickable.
final class WallpaperWindow: NSWindow {
    private struct Shown {
        let loop: Loop
        let layer: CALayer
    }

    private var current: Shown?
    private var incoming: Shown?
    /// Still on screen under a new video that is fading in.
    private var outgoing: [Shown] = []
    private var hasAppeared = false

    /// A loop has left the screen.
    var onSettled: (() -> Void)?
    /// Replaces what macOS says about being covered, to rehearse it.
    static var rehearsedVisibility: Bool?

    init(_ display: Display) {
        super.init(contentRect: display.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        canHide = false
        isRestorable = false

        let view = NSView(frame: NSRect(origin: .zero, size: display.frame.size))
        view.wantsLayer = true
        contentView = view
        setFrame(display.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// False when a fullscreen app or a covering window hides the wallpaper. Until it has
    /// appeared there is nothing to cover, and the video should be getting ready.
    var isUncovered: Bool { Self.rehearsedVisibility ?? (!hasAppeared || occlusionState.contains(.visible)) }

    var loops: [Loop] { ([current, incoming].compactMap { $0 } + outgoing).map(\.loop) }

    func fit(to display: Display) {
        if frame != display.frame { setFrame(display.frame, display: true) }
    }

    /// Switches to another video, which fades in over the old one once it has a picture,
    /// so a change never flashes black.
    func show(_ loop: Loop?) {
        guard loop !== (incoming ?? current)?.loop else { return }
        if let incoming { discard(incoming) }
        incoming = nil
        guard let loop else {
            orderOut(nil)
            hasAppeared = false
            if let current { discard(current) }
            current = nil
            return
        }
        guard loop !== current?.loop, let root = contentView?.layer else { return }

        let layer = loop.makeLayer(root.bounds) { [weak self, weak loop] in
            guard let self, let incoming = self.incoming, incoming.loop === loop else { return }
            self.reveal(incoming)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        // With nothing underneath, the whole window fades in instead, over the Mac's own wallpaper.
        layer.opacity = current == nil ? 1 : 0
        root.addSublayer(layer)
        CATransaction.commit()
        incoming = Shown(loop: loop, layer: layer)
    }

    private func reveal(_ shown: Shown) {
        incoming = nil
        let previous = current
        current = shown
        guard let previous else {
            alphaValue = 0
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.4
                animator().alphaValue = 1
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    self?.hasAppeared = true
                    self?.onSettled?()
                }
            }
            return
        }
        outgoing.append(previous)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.6)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.outgoing.removeAll { $0.layer === previous.layer }
                self.discard(previous)
                self.onSettled?()
            }
        }
        shown.layer.opacity = 1
        CATransaction.commit()
    }

    private func discard(_ shown: Shown) {
        shown.layer.removeFromSuperlayer()
        shown.loop.remove(shown.layer)
    }
}
