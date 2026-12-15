@preconcurrency import AVFoundation
import TarnCore
import VideoToolbox
import os

/// Plays one video in a gapless loop on any number of layers, decoding it once.
///
/// The layers share a timebase and receive the same frames, a moment ahead of when they're shown.
/// When nothing needs to move the timebase stops at once; a few seconds later everything but a
/// single picture is freed. All state belongs to `queue`; the methods can be called from anywhere.
final class Loop: @unchecked Sendable {
    enum Demand: Equatable { case playing, still(visible: Bool) }

    private struct Frame {
        let image: CVImageBuffer
        /// The timestamp in the video, to find the frame again.
        let clipTime: CMTime
        /// The timestamp on the endless timeline, to show it.
        let time: CMTime
    }

    /// One display's share. The window only knows `host`, so the video layer inside can be replaced.
    private final class Output: @unchecked Sendable {
        let host: CALayer
        /// Main thread only.
        var layer: AVSampleBufferDisplayLayer
        /// `queue` only.
        var renderer: AVSampleBufferVideoRenderer
        var whenShown: (@MainActor () -> Void)?
        init(_ host: CALayer, _ layer: AVSampleBufferDisplayLayer, _ whenShown: @escaping @MainActor () -> Void) {
            self.host = host; self.layer = layer; renderer = layer.sampleBufferRenderer; self.whenShown = whenShown
        }
    }

    /// Everything that costs memory while playing. Dropping it frees the decoder.
    private final class Run: @unchecked Sendable {
        var reader: ClipReader
        /// The next pass, opened shortly before this one ends.
        var nextReader: ClipReader?
        var isPreparing = false
        var decoder: FrameDecoder?
        var reorder = PlaybackReorder<Frame>()
        /// Frames given to the layers: the one on screen, then those still to come.
        var queued: [Frame] = []
        /// After a resume, samples before this only feed the decoder.
        var resumeAt: CMTime?
        var decoded = 0
        init(reader: ClipReader) { self.reader = reader }

        /// The frame on screen at `now`, letting go of those before it.
        func current(at now: CMTime) -> Frame? {
            while queued.count > 1, queued[1].time <= now { queued.removeFirst() }
            return queued.first
        }
    }

    private struct RendererFailure: Error {}

    /// Long enough that flipping through Spaces never rebuilds anything.
    private static let restDelay = 5.0
    /// How far the queue runs down before the next wake-up, and how many frames that one decodes.
    /// Two at a time saves a third of the wake-ups. Beyond 30 fps it would also take one more
    /// frame of memory (13 MB in 4K), so there it's one. Both measured without a dropped frame,
    /// also with every core busy.
    private static func pace(_ clip: Clip) -> (lowWater: Double, batch: Double) {
        clip.frameDuration.seconds < 1 / 40 ? (0.75, 1) : (1, 2)
    }

    private static let mostRetries = 6

    let videoID: UUID
    /// The video can't be played, after several attempts.
    @MainActor private(set) var hasFailed = false
    @MainActor var onFailure: (() -> Void)?

    private let name: String
    private let queue: DispatchQueue
    private let preparation = DispatchQueue(label: "com.ybz.tarn.loop.prepare", qos: .utility)
    private let log = Logger(subsystem: "com.ybz.tarn", category: "loop")
    private let timebase: CMTimebase
    private let wake: DispatchSourceTimer

    private var outputs: [Output] = []
    private var demand = Demand.still(visible: true)
    private var clip: Clip?
    private var timeline = PlaybackTimeline()
    private var run: Run?
    private var still: (image: CVImageBuffer, isHalf: Bool)?
    /// Where to continue once `run` is gone.
    private var position: (clipTime: CMTime, time: CMTime)?
    private var pendingRest: DispatchWorkItem?
    private var pendingRetry: DispatchWorkItem?
    private var retries = 0
    /// Index into the decoder's formats: raised when the better one turns out not to work.
    private var formatChoice = 0
    /// The chosen format works, so a later failure is the decoder's and not the format's.
    private var isFormatProven = false
    private var imageFormat: CMVideoFormatDescription?
    private var isStopped = false
    /// For `report`; `late` counts the passes whose reader wasn't ready in time.
    private var seams = 0, late = 0, restarts = 0

