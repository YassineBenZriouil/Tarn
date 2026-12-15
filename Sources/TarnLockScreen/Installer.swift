import Foundation
import os
import TarnCore

private let log = Logger(subsystem: "com.ybz.tarn", category: "lockscreen")

/// Puts a video on the lock screen by listing it as an Aerial and choosing it, and undoes that.
/// Every path hangs off `system` and `home`, so tests work on copies.
struct Installer: Sendable {
    /// Points where a test can make a change fail.
    enum Step: CaseIterable, Sendable { case backedUp, videoPlaced, previewPlaced, catalogWritten, recordWritten, choiceWritten, restarted }

    /// macOS's com.apple.wallpaper folder.
    let system: URL
    /// Tarn's own folder.
    let home: URL
    let restartService: @Sendable () async -> Void
    /// Seconds macOS needs to come back before its files can be checked.
    let settle: TimeInterval
    var preview: @Sendable (URL) async throws -> Data = Preview.png
    var lockTimeout: TimeInterval = 60
    var checkpoint: @Sendable (Step) throws -> Void = { _ in }

    var catalogURL: URL { system.appendingPathComponent("aerials/manifest/entries.json") }
    var choiceURL: URL { system.appendingPathComponent("Store/Index.plist") }
    var backups: URL { home.appendingPathComponent("Backups", isDirectory: true) }
    var recordURL: URL { backups.appendingPathComponent("before-tarn.plist") }
    func videoURL(_ assetID: String) -> URL { system.appendingPathComponent("aerials/videos/\(assetID).mov") }
    func previewURL(_ assetID: String) -> URL { system.appendingPathComponent("aerials/thumbnails/\(assetID).png") }

    // MARK: - Reading

    var isAvailable: Bool { exists(catalogURL) && exists(choiceURL) }

    var installedVideoID: UUID? {
        guard let selected = try? choice().selectedAssetIDs, !selected.isEmpty else { return nil }
        let recorded = InstallRecord(contentsOf: recordURL)?.assetIDs ?? []
        // The large catalog is read only if Tarn's note doesn't already answer.
        let id = selected.first(where: recorded.contains)
            ?? (try? catalog().tarnAssetIDs).flatMap { listed in selected.first(where: listed.contains) }
        return id.flatMap(UUID.init(uuidString:))
    }

    // MARK: - Changing

    func install(_ video: VideoItem, animate: Bool) async throws {
        let lock = try await FileLock(home.appendingPathComponent(".lockscreen.lock"), timeout: lockTimeout)
        defer { withExtendedLifetime(lock) {} }
        guard exists(catalogURL) else { throw LockScreenError.aerialsMissing }
        guard exists(choiceURL) else { throw LockScreenError.choiceMissing }
        let source = home.appendingPathComponent("Videos/\(video.fileName)")
        guard exists(source) else { throw LockScreenError.videoMissing(video.name) }

        let id = video.id.uuidString
        let old = InstallRecord(contentsOf: recordURL)
        let owned = try ownedAssetIDs(old).union([id])
        let original = try choice().entryWithoutTarn(owned: owned, saved: old?.original)

        try await undoingOnFailure(marker: id) { changes, restarted in
            try backUp()
            try checkpoint(.backedUp)
            try await placeFiles(source, id: id, changes: &changes)
            try list(video, id: id, changes: &changes)
            try checkpoint(.catalogWritten)
            let record = InstallRecord(assetIDs: [id] + owned.subtracting([id]).sorted(), original: original)
            try changes.write(record.encoded(), to: recordURL)
            try checkpoint(.recordWritten)
            try select(id, animate: animate, original: original, changes: &changes)
            try checkpoint(.choiceWritten)

            restarted = true
            await restart()
            try checkpoint(.restarted)
            if try !isInstalled(id, animate: animate) {
                // macOS saved its old state while quitting. Once more, now that it's back.
                log.notice("The choice didn't stick; applying it again")
                try list(video, id: id, changes: &changes)
                try select(id, animate: animate, original: original, changes: &changes)
                await restart()
                guard try isInstalled(id, animate: animate) else { throw LockScreenError.didNotStick }
            }
        }

        // It worked: only now let go of the previous video.
        let finished = InstallRecord(assetIDs: [id], original: original)
        if (try? replaceFile(recordURL, with: finished.encoded())) != nil {
            for other in owned where other != id { removeFiles(other) }
        }
    }

