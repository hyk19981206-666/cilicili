import Foundation
import XCTest

@testable import bili

final class PortraitWatchedVideoStoreTests: XCTestCase {
    func testCapEvictsLeastRecentlyWatchedEvenAfterReplay() {
        var index = PortraitWatchedIndex()
        for n in 0..<100_000 { index.touch("BV\(n)") }
        index.touch("BV0")
        index.touch("BV100000")
        XCTAssertEqual(index.ids.count, 100_000)
        XCTAssertTrue(index.ids.contains("BV0"))
        XCTAssertFalse(index.ids.contains("BV1"))
        XCTAssertEqual(index.orderedIDs.first, "BV2")
    }

    @MainActor func testIdentitySwitchDuringLoadAndPrivateMode() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PortraitWatchedVideoStore(directory: directory)
        store.select(mid: 1, guest: false, incognito: false)
        let first = store.generation
        store.record(" BVx ", generation: first)
        store.record("BVX", generation: first)
        XCTAssertEqual(store.ids, ["BVx", "BVX"])
        store.select(mid: 2, guest: false, incognito: false)
        XCTAssertTrue(store.ids.isEmpty)
        store.record("late", generation: first)
        store.record("B", generation: store.generation)
        store.select(mid: 2, guest: true, incognito: false)
        store.record("G", generation: store.generation)
        store.flush()
        await store.ready()
        XCTAssertEqual(store.ids, ["G"])
        store.select(mid: 1, guest: false, incognito: true)
        store.record("private", generation: store.generation)
        XCTAssertTrue(store.ids.isEmpty)
        XCTAssertTrue(store.isPrivate)
        let reopened = PortraitWatchedVideoStore(directory: directory)
        let identities: [(Int?, Bool, [String])] = [(1, false, ["BVx", "BVX"]), (2, false, ["B"]), (nil, true, ["G"])]
        for (mid, guest, ids) in identities {
            reopened.select(mid: mid, guest: guest, incognito: false)
            await reopened.ready()
            XCTAssertEqual(reopened.ids, Set(ids))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 3)
    }

    @MainActor func testClearRejectsDelayedRecordingAndRacingLoad() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PortraitWatchedVideoStore(directory: directory)
        store.select(mid: 7, guest: false, incognito: false)
        let before = store.generation
        store.record("A", generation: before)
        await store.ready()
        store.clear()
        store.record("late", generation: before)
        store.select(mid: 8, guest: false, incognito: false)
        store.select(mid: 7, guest: false, incognito: false)
        store.clear()
        await store.ready()
        XCTAssertEqual(store.count, 0)
        let reopened = PortraitWatchedVideoStore(directory: directory)
        reopened.select(mid: 7, guest: false, incognito: false)
        await reopened.ready()
        XCTAssertTrue(reopened.ids.isEmpty)
    }
}
