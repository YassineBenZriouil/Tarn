import Foundation
import TarnCore

/// The lock screen and screen saver. The only entry point; everything else in this module is internal.
public enum LockScreen {
    /// False until macOS has set up its Aerials (System Settings › Wallpaper opened once).
    public static var isAvailable: Bool { installer.isAvailable }

    /// The video Tarn has on the lock screen according to macOS's own files.
    public static var installedVideoID: UUID? { installer.installedVideoID }

    /// Backs up, installs, restarts macOS's wallpaper service and verifies. Throws a LocalizedError.
    public static func install(_ video: VideoItem, animate: Bool) async throws {
        try await finishing { try await installer.install(video, animate: animate) }
    }

    /// Puts back exactly what was there before Tarn.
    public static func remove() async throws {
        try await finishing { try await installer.remove() }
    }

    /// Re-adds Tarn's entry if a macOS update dropped it. Cheap when nothing is wrong.
    public static func repairIfNeeded(library: [VideoItem], state: TarnState) async {
        try? await finishing { try await installer.repairIfNeeded(library: library, state: state) }
    }

    /// Detached, so cancelling the caller never stops a change halfway.
    private static func finishing(_ work: @escaping @Sendable () async throws -> Void) async throws {
        try await Task.detached(priority: .userInitiated, operation: work).value
    }

    /// With TARN_HOME set, macOS's files are looked for inside it and nothing is restarted, so
    /// tests and snapshots can't reach the real ones.
    private static let installer: Installer = {
        if let custom = ProcessInfo.processInfo.environment["TARN_HOME"], !custom.isEmpty {
            return Installer(system: Paths.root.appendingPathComponent("com.apple.wallpaper", isDirectory: true),
                             home: Paths.root, restartService: {}, settle: 0)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Installer(system: support.appendingPathComponent("com.apple.wallpaper", isDirectory: true),
                         home: Paths.root, restartService: WallpaperService.restart, settle: 1.5)
    }()
}

enum LockScreenError: LocalizedError, Equatable {
    case aerialsMissing
    case choiceMissing
    case unreadable(String)
    case videoMissing(String)
    case previewFailed
    case busy
    case didNotStick
    case couldNotRestore
    case couldNotRollBack(String)

    var errorDescription: String? {
        switch self {
        case .aerialsMissing:
            return "macOS hasn't set up its Aerials yet. Open System Settings › Wallpaper once, then try again."
        case .choiceMissing:
            return "macOS's wallpaper settings weren't found. Open System Settings › Wallpaper once, then try again."
        case .unreadable(let file):
            return "Tarn doesn't recognise macOS's wallpaper file \(file), so it left it alone."
        case .videoMissing(let name):
            return "The video file for “\(name)” is missing. Import it again, then try again."
        case .previewFailed:
            return "Tarn couldn't make a preview picture of this video."
        case .busy:
            return "Tarn is still changing the lock screen. Try again in a moment."
        case .didNotStick:
            return "macOS didn't keep the new lock screen, so Tarn put everything back. If another wallpaper app is running, quit it and try again."
        case .couldNotRestore:
            return "macOS kept Tarn's lock screen. If another wallpaper app is running, quit it and try again, or choose a wallpaper in System Settings."
        case .couldNotRollBack(let folder):
            return "Something went wrong and macOS's wallpaper files couldn't be put back. Copies from before the change are in \(folder)."
        }
    }
}
