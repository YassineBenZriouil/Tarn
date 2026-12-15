import Foundation

/// macOS's list of Aerials (entries.json). Only Tarn's own category and the assets in it are
/// ever added or removed; everything else, known or not, is written back as it was read.
struct AerialsCatalog {
    static let categoryID = "51CF3C06-9C9E-4559-A3C8-61A398C0737B"
    static let subcategoryID = "30DD601A-0E41-4624-9ACD-45F583195AEF"

    private var root: [String: Any]
    private var assets: [[String: Any]]
    private var categories: [[String: Any]]

    init(_ data: Data) throws {
        // A list in an unknown shape must fail here: treating it as empty would erase it.
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = root["assets"] as? [[String: Any]],
              let categories = root["categories"] as? [[String: Any]]
        else { throw LockScreenError.unreadable("entries.json") }
        self.root = root
        self.assets = assets
        self.categories = categories
    }

    var tarnAssetIDs: [String] { assets.filter(Self.isTarn).compactMap { $0["id"] as? String } }

    var mentionsTarn: Bool {
        assets.contains(where: Self.isTarn) || categories.contains { $0["id"] as? String == Self.categoryID }
    }

    mutating func removeTarn() {
        assets.removeAll(where: Self.isTarn)
        categories.removeAll { $0["id"] as? String == Self.categoryID }
    }

    mutating func setTarn(assetID: String, name: String, video: URL, preview: URL) {
        removeTarn()
        let group: [String: Any] = [
            "localizedNameKey": "Tarn",
            "localizedDescriptionKey": "Videos from Tarn",
            "preferredOrder": 0,
            "previewImage": preview.absoluteString,
            "representativeAssetID": assetID,
        ]
        var subcategory = group
        subcategory["id"] = Self.subcategoryID
        var category = group
        category["id"] = Self.categoryID
        category["subcategories"] = [subcategory]
        categories.append(category)

        let shotID = "TARN_\(assetID.prefix(8))"
        assets.append([
            "id": assetID,
            "accessibilityLabel": name,
            "localizedNameKey": name,
            "categories": [Self.categoryID],
            "subcategories": [Self.subcategoryID],
            "includeInShuffle": false,
            "showInTopLevel": true,
            "preferredOrder": 0,
            "pointsOfInterest": ["0": shotID],
            "shotID": shotID,
            "previewImage": preview.absoluteString,
            "url-4K-SDR-240FPS": video.absoluteString,
        ])
    }

    func encoded() throws -> Data {
        var root = root
        root["assets"] = assets
        root["categories"] = categories
        // The same layout macOS ships, so a comparison shows only Tarn's lines.
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    private static func isTarn(_ asset: [String: Any]) -> Bool {
        (asset["categories"] as? [String])?.contains(categoryID) == true
    }
}
