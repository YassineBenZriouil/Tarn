import AVFoundation
import TarnCore
import VideoToolbox

/// Copies or re-encodes one video track into a `.mov` that starts at time zero.
/// Frames flow one at a time, only as fast as the writer asks for them.
final class Transcoder: @unchecked Sendable {
    private let info: SourceInfo
    private let quality: Quality
    private let reader: AVAssetReader
    private let writer: AVAssetWriter
    private let output: AVAssetReaderTrackOutput
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let turner: Turner?
    private let queue = DispatchQueue(label: "com.ybz.tarn.import", qos: .userInitiated)

    private let lock = NSLock()
    private var cancelled = false

    init(asset: AVAsset, info: SourceInfo, quality: Quality, to url: URL) throws {
        self.info = info
        self.quality = quality
        reader = try AVAssetReader(asset: asset)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.shouldOptimizeForNetworkUse = false

        if info.canPassThrough(quality) {
            output = AVAssetReaderTrackOutput(track: info.track, outputSettings: nil)
            input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: info.format)
            adaptor = nil
            turner = nil
        } else {
            let size = info.outputSize(for: quality)
            let turns = info.quarterTurns
            let format = info.isHDR ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                                    : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            // The reader scales while it decodes, so full-size frames never pile up here.
            output = AVAssetReaderTrackOutput(track: info.track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferWidthKey as String: turns % 2 == 0 ? size.width : size.height,
                kCVPixelBufferHeightKey as String: turns % 2 == 0 ? size.height : size.width,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                AVVideoColorPropertiesKey: info.outputColor,
            ])
            input = AVAssetWriterInput(mediaType: .video, outputSettings: Self.encoding(info, size: size, quality: quality))
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
            turner = turns == 0 && !info.isMirrored ? nil
                : try Turner(size: size, format: format, quarterTurns: turns, mirrored: info.isMirrored)
        }
        output.alwaysCopiesSampleData = false
        input.expectsMediaDataInRealTime = false
        guard reader.canAdd(output), writer.canAdd(input) else { throw ImportError.conversion }
        if adaptor != nil { reader.timeRange = info.timeRange }
        reader.add(output)
        writer.add(input)
    }

    private static func encoding(_ info: SourceInfo, size: CGSize, quality: Quality) -> [String: Any] {
        let rate = min(info.frameRate, 1 / info.frameInterval(for: quality))
        // About 25 Mbit/s for 4K at 30 fps; twice the frames need less than twice the bits.
        let target = size.width * size.height * 0.1 * 30 * pow(rate / 30, 0.6) * (info.isHDR ? 1.25 : 1)
        let bitRate = info.bitRate > 0 ? min(target, max(info.bitRate, 1_000_000)) : target
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: Int(bitRate),
            AVVideoAllowFrameReorderingKey: false,
            AVVideoExpectedSourceFrameRateKey: Int(rate.rounded()),
            AVVideoMaxKeyFrameIntervalDurationKey: 4,
            AVVideoProfileLevelKey: info.isHDR ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel,
        ]
        if info.isHDR { compression.merge(info.hdrMetadata) { _, new in new } }
        return [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: info.outputColor,
            AVVideoCompressionPropertiesKey: compression,
        ]
    }

    func run(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async { self.start(progress: progress) { continuation.resume(with: $0) } }
            }
        } onCancel: {
            lock.withLock { cancelled = true }
        }
    }

    private func start(progress: @escaping @Sendable (Double) -> Void, done: @escaping (Result<Void, Error>) -> Void) {
        guard reader.startReading() else { return done(.failure(reader.error ?? ImportError.unreadable)) }
        guard writer.startWriting() else {
            reader.cancelReading()
            return done(.failure(writer.error ?? ImportError.conversion))
        }
        var finished = false
        var started = false
        var appended = 0
        var shift = CMTime.zero
        var nextDue = -Double.infinity
        var reported = 0.0
        let interval = info.frameInterval(for: quality)
        let tolerance = 0.3 / max(info.frameRate, quality.maxFrameRate)

        func finish(_ failure: Error?) {
            finished = true
            input.markAsFinished()
            if let failure {
                reader.cancelReading()
                writer.cancelWriting()
                return done(.failure(failure))
            }
            // The last frame lasts until the source ended, so the loop keeps its length.
            writer.endSession(atSourceTime: adaptor == nil ? info.mediaEnd - shift : info.timeRange.end)
            writer.finishWriting { [writer] in
                done(writer.status == .completed ? .success(()) : .failure(writer.error ?? ImportError.conversion))
            }
        }

        input.requestMediaDataWhenReady(on: queue) { [self] in
            while !finished, input.isReadyForMoreMediaData {
                autoreleasepool {
                    if lock.withLock({ cancelled }) { return finish(CancellationError()) }
                    guard let sample = output.copyNextSampleBuffer() else {
                        if reader.status == .failed { return finish(reader.error ?? ImportError.unreadable) }
                        return finish(appended > 0 ? nil : ImportError.unreadable)
                    }
                    guard CMSampleBufferGetNumSamples(sample) > 0 else { return }
                    let time = CMSampleBufferGetPresentationTimeStamp(sample)
                    guard time.isNumeric else { return }
                    if !started {
                        // Copied samples move back so the first one shows at zero, whatever clock
                        // the source ran on.
                        if adaptor == nil { shift = time }
                        writer.startSession(atSourceTime: time - shift)
                        started = true
                    }

                    let ok: Bool
                    if let adaptor {
                        guard time.seconds + tolerance >= nextDue else { return }
                        nextDue = nextDue.isFinite ? nextDue + interval : time.seconds + interval
                        if nextDue < time.seconds { nextDue = time.seconds + interval }
                        guard var frame = CMSampleBufferGetImageBuffer(sample) else { return }
                        if let turner {
                            guard let turned = turner.turn(frame) else { return finish(ImportError.conversion) }
                            frame = turned
                        }
                        ok = adaptor.append(frame, withPresentationTime: time)
                    } else {
                        guard let moved = sample.moved(back: shift) else { return finish(ImportError.conversion) }
                        ok = input.append(moved)
                    }
                    guard ok else { return finish(writer.error ?? ImportError.conversion) }
                    appended += 1

                    let fraction = (time - info.timeRange.start).seconds / info.timeRange.duration.seconds
                    if fraction - reported >= 0.01 {
                        reported = fraction
                        progress(min(1, fraction))
                    }
                }
            }
        }
    }
}

