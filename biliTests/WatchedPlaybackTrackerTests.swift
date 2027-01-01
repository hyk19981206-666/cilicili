import XCTest

@testable import bili

final class WatchedPlaybackTrackerTests: XCTestCase {
    func testThresholdContinuesAcrossSamePlayerAndOnlyFiresOnce() {
        var tracker = WatchedPlaybackTracker()
        for time in [0.0, 1.5, 2.9] {
            XCTAssertFalse(tracker.sample(id: "A", generation: 0, media: time, clock: time, eligible: true))
        }
        XCTAssertTrue(tracker.sample(id: "A", generation: 0, media: 3, clock: 3, eligible: true))
        XCTAssertFalse(tracker.sample(id: "A", generation: 0, media: 6, clock: 6, eligible: true))
    }

    func testShortVideoRequiresNaturalEndWithRealPlayback() {
        for duration in [2.9, 3.0, 3.1] {
            var tracker = WatchedPlaybackTracker()
            XCTAssertFalse(tracker.sample(id: "A", generation: 1, media: 1, clock: 0, eligible: true))
            XCTAssertEqual(tracker.sample(id: "A", generation: 1, media: duration, clock: 3,
                eligible: true, naturalEnd: true, duration: duration), duration < 3)
        }
        var standby = WatchedPlaybackTracker()
        XCTAssertFalse(standby.sample(id: "B", generation: 0, media: 0, clock: 0, eligible: false))
        XCTAssertFalse(standby.sample(id: "B", generation: 0, media: 2, clock: 2, eligible: false,
            naturalEnd: true, duration: 2))
    }

    func testPreloadPauseBufferSeekAndBackgroundDoNotBridgeIntervals() {
        var tracker = WatchedPlaybackTracker()
        let samples: [(Double, Double, Bool)] = [
            (0.0, 0.0, false), (5, 5, false), (6, 6, true), (7, 7, true),
            (8, 7, false), (10, 9, true), (11, 9, true), (12, 80, true),
            (13, 81, true), (14, 81, false), (25, 91, true), (26, 90, true),
        ]
        for (clock, time, active) in samples {
            XCTAssertFalse(tracker.sample(id: "A", generation: 1, media: time, clock: clock, eligible: active))
        }
        XCTAssertEqual(tracker.accumulated, 2)
        XCTAssertTrue(tracker.sample(id: "A", generation: 1, media: 91, clock: 27, eligible: true))
    }

    func testPauseBeforeNaturalEndClosesOnlyThePlayingInterval() {
        var tracker = WatchedPlaybackTracker()
        XCTAssertFalse(tracker.sample(id: "A", generation: 0, media: 0, clock: 0, eligible: true))
        XCTAssertFalse(tracker.sample(id: "A", generation: 0, media: 2, clock: 2, eligible: true, stopped: true))
        XCTAssertFalse(tracker.sample(id: "A", generation: 0, media: 2, clock: 3, eligible: true, stopped: true))
        XCTAssertTrue(tracker.sample(id: "A", generation: 0, media: 2, clock: 3, eligible: true,
            naturalEnd: true, duration: 2))
        XCTAssertEqual(tracker.accumulated, 2)
    }

    func testClearAndBVChangeInvalidatePartialProgress() {
        var tracker = WatchedPlaybackTracker()
        let samples: [(String, Int, Double)] = [("A", 1, 0), ("A", 1, 2), ("A", 2, 3), ("A", 2, 5), ("B", 2, 6)]
        for (id, token, time) in samples {
            XCTAssertFalse(tracker.sample(id: id, generation: token, media: time, clock: time, eligible: true))
        }
        XCTAssertEqual(tracker.accumulated, 0)
    }
}
