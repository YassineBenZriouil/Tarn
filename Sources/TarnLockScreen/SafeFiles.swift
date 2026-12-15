import Foundation

/// Replaces a file in one step, keeping its permissions: a reader sees the old or the new one,
/// never half of either.
func replaceFile(_ url: URL, with data: Data) throws {
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    let mode = (attributes?[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644
    let temporary = url.deletingLastPathComponent().appendingPathComponent(".tarn-\(UUID().uuidString).tmp")
    do {
        try data.write(to: temporary)
        guard chmod(temporary.path, mode) == 0, rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    } catch {
        try? FileManager.default.removeItem(at: temporary)
        throw error
    }
}

/// Remembers every file changed or added, to undo all of it if a later step fails.
struct Changes {
    private struct Edit { let url: URL, before: Data?, after: Data? }
    private var edits: [Edit] = []
    private var added: [URL] = []

    var isEmpty: Bool { edits.isEmpty && added.isEmpty }

    mutating func write(_ data: Data?, to url: URL) throws {
        let before = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        guard before != data else { return }
        if let data { try replaceFile(url, with: data) } else { try FileManager.default.removeItem(at: url) }
        edits.append(Edit(url: url, before: before, after: data))
    }

    mutating func add(_ url: URL) { added.append(url) }

    /// Undoes everything, newest first. A file that someone else has changed since is put back
    /// only if `isOurs` says it still holds Tarn's change.
    func undo(isOurs: (URL, Data) -> Bool) -> Bool {
        var complete = true
        var settled = Set<URL>()
        for edit in edits.reversed() where !settled.contains(edit.url) {
            let now = try? Data(contentsOf: edit.url)
            if now != edit.after, let now, !isOurs(edit.url, now) {
                settled.insert(edit.url)
                continue
            }
            do {
                if let before = edit.before { try replaceFile(edit.url, with: before) }
                else if now != nil { try FileManager.default.removeItem(at: edit.url) }
            } catch { complete = false }
        }
        for url in added { try? FileManager.default.removeItem(at: url) }
        return complete
    }
}

/// One change at a time, across the agent and the panel. Released by the system if a process dies.
final class FileLock {
    private let descriptor: Int32

    init(_ url: URL, timeout: TimeInterval) async throws {
        // Close-on-exec: a process started meanwhile must not keep holding the lock.
        descriptor = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let deadline = Date().addingTimeInterval(timeout)
        // Waiting in flock() itself would block a thread of Swift's small shared pool.
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard Date() < deadline else { throw LockScreenError.busy }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    deinit { if descriptor >= 0 { close(descriptor) } }
}
