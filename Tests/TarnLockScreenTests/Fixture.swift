import AVFoundation
import XCTest
import TarnCore
@testable import TarnLockScreen

/// A made-up com.apple.wallpaper folder and a Tarn folder in a temporary place.
final class Fixture: @unchecked Sendable {
    struct Failure: Error {}
    static let thirdParty = "com.example.other.wallpaper-extension"

    let base: URL
    var system: URL { base.appendingPathComponent("com.apple.wallpaper") }
    var home: URL { base.appendingPathComponent("Tarn") }
    var installer: Installer
    private(set) var restarts = 0
    /// What macOS does to its files while restarting.
    var onRestart: (Int) throws -> Void = { _ in }

    init(entry: Any? = Fixture.entry(desktop: "one", idle: "two"), format: PropertyListSerialization.PropertyListFormat = .binary) throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("tarn-lock-\(UUID().uuidString)")
        installer = Installer(system: base.appendingPathComponent("com.apple.wallpaper"),
                              home: base.appendingPathComponent("Tarn"), restartService: {}, settle: 0)
        for folder in ["com.apple.wallpaper/Store", "com.apple.wallpaper/aerials/manifest", "com.apple.wallpaper/aerials/videos",
                       "com.apple.wallpaper/aerials/thumbnails", "Tarn/Videos"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try JSONSerialization.data(withJSONObject: Self.catalog).write(to: installer.catalogURL)
        var root: [String: Any] = ["Displays": [String: Any](), "Spaces": ["S1": ["Default": Self.entry(desktop: "a", idle: "b")]],
                                   "SystemDefault": Self.entry(desktop: "c", idle: "d"), "FutureKey": [1, 2.5, true] as [Any]]
        root["AllSpacesAndDisplays"] = entry
        try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0).write(to: installer.choiceURL)
        installer = Installer(system: system, home: home, restartService: { [unowned self] in
            self.restarts += 1
            try? self.onRestart(self.restarts)
        }, settle: 0, preview: { _ in Data("png".utf8) })
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    static let catalog: [String: Any] = [
        "version": 1, "localizationVersion": "27X-1", "initialAssetCount": 4, "futureKey": ["nested": [1.5, false] as [Any]],
        "assets": [
            ["id": "4C108785-A7BA-422E-9C79-B0129F1D5550", "categories": ["APPLE"], "shotID": "TA_L_002", "unknown": 7, "pointsOfInterest": [String: String]()] as [String: Any],
            // LiveWall's entry must survive too.
            ["id": "0B7C8A5E-0000-4000-8000-000000000001", "categories": ["1F5E0A11-1111-4000-8000-000000000001"], "shotID": "LIVEWALL_0B7C8A5E"] as [String: Any],
        ],
        "categories": [["id": "APPLE", "preferredOrder": 0, "subcategories": [[String: Any]]()] as [String: Any],
                       ["id": "1F5E0A11-1111-4000-8000-000000000001"] as [String: Any]],
    ]

    /// Shaped like the entry of a third-party wallpaper extension: its configuration isn't a property list.
    static func slot(_ name: String) -> [String: Any] {
        let options = try! PropertyListSerialization.data(fromPropertyList: ["values": [String: Any]()], format: .binary, options: 0)
        return ["LastSet": Date(timeIntervalSinceReferenceDate: 800_000_000.25), "LastUse": Date(timeIntervalSinceReferenceDate: 800_000_001.5),
                "Content": ["Choices": [["Provider": thirdParty, "Configuration": Data(name.utf8), "Files": [["relative": "file:///videos/\(name).mov"]]] as [String: Any]],
                            "Shuffle": "$null", "EncodedOptionValues": options] as [String: Any]]
    }

    static func entry(desktop: String, idle: String) -> [String: Any] {
        ["Type": "individual", "Desktop": slot(desktop), "Idle": slot(idle)]
    }

    func video(_ name: String) throws -> VideoItem {
        let id = UUID()
        try Data("video \(name)".utf8).write(to: home.appendingPathComponent("Videos/\(id.uuidString).mov"))
        return VideoItem(id: id, name: name, fileName: "\(id.uuidString).mov", duration: 1, pixelWidth: 64, pixelHeight: 64,
                         frameRate: 30, quality: .light, addedAt: Date())
    }

    func catalog() throws -> NSDictionary { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: installer.catalogURL)) as? NSDictionary) }
    func choice() throws -> NSDictionary { try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: installer.choiceURL), format: nil) as? NSDictionary) }
    func entry() throws -> NSDictionary? { try choice()["AllSpacesAndDisplays"] as? NSDictionary }

    func setEntry(_ change: (inout [String: Any]) -> Void) throws {
        var root = try choice() as! [String: Any]
        var entry = root["AllSpacesAndDisplays"] as? [String: Any] ?? [:]
        change(&entry)
        root["AllSpacesAndDisplays"] = entry
        try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0).write(to: installer.choiceURL)
    }

    /// Every file under macOS's folder, with its contents.
    func systemFiles() throws -> [String: Data] { try files(in: system) }
    func files(in folder: URL) throws -> [String: Data] {
        var found: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            let url = folder.appendingPathComponent(path)
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            if !isFolder.boolValue { found[path] = try Data(contentsOf: url) }
        }
        return found
    }

    /// A real one-second movie, for the preview.
    static func movie(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure() }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 128, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}
