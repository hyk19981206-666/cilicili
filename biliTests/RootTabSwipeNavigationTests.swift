import UIKit
import XCTest

@testable import bili

@MainActor final class RootTabSwipeNavigationTests: XCTestCase {
    func testCanonicalOrderAndBoundaries() {
        let visible: [AppTab] = [.mine, .search, .home, .live, .dynamic]
        let tabs = RootTabSwipePolicy.available(visible: visible, displayed: visible)
        XCTAssertEqual(tabs, [.home, .dynamic, .mine])
        func target(_ tab: AppTab, _ dx: CGFloat, _ dy: CGFloat = 0) -> AppTab? {
            RootTabSwipePolicy.target(from: tab, tabs: tabs, velocity: CGPoint(x: dx, y: dy))
        }
        XCTAssertNil(target(.home, 200))
        XCTAssertEqual(target(.home, -200), .dynamic)
        XCTAssertEqual(target(.dynamic, 200), .home)
        XCTAssertEqual(target(.dynamic, -200), .mine)
        XCTAssertEqual(target(.mine, 200), .dynamic)
        XCTAssertNil(target(.mine, -200))
        XCTAssertNil(target(.search, 200))
        XCTAssertNil(target(.live, -200))
        XCTAssertNil(target(.dynamic, 125, -100))
        XCTAssertNil(target(.dynamic, -100, 125))
        XCTAssertEqual(target(.dynamic, -126, 100), .mine)
    }

    func testIntersectionSkipsHiddenAndUnmountedTabs() {
        let tabs = RootTabSwipePolicy.available(visible: [.home, .mine], displayed: [.home, .dynamic, .mine])
        XCTAssertEqual(RootTabSwipePolicy.target(from: .home, tabs: tabs, velocity: CGPoint(x: -90, y: 0)), .mine)
        let single = RootTabSwipePolicy.available(visible: [.home, .mine], displayed: [.home, .search])
        XCTAssertEqual(single, [.home])
        XCTAssertNil(RootTabSwipePolicy.target(from: .home, tabs: single, velocity: CGPoint(x: -500, y: 0)))
    }

    func testDistanceFlickReversalAndCancellation() {
        for sign in [CGFloat(-1), CGFloat(1)] {
            func commits(_ distance: CGFloat, _ speed: CGFloat, cancelled: Bool = false) -> Bool {
                RootTabSwipePolicy.shouldCommit(
                    left: sign < 0, distance: sign * distance, speed: sign * speed, width: 400, cancelled: cancelled)
            }
            XCTAssertFalse(commits(99, 379))
            XCTAssertTrue(commits(100, 0))
            XCTAssertTrue(commits(15, 380))
            XCTAssertFalse(commits(120, -180))
            XCTAssertFalse(commits(-5, 400))
            XCTAssertFalse(commits(160, 400, cancelled: true))
        }
    }

    func testRootEligibility() {
        for index in 0...5 {
            XCTAssertEqual(RootTabSwipePolicy.allowsSwipe(
                compactPhone: index != 1, verticalBar: index == 2, atRoot: index != 3,
                searching: index == 4, blocked: index == 5), index == 0)
        }
    }

    func testHorizontalChildrenKeepPriorityEvenAtEdges() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 100))
        scroll.contentSize = CGSize(width: 390, height: 800)
        XCTAssertFalse(RootTabSwipeController.ownsHorizontalDrag(scroll))
        scroll.alwaysBounceHorizontal = true
        XCTAssertTrue(RootTabSwipeController.ownsHorizontalDrag(scroll))
        scroll.alwaysBounceHorizontal = false
        scroll.contentSize = CGSize(width: 800, height: 100)
        scroll.contentOffset.x = 410
        XCTAssertTrue(RootTabSwipeController.ownsHorizontalDrag(scroll))
    }
}
