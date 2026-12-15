import AppKit

/// Hidden options for checking playback on a real desktop:
/// `--report <seconds>` prints frame counts that often, and `--rehearse 10:hide,20:show,30:break`
/// plays out being covered and losing the decoder, which can't be done on demand otherwise.
@MainActor
enum Rehearsal {
    private static var timer: Timer?

    static func start(_ arguments: [String], engine: WallpaperEngine) {
        func value(_ option: String) -> String? {
            arguments.firstIndex(of: option).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let launch = Date()
        func say(_ line: String) {
            print(String(format: "%6.1f s  %@", Date().timeIntervalSince(launch), line))
            fflush(stdout)
        }
        if let seconds = value("--report").flatMap(Double.init), seconds > 0 {
            timer = .scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in
                MainActor.assumeIsolated { engine.report { line in DispatchQueue.main.async { say(line) } } }
            }
        }
        guard let script = value("--rehearse") else { return }
        WallpaperWindow.rehearsedVisibility = true
        for step in script.split(separator: ",") {
            let parts = step.split(separator: ":")
            guard parts.count == 2, let seconds = Double(parts[0]) else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                say(String(parts[1]))
                switch parts[1] {
                case "hide": WallpaperWindow.rehearsedVisibility = false
                case "show": WallpaperWindow.rehearsedVisibility = true
                case "break": engine.breakDecoders()
                case "renew": engine.renew()
                default: break
                }
                engine.onChange?()
            }
        }
    }
}
