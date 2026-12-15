/// Everything that decides whether the wallpaper moves, and the status that follows from it.
public struct PlaybackSituation: Equatable, Sendable {
    public var hasWallpaper: Bool
    public var isPausedByPerson: Bool
    /// Why the Mac's state forbids playing ("On battery"), or nil.
    public var blockReason: String?
    /// At least one wallpaper isn't fully covered.
    public var isVisible: Bool

    public init(hasWallpaper: Bool, isPausedByPerson: Bool, blockReason: String?, isVisible: Bool) {
        self.hasWallpaper = hasWallpaper; self.isPausedByPerson = isPausedByPerson
        self.blockReason = blockReason; self.isVisible = isVisible
    }

    /// Playing is allowed; each video still needs a display it can be seen on.
    public var mayPlay: Bool { hasWallpaper && !isPausedByPerson && blockReason == nil }

    public var activity: AgentStatus.Activity {
        if !hasWallpaper { return .empty }
        if !mayPlay { return .paused }
        return isVisible ? .playing : .resting
    }

    public var reason: String? {
        switch activity {
        case .playing, .empty: return nil
        case .resting: return "Desktop covered"
        case .paused: return isPausedByPerson ? "Paused by you" : blockReason
        }
    }
}