private extension CMSampleBuffer {
    func moved(back shift: CMTime) -> CMSampleBuffer? {
        guard shift != .zero else { return self }
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(self, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timing = [CMSampleTimingInfo](repeating: .invalid, count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(self, entryCount: count, arrayToFill: &timing,
                                                     entriesNeededOut: nil) == noErr else { return nil }
        for index in timing.indices {
            timing[index].presentationTimeStamp = timing[index].presentationTimeStamp - shift
            if timing[index].decodeTimeStamp.isNumeric { timing[index].decodeTimeStamp = timing[index].decodeTimeStamp - shift }
        }
        var moved: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: self, sampleTimingEntryCount: count,
                                              sampleTimingArray: &timing, sampleBufferOut: &moved)
        return moved
    }
}

/// Turns frames upright on the media engine, reusing a few buffers.
private final class Turner {
    private let session: VTPixelRotationSession
    private let pool: CVPixelBufferPool

    init(size: CGSize, format: OSType, quarterTurns: Int, mirrored: Bool) throws {
        var session: VTPixelRotationSession?
        var pool: CVPixelBufferPool?
        VTPixelRotationSessionCreate(kCFAllocatorDefault, &session)
        CVPixelBufferPoolCreate(nil, nil, [
            kCVPixelBufferPixelFormatTypeKey: format,
            kCVPixelBufferWidthKey: size.width,
            kCVPixelBufferHeightKey: size.height,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
        ] as CFDictionary, &pool)
        guard let session, let pool else { throw ImportError.conversion }
        let rotation = [kVTRotation_0, kVTRotation_CW90, kVTRotation_180, kVTRotation_CCW90][quarterTurns]
        VTSessionSetProperty(session, key: kVTPixelRotationPropertyKey_Rotation, value: rotation)
        if mirrored {
            // The angle is read from the x axis, so the flip left over is always the source's y axis.
            let key = quarterTurns % 2 == 0 ? kVTPixelRotationPropertyKey_FlipVerticalOrientation
                                            : kVTPixelRotationPropertyKey_FlipHorizontalOrientation
            VTSessionSetProperty(session, key: key, value: kCFBooleanTrue)
        }
        self.session = session
        self.pool = pool
    }

    deinit { VTPixelRotationSessionInvalidate(session) }

    func turn(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        var turned: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &turned)
        guard let turned, VTPixelRotationSessionRotateImage(session, source, turned) == noErr else { return nil }
        CVBufferPropagateAttachments(source, turned)
        return turned
    }
}
