import ImageIO
import XCTest
import TarnCore
@testable import TarnLockScreen

final class LockScreenTests: XCTestCase {
    private func state(_ video: VideoItem?) -> TarnState {
        var state = TarnState()
        state.lockScreenVideoID = video?.id
        return state
    }

    private func assertThrows(_ expected: LockScreenError? = nil, _ work: () async throws -> Void, line: UInt = #line) async {
        do { try await work(); XCTFail("Should have thrown", line: line) } catch {
            if let expected { XCTAssertEqual(error as? LockScreenError, expected, line: line) }
        }
    }

    // MARK: Round trip

    func testRoundTripRestoresBothFiles() async throws {
        let linked: [String: Any] = ["Type": "linked", "Linked": Fixture.slot("both")]
        let idleOnly: [String: Any] = ["Type": "idle", "Idle": Fixture.slot("idle")]
        for entry in [Fixture.entry(desktop: "one", idle: "two"), linked, idleOnly, nil] as [[String: Any]?] {
            for animate in [true, false] {
                let f = try Fixture(entry: entry)
                let (catalog, choice, names) = (try f.catalog(), try f.choice(), Set(try f.systemFiles().keys))
                let video = try f.video("Waves")

                try await f.installer.install(video, animate: animate)
                XCTAssertEqual(f.installer.installedVideoID, video.id)
                XCTAssertNotEqual(try f.choice(), choice)
                XCTAssertEqual(f.restarts, 1)

                try await f.installer.remove()
                XCTAssertNil(f.installer.installedVideoID)
                XCTAssertEqual(try f.catalog(), catalog)
                XCTAssertEqual(try f.choice(), choice)
                XCTAssertEqual(Set(try f.systemFiles().keys), names)
                XCTAssertFalse(FileManager.default.fileExists(atPath: f.installer.recordURL.path))
            }
        }
    }

    func testInstallChangesOnlyTarnsParts() async throws {
        let f = try Fixture()
        let (catalog, choice) = (try f.catalog(), try f.choice())
        let video = try f.video("Waves")
        try await f.installer.install(video, animate: true)

        let after = try f.catalog()
        for key in catalog.allKeys where !["assets", "categories"].contains(key as! String) {
            XCTAssertEqual(after[key] as? NSObject, catalog[key] as? NSObject)
        }
        let assets = try XCTUnwrap(after["assets"] as? [NSDictionary])
        XCTAssertEqual(Array(assets.dropLast()), catalog["assets"] as? [NSDictionary])
        XCTAssertEqual(Array((after["categories"] as! [NSDictionary]).dropLast()), catalog["categories"] as? [NSDictionary])
        XCTAssertEqual(assets.last?["id"] as? String, video.id.uuidString)
        XCTAssertTrue((assets.last?["shotID"] as? String)?.hasPrefix("TARN_") == true)

        for key in choice.allKeys where key as! String != "AllSpacesAndDisplays" {
            XCTAssertEqual(try f.choice()[key] as? NSObject, choice[key] as? NSObject)
        }
    }

    func testVideoIsHardLinkedAndPreviewIsAPNG() async throws {
        let f = try Fixture()
        f.installer.preview = Preview.png
        let video = try f.video("Real")
        let source = f.home.appendingPathComponent("Videos/\(video.fileName)")
        try FileManager.default.removeItem(at: source)
        try await Fixture.movie(at: source)
        try await f.installer.install(video, animate: true)

        let id = video.id.uuidString
        let inode = { (url: URL) in try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int }
        XCTAssertEqual(try inode(source), try inode(f.installer.videoURL(id)))
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(f.installer.previewURL(id) as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(image) as String?, "public.png")
    }

    func testKeepsFormatPermissionsAndFiveBackups() async throws {
        let f = try Fixture(format: .xml)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.installer.choiceURL.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: f.installer.catalogURL.path)
        let first = try Data(contentsOf: f.installer.choiceURL)
        let video = try f.video("Waves")
        try await f.installer.install(video, animate: true)
        let indexBackups = { try FileManager.default.contentsOfDirectory(atPath: f.installer.backups.path).filter { $0.hasPrefix("Index-") } }
        XCTAssertEqual(try Data(contentsOf: f.installer.backups.appendingPathComponent(try XCTUnwrap(indexBackups().first))), first)
        for _ in 0..<7 { try await f.installer.install(video, animate: true) }

