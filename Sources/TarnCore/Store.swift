import Foundation

/// Reads and writes Tarn's three small JSON files. Writes are atomic, so the other process
/// never sees half a file; each write announces itself with a `Signal`.
public enum Store {
    public static func library() -> [VideoItem] { read([VideoItem].self, Paths.library) ?? [] }
    public static func state() -> TarnState { read(TarnState.self, Paths.state) ?? TarnState() }
    public static func status() -> AgentStatus? { read(AgentStatus.self, Paths.status) }

    public static func save(library: [VideoItem]) throws { try write(library, Paths.library); Signal.changed.post() }
    public static func save(status: AgentStatus) throws { try write(status, Paths.status); Signal.status.post() }

    /// Changes the latest state on disk under a lock, so two processes never undo each other.
    @discardableResult
    public static func updateState(_ change: (inout TarnState) -> Void) throws -> TarnState {
        let lock = open(Paths.root.appendingPathComponent(".state.lock").path, O_CREAT | O_RDWR, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { flock(lock, LOCK_UN); close(lock) } }
        let old = state()
        var new = old
        change(&new)
        guard new != old else { return old }
        try write(new, Paths.state)
        Signal.changed.post()
        return new
    }

    private static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private static func write<T: Encodable>(_ value: T, _ url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
