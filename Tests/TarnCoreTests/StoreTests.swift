import XCTest
@testable import TarnCore

final class StoreTests: XCTestCase {
    func testOlderStateFileKeepsDefaultsForMissingFields() throws {
        let state = try JSONDecoder().decode(TarnState.self, from: Data(#"{"isPaused":true}"#.utf8))
        XCTAssertTrue(state.isPaused)
        XCTAssertTrue(state.pauseInLowPower)
        XCTAssertEqual(state.importQuality, .sharp)
    }

    func testStateSurvivesARoundTrip() throws {
        var state = TarnState()
        state.wallpaperID = UUID()
        state.displayOverrides = ["A": UUID()]
        state.importQuality = .light
        XCTAssertEqual(try JSONDecoder().decode(TarnState.self, from: JSONEncoder().encode(state)), state)
    }

    func testADisplaysOwnChoiceWinsOverTheSharedOne() {
        var state = TarnState()
        let shared = UUID(), own = UUID()
        state.wallpaperID = shared
        state.displayOverrides = ["B": own]
        XCTAssertEqual(state.videoID(forDisplay: "A"), shared)
        XCTAssertEqual(state.videoID(forDisplay: "B"), own)
    }
}
