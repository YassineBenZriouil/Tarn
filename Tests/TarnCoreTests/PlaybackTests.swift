import CoreMedia
import XCTest
@testable import TarnCore

final class PlaybackTests: XCTestCase {
    private func t(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 30) }

    func testFramesComeOutInShowingOrder() {
        // Shown 0 1 2 3 4, stored 0 4 2 1 3, with decode times two frames early.
        var reorder = PlaybackReorder<Int64>()
        var shown: [Int64] = []
        for (index, time) in [Int64(0), 4, 2, 1, 3].enumerated() {
            reorder.add(time, at: t(time))
            shown += reorder.release(decodedThrough: t(Int64(index) - 2))
        }
        XCTAssertEqual(shown, [0, 1, 2])
        XCTAssertEqual(reorder.drain(), [3, 4])
        XCTAssertEqual(reorder.count, 0)
    }

    func testWithoutReorderingEveryFrameIsReleasedAtOnce() {
        var reorder = PlaybackReorder<Int>()
        reorder.add(1, at: t(1))
        XCTAssertEqual(reorder.release(decodedThrough: .invalid), [1])
        reorder.add(2, at: t(2))
        XCTAssertEqual(reorder.release(decodedThrough: t(2)), [2])
    }

    func testPassesFollowEachOtherWithoutAGapWhenTheVideoDoesNotStartAtZero() {
        var timeline = PlaybackTimeline()
        for pass in 0..<3 {
            for frame in [Int64(10), 13, 11, 12] {
                timeline.note(t(frame), duration: t(1))
                XCTAssertEqual(timeline.time(forClip: t(frame)), t(Int64(pass) * 4 + frame - 10))
            }
            XCTAssertTrue(timeline.beginNextPass())
        }
    }

    func testResumingMidPassKeepsTheLengthOfTheLoop() {
        var timeline = PlaybackTimeline()
        (0..<4).forEach { timeline.note(t($0), duration: t(1)) }
        _ = timeline.beginNextPass()
        timeline.resume(clip: t(2), at: t(50))
        XCTAssertEqual(timeline.time(forClip: t(2)), t(50))
        (2..<4).forEach { timeline.note(t($0), duration: t(1)) }
        _ = timeline.beginNextPass()
        XCTAssertEqual(timeline.time(forClip: t(0)), t(52))
    }

    func testATrimmedVideoLoopsFromWhereItsEditBegins() {
        var timeline = PlaybackTimeline(earliest: t(0))
        // Stored from five frames before the edit; frame 3 is stored before 0, 1 and 2.
        for frame in [Int64(-5), -1, 3, 0, 1, 2] { timeline.note(t(frame), duration: t(1)) }
        XCTAssertEqual(timeline.time(forClip: t(0)), t(0))
        XCTAssertTrue(timeline.beginNextPass())
        XCTAssertEqual(timeline.time(forClip: t(0)), t(4))
    }

    func testAnEmptyPassCannotRepeat() {
        var timeline = PlaybackTimeline()
        XCTAssertFalse(timeline.beginNextPass())
        timeline.note(t(0), duration: t(1))
        XCTAssertTrue(timeline.beginNextPass())
        XCTAssertFalse(timeline.beginNextPass())
    }

    func testStatusSaysWhyItIsNotPlaying() {
        var now = PlaybackSituation(hasWallpaper: true, isPausedByPerson: false, blockReason: nil, isVisible: true)
        XCTAssertEqual(now.activity, .playing)
        XCTAssertNil(now.reason)
        now.isVisible = false
        XCTAssertEqual(now.activity, .resting)
        now.blockReason = "On battery"
        XCTAssertEqual(now.activity, .paused)
        XCTAssertEqual(now.reason, "On battery")
        now.isPausedByPerson = true
        XCTAssertEqual(now.reason, "Paused by you")
        now.hasWallpaper = false
        XCTAssertEqual(now.activity, .empty)
    }
}
