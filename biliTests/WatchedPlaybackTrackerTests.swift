import XCTest

@testable import bili

final class WatchedPlaybackTrackerTests: XCTestCase {
    func testOnlyActiveVerticalVideoImpressionsOutsideDailyPicksAndPrivateModeCount() {
        func records(
            paging: Bool = true, active: Bool = true, origin: PortraitFeedOrigin = .homeRecommendation,
            video: Bool = true, incognito: Bool = false
        ) -> Bool {
            PortraitWatchImpressionPolicy.shouldRecord(
                allowsVerticalPaging: paging, isPresentationActive: active, origin: origin,
                isVideo: video, isPrivate: incognito)
        }
        XCTAssertTrue(records())
        XCTAssertTrue(records(origin: .explicitSelection))
        XCTAssertTrue(records(origin: .uploaderSubmissions))
        XCTAssertFalse(records(paging: false))
        XCTAssertFalse(records(active: false))
        XCTAssertFalse(records(origin: .dailyPicks))
        XCTAssertFalse(records(video: false))
        XCTAssertFalse(records(incognito: true))
    }
}
