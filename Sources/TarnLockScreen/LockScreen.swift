import Foundation
import TarnCore

/// The lock screen and screen saver. The only entry point; everything else in this module is internal.
public enum LockScreen {
    /// False until macOS has set up its Aerials (System Settings › Wallpaper opened once).
    public static var isAvailable: Bool { false }
    /// The video Tarn has on the lock screen according to macOS's own files.
    public static var installedVideoID: UUID? { nil }
    /// Backs up, installs, restarts macOS's wallpaper service and verifies. Throws a LocalizedError.
    public static func install(_ video: VideoItem, animate: Bool) async throws {}
    /// Puts back exactly what was there before Tarn.
    public static func remove() async throws {}
    /// Re-adds Tarn's entry if a macOS update dropped it. Cheap when nothing is wrong.
    public static func repairIfNeeded(library: [VideoItem], state: TarnState) async {}
}
