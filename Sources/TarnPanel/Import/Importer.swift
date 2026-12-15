import AVFoundation
import ImageIO
import TarnCore
import UniformTypeIdentifiers

/// Turns any video into what Tarn plays with the least work: HEVC in a `.mov`, no audio,
/// upright, starting at zero, inside the chosen quality's limits.
enum Importer {
    /// One import at a time, across every panel process.
    static func importVideo(from source: URL, quality: Quality,
                            progress: @escaping @Sendable (Double) -> Void) async throws -> VideoItem {
        guard FileManager.default.fileExists(atPath: source.path) else { throw ImportError.missing }
        guard FileManager.default.isReadableFile(atPath: source.path) else { throw ImportError.notPermitted }

        var lock = FileLock.attempt(".import.lock")
        while lock == nil {
            try await Task.sleep(nanoseconds: 300_000_000)
            lock = FileLock.attempt(".import.lock")
        }
        defer { withExtendedLifetime(lock) {} }
        // Holding the lock means no import is running, so any partial file is from a crash.
        removePartials()
        defer { removePartials() }

        do {
            return try await convert(source, quality: quality, progress: progress)
        } catch {
            throw Task.isCancelled ? CancellationError() : ImportError.plain(error)
        }
    }

    private static func convert(_ source: URL, quality: Quality,
                                progress: @escaping @Sendable (Double) -> Void) async throws -> VideoItem {
        let id = UUID()
        let partial = Paths.videos.appendingPathComponent(".\(id.uuidString).partial.mov")
        let rewrapped = Paths.videos.appendingPathComponent(".\(id.uuidString).source.partial.mov")

        do {
            try await native(source, quality: quality, to: partial, progress: progress)
        } catch Unsupported.byMacOS {
            guard FFmpeg.isInstalled else {
                let known = ["webm", "mkv", "gif", "avi", "wmv", "flv", "ogv"]
                let kind = source.pathExtension.lowercased()
                throw known.contains(kind) ? ImportError.needsFFmpeg(kind == "gif" ? "GIF" : "." + kind) : ImportError.unreadable
            }
            switch try await FFmpeg.convert(source, quality: quality, to: rewrapped, progress: progress) {
            case .converted:
                try FileManager.default.moveItem(at: rewrapped, to: partial)
            case .rewrapped:
                do {
                    try await native(rewrapped, quality: quality, to: partial, progress: progress)
                } catch Unsupported.byMacOS {
                    throw ImportError.unreadable
                }
            }
        }

        let asset = AVURLAsset(url: partial)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ImportError.conversion }
        let info = try await SourceInfo(asset: asset, track: track)
        let name = source.deletingPathExtension().lastPathComponent
        let item = VideoItem(id: id, name: name.isEmpty ? "Video" : name, fileName: "\(id.uuidString).mov",
                             duration: try await asset.load(.duration).seconds,
                             pixelWidth: Int(info.uprightSize.width), pixelHeight: Int(info.uprightSize.height),
                             frameRate: info.frameRate, quality: quality, addedAt: Date())
        try await writeThumbnail(of: asset, duration: item.duration, to: item.thumbnailURL)
        do {
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: partial, to: item.fileURL)
        } catch {
            try? FileManager.default.removeItem(at: item.thumbnailURL)
            throw error
        }
        return item
    }

    private enum Unsupported: Error { case byMacOS }

    /// The import without other tools. Throws `Unsupported.byMacOS` when macOS can't decode the file.
    private static func native(_ source: URL, quality: Quality, to output: URL,
                               progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let tracks = try? await asset.load(.tracks) else { throw Unsupported.byMacOS }
        guard let track = tracks.first(where: { $0.mediaType == .video }) else {
            if tracks.contains(where: { $0.mediaType == .audio }) { throw ImportError.noVideo }
            throw Unsupported.byMacOS
        }
        guard try await track.load(.isDecodable) else { throw Unsupported.byMacOS }
        let info = try await SourceInfo(asset: asset, track: track)
        try await Transcoder(asset: asset, info: info, quality: quality, to: output).run(progress: progress)
    }

    /// A 640-pixel JPEG from about a second in, past any fade from black.
    private static func writeThumbnail(of asset: AVAsset, duration: Double, to url: URL) async throws {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 640, height: 640)
        let time = CMTime(seconds: min(1, duration / 3), preferredTimescale: 600)
        let image = try await generator.image(at: time).image
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ImportError.conversion
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImportError.conversion }
        try (data as Data).write(to: url, options: .atomic)
    }

    private static func removePartials() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Paths.videos.path)) ?? []
        for name in names where name.hasPrefix(".") && name.contains(".partial.mov") {
            try? FileManager.default.removeItem(at: Paths.videos.appendingPathComponent(name))
        }
    }
}