    func remove() async throws {
        let lock = try await FileLock(home.appendingPathComponent(".lockscreen.lock"), timeout: lockTimeout)
        defer { withExtendedLifetime(lock) {} }
        let record = InstallRecord(contentsOf: recordURL)
        let owned = try ownedAssetIDs(record)

        try await undoingOnFailure(marker: nil) { changes, restarted in
            let listed = exists(catalogURL) ? try catalog().mentionsTarn : false
            guard try listed || isSelected(owned) else { return }
            try backUp()
            try checkpoint(.backedUp)
            if listed {
                var catalog = try catalog()
                catalog.removeTarn()
                try changes.write(catalog.encoded(), to: catalogURL)
            }
            try checkpoint(.catalogWritten)
            try putBack(record, owned: owned, changes: &changes)
            try checkpoint(.choiceWritten)

            restarted = true
            await restart()
            try checkpoint(.restarted)
            if try isSelected(owned) {
                log.notice("macOS wrote Tarn's choice back; restoring again")
                try putBack(record, owned: owned, changes: &changes)
                await restart()
                guard try !isSelected(owned) else { throw LockScreenError.couldNotRestore }
            }
        }
        owned.forEach(removeFiles)
        try? FileManager.default.removeItem(at: recordURL)
    }

    /// macOS replaces its Aerials list when it downloads an update, which drops Tarn's entry.
    func repairIfNeeded(library: [VideoItem], state: TarnState) async throws {
        guard let wanted = state.lockScreenVideoID, let video = library.first(where: { $0.id == wanted }) else { return }
        let id = wanted.uuidString
        guard exists(catalogURL), !isListed(id) else { return }

        let lock = try await FileLock(home.appendingPathComponent(".lockscreen.lock"), timeout: lockTimeout)
        defer { withExtendedLifetime(lock) {} }
        // `state` may be older than a change that just finished: Tarn's note says what's installed.
        guard InstallRecord(contentsOf: recordURL)?.assetIDs.first == id, exists(catalogURL), !isListed(id) else { return }
        let source = home.appendingPathComponent("Videos/\(video.fileName)")
        guard exists(source) || exists(videoURL(id)) else { return }

        try await undoingOnFailure(marker: id) { changes, _ in
            try backUp()
            try checkpoint(.backedUp)
            try await placeFiles(source, id: id, changes: &changes)
            try list(video, id: id, changes: &changes)
            try checkpoint(.catalogWritten)
        }
        log.notice("Put Tarn's video back in macOS's Aerials list")
        await restartService()
    }

    // MARK: - Steps

    /// Runs `work`; if it throws, both macOS files and Tarn's note are put back and added files deleted.
    /// `marker` is the asset that shows a file still holds Tarn's change after macOS rewrote it.
    private func undoingOnFailure(marker: String?, _ work: (inout Changes, inout Bool) async throws -> Void) async throws {
        var changes = Changes()
        var restarted = false
        do {
            try await work(&changes, &restarted)
        } catch {
            log.error("Undoing a lock screen change: \(error.localizedDescription, privacy: .public)")
            let complete = changes.undo { url, data in
                guard let marker else { return false }
                if url == catalogURL { return (try? AerialsCatalog(data))?.tarnAssetIDs.contains(marker) == true }
                return (try? WallpaperChoice(data))?.selectedAssetIDs.contains(marker) == true
            }
            if restarted { await restartService() }
            guard complete else { throw LockScreenError.couldNotRollBack(backups.path) }
            throw error
        }
    }

    private func restart() async {
        await restartService()
        try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
    }

