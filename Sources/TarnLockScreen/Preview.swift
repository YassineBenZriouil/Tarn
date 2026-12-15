import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum Preview {
    /// A PNG of a representative frame, about one second in.
    @Sendable static func png(of video: URL) async throws -> Data {
        let asset = AVURLAsset(url: video)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        let duration = try await asset.load(.duration).seconds
        let image = try await generator.image(at: CMTime(seconds: min(1, duration / 3), preferredTimescale: 600)).image

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw LockScreenError.previewFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw LockScreenError.previewFailed }
        return data as Data
    }
}
