@preconcurrency import AVFoundation

/// A video file, opened once and read many times.
struct Clip {
    let asset: AVURLAsset
    let track: AVAssetTrack
    let timeRange: CMTimeRange
    let frameDuration: CMTime

    static func open(_ url: URL) async throws -> Clip {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ClipError.noVideo }
        let (range, shortest, rate) = try await track.load(.timeRange, .minFrameDuration, .nominalFrameRate)
        let duration = shortest.isNumeric && shortest > .zero
            ? shortest : CMTime(seconds: 1 / Double(rate > 0 ? rate : 30), preferredTimescale: 60_000)
        return Clip(asset: asset, track: track, timeRange: range, frameDuration: duration)
    }
}

enum ClipError: Error { case noVideo, unreadable(Error?), empty }

/// One pass through a video, still compressed: the reader only moves bytes, the decoder is ours.
final class ClipReader {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    /// Read while preparing, so that the first frame of a pass never waits for the disk.
    private var first: CMSampleBuffer?

    /// `start` is a timestamp in the file. Reading begins at the sync sample before it.
    init(_ clip: Clip, from start: CMTime? = nil) throws {
        reader = try AVAssetReader(asset: clip.asset)
        output = AVAssetReaderTrackOutput(track: clip.track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        if let start { reader.timeRange = CMTimeRange(start: start, end: .positiveInfinity) }
        guard reader.startReading() else { throw ClipError.unreadable(reader.error) }
        first = try read()
    }

    deinit { reader.cancelReading() }

    /// The next sample in decoding order, or nil at the end of the video.
    func next() throws -> CMSampleBuffer? {
        if let sample = first { first = nil; return sample }
        return try read()
    }

    private func read() throws -> CMSampleBuffer? {
        while let sample = output.copyNextSampleBuffer() {
            // Edit lists and gaps come through as samples without data.
            if sample.numSamples > 0, sample.dataBuffer != nil { return sample }
        }
        if reader.status == .failed { throw ClipError.unreadable(reader.error) }
        return nil
    }
}
