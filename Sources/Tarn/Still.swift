import CoreMedia
import VideoToolbox

/// The one picture kept while nothing plays.
enum Still {
    /// A copy that owns its memory, so that the decoder and all its frames can go.
    /// Half size for a wallpaper nobody can see: it's only there for the first instant of coming back.
    static func make(from image: CVImageBuffer, half: Bool) -> CVImageBuffer? {
        let scale = half ? 2 : 1
        let width = CVPixelBufferGetWidth(image) / scale & ~1, height = CVPixelBufferGetHeight(image) / scale & ~1
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary
        var copy: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, CVPixelBufferGetPixelFormatType(image), attributes, &copy)
        var transfer: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
        guard let copy, let transfer else { return nil }
        defer { VTPixelTransferSessionInvalidate(transfer) }
        CVBufferPropagateAttachments(image, copy)
        return VTPixelTransferSessionTransferImage(transfer, from: image, to: copy) == noErr ? copy : nil
    }
}
