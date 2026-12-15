import Foundation

/// Every file Tarn owns. `root` can be moved with TARN_HOME, so tests and snapshots never
/// touch the real library.
public enum Paths {
    public static let root: URL = {
        if let custom = ProcessInfo.processInfo.environment["TARN_HOME"], !custom.isEmpty {
            return directory(URL(fileURLWithPath: custom, isDirectory: true))
        }
        return directory(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tarn", isDirectory: true))
    }()
    public static let videos = directory(root.appendingPathComponent("Videos", isDirectory: true))
    public static let thumbnails = directory(root.appendingPathComponent("Thumbnails", isDirectory: true))
    public static let backups = directory(root.appendingPathComponent("Backups", isDirectory: true))
    public static let library = root.appendingPathComponent("library.json")
    public static let state = root.appendingPathComponent("state.json")
    public static let status = root.appendingPathComponent("status.json")

    private static func directory(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
