import Foundation

enum WallpaperService {
    /// macOS starts these again at once, and they read the Aerials list and the choice afresh.
    @Sendable static func restart() async {
        for name in ["WallpaperAgent", "WallpaperAerialsExtension"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            process.arguments = [name]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                process.terminationHandler = { _ in done.resume() }
                do { try process.run() } catch {
                    process.terminationHandler = nil
                    done.resume()
                }
            }
        }
    }
}
