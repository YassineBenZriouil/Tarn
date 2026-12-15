import CoreMedia

/// Lays the passes through a looping video end to end on one ever-increasing timeline.
///
/// The length of a pass comes from the samples themselves, not from the file's header: the two can
/// differ by a frame, which would show as a stutter at every loop.
public struct PlaybackTimeline {
    /// The first timestamp shown, which isn't always zero.
    public private(set) var origin: CMTime?
    /// Where the video's edit begins: a trimmed file still contains what was cut off.
    private let earliest: CMTime
    /// Where the current pass starts on the timeline.
    private var start = CMTime.zero
    /// The latest end of a sample seen in this pass.
    private var end = CMTime.invalid

    public init(earliest: CMTime = .negativeInfinity) { self.earliest = earliest }

    /// Call for every sample read, in decoding order.
    public mutating func note(_ time: CMTime, duration: CMTime) {
        if origin == nil { origin = max(time, earliest) }
        guard time >= earliest else { return }
        let sampleEnd = time + duration
        if !end.isNumeric || sampleEnd > end { end = sampleEnd }
    }

    /// When a timestamp from the file is shown.
    public func time(forClip clip: CMTime) -> CMTime { start + (clip - (origin ?? clip)) }

    /// Moves on to the next pass. False when this one had no samples, so there's nothing to repeat.
    public mutating func beginNextPass() -> Bool {
        guard let origin, end.isNumeric, end > origin else { return false }
        start = start + (end - origin)
        end = .invalid
        return true
    }

    /// Continues in the middle of a pass, with the file's `clip` timestamp shown at `time`.
    public mutating func resume(clip: CMTime, at time: CMTime) {
        start = time - (clip - (origin ?? clip))
        end = .invalid
    }
}
