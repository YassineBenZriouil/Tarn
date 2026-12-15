// Playback strategies measured against each other before Tarn's agent was written.
// swiftc -O bench/harness.swift -o /tmp/harness ; harness <mode> <video> [layers] [stillScale]
import AppKit
import AVFoundation
import SwiftUI
import VideoToolbox

let args = CommandLine.arguments
let mode = args[1]
let url = URL(fileURLWithPath: args[2])
let layerCount = args.count > 3 ? Int(args[3])! : 1
let stillScale = args.count > 4 ? Double(args[4])! : 1.0

func say(_ s: String) { print(s); fflush(stdout) }

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return Double(info.phys_footprint) / 1_048_576
}

/// Feeds samples from the file, over and over, with ever-increasing timestamps.
final class LoopReader {
    let asset: AVURLAsset
    let track: AVAssetTrack
    let settings: [String: Any]?
    var reader: AVAssetReader!
    var output: AVAssetReaderTrackOutput!
    var offset = CMTime.zero
    let length: CMTime
    init(settings: [String: Any]?) {
        asset = AVURLAsset(url: url)
        self.settings = settings
        let sem = DispatchSemaphore(value: 0)
        var t: AVAssetTrack!
        var d = CMTime.zero
        let a = asset
        Task.detached { t = try! await a.loadTracks(withMediaType: .video)[0]; d = try! await t.load(.timeRange).duration; sem.signal() }
        sem.wait()
        track = t; length = d
        open()
    }
    func open() {
        reader = try! AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.startReading()
    }
    func next() -> CMSampleBuffer {
        while true {
            if let s = output.copyNextSampleBuffer() {
                if CMSampleBufferGetNumSamples(s) == 0 { continue }
                var timing = CMSampleTimingInfo()
                CMSampleBufferGetSampleTimingInfo(s, at: 0, timingInfoOut: &timing)
                timing.presentationTimeStamp = timing.presentationTimeStamp + offset
                if timing.decodeTimeStamp.isValid { timing.decodeTimeStamp = timing.decodeTimeStamp + offset }
                var out: CMSampleBuffer?
                CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &out)
                return out!
            }
            offset = offset + length
            open()
        }
    }
}

