import Foundation
import TarnCore

/// An advisory lock on a small file in Tarn's folder, shared by every panel process.
final class FileLock {
    private let descriptor: Int32

    private init(_ descriptor: Int32) { self.descriptor = descriptor }

    /// Waits for the lock. For changes that take milliseconds.
    static func wait(_ name: String) -> FileLock {
        let descriptor = open(path(name), O_CREAT | O_RDWR, 0o600)
        if descriptor >= 0 { flock(descriptor, LOCK_EX) }
        return FileLock(descriptor)
    }

    /// The lock, or nil while another process holds it.
    static func attempt(_ name: String) -> FileLock? {
        let descriptor = open(path(name), O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return FileLock(-1) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        return FileLock(descriptor)
    }

    deinit {
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }

    private static func path(_ name: String) -> String { Paths.root.appendingPathComponent(name).path }
}

extension Store {
    /// Changes the latest library on disk under a lock, so two panels never undo each other.
    @discardableResult
    static func updateLibrary(_ change: (inout [VideoItem]) -> Void) throws -> [VideoItem] {
        let lock = FileLock.wait(".library.lock")
        defer { withExtendedLifetime(lock) {} }
        let old = library()
        var new = old
        change(&new)
        if new != old { try save(library: new) }
        return new
    }
}

/// Imports that failed while no panel was on screen. The next panel shows them once.
struct MissedFailure: Codable, Equatable {
    var name: String
    var message: String

    private static var url: URL { Paths.root.appendingPathComponent("failed-imports.json") }

    static func record(_ failure: MissedFailure) {
        let lock = FileLock.wait(".library.lock")
        defer { withExtendedLifetime(lock) {} }
        let all = Array((read() + [failure]).suffix(5))
        try? JSONEncoder().encode(all).write(to: url, options: .atomic)
        Signal.changed.post()
    }

    static func takeAll() -> [MissedFailure] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let lock = FileLock.wait(".library.lock")
        defer { withExtendedLifetime(lock) {} }
        let all = read()
        try? FileManager.default.removeItem(at: url)
        return all
    }

    private static func read() -> [MissedFailure] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([MissedFailure].self, from: $0) } ?? []
    }
}