    private func placeFiles(_ source: URL, id: String, changes: inout Changes) async throws {
        let files = FileManager.default
        let video = videoURL(id), picture = previewURL(id)
        for folder in [video, picture].map({ $0.deletingLastPathComponent() }) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        if !exists(video) {
            do {
                // A hard link shares the library file's data: no extra disk space.
                try files.linkItem(at: source, to: video)
                changes.add(video)
            } catch {
                // On another disk. Copied under a temporary name, so macOS never sees half a video.
                let partial = video.deletingLastPathComponent().appendingPathComponent(".tarn-\(id).partial")
                try? files.removeItem(at: partial)
                defer { try? files.removeItem(at: partial) }
                try files.copyItem(at: source, to: partial)
                try files.moveItem(at: partial, to: video)
                changes.add(video)
            }
        }
        try checkpoint(.videoPlaced)
        if !exists(picture) {
            let data = try await preview(video)
            try data.write(to: picture, options: .atomic)
            changes.add(picture)
        }
        try checkpoint(.previewPlaced)
    }

    private func list(_ video: VideoItem, id: String, changes: inout Changes) throws {
        var catalog = try catalog()
        catalog.setTarn(assetID: id, name: video.name, video: videoURL(id), preview: previewURL(id))
        try changes.write(catalog.encoded(), to: catalogURL)
    }

    private func select(_ id: String, animate: Bool, original: Any?, changes: inout Changes) throws {
        var choice = try choice()
        try choice.select(id, animate: animate, original: original)
        try changes.write(choice.encoded(), to: choiceURL)
    }

    private func putBack(_ record: InstallRecord?, owned: Set<String>, changes: inout Changes) throws {
        guard try isSelected(owned) else { return }
        var choice = try choice()
        choice.setEntry(choice.entryWithoutTarn(owned: owned, saved: record?.original))
        try changes.write(choice.encoded(), to: choiceURL)
    }

    private func removeFiles(_ assetID: String) {
        // System Settings keeps its own picture of each subcategory next to the assets'.
        for url in [videoURL(assetID), previewURL(assetID), previewURL(AerialsCatalog.subcategoryID), previewURL(AerialsCatalog.categoryID)] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Keeps the five latest copies of each macOS file.
    private func backUp() throws {
        let files = FileManager.default
        try files.createDirectory(at: backups, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
            .replacingOccurrences(of: ":", with: "-")
        for (prefix, source) in [("entries-", catalogURL), ("Index-", choiceURL)] where exists(source) {
            let name = "\(prefix)\(stamp)-\(UUID().uuidString.prefix(4)).\(source.pathExtension)"
            try files.copyItem(at: source, to: backups.appendingPathComponent(name))
            let copies = try files.contentsOfDirectory(atPath: backups.path).filter { $0.hasPrefix(prefix) }.sorted()
            for old in copies.dropLast(5) { try? files.removeItem(at: backups.appendingPathComponent(old)) }
        }
    }

    // MARK: - Checks

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func catalog() throws -> AerialsCatalog { try AerialsCatalog(Data(contentsOf: catalogURL)) }
    private func choice() throws -> WallpaperChoice { try WallpaperChoice(Data(contentsOf: choiceURL)) }

    /// Only well-formed ids: they become file names that get deleted.
    private func ownedAssetIDs(_ record: InstallRecord?) throws -> Set<String> {
        let listed = exists(catalogURL) ? try catalog().tarnAssetIDs : []
        return Set((listed + (record?.assetIDs ?? [])).filter { UUID(uuidString: $0) != nil })
    }

    private func isSelected(_ owned: Set<String>) throws -> Bool {
        guard exists(choiceURL) else { return false }
        return try !owned.isDisjoint(with: choice().selectedAssetIDs)
    }

    private func isInstalled(_ id: String, animate: Bool) throws -> Bool {
        try choice().selects(id, animate: animate) && catalog().tarnAssetIDs.contains(id)
    }

    /// The cheap check: two file lookups and a byte search, no parsing.
    private func isListed(_ id: String) -> Bool {
        guard exists(videoURL(id)), exists(previewURL(id)),
              let data = try? Data(contentsOf: catalogURL, options: .mappedIfSafe) else { return false }
        return data.range(of: Data(id.utf8)) != nil
    }
}
