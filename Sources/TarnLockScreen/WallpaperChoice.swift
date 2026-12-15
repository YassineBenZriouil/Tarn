import Foundation

/// macOS's record of the chosen wallpaper and screen saver (Store/Index.plist).
///
/// Its `AllSpacesAndDisplays` entry overrides every Space and display. The `Idle` slot is the
/// screen saver and lock screen, the `Desktop` slot is the wallpaper that animates on the lock
/// screen, and a `Linked` slot stands for both. Tarn changes nothing but that one entry.
struct WallpaperChoice {
    private static let entryKey = "AllSpacesAndDisplays"
    private static let aerialsProvider = "com.apple.wallpaper.choice.aerials"

    private var root: [String: Any]
    private let format: PropertyListSerialization.PropertyListFormat

    init(_ data: Data) throws {
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: &format) as? [String: Any]
        else { throw LockScreenError.unreadable("Index.plist") }
        self.root = root
        self.format = format
    }

    var entry: Any? { root[Self.entryKey] }

    func encoded() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
    }

    /// Every asset the entry points to, the lock screen's first.
    var selectedAssetIDs: [String] {
        guard let entry = entry as? [String: Any] else { return [] }
        return entry.keys.sorted { ($0 == "Idle" ? 0 : 1, $0) < ($1 == "Idle" ? 0 : 1, $1) }
            .flatMap { Self.assetIDs(in: entry[$0]).sorted() }
    }

    /// Whether the entry is what `select` would have made, whatever dates macOS gave it since.
    func selects(_ assetID: String, animate: Bool) -> Bool {
        guard let entry = entry as? [String: Any] else { return false }
        return (animate ? ["Idle", "Desktop"] : ["Idle"]).allSatisfy {
            Self.assetIDs(in: entry[$0] ?? entry["Linked"]).contains(assetID)
        }
    }

    /// Shows the video. Without `animate`, the wallpaper in `original` stays the wallpaper.
    mutating func select(_ assetID: String, animate: Bool, original: Any?) throws {
        let now = Date()
        var new: [String: Any] = [
            "Type": "idle",
            "Idle": try Self.slot(assetID, options: Self.encode(["values": [String: Any]()]), now: now),
        ]
        if animate {
            new["Desktop"] = try Self.slot(assetID, options: "$null", now: now)
        } else if let desktop = Self.slot("Desktop", of: original) {
            new["Desktop"] = desktop
        }
        if new["Desktop"] != nil { new["Type"] = "individual" }
        root[Self.entryKey] = new
    }

    mutating func setEntry(_ entry: Any?) {
        root[Self.entryKey] = entry
    }

    /// The entry as it would be had Tarn never been used: `saved` when the person changed nothing
    /// since, otherwise their own choice with only Tarn's slots put back. An entry without Tarn
    /// in it is returned as it is.
    func entryWithoutTarn(owned: Set<String>, saved: Any?) -> Any? {
        guard let current = entry as? [String: Any] else { return entry }
        let slots = current.keys.filter { current[$0] is [String: Any] }
        let ours = slots.filter { !Self.assetIDs(in: current[$0]).isDisjoint(with: owned) }
        guard !ours.isEmpty else { return current }
        let others = slots.filter { !ours.contains($0) }
        if others.allSatisfy({ Self.sameContent(current[$0], Self.slot($0, of: saved)) }) { return saved }

        var merged = current
        for name in ours { merged[name] = Self.slot(name, of: saved) }
        switch (merged["Desktop"] != nil, merged["Idle"] != nil) {
        case (true, true): merged["Type"] = "individual"
        case (true, false): merged["Type"] = "desktop"
        case (false, true): merged["Type"] = "idle"
        case (false, false): break
        }
        return merged
    }

    // MARK: - Helpers

    private static func slot(_ name: String, of entry: Any?) -> Any? {
        let entry = entry as? [String: Any]
        return entry?[name] ?? entry?["Linked"]
    }

    /// macOS keeps updating a slot's dates, so only what it shows counts.
    private static func sameContent(_ a: Any?, _ b: Any?) -> Bool {
        guard let a = (a as? [String: Any])?["Content"], let b = (b as? [String: Any])?["Content"] else { return false }
        return (a as AnyObject).isEqual(b)
    }

    private static func slot(_ assetID: String, options: Any, now: Date) throws -> [String: Any] {
        let choice: [String: Any] = [
            "Provider": aerialsProvider,
            "Files": [Any](),
            "Configuration": try encode(["assetID": assetID]),
        ]
        let content: [String: Any] = ["Choices": [choice], "Shuffle": "$null", "EncodedOptionValues": options]
        return ["LastSet": now, "LastUse": now, "Content": content]
    }

    /// Every `assetID` in a value, including inside embedded property lists.
    private static func assetIDs(in value: Any?) -> Set<String> {
        switch value {
        case let dictionary as [String: Any]:
            var ids = dictionary.values.reduce(into: Set<String>()) { $0.formUnion(assetIDs(in: $1)) }
            if let id = dictionary["assetID"] as? String { ids.insert(id) }
            return ids
        case let array as [Any]:
            return array.reduce(into: []) { $0.formUnion(assetIDs(in: $1)) }
        case let data as Data where data.starts(with: Array("bplist".utf8)):
            return assetIDs(in: try? PropertyListSerialization.propertyList(from: data, format: nil))
        default:
            return []
        }
    }

    private static func encode(_ value: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }
}
