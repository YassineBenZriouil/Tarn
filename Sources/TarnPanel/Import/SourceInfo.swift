import AVFoundation
import TarnCore

/// What an import needs to know about a video track before choosing how to bring it in.
struct SourceInfo {
    let track: AVAssetTrack
    let format: CMFormatDescription
    let timeRange: CMTimeRange
    let transform: CGAffineTransform
    /// Square-pixel size before the transform.
    let naturalSize: CGSize
    let frameRate: Double
    /// Every frame lasts the same time.
    let isConstantRate: Bool
    let bitRate: Double
    private let segments: [AVAssetTrackSegment]

    init(asset: AVAsset, track: AVAssetTrack) async throws {
        let (formats, range, transform, size) = try await track.load(
            .formatDescriptions, .timeRange, .preferredTransform, .naturalSize)
        let (rate, shortest, bits) = try await track.load(.nominalFrameRate, .minFrameDuration, .estimatedDataRate)
        segments = try await track.load(.segments).filter { !$0.isEmpty }
        guard let format = formats.first, size.width > 0, size.height > 0, range.duration.seconds > 0 else {
            throw ImportError.unreadable
        }
        self.track = track
        self.format = format
        // Only where there's a picture: a track may start with an empty stretch.
        if let first = segments.first?.timeMapping.target, let last = segments.last?.timeMapping.target {
            timeRange = CMTimeRange(start: first.start, end: last.end)
        } else {
            timeRange = range
        }
        self.transform = transform
        naturalSize = CGSize(width: abs(size.width), height: abs(size.height))
        let fastest = shortest.isNumeric && shortest.seconds > 0 ? 1 / shortest.seconds : 0
        frameRate = rate > 0 ? Double(rate) : fastest > 0 ? fastest : 30
        isConstantRate = fastest <= 0 || abs(fastest - frameRate) / frameRate < 0.08
        bitRate = Double(bits)
    }

    /// Clockwise quarter turns that put the picture upright.
    var quarterTurns: Int {
        let degrees = atan2(transform.b, transform.a) * 180 / .pi
        return ((Int((degrees / 90).rounded()) % 4) + 4) % 4
    }

    /// Mirrored before it's turned (front cameras do this).
    var isMirrored: Bool { transform.a * transform.d - transform.b * transform.c < 0 }

    var uprightSize: CGSize {
        quarterTurns % 2 == 0 ? naturalSize : CGSize(width: naturalSize.height, height: naturalSize.width)
    }

    // MARK: Colour

    private func text(_ key: CFString) -> String? {
        CMFormatDescriptionGetExtension(format, extensionKey: key) as? String
    }

    var isHDR: Bool {
        let transfer = text(kCMFormatDescriptionExtension_TransferFunction)
        return transfer == AVVideoTransferFunction_ITU_R_2100_HLG || transfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ
    }

    /// The colour the output is tagged with: the source's own, because nothing here converts
    /// colour (the reader only relabels frames). Missing values become what macOS assumes:
    /// the old TV colours for small pictures, Rec. 709 for the rest.
    var outputColor: [String: String] {
        let matrix = text(kCMFormatDescriptionExtension_YCbCrMatrix)
        let isSD = matrix == AVVideoYCbCrMatrix_ITU_R_601_4 || (matrix == nil && naturalSize.height < 720)
        func tag(_ key: CFString, _ known: [String], sd: String? = nil) -> String {
            text(key).flatMap { known.contains($0) ? $0 : nil } ?? (isSD ? sd : nil) ?? known[0]
        }
        return [
            AVVideoColorPrimariesKey: tag(kCMFormatDescriptionExtension_ColorPrimaries, [
                AVVideoColorPrimaries_ITU_R_709_2, AVVideoColorPrimaries_P3_D65, AVVideoColorPrimaries_ITU_R_2020,
                AVVideoColorPrimaries_SMPTE_C, AVVideoColorPrimaries_EBU_3213],
                sd: AVVideoColorPrimaries_SMPTE_C),
            AVVideoTransferFunctionKey: tag(kCMFormatDescriptionExtension_TransferFunction, [
                AVVideoTransferFunction_ITU_R_709_2, AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoTransferFunction_SMPTE_ST_2084_PQ, AVVideoTransferFunction_SMPTE_240M_1995]),
            AVVideoYCbCrMatrixKey: tag(kCMFormatDescriptionExtension_YCbCrMatrix, [
                AVVideoYCbCrMatrix_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_601_4, AVVideoYCbCrMatrix_ITU_R_2020,
                AVVideoYCbCrMatrix_SMPTE_240M_1995], sd: AVVideoYCbCrMatrix_ITU_R_601_4),
        ]
    }