final class Harness: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var player: AVQueuePlayer?
    var looper: AVPlayerLooper?
    var feed: LoopReader?
    var layers: [CALayer] = []
    let queue = DispatchQueue(label: "feed", qos: .userInitiated)
    var timebase: CMTimebase!
    var keep: Any?

    func applicationDidFinishLaunching(_ n: Notification) {
        say(String(format: "launched %.1f MB", footprintMB()))
        if mode == "swiftui" { return swiftUIResidue() }
        let frame = NSScreen.main!.frame
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        let view = NSView(frame: frame); view.wantsLayer = true
        window.contentView = view
        let root = view.layer!
        root.backgroundColor = .black
        // Several layers side by side stand in for several displays.
        let w = root.bounds.width / CGFloat(layerCount)
        for i in 0..<layerCount {
            let l: CALayer
            switch mode {
            case "window": l = CALayer()
            case "avplayer", "deep", "composition": l = AVPlayerLayer()
            default: l = AVSampleBufferDisplayLayer()
            }
            l.frame = CGRect(x: CGFloat(i) * w, y: 0, width: w, height: root.bounds.height)
            (l as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
            (l as? AVSampleBufferDisplayLayer)?.videoGravity = .resizeAspectFill
            root.addSublayer(l); layers.append(l)
        }
        window.orderFrontRegardless()
        switch mode {
        case "avplayer", "deep": startPlayer()
        case "composition": startComposition()
        case "vt": startVT()
        case "compressed": startCompressed()
        case "decoded": startDecoded()
        default: break
        }
        if let secs = ProcessInfo.processInfo.environment["REPORT"].flatMap(Double.init), let l = layers[0] as? AVSampleBufferDisplayLayer {
            say("window \(window.windowNumber)")
            DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
                l.sampleBufferRenderer.loadVideoPerformanceMetrics { m in
                    say("frames \(m?.totalNumberOfFrames ?? -1) dropped \(m?.numberOfDroppedFrames ?? -1) corrupted \(m?.numberOfCorruptedFrames ?? -1) optimized \(m?.numberOfFramesDisplayedUsingOptimizedCompositing ?? -1) status \(l.sampleBufferRenderer.status.rawValue)")
                }
            }
        }
        if mode == "deep" { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.deepPause() } }
        Timer.scheduledTimer(withTimeInterval: 9, repeats: false) { _ in say(String(format: "t+9 %.1f MB", footprintMB())) }
    }

    func startPlayer() {
        let p = AVQueuePlayer()
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        item.preferredForwardBufferDuration = 1
        p.isMuted = true
        p.preventsDisplaySleepDuringVideoPlayback = false
        p.automaticallyWaitsToMinimizeStalling = false
        looper = AVPlayerLooper(player: p, templateItem: item)
        layers.forEach { ($0 as! AVPlayerLayer).player = p }
        p.play(); player = p
    }

    /// One long item that repeats the clip, instead of AVPlayerLooper's queue of copies.
    func startComposition() {
        let reader = LoopReader(settings: nil)
        let c = AVMutableComposition()
        let t = c.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        for _ in 0..<500 { try! t.insertTimeRange(CMTimeRange(start: .zero, duration: reader.length), of: reader.track, at: c.duration) }
        let p = AVPlayer(playerItem: AVPlayerItem(asset: c))
        p.currentItem!.preferredForwardBufferDuration = 1
        p.isMuted = true; p.preventsDisplaySleepDuringVideoPlayback = false
        p.automaticallyWaitsToMinimizeStalling = false
        layers.forEach { ($0 as! AVPlayerLayer).player = p }
        p.play(); keep = p
    }

    var session: VTDecompressionSession?
    /// The hardware decoder driven directly: one frame decoded per frame shown, a couple ahead.
    func startVT() {
        makeTimebase(); feed = LoopReader(settings: nil)
        let ahead = Double(ProcessInfo.processInfo.environment["AHEAD"] ?? "2")!
        let fps = 1 / (feed!.track.minFrameDuration.seconds)
        queue.async { self.stepVT(ahead: ahead / fps) }
    }
    func stepVT(ahead: Double) {
        var last = keep as? Double ?? -1
        autoreleasepool {
            let now = CMTimebaseGetTime(timebase).seconds
            while last < now + ahead {
                let s = feed!.next()
                let pts = CMSampleBufferGetPresentationTimeStamp(s)
                if session == nil {
                    let attrs: [CFString: Any] = [
                        kCVPixelBufferPixelFormatTypeKey: ["8": kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarVideoRange, "10": kCVPixelFormatType_Lossless_420YpCbCr10PackedBiPlanarVideoRange][ProcessInfo.processInfo.environment["LOSSLESS"] ?? ""] ?? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
                        kCVPixelBufferPoolMinimumBufferCountKey: 1]
                    VTDecompressionSessionCreate(allocator: nil, formatDescription: CMSampleBufferGetFormatDescription(s)!, decoderSpecification: nil, imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
                    VTSessionSetProperty(session!, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
                }
                VTDecompressionSessionDecodeFrame(session!, sampleBuffer: s, flags: [], infoFlagsOut: nil) { [layers] status, _, image, _, _ in
                    guard let image else { return }
                    var fmt: CMVideoFormatDescription?
                    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &fmt)
                    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
                    var out: CMSampleBuffer?
                    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: fmt!, sampleTiming: &timing, sampleBufferOut: &out)
                    for l in layers { (l as! AVSampleBufferDisplayLayer).sampleBufferRenderer.enqueue(out!) }
                }
                last = pts.seconds
            }
            keep = last
        }
        // Wake once per frame, exactly when the queue has room again.
        let wait = max(0.001, last - ahead - CMTimebaseGetTime(timebase).seconds + 0.001)
        queue.asyncAfter(deadline: .now() + wait) { self.stepVT(ahead: ahead) }
    }

    func makeTimebase() {
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        CMTimebaseSetTime(timebase, time: .zero); CMTimebaseSetRate(timebase, rate: 1)
        layers.forEach { ($0 as! AVSampleBufferDisplayLayer).controlTimebase = timebase }
    }

    /// Compressed samples go straight to each layer; the layer decodes.
    func startCompressed() {
        makeTimebase(); feed = LoopReader(settings: nil)
        pump(ahead: 0.5, every: 0.25)
    }
    /// One decode here, the same frame handed to every layer.
    func startDecoded() {
        makeTimebase()
        feed = LoopReader(settings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        pump(ahead: 0.10, every: 0.033)
    }
    func pump(ahead: Double, every: Double) {
        queue.async { [self] in
            autoreleasepool {
                let now = CMTimebaseGetTime(timebase).seconds
                var last = keep as? Double ?? -1
                while last < now + ahead {
                    let s = feed!.next()
                    last = CMSampleBufferGetPresentationTimeStamp(s).seconds
                    for l in layers { (l as! AVSampleBufferDisplayLayer).sampleBufferRenderer.enqueue(s) }
                }
                keep = last
            }
            queue.asyncAfter(deadline: .now() + every) { self.pump(ahead: ahead, every: every) }
        }
    }

    /// Replaces the player with a still and frees everything behind it.
    func deepPause() {
        let time = player!.currentTime()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        let px = window.frame.width * window.backingScaleFactor * stillScale
        generator.maximumSize = CGSize(width: px, height: 0)
        generator.generateCGImageAsynchronously(for: time) { image, _, _ in
            DispatchQueue.main.async { [self] in
                let still = CALayer()
                still.frame = window.contentView!.layer!.bounds
                still.contentsGravity = .resizeAspectFill
                if stillScale > 0.05 { still.contents = image }
                window.contentView!.layer!.addSublayer(still)
                layers.forEach { ($0 as! AVPlayerLayer).player = nil; $0.removeFromSuperlayer() }
                layers = []
                looper?.disableLooping(); looper = nil
                player?.removeAllItems(); player = nil
                say("deep paused")
            }
        }
    }

    /// What SwiftUI leaves behind after a panel has been opened once and closed.
    func swiftUIResidue() {
        struct Panel: View {
            var body: some View {
                ScrollView {
                    LazyVGrid(columns: [GridItem(), GridItem()]) {
                        ForEach(0..<12) { i in
                            VStack { Image(systemName: "photo").resizable().frame(height: 90); Text("Wallpaper \(i)"); Toggle("On", isOn: .constant(true)); Button("Use") {} }
                        }
                    }
                }.frame(width: 360, height: 560).background(.regularMaterial)
            }
        }
        // Far outside every display, so nothing appears on screen.
        var w: NSWindow? = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 360, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
        w!.isReleasedWhenClosed = false
        w!.contentView = NSHostingView(rootView: Panel())
        w!.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            say(String(format: "panel open %.1f MB", footprintMB()))
            w!.contentView = nil; w!.close(); w = nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { say(String(format: "panel closed %.1f MB", footprintMB())) }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let harness = Harness()
app.delegate = harness
app.run()