        let mode = { (url: URL) in try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        XCTAssertEqual(try mode(f.installer.choiceURL), 0o600)
        XCTAssertEqual(try mode(f.installer.catalogURL), 0o640)
        XCTAssertTrue(try Data(contentsOf: f.installer.choiceURL).starts(with: Data("<?xml".utf8)))
        let names = try FileManager.default.contentsOfDirectory(atPath: f.installer.backups.path)
        XCTAssertEqual(names.filter { $0.hasPrefix("Index-") }.count, 5)
        XCTAssertEqual(names.filter { $0.hasPrefix("entries-") }.count, 5)
    }

    // MARK: The person's choice

    func testWithoutAnimationTheWallpaperStays() async throws {
        let f = try Fixture()
        let desktop = try f.entry()?["Desktop"] as? NSDictionary
        try await f.installer.install(try f.video("Waves"), animate: false)
        XCTAssertEqual(try f.entry()?["Desktop"] as? NSDictionary, desktop)
        XCTAssertEqual(try f.entry()?["Type"] as? String, "individual")
    }

    func testSwitchingAndReinstallingKeepTheFirstOriginal() async throws {
        let f = try Fixture()
        let (catalog, choice) = (try f.catalog(), try f.choice())
        let (a, b) = (try f.video("A"), try f.video("B"))
        try await f.installer.install(a, animate: true)
        try await f.installer.install(a, animate: false)
        try await f.installer.install(b, animate: true)
        try await f.installer.install(b, animate: true)
        XCTAssertEqual(f.installer.installedVideoID, b.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.installer.videoURL(a.id.uuidString).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.installer.previewURL(a.id.uuidString).path))
        try await f.installer.remove()
        XCTAssertEqual(try f.catalog(), catalog)
        XCTAssertEqual(try f.choice(), choice)
    }

    func testDatesUpdatedByMacOSDoNotCountAsAChange() async throws {
        let f = try Fixture()
        let choice = try f.choice()
        try await f.installer.install(try f.video("Waves"), animate: false)
        try f.setEntry { entry in
            for name in ["Desktop", "Idle"] {
                var slot = entry[name] as! [String: Any]
                slot["LastUse"] = Date()
                entry[name] = slot
            }
        }
        try await f.installer.remove()
        XCTAssertEqual(try f.choice(), choice)
    }

    func testAnotherChoiceMadeSinceIsLeftAlone() async throws {
        let f = try Fixture()
        let catalog = try f.catalog()
        try await f.installer.install(try f.video("Waves"), animate: true)
        try f.setEntry { $0 = Fixture.entry(desktop: "new", idle: "new") }
        let changed = try Data(contentsOf: f.installer.choiceURL)
        XCTAssertNil(f.installer.installedVideoID)
        try await f.installer.remove()
        XCTAssertEqual(try Data(contentsOf: f.installer.choiceURL), changed)
        XCTAssertEqual(try f.catalog(), catalog)
    }

    func testOnlyTheWallpaperChangedSince() async throws {
        let f = try Fixture()
        try await f.installer.install(try f.video("Waves"), animate: true)
        try f.setEntry { $0["Desktop"] = Fixture.slot("new") }
        // Switching videos must not lose it either.
        try await f.installer.install(try f.video("Other"), animate: true)
        try await f.installer.remove()
        XCTAssertEqual(try f.entry(), Fixture.entry(desktop: "new", idle: "two") as NSDictionary)
    }

    // MARK: Failures

    func testEveryFailedStepOfAFirstInstallIsUndone() async throws {
        for step in Installer.Step.allCases {
            let f = try Fixture()
            let before = try f.systemFiles()
            let video = try f.video("Waves")
            f.installer.checkpoint = { if $0 == step { throw Fixture.Failure() } }
            await assertThrows { try await f.installer.install(video, animate: true) }
            XCTAssertEqual(try f.systemFiles(), before, "\(step)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: f.installer.recordURL.path), "\(step)")
        }
    }

    func testFailedSwitchOrRemovalKeepsTheInstalledVideo() async throws {
        for step in Installer.Step.allCases {
            let f = try Fixture()
            let choice = try f.choice()
            let (a, b) = (try f.video("A"), try f.video("B"))
            try await f.installer.install(a, animate: true)
            let (before, record) = (try f.systemFiles(), try Data(contentsOf: f.installer.recordURL))
            let good = f.installer
            f.installer.checkpoint = { if $0 == step { throw Fixture.Failure() } }
            await assertThrows { try await f.installer.install(b, animate: true) }
            XCTAssertEqual(try f.systemFiles(), before, "\(step)")
            XCTAssertEqual(try Data(contentsOf: f.installer.recordURL), record, "\(step)")
            if [.backedUp, .catalogWritten, .choiceWritten, .restarted].contains(step) {
                await assertThrows { try await f.installer.remove() }
                XCTAssertEqual(try f.systemFiles(), before, "\(step)")
            }
            XCTAssertEqual(good.installedVideoID, a.id)
            try await good.remove()
            XCTAssertEqual(try f.choice(), choice)
        }
    }

    func testUnwritableStoreIsUndone() async throws {
        let f = try Fixture()
        let before = try f.systemFiles()
        let video = try f.video("Waves")
        let store = f.installer.choiceURL.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store)
        await assertThrows { try await f.installer.install(video, animate: true) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store)
        XCTAssertEqual(try f.systemFiles(), before)
    }

    func testAppliedAgainWhenMacOSWritesItsOldStateOnce() async throws {
        let f = try Fixture()
        let choice = try f.choice()
        let old = try Data(contentsOf: f.installer.choiceURL)
        let video = try f.video("Waves")
        f.onRestart = { if $0 == 1 { try old.write(to: f.installer.choiceURL) } }
        try await f.installer.install(video, animate: true)
        XCTAssertEqual(f.restarts, 2)
        XCTAssertEqual(f.installer.installedVideoID, video.id)

        let ours = try Data(contentsOf: f.installer.choiceURL)
        f.onRestart = { if $0 == 3 { try ours.write(to: f.installer.choiceURL) } }
        try await f.installer.remove()
        XCTAssertEqual(f.restarts, 4)
        XCTAssertEqual(try f.choice(), choice)
    }

    func testClearErrorWhenMacOSNeverKeepsTheChoice() async throws {
        let f = try Fixture()
        let before = try f.systemFiles()
        let video = try f.video("Waves")
        f.onRestart = { _ in try before["Store/Index.plist"]!.write(to: f.installer.choiceURL) }
        await assertThrows(.didNotStick) { try await f.installer.install(video, animate: true) }
        XCTAssertEqual(try f.systemFiles(), before)
        XCTAssertNil(f.installer.installedVideoID)
    }

    func testMissingOrUnknownFiles() async throws {
        let f = try Fixture()
        let video = try f.video("Waves")
        XCTAssertTrue(f.installer.isAvailable)

        try Data(#"{"assets": {"changed": "shape"}, "categories": []}"#.utf8).write(to: f.installer.catalogURL)
        let before = try f.systemFiles()
        await assertThrows(.unreadable("entries.json")) { try await f.installer.install(video, animate: true) }
        XCTAssertEqual(try f.systemFiles(), before)

        try FileManager.default.removeItem(at: f.installer.catalogURL)
        XCTAssertFalse(f.installer.isAvailable)
        await assertThrows(.aerialsMissing) { try await f.installer.install(video, animate: true) }
        try await f.installer.remove()

        let g = try Fixture()
        await assertThrows(.videoMissing("Waves")) { try await g.installer.install(video, animate: true) }
        try FileManager.default.removeItem(at: g.installer.choiceURL)
        let other = try g.video("Other")
        await assertThrows(.choiceMissing) { try await g.installer.install(other, animate: true) }
        XCTAssertNil(g.installer.installedVideoID)
        try await g.installer.remove()
        XCTAssertEqual(g.restarts, 0)
    }

    func testRemoveWorksWhenMacOSDroppedTheCatalogEntry() async throws {
        let f = try Fixture()
        let (choice, names) = (try f.choice(), Set(try f.systemFiles().keys))
        let fresh = try Data(contentsOf: f.installer.catalogURL)
        let video = try f.video("Waves")
        try await f.installer.install(video, animate: true)
        try fresh.write(to: f.installer.catalogURL)
        XCTAssertEqual(f.installer.installedVideoID, video.id)
        try await f.installer.remove()
        XCTAssertEqual(try f.choice(), choice)
        XCTAssertEqual(try Data(contentsOf: f.installer.catalogURL), fresh)
        XCTAssertEqual(Set(try f.systemFiles().keys), names)
    }

    // MARK: Repair

    func testRepairRestoresTheEntryButNeverTheChoice() async throws {
        let f = try Fixture()
        let fresh = try Data(contentsOf: f.installer.catalogURL)
        let video = try f.video("Waves")
        try await f.installer.install(video, animate: true)
        let installed = try f.catalog()
        try f.setEntry { $0 = Fixture.entry(desktop: "new", idle: "new") }
        let choice = try Data(contentsOf: f.installer.choiceURL)

        try await f.installer.repairIfNeeded(library: [video], state: state(video))
        XCTAssertEqual(f.restarts, 1, "Nothing was wrong")

        try fresh.write(to: f.installer.catalogURL)
        try FileManager.default.removeItem(at: f.installer.videoURL(video.id.uuidString))
        try await f.installer.repairIfNeeded(library: [video], state: state(nil))
        XCTAssertEqual(try Data(contentsOf: f.installer.catalogURL), fresh)

        try await f.installer.repairIfNeeded(library: [video], state: state(video))
        XCTAssertEqual(try f.catalog(), installed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.installer.videoURL(video.id.uuidString).path))
        XCTAssertEqual(try Data(contentsOf: f.installer.choiceURL), choice)
        XCTAssertEqual(f.restarts, 2)
    }

    func testRepairWithAnOldStateAfterRemovalDoesNothing() async throws {
        let f = try Fixture()
        let video = try f.video("Waves")
        try await f.installer.install(video, animate: true)
        try await f.installer.remove()
        let before = try f.systemFiles()
        try await f.installer.repairIfNeeded(library: [video], state: state(video))
        XCTAssertEqual(try f.systemFiles(), before)
    }

    // MARK: Two processes

    func testConcurrentChangesTakeTurns() async throws {
        let f = try Fixture()
        let (catalog, choice) = (try f.catalog(), try f.choice())
        let videos = try (0..<6).map { try f.video("\($0)") }
        let installer = f.installer
        try await withThrowingTaskGroup(of: Void.self) { group in
            for video in videos { group.addTask { try await installer.install(video, animate: true) } }
            try await group.waitForAll()
        }
        let left = try f.systemFiles().keys.filter { $0.hasPrefix("aerials/videos/") }
        XCTAssertEqual(left, ["aerials/videos/\(try XCTUnwrap(installer.installedVideoID).uuidString).mov"])
        try await installer.remove()
        XCTAssertEqual(try f.catalog(), catalog)
        XCTAssertEqual(try f.choice(), choice)
    }

    func testBusyWhileAnotherProcessHoldsTheLock() async throws {
        let f = try Fixture()
        let video = try f.video("Waves")
        f.installer.lockTimeout = 0.1
        let held = try await FileLock(f.home.appendingPathComponent(".lockscreen.lock"), timeout: 1)
        await assertThrows(.busy) { try await f.installer.install(video, animate: true) }
        withExtendedLifetime(held) {}
    }

    // MARK: Real files

    /// Runs only with TARN_REAL_COPY set to a folder holding copies of macOS's real files.
    func testRoundTripOnCopiesOfRealFiles() async throws {
        guard let path = ProcessInfo.processInfo.environment["TARN_REAL_COPY"] else { throw XCTSkip("TARN_REAL_COPY isn't set") }
        for animate in [true, false] {
            let f = try Fixture()
            for file in [f.installer.catalogURL, f.installer.choiceURL] {
                let relative = file.path.replacingOccurrences(of: f.system.path + "/", with: "")
                try FileManager.default.removeItem(at: file)
                try FileManager.default.copyItem(at: URL(fileURLWithPath: path).appendingPathComponent(relative), to: file)
            }
            let (catalog, choice, bytes) = (try f.catalog(), try f.choice(), try f.systemFiles())
            let (a, b) = (try f.video("A"), try f.video("B"))
            try await f.installer.install(a, animate: animate)
            try await f.installer.install(b, animate: animate)
            XCTAssertEqual(f.installer.installedVideoID, b.id)
            XCTAssertEqual((try f.catalog()["assets"] as! [Any]).count, (catalog["assets"] as! [Any]).count + 1)
            try await f.installer.remove()
            XCTAssertEqual(try f.catalog(), catalog)
            XCTAssertEqual(try f.choice(), choice)
            for (name, data) in bytes { print("REAL animate=\(animate) \(name) byte-identical:", try f.systemFiles()[name] == data) }
        }
    }
}
