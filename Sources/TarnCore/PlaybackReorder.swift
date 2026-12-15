import CoreMedia

/// Puts decoded frames back in showing order. Videos with B-frames are stored in decoding order,
/// so a frame can come out of the decoder before one that is shown earlier.
public struct PlaybackReorder<Frame> {
    private var waiting: [(time: CMTime, frame: Frame)] = []

    public init() {}

    public var count: Int { waiting.count }

    public mutating func add(_ frame: Frame, at time: CMTime) {
        // Nearly always the newest: searching from the end makes the common case free.
        let index = (waiting.lastIndex { $0.time <= time }).map { $0 + 1 } ?? 0
        waiting.insert((time, frame), at: index)
    }

    /// The frames nothing can come before any more. No later sample decodes before `decodeTime`, and
    /// none is shown before it's decoded. An invalid time means the video has no reordering at all.
    public mutating func release(decodedThrough decodeTime: CMTime) -> [Frame] {
        guard decodeTime.isNumeric else { return drain() }
        let ready = waiting.prefix { $0.time <= decodeTime }.map(\.frame)
        waiting.removeFirst(ready.count)
        return ready
    }

    /// Everything left, at the end of the video.
    public mutating func drain() -> [Frame] {
        defer { waiting.removeAll() }
        return waiting.map(\.frame)
    }
}