    init(_ video: VideoItem) {
        videoID = video.id
        name = video.name
        queue = DispatchQueue(label: "com.ybz.tarn.loop", qos: .userInitiated)
        wake = DispatchSource.makeTimerSource(queue: queue)
        var created: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &created)
        timebase = created!
        wake.setEventHandler { [weak self] in self?.pump() }
        wake.schedule(deadline: .distantFuture)
        wake.activate()
        let url = video.fileURL
        Task { [weak self] in
            let opened = await Result { try await Clip.open(url) }
            self?.queue.async {
                guard let self else { return }
                switch opened {
                case .success(let clip):
                    self.clip = clip
                    self.timeline = PlaybackTimeline(earliest: clip.timeRange.start)
                    self.apply()
                case .failure(let error): self.giveUp(error)
                }
            }
        }
    }

    // MARK: - From the main thread

    /// A layer showing this video. `whenShown` is called once it has its first picture.
    @MainActor
    func makeLayer(_ frame: CGRect, whenShown: @escaping @MainActor () -> Void) -> CALayer {
        let host = CALayer()
        host.frame = frame
        let layer = makeVideoLayer(in: host)
        host.addSublayer(layer)
        let output = Output(host, layer, whenShown)
        queue.async { [self] in
            outputs.append(output)
            showCurrent(on: output)
        }
        return host
    }

    func remove(_ host: CALayer) {
        let id = ObjectIdentifier(host)
        queue.async { [self] in
            outputs.first { ObjectIdentifier($0.host) == id }?.renderer.flush(removingDisplayedImage: true)
            outputs.removeAll { ObjectIdentifier($0.host) == id }
        }
    }

    @MainActor
    private func makeVideoLayer(in host: CALayer) -> AVSampleBufferDisplayLayer {
        let layer = AVSampleBufferDisplayLayer()
        layer.frame = host.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.videoGravity = .resizeAspectFill
        layer.controlTimebase = timebase
        // On by default, and it would keep the display awake for as long as a wallpaper plays.
        layer.preventsDisplaySleepDuringVideoPlayback = false
        return layer
    }

    /// macOS doesn't collect a covered layer's old frames, so emptying its queue leaves the last two
    /// alive (26 MB in 4K) until it's uncovered. A new layer that only ever had the still doesn't.
    @MainActor
    private func replaceLayer(of output: Output) {
        output.layer = makeVideoLayer(in: output.host)
        nonisolated(unsafe) let renderer = output.layer.sampleBufferRenderer
        queue.async { [self] in
            output.renderer = renderer
            showCurrent(on: output)
            DispatchQueue.main.async {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                // Added before the old one goes, in case the wallpaper was uncovered meanwhile.
                output.host.addSublayer(output.layer)
                output.host.sublayers?.filter { $0 !== output.layer }.forEach { $0.removeFromSuperlayer() }
                CATransaction.commit()
            }
        }
    }

    func demand(_ new: Demand) {
        queue.async { [self] in
            guard new != demand else { return }
            demand = new
            apply()
        }
    }

    /// Starts over from the current frame. After sleep a decoder can come back unusable without saying so.
    func renew() {
        queue.async { [self] in
            guard run != nil else { return }
            suspend()
            apply()
        }
    }

    /// Frees everything, for good.
    func stop() {
        queue.async { [self] in
            isStopped = true
            CMTimebaseSetRate(timebase, rate: 0)
            pendingRest?.cancel()
            pendingRetry?.cancel()
            wake.cancel()
            run = nil
            still = nil
            outputs.removeAll()
        }
    }

    // MARK: - Playing and resting

    private func apply() {
        guard clip != nil, !isStopped else { return }
        switch demand {
        case .playing:
            pendingRest?.cancel()
            pendingRest = nil
            if run == nil, !begin() { return }
            CMTimebaseSetRate(timebase, rate: 1)
            pump()
        case .still(let visible):
            CMTimebaseSetRate(timebase, rate: 0)
            wake.schedule(deadline: .distantFuture)
            let needsPicture = still == nil || (visible && still!.isHalf)
            if run == nil, needsPicture, !begin() { return }
            guard pendingRest == nil else { return }
            let work = DispatchWorkItem { [weak self] in self?.rest() }
            pendingRest = work
            queue.asyncAfter(deadline: .now() + Self.restDelay, execute: work)
        }
    }

    /// Replaces the decoder and its frames with one picture.
    private func rest() {
        pendingRest = nil
        guard case .still(let visible) = demand else { return }
        autoreleasepool {
            let source: CVImageBuffer
            if run != nil {
                guard let image = suspend() else { return }
                source = image
            } else {
                guard let still, !still.isHalf, !visible else { return }
                source = still.image
            }
            guard let image = Still.make(from: source, half: !visible) else { return }
            still = (image, !visible)
            if visible {
                outputs.forEach { $0.renderer.flush() }
                outputs.forEach(showCurrent)
            } else {
                for output in outputs { DispatchQueue.main.async { self.replaceLayer(of: output) } }
            }
        }
        // Hands back the pages the reader and decoder have just freed.
        malloc_zone_pressure_relief(nil, 0)
        log.info("Resting: \(self.name, privacy: .private), \(visible ? "full" : "half", privacy: .public) still")
    }

    /// Drops the run, remembering where it was. Returns the picture on screen, which stays there.
    @discardableResult
    private func suspend() -> CVImageBuffer? {
        CMTimebaseSetRate(timebase, rate: 0)
        wake.schedule(deadline: .distantFuture)
        let frame = run?.current(at: CMTimebaseGetTime(timebase))
        if let frame { position = (frame.clipTime, frame.time) }
        run = nil
        imageFormat = nil
        return frame?.image
    }

    /// Opens the video at `position` and queues its first frames, with the clock standing still:
    /// starting the clock first would make them late.
    private func begin() -> Bool {
        guard let clip else { return false }
        pendingRetry?.cancel()
        pendingRetry = nil
        do {
            let run = Run(reader: try ClipReader(clip, from: position?.clipTime))
            self.run = run
            if let position {
                run.resumeAt = position.clipTime
                timeline.resume(clip: position.clipTime, at: position.time)
            }
            outputs.forEach { $0.renderer.flush() }
            CMTimebaseSetTime(timebase, time: position?.time ?? .zero)
            try autoreleasepool { try fill() }
            still = nil
            return true
        } catch {
            recover(from: error)
            return false
        }
    }

    // MARK: - Frames

    /// Runs once per wake-up: decodes what's due, then sleeps until the queue runs low again.
    private func pump() {
        guard let run, demand == .playing else { return }
        do {
            try autoreleasepool {
                // After a long stall, carry on from here instead of racing to catch up.
                if let last = run.queued.last, CMTimebaseGetTime(timebase) - last.time > CMTime(value: 1, timescale: 4) {
                    CMTimebaseSetTime(timebase, time: last.time)
                }
                try fill()
            }
            if run.decoded > 100 { retries = 0 }
            let queued = (run.queued.last!.time - CMTimebaseGetTime(timebase)).seconds
            let wait = queued - Self.pace(clip!).lowWater * clip!.frameDuration.seconds
            wake.schedule(deadline: .now() + max(wait, 0.001), leeway: .milliseconds(2))
        } catch {
            recover(from: error)
        }
    }

    private func fill() throws {
        guard let run, let clip else { return }
        if outputs.contains(where: { $0.renderer.status == .failed || $0.renderer.requiresFlushToResumeDecoding }) {
            throw RendererFailure()
        }
        let now = CMTimebaseGetTime(timebase)
        _ = run.current(at: now)
        let pace = Self.pace(clip)
        let ahead = (pace.lowWater + pace.batch - 0.5) * clip.frameDuration.seconds
        let goal = now + CMTime(seconds: ahead, preferredTimescale: 90_000)
        while run.queued.last.map({ $0.time < goal }) ?? true { try advance(run, clip) }
    }

    /// Reads and decodes one sample.
    private func advance(_ run: Run, _ clip: Clip) throws {
        guard let sample = try run.reader.next() else { return try beginNextPass(run, clip) }
        // Output times take the file's edits into account, as `AVAssetReader.timeRange` does. B-frames
        // alone already make the two differ, and so does trimming.
        let time = sample.outputPresentationTimeStamp
        let decodeTime = sample.decodeTimeStamp + (time - sample.presentationTimeStamp)
        guard time < clip.timeRange.end else { return }
        let duration = sample.duration
        timeline.note(time, duration: duration.isNumeric && duration > .zero ? duration : clip.frameDuration)

        let discard = time < run.resumeAt ?? clip.timeRange.start
        var image: CVImageBuffer?
        do {
            image = try decode(sample, run, discard: discard)
        } catch let failure as FrameDecoder.Failure where failure.status == kVTVideoDecoderReferenceMissingErr && run.queued.isEmpty {
            // Starting mid-video, the few frames shown just before a sync sample but stored after
            // it depend on frames that weren't read. They come before the one to resume at.
        }
        if let image, !discard {
            run.reorder.add(Frame(image: image, clipTime: time, time: timeline.time(forClip: time)), at: time)
        }
        run.reorder.release(decodedThrough: decodeTime).forEach { enqueue($0, run) }

        if run.nextReader == nil, !run.isPreparing, clip.timeRange.end - time < CMTime(value: 1, timescale: 2) {
            prepareNextPass(run, clip)
        }
    }

    private func decode(_ sample: CMSampleBuffer, _ run: Run, discard: Bool) throws -> CVImageBuffer? {
        guard let format = sample.formatDescription else { return nil }
        let formats = FrameDecoder.formats(for: format)
        while true {
            let choice = min(formatChoice, formats.count - 1)
            do {
                if run.decoder?.accepts(format) != true {
                    run.decoder = nil
                    run.decoder = try FrameDecoder(format, pixelFormat: formats[choice])
                    log.notice("Decoding \(format.dimensions.width)×\(format.dimensions.height) into \(formats[choice].fourCC, privacy: .public)")
                }
                let image = try run.decoder!.decode(sample, discard: discard)
                run.decoded += 1
                if image != nil { isFormatProven = true }
                return image
            } catch let failure as FrameDecoder.Failure where !isFormatProven && choice + 1 < formats.count && failure.status != kVTInvalidSessionErr {
                log.error("\(formats[choice].fourCC, privacy: .public) failed (\(failure.status)), trying the next format")
                formatChoice = choice + 1
                run.decoder = nil
            }
        }
    }

    private func beginNextPass(_ run: Run, _ clip: Clip) throws {
        run.reorder.drain().forEach { enqueue($0, run) }
        // Nothing to show from a whole pass would otherwise repeat forever.
        guard timeline.beginNextPass(), !run.queued.isEmpty || run.resumeAt != nil else { throw ClipError.empty }
        run.resumeAt = nil
        if run.nextReader == nil { late += 1 }
        run.reader = try run.nextReader ?? ClipReader(clip)
        run.nextReader = nil
        seams += 1
    }

    /// Opening a file takes longer than a frame lasts, so it happens elsewhere and early.
    private func prepareNextPass(_ run: Run, _ clip: Clip) {
        run.isPreparing = true
        preparation.async { [weak self, weak run] in
            let reader = autoreleasepool { try? ClipReader(clip) }
            self?.queue.async {
                run?.nextReader = reader
                run?.isPreparing = false
            }
        }
    }

    private func enqueue(_ frame: Frame, _ run: Run) {
        show(frame.image, at: frame.time, immediately: run.queued.isEmpty, on: outputs)
        run.queued.append(frame)
    }

    /// Brings a new layer up to date.
    private func showCurrent(on output: Output) {
        if let run {
            for frame in run.queued { show(frame.image, at: frame.time, immediately: frame.time == run.queued[0].time, on: [output]) }
        } else if let still {
            show(still.image, at: CMTimebaseGetTime(timebase), immediately: true, on: [output])
        }
    }

    private func show(_ image: CVImageBuffer, at time: CMTime, immediately: Bool, on outputs: [Output]) {
        if imageFormat.map({ CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: image) }) != true {
            // Takes size, colour space and HDR metadata from the picture itself.
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &imageFormat)
        }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard let imageFormat else { return }
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: imageFormat, sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        if immediately, let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            all.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        for output in outputs {
            output.renderer.enqueue(sample)
            if let whenShown = output.whenShown {
                output.whenShown = nil
                DispatchQueue.main.async { MainActor.assumeIsolated(whenShown) }
            }
        }
    }

    // MARK: - Recovery

    /// The last picture stays on screen while a new decoder is built, a little later each time.
    private func recover(from error: Error) {
        log.error("Playback stopped: \(String(describing: error), privacy: .public)")
        suspend()
        retries += 1
        restarts += 1
        guard retries <= Self.mostRetries else { return giveUp(error) }
        let work = DispatchWorkItem { [weak self] in self?.apply() }
        pendingRetry = work
        queue.asyncAfter(deadline: .now() + 0.05 * pow(2, Double(retries)), execute: work)
    }

    private func giveUp(_ error: Error) {
        log.error("Can't play \(self.name, privacy: .private): \(String(describing: error), privacy: .public)")
        DispatchQueue.main.async { MainActor.assumeIsolated {
            self.hasFailed = true
            self.onFailure?()
        } }
    }

    // MARK: - Checks

    /// Breaks the decoder the way sleep can.
    func breakDecoder() { queue.async { self.run?.decoder?.invalidate() } }

    func report(_ print: @escaping (String) -> Void) {
        queue.async { [self] in
            let state = "decoded \(run?.decoded ?? 0) queued \(run?.queued.count ?? 0) seams \(seams) (\(late) late) restarts \(restarts) "
                + (run != nil ? "running" : still.map { "still \(CVPixelBufferGetWidth($0.image))x\(CVPixelBufferGetHeight($0.image))" } ?? "empty")
            guard #available(macOS 14.4, *) else { return print(state) }
            for output in outputs {
                output.renderer.loadVideoPerformanceMetrics { metrics in
                    print("frames \(metrics?.totalNumberOfFrames ?? 0) dropped \(metrics?.numberOfDroppedFrames ?? 0) "
                        + "corrupted \(metrics?.numberOfCorruptedFrames ?? 0) | \(state)")
                }
            }
        }
    }
}

private extension OSType {
    var fourCC: String { String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: self >> $0) }, encoding: .ascii) ?? "\(self)" }
}

private extension Result where Failure == Error {
    init(_ body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