    /// HDR10's static metadata, when the source has it.
    var hdrMetadata: [String: Any] {
        var metadata: [String: Any] = [:]
        for key in [kCMFormatDescriptionExtension_MasteringDisplayColorVolume,
                    kCMFormatDescriptionExtension_ContentLightLevelInfo] {
            if let data = CMFormatDescriptionGetExtension(format, extensionKey: key) as? Data { metadata[key as String] = data }
        }
        return metadata
    }

    // MARK: Limits

    /// The upright size that fits `quality`, never larger than the source, with even sides.
    func outputSize(for quality: Quality) -> CGSize {
        let size = uprightSize
        let scale = min(1, Double(quality.maxLongSide) / max(size.width, size.height),
                        Double(quality.maxShortSide) / min(size.width, size.height))
        func even(_ value: Double) -> Double { max(2, (value * scale / 2).rounded() * 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    /// A little slack, so 60.02 fps from a screen recording still counts as 60.
    func fitsRate(_ quality: Quality) -> Bool { frameRate <= quality.maxFrameRate * 1.02 }

    private func fitsSize(_ quality: Quality) -> Bool {
        let size = uprightSize
        return max(size.width, size.height) <= CGFloat(quality.maxLongSide)
            && min(size.width, size.height) <= CGFloat(quality.maxShortSide)
    }

    /// The time between kept frames. A steady source is thinned by a whole number, so motion
    /// stays even (60 to 30, 50 to 25), unless that would leave fewer than 24 fps.
    func frameInterval(for quality: Quality) -> Double {
        if isConstantRate, !fitsRate(quality) {
            let interval = (frameRate / (quality.maxFrameRate * 1.02)).rounded(.up) / frameRate
            if interval <= 1 / 23.9 { return interval }
        }
        return 1 / quality.maxFrameRate
    }

    /// Already what Tarn plays: only the container has to change, nothing is re-encoded.
    func canPassThrough(_ quality: Quality) -> Bool {
        let coded = CMVideoFormatDescriptionGetDimensions(format)
        return isPlainHEVC420 && transform.isIdentityTurn && fitsSize(quality) && fitsRate(quality)
            && Int(naturalSize.width) == Int(coded.width) && Int(naturalSize.height) == Int(coded.height)
            && !hasEdits
    }

    /// Where the picture ends on the media's own clock, which copied samples keep. Files with
    /// reordered frames start that clock a little after zero.
    var mediaEnd: CMTime { segments.first?.timeMapping.source.end ?? timeRange.end }

    /// Part of the media is cut, repeated or re-timed by an edit list, which a copy would lose.
    private var hasEdits: Bool {
        guard segments.count == 1, let map = segments.first?.timeMapping,
              abs(map.source.duration.seconds - map.target.duration.seconds) < 0.001,
              let first = track.makeSampleCursorAtFirstSampleInDecodeOrder(),
              let last = track.makeSampleCursorAtLastSampleInDecodeOrder() else { return true }
        let slack = 1.5 / frameRate
        return map.source.start.seconds - first.presentationTimeStamp.seconds > slack / 2
            || last.presentationTimeStamp.seconds - map.source.end.seconds > slack
    }

    /// 8 or 10-bit 4:2:0 HEVC without Dolby Vision or alpha, read from the `hvcC` record.
    private var isPlainHEVC420: Bool {
        guard CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC,
              CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool != true,
              let atoms = CMFormatDescriptionGetExtension(
                  format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any],
              atoms["dvcC"] == nil, atoms["dvvC"] == nil,
              let config = atoms["hvcC"] as? Data, config.count > 18 else { return false }
        let bytes = [UInt8](config.prefix(19))
        return bytes[16] & 0x3 == 1 && bytes[17] & 0x7 <= 2 && bytes[18] & 0x7 <= 2
    }
}

private extension CGAffineTransform {
    var isIdentityTurn: Bool { abs(a - 1) < 0.001 && abs(d - 1) < 0.001 && abs(b) < 0.001 && abs(c) < 0.001 }
}
