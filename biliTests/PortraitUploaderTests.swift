import UIKit
import XCTest

@testable import bili

@MainActor final class PortraitUploaderTests: XCTestCase {
    private let owner = VideoOwner(mid: 42, name: "投稿测试", face: nil)

    private func video(_ id: String, owner: VideoOwner? = nil) -> VideoItem {
        VideoItem(
            bvid: id, aid: 1, title: id, pic: nil, desc: nil, duration: 60, pubdate: nil,
            owner: owner, stat: nil, cid: 7, pages: nil,
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
    }

    func testSpaceEntryScopesInitialSectionBadgeAndPlayback() {
        let ordinary = UploaderSpaceEntry.standard
        let swipe = UploaderSpaceEntry.portraitSwipe(currentBVID: "BV2")
        XCTAssertEqual(ordinary.initialSection, .home)
        XCTAssertNil(ordinary.highlightedBVID)
        XCTAssertFalse(ordinary.opensSubmissionFeed)
        XCTAssertEqual(swipe.initialSection, .videos)
        XCTAssertEqual(swipe.highlightedBVID, "BV2")
        XCTAssertTrue(swipe.opensSubmissionFeed)
    }

    func testUploaderSwipeRequiresActivePagingCurrentVideoAndValidOwner() {
        let start = video("BV1", owner: owner)
        let feed = PortraitFeedSession(startVideo: start, candidates: [start], source: nil)
        XCTAssertEqual(feed.uploaderRoute(for: start), PortraitUploaderRoute(owner: owner, currentBVID: "BV1"))
        XCTAssertNil(feed.uploaderRoute(for: video("BV2", owner: owner)))
        XCTAssertNil(feed.uploaderRoute(for: video("BV1")))
        for mid in [0, -1] {
            XCTAssertNil(feed.uploaderRoute(for: video("BV1", owner: VideoOwner(mid: mid, name: "", face: nil))))
        }
        feed.endPresentation()
        XCTAssertNil(feed.uploaderRoute(for: start))
        let single = PortraitFeedSession(
            startVideo: start, candidates: [start], source: nil, allowsVerticalPaging: false)
        XCTAssertNil(single.uploaderRoute(for: start))
    }

    func testSubmissionRoutePreservesNeighborsAndBlocksRecursiveSpaceAndRelatedVideos() throws {
        let dependencies = AppDependencies()
        let model = UploaderViewModel(seedOwner: owner, api: dependencies.api)
        let selected = video("BV2")
        model.videos = [video("BV1"), selected, video("BV3"), selected]
        let route = try XCTUnwrap(model.makeSubmissionFeedRoute(startingAt: selected))
        let session = route.session
        XCTAssertEqual(route.startVideo.owner, owner)
        XCTAssertEqual(session.currentVideo?.bvid, selected.bvid)
        XCTAssertEqual(session.neighbor(.previous)?.bvid, "BV1")
        XCTAssertEqual(session.neighbor(.next)?.bvid, "BV3")
        XCTAssertTrue(session.items.allSatisfy { $0.owner == owner })
        XCTAssertTrue(session.allowsVerticalPaging)
        XCTAssertFalse(session.verticalOnlyFilter)
        XCTAssertTrue(session.isUploaderSubmissions)
        XCTAssertEqual(session.activeStreamSource, .uploaderSubmissions)
        XCTAssertNil(session.uploaderRoute(for: route.startVideo))
        model.videos = [selected]
        let single = try XCTUnwrap(model.makeSubmissionFeedRoute(startingAt: selected)).session
        single.appendRelatedVideosIfNeeded([video("BVRelated")], for: selected.bvid)
        single.synchronizeCurrentVideo(video("BVUnrelated"))
        XCTAssertEqual(single.items.map(\.bvid), [selected.bvid])
        XCTAssertTrue(PortraitFeedSession.defaultProviders(
            startBVID: selected.bvid, opensFromSourceList: false, streamKind: .uploaderSubmissions,
            api: dependencies.api, libraryStore: dependencies.libraryStore).isEmpty)
    }

    func testProviderAdvancesCursorDeduplicatesAndStopsAtLastPage() async throws {
        let old = UploaderVideoPageCursor(aid: "2", next: 3)
        let next = UploaderVideoPageCursor(aid: "3", next: 4)
        let overlap = video("BV1")
        let second = video("BV2")
        let third = video("BV3", owner: owner)
        var pages: [Int] = []
        var cursors: [UploaderVideoPageCursor?] = []
        let provider = UploaderSubmissionPageProvider(owner: owner, loadedPage: 2, cursor: old, hasMore: true) {
            page, cursor in
            pages.append(page)
            cursors.append(cursor)
            return UploaderVideoPageResult(
                videos: page == 3 ? [overlap, second, second] : [second, third],
                totalCount: nil, hasMore: page == 3, nextCursor: page == 3 ? next : nil)
        }
        let first = try await provider.nextPortraitFeedPage(excluding: ["BV1"])
        XCTAssertEqual(first, .videos([second.fillingMissingOwner(owner)]))
        let last = try await provider.nextPortraitFeedPage(excluding: ["BV1", "BV2"])
        XCTAssertEqual(last, .videos([third]))
        let end = try await provider.nextPortraitFeedPage(excluding: [])
        XCTAssertEqual(end, .exhausted)
        XCTAssertEqual(pages, [3, 4])
        XCTAssertEqual(cursors, [old, next])
    }

    func testProviderRetriesSamePageAndEndsWithoutFallback() async {
        let seed = video("BV1", owner: owner)
        let next = video("BV2")
        var pages: [Int] = []
        let provider = UploaderSubmissionPageProvider(owner: owner, loadedPage: 1, cursor: nil, hasMore: true) {
            page, _ in
            pages.append(page)
            if pages.count == 1 { throw URLError(.timedOut) }
            if page == 2 {
                return UploaderVideoPageResult(videos: [seed], totalCount: nil, hasMore: true, nextCursor: nil)
            }
            return UploaderVideoPageResult(videos: [seed, next, next], totalCount: 2, hasMore: false, nextCursor: nil)
        }
        let session = PortraitFeedSession(
            startVideo: seed, candidates: [seed], source: nil, providers: [provider], streamKind: .uploaderSubmissions)
        session.loadMoreIfNeeded()
        await waitForLoad(session)
        XCTAssertNotNil(session.loadMoreErrorMessage)
        session.loadMoreIfNeeded(force: true)
        await waitForLoad(session)
        XCTAssertEqual(session.items.map(\.bvid), ["BV1", "BV2"])
        XCTAssertEqual(session.neighbor(.next)?.owner, owner)
        XCTAssertFalse(session.canLoadMore)
        XCTAssertEqual(pages, [2, 2, 3])
    }

    private func waitForLoad(_ session: PortraitFeedSession) async {
        for _ in 0..<2_000 {
            if !session.isLoadingMore { return }
            await Task.yield()
        }
        XCTFail("投稿分页未结束")
    }

    func testProviderStopsOnEmptyStalledOrInvalidatedResults() async throws {
        let seed = video("BV1")
        let cursor = UploaderVideoPageCursor(aid: "1", next: 1)
        let results: [UploaderVideoPageResult?] = [
            nil,
            UploaderVideoPageResult(videos: [], totalCount: nil, hasMore: true, nextCursor: nil),
            UploaderVideoPageResult(videos: [seed], totalCount: nil, hasMore: true, nextCursor: cursor),
        ]
        for result in results {
            var calls = 0
            let provider = UploaderSubmissionPageProvider(owner: owner, loadedPage: 1, cursor: cursor, hasMore: true) {
                _, _ in
                calls += 1
                return result
            }
            for _ in 0..<2 {
                let page = try await provider.nextPortraitFeedPage(excluding: ["BV1"])
                XCTAssertEqual(page, .exhausted)
            }
            XCTAssertEqual(calls, 1)
        }
    }

    func testUploaderCoverWaitsForCompletedReturnAndPreservesPlaybackIntent() async {
        let dependencies = AppDependencies()
        let coordinator = ActivePlaybackCoordinator.shared
        defer { coordinator.stopActivePlayback() }
        for playing in [true, false] {
            let model = VideoDetailViewModel(
                seedVideo: video("BV1", owner: owner), api: dependencies.api, libraryStore: dependencies.libraryStore,
                sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService,
                playbackOptions: .performanceTest)
            let engine = PlayerLifecycleEngineSpy(isPlaying: playing)
            let player = PlayerStateViewModel(
                videoURL: nil, audioURL: nil, title: "投稿返回", referer: "https://www.bilibili.com", engine: engine)
            let surface = VideoSurfaceContainerView()
            defer { withExtendedLifetime(surface) {} }
            player.attachSurface(surface, prefersNativePlaybackControls: false)
            coordinator.activate(player)
            player.setPlaybackIntent(playing)
            model.stablePlayerViewModel = player
            model.suspendForPortraitUploader()
            XCTAssertFalse(player.wantsAutoplay)
            XCTAssertEqual(engine.temporaryAudioSuppressionValues.last, true)
            XCTAssertGreaterThan(engine.pauseCallCount, 0)
            XCTAssertEqual(player.pendingNavigationResumeState()?.shouldResumePlayback, playing)
            await model.resumePlaybackAfterCoveredNavigationIfNeeded()
            XCTAssertTrue(model.isCoveredByPortraitUploader)
            XCTAssertEqual(engine.playCallCount, 0)
            await model.resumeAfterPortraitUploader()
            XCTAssertFalse(model.isCoveredByPortraitUploader)
            XCTAssertEqual(engine.temporaryAudioSuppressionValues.last, false)
            XCTAssertEqual(player.wantsAutoplay, playing)
            XCTAssertEqual(engine.playCallCount, playing ? 1 : 0)
            XCTAssertEqual(engine.seekCallCount, 0)
            model.stopPlaybackForDeallocation()
        }
    }
}
