import Foundation

/// How much a video may cost while it plays. Chosen when it's imported.
public enum Quality: String, Codable, CaseIterable, Sendable {
    /// Up to 4K and 60 fps.
    case sharp
    /// Up to 1440p and 30 fps: about half the memory.
    case light

    public var maxLongSide: Int { self == .sharp ? 3840 : 2560 }
    public var maxShortSide: Int { self == .sharp ? 2160 : 1440 }
    public var maxFrameRate: Double { self == .sharp ? 60 : 30 }
}

/// A video in the library: HEVC in a .mov, no audio track.
public struct VideoItem: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var fileName: String
    public var duration: Double
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var frameRate: Double
    public var quality: Quality
    public var addedAt: Date

    public init(id: UUID, name: String, fileName: String, duration: Double, pixelWidth: Int,
                pixelHeight: Int, frameRate: Double, quality: Quality, addedAt: Date) {
        self.id = id; self.name = name; self.fileName = fileName; self.duration = duration
        self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight; self.frameRate = frameRate
        self.quality = quality; self.addedAt = addedAt
    }

    public var fileURL: URL { Paths.videos.appendingPathComponent(fileName) }
    public var thumbnailURL: URL { Paths.thumbnails.appendingPathComponent("\(id.uuidString).jpg") }
}

/// What the person chose. Written by whichever process they used; read by both.
/// New fields need a default in `init(from:)`, so an older file still loads.
public struct TarnState: Codable, Equatable, Sendable {
    /// The video on every display without its own choice.
    public var wallpaperID: UUID?
    /// Display UUID → video, for displays that show something else.
    public var displayOverrides: [String: UUID] = [:]
    public var isPaused = false
    public var pauseOnBattery = false
    public var pauseInLowPower = true
    public var importQuality = Quality.sharp
    public var openAtLogin = false
    /// The video installed on the lock screen; nil when Tarn doesn't control it.
    public var lockScreenVideoID: UUID?
    public var lockScreenFollowsWallpaper = true
    /// Also animate the lock screen itself, not only the screen saver.
    public var lockScreenAnimates = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TarnState()
        wallpaperID = try c.decodeIfPresent(UUID.self, forKey: .wallpaperID)
        displayOverrides = try c.decodeIfPresent([String: UUID].self, forKey: .displayOverrides) ?? [:]
        isPaused = try c.decodeIfPresent(Bool.self, forKey: .isPaused) ?? d.isPaused
        pauseOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? d.pauseOnBattery
        pauseInLowPower = try c.decodeIfPresent(Bool.self, forKey: .pauseInLowPower) ?? d.pauseInLowPower
        importQuality = try c.decodeIfPresent(Quality.self, forKey: .importQuality) ?? d.importQuality
        openAtLogin = try c.decodeIfPresent(Bool.self, forKey: .openAtLogin) ?? d.openAtLogin
        lockScreenVideoID = try c.decodeIfPresent(UUID.self, forKey: .lockScreenVideoID)
        lockScreenFollowsWallpaper = try c.decodeIfPresent(Bool.self, forKey: .lockScreenFollowsWallpaper) ?? d.lockScreenFollowsWallpaper
        lockScreenAnimates = try c.decodeIfPresent(Bool.self, forKey: .lockScreenAnimates) ?? d.lockScreenAnimates
    }

    public func videoID(forDisplay uuid: String) -> UUID? { displayOverrides[uuid] ?? wallpaperID }
}

/// What the agent is doing. Written only by the agent, shown by the panel.
public struct AgentStatus: Codable, Equatable, Sendable {
    public enum Activity: String, Codable, Sendable { case playing, resting, paused, empty }
    public struct Display: Codable, Equatable, Sendable {
        public var uuid: String
        public var name: String
        public var isMain: Bool
        public init(uuid: String, name: String, isMain: Bool) { self.uuid = uuid; self.name = name; self.isMain = isMain }
    }
    public var activity: Activity
    /// Why it isn't playing, in plain words ("On battery"); nil while playing.
    public var reason: String?
    public var displays: [Display]
    /// Set when Open at Login couldn't be changed.
    public var loginItemError: String?
    public init(activity: Activity, reason: String? = nil, displays: [Display], loginItemError: String? = nil) {
        self.activity = activity; self.reason = reason; self.displays = displays; self.loginItemError = loginItemError
    }
}
