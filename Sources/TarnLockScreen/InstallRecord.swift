import Foundation

/// Tarn's own note of what it installed and what was there before. It exists exactly while Tarn
/// is on the lock screen.
struct InstallRecord {
    /// Tarn's assets, the current one first. More than one only while switching videos.
    var assetIDs: [String]
    /// The `AllSpacesAndDisplays` entry Tarn replaced; nil if there was none.
    var original: Any?

    init(assetIDs: [String], original: Any?) {
        self.assetIDs = assetIDs
        self.original = original
    }

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let assetIDs = root["assetIDs"] as? [String], !assetIDs.isEmpty
        else { return nil }
        self.init(assetIDs: assetIDs, original: root["original"])
    }

    func encoded() throws -> Data {
        var root: [String: Any] = ["assetIDs": assetIDs]
        root["original"] = original
        return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }
}
