import CoreMedia
import VideoToolbox

/// macOS's hardware decoder, one frame at a time.
///
/// Its frames are what Tarn's memory consists of, so they're kept in Apple's lossless compressed
/// layout, which holds a 4K frame in about half the space and costs the compositor less to read.
final class FrameDecoder {
    struct Failure: Error { let status: OSStatus }

    /// Pixel formats to try for a video, best first.
    static func formats(for video: CMFormatDescription) -> [OSType] {
        let full = extensionValue(video, kCMFormatDescriptionExtension_FullRangeVideo) as? Bool ?? false
        let compact: OSType, plain: OSType
        if bitDepth(of: video) > 8 {
            compact = full ? kCVPixelFormatType_Lossless_420YpCbCr10PackedBiPlanarFullRange : kCVPixelFormatType_Lossless_420YpCbCr10PackedBiPlanarVideoRange
            plain = full ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        } else {
            compact = full ? kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarVideoRange
            plain = full ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        return CVIsCompressedPixelFormatAvailable(compact) ? [compact, plain] : [plain]
    }

    private let session: VTDecompressionSession

    init(_ video: CMFormatDescription, pixelFormat: OSType) throws {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
            // The pool still grows to what is really in use, but starts at nothing.
            kCVPixelBufferPoolMinimumBufferCountKey: 1,
        ]
        var created: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: nil, formatDescription: video, decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &created)
        guard status == noErr, let created else { throw Failure(status: status) }
        session = created
        VTSessionSetProperty(created, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
    }

    deinit { VTDecompressionSessionInvalidate(session) }

    func accepts(_ video: CMFormatDescription) -> Bool {
        VTDecompressionSessionCanAcceptFormatDescription(session, formatDescription: video)
    }

    /// Decodes one sample, waiting for the result: it takes a few milliseconds, off the main thread,
    /// and a second thread would only add wake-ups. `discard` decodes a frame others depend on
    /// without spending memory on its picture.
    func decode(_ sample: CMSampleBuffer, discard: Bool = false) throws -> CVImageBuffer? {
        var image: CVImageBuffer?
        var result = noErr
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: discard ? ._DoNotOutputFrame : [], infoFlagsOut: nil
        ) { frameStatus, _, decoded, _, _ in
            result = frameStatus
            image = decoded
        }
        guard status == noErr, result == noErr else { throw Failure(status: status != noErr ? status : result) }
        return image
    }

    /// Breaks the session the way sleep can, to rehearse recovery.
    func invalidate() { VTDecompressionSessionInvalidate(session) }

    private static func extensionValue(_ video: CMFormatDescription, _ key: CFString) -> Any? {
        CMFormatDescriptionGetExtension(video, extensionKey: key)
    }

    private static func bitDepth(of video: CMFormatDescription) -> Int {
        if let bits = extensionValue(video, kCMFormatDescriptionExtension_BitsPerComponent) as? Int { return bits }
        // HEVC's own configuration record: the low three bits of byte 17 are the luma depth minus 8.
        let atoms = extensionValue(video, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        if let hvcC = atoms?["hvcC"] as? Data, hvcC.count > 17 { return 8 + Int(hvcC[hvcC.startIndex + 17] & 7) }
        return 8
    }
}
