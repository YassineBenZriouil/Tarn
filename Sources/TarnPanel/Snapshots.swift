import AppKit
import SwiftUI
import TarnCore

/// `--snapshot <dir>`: every page and state, dark and light, drawn offscreen to PNG files. No
/// window is ever shown, and nothing is read from or written to the library.
@MainActor
enum Snapshots {
    static func render(to directory: URL) {
        // Before anything asks where Tarn's files are: never the real library.
        setenv("TARN_HOME", home.path, 1)
        defer { try? FileManager.default.removeItem(at: home) }
        Thumbnail.Loader.loadsImmediately = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (scheme, name) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            for (title, prepare) in scenes {
                let model = fixture()
                prepare(model)
                draw(model, height: title.hasSuffix("-full") ? 900 : PanelLayout.size.height, appearance: NSAppearance(named: name)!, to: directory.appendingPathComponent("\(title)-\(scheme).png"))
            }
        }
    }

    private static let scenes: [(String, (PanelModel) -> Void)] = [
        ("library", { $0.state.lockScreenVideoID = $0.library[0].id }),
        ("library-keyboard", { $0.cursorID = $0.library[3].id }),
        ("library-rename", { $0.renamingID = $0.library[1].id }),
        ("library-delete", { $0.confirmation = .delete($0.library[0]) }),
        ("library-drop", { $0.isDropTargeted = true }),
        ("empty", { $0.library = []; $0.state.wallpaperID = nil; $0.status?.activity = .empty }),
        ("empty-importing", {
            $0.library = []
            $0.state.wallpaperID = nil
            $0.imports.jobs = [job("Coastline at dawn", .converting(0.18))]
        }),
        ("importing", {
            $0.imports.jobs = [
                job("Northern lights over Tromsø, long take from the harbour", .converting(0.42)),
                job("Paper boats", .waiting),
                job("old-phone-clip", .failed(ImportError.unreadable.localizedDescription)),
            ]
            $0.state.isPaused = true
        }),
        ("displays", {
            $0.status?.displays.append(.init(uuid: "B", name: "Studio Display", isMain: false))
            $0.state.displayOverrides = ["B": $0.library[2].id]
            $0.targetDisplay = "B"
            $0.status?.activity = .resting
            $0.status?.reason = "Desktop covered"
        }),
        ("settings", { $0.page = .settings }),
        ("settings-full", { $0.page = .settings; $0.state.lockScreenVideoID = $0.library[0].id }),
        ("settings-lock-screen", {
            $0.page = .settings
            $0.state.lockScreenVideoID = $0.library[0].id
            $0.state.importQuality = .light
            $0.lockScreenWork = .working("Changing the lock screen")
        }),
        ("settings-problems", {
            $0.page = .settings
            $0.lockScreen.isAvailable = { false }
            $0.status?.loginItemError = "macOS didn't allow it. Turn Tarn on in System Settings, General, Login Items."
        }),
        ("settings-lock-error", {
            $0.page = .settings
            $0.lockScreenWork = .failed("macOS didn't keep the new lock screen, so Tarn put everything back. If another wallpaper app is running, quit it and try again.")
        }),
        ("settings-confirm", { $0.page = .settings; $0.confirmation = .lockScreen($0.library[0]) }),
    ]

    // MARK: - Fixture

    private static let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("tarn-snapshot-\(getpid())", isDirectory: true)

    private static func job(_ name: String, _ phase: ImportJob.Phase) -> ImportJob { ImportJob(name: name, source: nil, phase: phase) }

    private static func fixture() -> PanelModel {
        let model = PanelModel(imports: ImportQueue())
        model.isFixture = true
        model.lockScreen = LockScreenAccess(isAvailable: { true }, install: { _, _ in }, remove: {})
        let videos: [(String, Int, Int, Double, Double)] = [
            ("Mountain lake", 3840, 2160, 30, 12), ("Rain on glass", 3840, 2160, 60, 24.4),
            ("Northern lights over Tromsø", 2560, 1440, 30, 65), ("Ink in water", 1920, 1080, 25, 8),
            ("Night train", 3840, 2160, 30, 120), ("Desert wind", 1080, 1920, 30, 15.2), ("Slow tide", 3840, 1600, 24, 31),
        ]
        model.library = videos.enumerated().map { index, video in
            VideoItem(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(index)")!, name: video.0, fileName: "snapshot-\(index).mov", duration: video.4, pixelWidth: video.1,
                      pixelHeight: video.2, frameRate: video.3, quality: .sharp, addedAt: Date(timeIntervalSince1970: 0))
        }
        for (index, video) in model.library.enumerated()
        where !FileManager.default.fileExists(atPath: video.thumbnailURL.path) { FixtureStill.write(index, to: video) }
        model.state.wallpaperID = model.library[0].id
        model.status = AgentStatus(activity: .playing, displays: [.init(uuid: "A", name: "Built-in Retina Display", isMain: true)])
        model.storageUsed = "312 MB"
        return model
    }

    // MARK: - Drawing

    private static func draw(_ model: PanelModel, height: CGFloat, appearance: NSAppearance, to url: URL) {
        let size = CGSize(width: PanelLayout.size.width, height: height)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.backgroundColor = .clear
        window.isOpaque = false
        let host = NSHostingView(rootView: PanelView(model: model))
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // `onAppear` and the lazy grid need a turn of the run loop.
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()

        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// Landscapes drawn from a few colours, so snapshots need no picture files.
private enum FixtureStill {
    private static let palettes: [[UInt32]] = [
        [0x1B2A49, 0xE8A87C, 0x3C4F76, 0x22304F, 0x0F1729], [0x24323D, 0x6B8794, 0x3E5560, 0x2A3B45, 0x16222A],
        [0x06141F, 0x2E8B74, 0x12303A, 0x0B2029, 0x050E14], [0xD9D4CC, 0xF4F1EC, 0x7A8290, 0x474F5F, 0x1E2430],
        [0x0D0F1A, 0x8A4B3C, 0x2A2438, 0x1A1829, 0x0A0B14], [0xF0C48A, 0xF7E3C0, 0xC98A54, 0x9C6238, 0x5E3820],
        [0x8FB3C4, 0xDCE9EE, 0x5E8AA0, 0x3A667E, 0x1E4257],
    ]

    static func write(_ index: Int, to video: VideoItem) {
        let width = video.pixelWidth >= video.pixelHeight ? 640 : 360
        let height = width * video.pixelHeight / video.pixelWidth
        let w = CGFloat(width), h = CGFloat(height)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        let colors = palettes[index % palettes.count].map { NSColor(hex: $0).cgColor }
        if let sky = CGGradient(colorsSpace: nil, colors: [colors[1], colors[0]] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(sky, start: CGPoint(x: 0, y: h * 0.35), end: CGPoint(x: 0, y: h), options: .drawsBeforeStartLocation)
        }
        for layer in 0..<3 {
            let base = h * (0.52 - 0.17 * CGFloat(layer)), phase = CGFloat(index * 7 + layer * 3)
            context.move(to: .zero)
            for x in stride(from: CGFloat(0), through: w, by: 4) {
                let t = x / w * 6 + phase
                let ridge = sin(t) * 0.5 + sin(t * 2.3 + phase) * 0.28 + sin(t * 5.1) * 0.1
                context.addLine(to: CGPoint(x: x, y: base + ridge * h * 0.11))
            }
            context.addLine(to: CGPoint(x: w, y: 0))
            context.closePath()
            context.setFillColor(colors[layer + 2])
            context.fillPath()
        }
        guard let image = context.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9])?
            .write(to: video.thumbnailURL)
    }
}
