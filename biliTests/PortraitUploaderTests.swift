import UIKit
import XCTest

@testable import bili

@MainActor final class PortraitUploaderTests: XCTestCase {
    private let owner = VideoOwner(mid: 42, name: "投稿测试", face: nil)

    private func video(_ id: String, owner: VideoOwner? = nil) -> VideoItem {
        VideoItem(
            bvid: id, aid: nil, title: id, pic: nil, desc: nil, duration: 60, pubdate: nil,
            owner: owner, stat: nil, cid: 7, pages: nil,
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
    }

    private func makeModel(_ seed: VideoItem, paging: Bool = true) -> VideoDetailViewModel {
        let dependencies = AppDependencies()
        let model = VideoDetailViewModel(
            seedVideo: seed, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService,
            playbackOptions: .performanceTest)
        let feed = PortraitFeedSession(
            startVideo: seed, candidates: [video("BVBefore"), seed, video("BVAfter")],
            source: nil, providers: [], allowsVerticalPaging: paging)
        VideoDetailViewModelHolder.applyPortraitFeedIfNeeded(
            model, portraitFeed: feed, seedVideo: seed, libraryStore: dependencies.libraryStore)
        return model
    }

    private func attachPlayer(to model: VideoDetailViewModel, playing: Bool) -> PlayerLifecycleEngineSpy {
        let engine = PlayerLifecycleEngineSpy(isPlaying: playing)
        engine.snapshotTime = 17
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "投稿", referer: "https://www.bilibili.com", engine: engine)
        player.setPlaybackIntent(playing)
        model.stablePlayerViewModel = player
        return engine
    }

    func testEntryAndSameVideoReturnKeepPlayerAndPausedOrPlayingState() async throws {
        for playing in [true, false] {
            let start = video("BV2", owner: owner)
            let model = makeModel(start)
            defer { model.stopPlaybackForDeallocation() }
            let outer = try XCTUnwrap(model.portraitFeed)
            let engine = attachPlayer(to: model, playing: playing)
            let player = try XCTUnwrap(model.stablePlayerViewModel)
            let batch = [video("BV1"), video("BV2"), video("BV3"), video("BV2")]
            XCTAssertTrue(model.enterUploaderFeed { page, cursor in
                XCTAssertEqual(page, 1)
                XCTAssertNil(cursor)
                return UploaderVideoPageResult(videos: batch, totalCount: 3, hasMore: false, nextCursor: nil)
            })
            let feed = try XCTUnwrap(model.portraitFeed)
            XCTAssertTrue(model.portraitFeedStack.saved?.session === outer)
            XCTAssertEqual(model.portraitFeedStack.saved?.time, 17)
            XCTAssertFalse(outer.isPresentationActive)
            XCTAssertTrue(model.stablePlayerViewModel === player)
            XCTAssertEqual(feed.currentIndex, 0)
            XCTAssertTrue(feed.isLoadingMore)
            XCTAssertNil(feed.totalCount)
            XCTAssertEqual(model.portraitFeedTopToolbarModel.uploader?.title.suffix, "的更多投稿")
            XCTAssertEqual(model.portraitFeedTopToolbarModel.uploaderName, owner.name)
            XCTAssertFalse(model.portraitFeedTopToolbarModel.showsHomePageSwitcher)
            VideoDetailViewModelHolder.applyPortraitFeedIfNeeded(
                model, portraitFeed: outer, seedVideo: start, libraryStore: model.libraryStore)
            XCTAssertTrue(model.portraitFeed === feed)
            await waitForLoad(feed)
            XCTAssertEqual(feed.items.map(\.bvid), ["BV1", "BV2", "BV3"])
            XCTAssertEqual(feed.currentIndex, 1)
            XCTAssertEqual(feed.totalCount, 3)
            XCTAssertEqual(model.portraitFeedTopToolbarModel.uploader?.title.suffix, "的更多投稿 (2/3)")
            XCTAssertEqual(feed.currentVideo, start)
            XCTAssertEqual(feed.neighbor(.previous)?.bvid, "BV1")
            XCTAssertEqual(feed.neighbor(.next)?.bvid, "BV3")
            XCTAssertTrue(feed.items.allSatisfy { $0.owner == owner })
            XCTAssertFalse(feed.canLoadMore)
            XCTAssertTrue(model.stablePlayerViewModel === player)
            XCTAssertFalse(model.enterUploaderFeed())
            XCTAssertTrue(model.portraitFeed === feed)
            engine.snapshotTime = 29
            XCTAssertTrue(model.handleUploaderFeedBack())
            XCTAssertTrue(model.portraitFeed === outer)
            XCTAssertTrue(outer.isPresentationActive)
            XCTAssertEqual(outer.currentIndex, 1)
            XCTAssertNil(model.portraitFeedStack.saved)
            XCTAssertNil(model.portraitFeedTopToolbarModel.uploaderName)
            XCTAssertTrue(model.portraitFeedTopToolbarModel.showsHomePageSwitcher)
            XCTAssertTrue(model.stablePlayerViewModel === player)
            XCTAssertEqual(model.currentPlaybackResumeTime(), 29)
            XCTAssertEqual(player.wantsAutoplay, playing)
            XCTAssertEqual(engine.prepareCallCount, 0)
            XCTAssertEqual(engine.playCallCount, 0)
            XCTAssertEqual(engine.pauseCallCount, 0)
            XCTAssertEqual(engine.seekCallCount, 0)
            XCTAssertEqual(engine.stopCallCount, 0)
            XCTAssertTrue(engine.temporaryAudioSuppressionValues.isEmpty)
            XCTAssertFalse(model.handleUploaderFeedBack())
        }
    }

    func testMissingAnchorKeepsZeroAndPaginatesOnlyThisOwner() async throws {
        let seed = video("BVOld", owner: owner)
        let model = makeModel(seed)
        defer { model.stopPlaybackForDeallocation() }
        let cursor = UploaderVideoPageCursor(aid: "3", next: 4)
        let other = video("BVOther", owner: VideoOwner(mid: 99, name: "其他", face: nil))
        let first = [video("BVLatest"), other, video("BVLatest"), video("BV3")]
        let second = [video("BV3"), seed, video("BV2"), video("BV2")]
        var pages: [Int] = []
        XCTAssertTrue(model.enterUploaderFeed { page, received in
            pages.append(page)
            XCTAssertEqual(received, page == 1 ? nil : cursor)
            return UploaderVideoPageResult(
                videos: page == 1 ? first : second, totalCount: nil, hasMore: page == 1,
                nextCursor: page == 1 ? cursor : nil)
        })
        let feed = try XCTUnwrap(model.portraitFeed)
        feed.setVerticalOnlyFilter(true)
        feed.appendRelatedVideosIfNeeded([video("BVRelated")], for: seed.bvid)
        feed.synchronizeCurrentVideo(video("BVUnrelated"))
        await waitForLoad(feed)
        feed.loadMoreIfNeeded(force: true)
        XCTAssertEqual(pages, [1, 2])
        XCTAssertEqual(feed.items.map(\.bvid), ["BVOld", "BVLatest", "BV3", "BV2"])
        XCTAssertEqual(feed.currentIndex, 0)
        XCTAssertEqual(feed.currentVideo, seed)
        XCTAssertTrue(feed.items.allSatisfy { $0.owner == owner })
        XCTAssertFalse(feed.verticalOnlyFilter)
        XCTAssertEqual(feed.activeStreamSource, .uploaderSubmissions)
        XCTAssertEqual(feed.totalCount, 4)
        XCTAssertEqual(model.portraitFeedTopToolbarModel.uploader?.title.suffix, "的更多投稿 (1/4)")
        XCTAssertFalse(feed.canLoadMore)
        XCTAssertTrue(PortraitFeedSession.defaultProviders(
            startBVID: seed.bvid, opensFromSourceList: false, streamKind: .uploaderSubmissions,
            api: model.api, libraryStore: model.libraryStore).isEmpty)
    }

    func testBackAfterPagingRestoresSavedPartTimeAndIntentWithoutHistory() async throws {
        for playing in [true, false] {
            let seed = video("BVStart", owner: owner)
            let model = makeModel(seed)
            defer { model.stopPlaybackForDeallocation() }
            let outer = try XCTUnwrap(model.portraitFeed)
            let engine = attachPlayer(to: model, playing: playing)
            engine.snapshotTime = 23.5
            model.selectedCID = 88
            let next = video("BVNext")
            XCTAssertTrue(model.enterUploaderFeed { _, _ in
                UploaderVideoPageResult(videos: [seed, next], totalCount: 2, hasMore: false, nextCursor: nil)
            })
            let feed = try XCTUnwrap(model.portraitFeed)
            await waitForLoad(feed)
            feed.pageWithoutPlayer(.next)
            XCTAssertEqual(model.detail.bvid, next.bvid)
            XCTAssertTrue(model.handleUploaderFeedBack())
            XCTAssertTrue(model.portraitFeed === outer)
            XCTAssertFalse(feed.isPresentationActive)
            XCTAssertEqual(outer.neighbor(.next)?.bvid, "BVAfter")
            XCTAssertEqual(model.detail.bvid, seed.bvid)
            XCTAssertEqual(model.selectedCID, 88)
            XCTAssertEqual(model.currentPlaybackIntent(), playing)
            XCTAssertEqual(model.consumePendingPlaybackHistoryResumeTime(for: 88), 23.5)
        }
    }

    func testBackDuringPagingSpringCancelsCommitAndRestoresPresenter() async throws {
        let seed = video("BVStart", owner: owner)
        let model = makeModel(seed)
        defer { model.stopPlaybackForDeallocation() }
        let engine = attachPlayer(to: model, playing: true)
        let outer = try XCTUnwrap(model.portraitFeed)
        let presenter = FakePagingPresenter()
        presenter.completesImmediately = false
        outer.pagingPresenter = presenter
        let next = video("BVNext")
        XCTAssertTrue(model.enterUploaderFeed { _, _ in
            UploaderVideoPageResult(videos: [seed, next], totalCount: 2, hasMore: false, nextCursor: nil)
        })
        let feed = try XCTUnwrap(model.portraitFeed)
        await waitForLoad(feed)
        XCTAssertTrue(feed.pagingPresenter === presenter)
        XCTAssertNil(outer.pagingPresenter)
        XCTAssertTrue(feed.beginPagingGesture())
        feed.endPagingGesture(translationY: -300, velocityY: -800, cancelled: false)
        XCTAssertTrue(model.handleUploaderFeedBack())
        XCTAssertTrue(model.portraitFeed === feed)
        presenter.finishPending()
        XCTAssertTrue(model.portraitFeed === outer)
        XCTAssertTrue(outer.pagingPresenter === presenter)
        XCTAssertNil(feed.pagingPresenter)
        XCTAssertEqual(model.detail.bvid, seed.bvid)
        XCTAssertEqual(engine.stopCallCount, 0)
    }

    func testInvalidOwnerSingleVideoAndInactiveFeedIgnoreEntry() throws {
        let owners: [VideoOwner?] = [
            nil, VideoOwner(mid: 0, name: "", face: nil), VideoOwner(mid: -1, name: "", face: nil),
        ]
        for invalid in owners {
            let model = makeModel(video("BV1", owner: invalid))
            defer { model.stopPlaybackForDeallocation() }
            let outer = try XCTUnwrap(model.portraitFeed)
            XCTAssertFalse(model.enterUploaderFeed())
            XCTAssertTrue(model.portraitFeed === outer)
            XCTAssertNil(model.portraitFeedStack.saved)
            XCTAssertNil(model.transientFeedbackToast)
        }
        let seed = video("BV1", owner: owner)
        let single = makeModel(seed, paging: false)
        defer { single.stopPlaybackForDeallocation() }
        XCTAssertFalse(single.enterUploaderFeed())
        let inactive = makeModel(seed)
        defer { inactive.stopPlaybackForDeallocation() }
        inactive.portraitFeed?.endPresentation()
        XCTAssertFalse(inactive.enterUploaderFeed())
    }

    func testRetryPreservesAnchorAndRepeatedOrStalledPagesStop() async {
        let seed = video("BV2", owner: owner)
        let batch = [video("BV1"), seed]
        let cursors: [UploaderVideoPageCursor?] = [nil, UploaderVideoPageCursor(aid: "2", next: 1)]
        for cursor in cursors {
            var pages: [Int] = []
            let provider = UploaderSubmissionPageProvider(owner: owner) { page, _ in
                pages.append(page)
                if pages.count == 1 { throw URLError(.timedOut) }
                return UploaderVideoPageResult(
                    videos: page == 2 && cursor != nil ? [seed] : batch,
                    totalCount: nil, hasMore: true, nextCursor: cursor)
            }
            let fallback = UnexpectedRecommendationProvider()
            let feed = PortraitFeedSession(
                startVideo: seed, candidates: [seed], source: nil, providers: [provider, fallback],
                verticalOnlyFilter: true, streamKind: .uploaderSubmissions)
            feed.loadMoreIfNeeded()
            await waitForLoad(feed)
            XCTAssertNotNil(feed.loadMoreErrorMessage)
            feed.loadMoreIfNeeded(force: true)
            await waitForLoad(feed)
            XCTAssertEqual(pages, [1, 1, 2])
            XCTAssertNil(feed.totalCount, "游标停滞或重复页不能当作真实末页")
            XCTAssertEqual(feed.currentIndex, 1)
            XCTAssertEqual(feed.currentVideo, seed)
            XCTAssertEqual(feed.neighbor(.previous)?.owner, owner)
            XCTAssertFalse(feed.verticalOnlyFilter)
            XCTAssertFalse(feed.canLoadMore)
        }
    }

    func testLateFirstPageAfterPopCannotReplaceRestoredRecommendations() async throws {
        let seed = video("BVStart", owner: owner)
        let next = video("BVNext")
        let model = makeModel(seed)
        defer { model.stopPlaybackForDeallocation() }
        let outer = try XCTUnwrap(model.portraitFeed)
        var started = false
        var finished = false
        XCTAssertTrue(model.enterUploaderFeed { _, _ in
            started = true
            for _ in 0..<2_000 {
                if Task.isCancelled { break }
                await Task.yield()
            }
            finished = true
            return UploaderVideoPageResult(videos: [next, seed], totalCount: 2, hasMore: false, nextCursor: nil)
        })
        let feed = try XCTUnwrap(model.portraitFeed)
        for _ in 0..<2_000 where !started { await Task.yield() }
        XCTAssertTrue(started)
        XCTAssertTrue(model.handleUploaderFeedBack())
        for _ in 0..<2_000 where !finished { await Task.yield() }
        XCTAssertTrue(finished)
        XCTAssertTrue(model.portraitFeed === outer)
        XCTAssertEqual(outer.neighbor(.next)?.bvid, "BVAfter")
        XCTAssertEqual(feed.items.map(\.bvid), ["BVStart"])
    }

    func testToolbarTracksServerTotalAndVerticalPaging() async throws {
        let author = VideoOwner(mid: 42, name: "冬冰", face: nil)
        let seed = video("BV3", owner: author)
        let model = makeModel(seed)
        defer { model.stopPlaybackForDeallocation() }
        let batch = (1...9).map { video("BV\($0)") }
        XCTAssertTrue(model.enterUploaderFeed { _, _ in
            UploaderVideoPageResult(videos: batch, totalCount: 93, hasMore: true, nextCursor: nil)
        })
        let uploader = try XCTUnwrap(model.portraitFeedTopToolbarModel.uploader)
        let feed = uploader.session
        XCTAssertTrue(feed === model.portraitFeed)
        XCTAssertNil(uploader.title.position)
        XCTAssertEqual(uploader.title.name + uploader.title.suffix, "冬冰的更多投稿")
        await waitForLoad(feed)
        XCTAssertEqual(feed.totalCount, 93)
        XCTAssertEqual(uploader.title.totalCount, 93)
        XCTAssertEqual(uploader.title.name + uploader.title.suffix, "冬冰的更多投稿 (3/93)")
        feed.pageWithoutPlayer(.next)
        XCTAssertEqual(uploader.title.suffix, "的更多投稿 (4/93)")
        feed.pageWithoutPlayer(.previous)
        XCTAssertEqual(uploader.title.suffix, "的更多投稿 (3/93)")
    }

    func testCountWithoutRealListKeepsPinnedSeedUnnumbered() async throws {
        let model = makeModel(video("BVSeed", owner: owner))
        defer { model.stopPlaybackForDeallocation() }
        XCTAssertTrue(model.enterUploaderFeed { _, _ in
            UploaderVideoPageResult(videos: [], totalCount: 93, hasMore: true, nextCursor: nil)
        })
        let uploader = try XCTUnwrap(model.portraitFeedTopToolbarModel.uploader)
        await waitForLoad(uploader.session)
        XCTAssertEqual(uploader.title.totalCount, 93)
        XCTAssertNil(uploader.title.position)
        XCTAssertEqual(uploader.title.suffix, "的更多投稿")
        XCTAssertFalse(uploader.session.canLoadMore)
    }

    func testTitleKeepsSuffixAndAtLeastOneGraphemeOnNarrowScreens() {
        let longName = String(repeating: "冬冰👩‍💻", count: 30)
        let font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        let title = PortraitUploaderTitle(name: longName, position: 3, totalCount: 93)
        for width: CGFloat in [146, 200, 310] {
            let label = title.text(fitting: width, font: font)
            XCTAssertTrue(label.hasPrefix("冬"))
            XCTAssertTrue(label.hasSuffix("…的更多投稿 (3/93)"))
        }
        XCTAssertEqual(PortraitUploaderTitle(name: "冬冰", position: nil, totalCount: 93).suffix, "的更多投稿")
        XCTAssertEqual(PortraitUploaderTitle(name: "冬冰", position: 3, totalCount: nil).suffix, "的更多投稿")
    }

    func testSheetLoadsDeduplicatedPagesAndJumpsWithinPlayingSession() async throws {
        let seed = video("BVPinned", owner: owner)
        let model = makeModel(seed)
        defer { model.stopPlaybackForDeallocation() }
        let engine = attachPlayer(to: model, playing: true)
        let player = try XCTUnwrap(model.stablePlayerViewModel)
        let first = (1...8).map { video("BV\($0)") }
        let second = [video("BV8"), seed, video("BV9"), video("BV9"), video("BV10")]
        var requests: [Int] = []
        XCTAssertTrue(model.enterUploaderFeed { page, _ in
            requests.append(page)
            return UploaderVideoPageResult(
                videos: page == 1 ? first : second, totalCount: page == 1 ? 93 : nil,
                hasMore: page == 1, nextCursor: nil)
        })
        let toolbar = model.portraitFeedTopToolbarModel
        toolbar.uploaderSheet = toolbar.uploader
        let sheet = try XCTUnwrap(toolbar.uploaderSheet)
        let feed = try XCTUnwrap(model.portraitFeed)
        await waitForLoad(feed)
        XCTAssertEqual(requests, [1])
        XCTAssertEqual(sheet.title.suffix, "的更多投稿 (1/93)")
        XCTAssertTrue(sheet.session === feed)
        sheet.session.loadMore()
        sheet.session.loadMore()
        await waitForLoad(feed)
        XCTAssertEqual(requests, [1, 2])
        XCTAssertEqual(feed.items.map(\.bvid), [seed.bvid] + (1...10).map { "BV\($0)" })
        XCTAssertEqual(feed.totalCount, 93)
        XCTAssertFalse(feed.canLoadMore)
        XCTAssertFalse(sheet.session.selectSubmission(bvid: "BVUnknown"))
        XCTAssertFalse(sheet.session.selectSubmission(bvid: seed.bvid))
        XCTAssertTrue(model.stablePlayerViewModel === player)
        XCTAssertEqual(engine.seekCallCount, 0)
        XCTAssertEqual(engine.stopCallCount, 0)
        XCTAssertEqual(engine.pauseCallCount, 0)
        XCTAssertEqual(engine.prepareCallCount, 0)
        toolbar.uploaderSheet = nil
        XCTAssertTrue(sheet.session.selectSubmission(bvid: "BV9"))
        XCTAssertTrue(model.portraitFeed === feed)
        XCTAssertEqual(feed.currentIndex, 9)
        XCTAssertEqual(feed.currentVideo?.bvid, "BV9")
        XCTAssertEqual(model.detail.bvid, "BV9")
        XCTAssertEqual(toolbar.uploader?.title.suffix, "的更多投稿 (10/93)")
        feed.pageWithoutPlayer(.next)
        XCTAssertEqual(model.detail.bvid, "BV10")
        XCTAssertEqual(toolbar.uploader?.title.suffix, "的更多投稿 (11/93)")
        XCTAssertTrue(model.handleUploaderFeedBack())
        XCTAssertFalse(sheet.session.selectSubmission(bvid: "BV8"))
        XCTAssertEqual(model.detail.bvid, seed.bvid)
    }

    func testSheetSelectionWinsOverAutoAdvanceAlreadyAnimating() async throws {
        let seed = video("BVSeed", owner: owner)
        let model = makeModel(seed)
        defer { model.stopPlaybackForDeallocation() }
        let presenter = FakePagingPresenter()
        presenter.completesImmediately = false
        model.portraitFeed?.pagingPresenter = presenter
        let batch = [seed, video("BVAutomatic"), video("BVChosen")]
        XCTAssertTrue(model.enterUploaderFeed { _, _ in
            UploaderVideoPageResult(videos: batch, totalCount: 2, hasMore: false, nextCursor: nil)
        })
        let feed = try XCTUnwrap(model.portraitFeed)
        await waitForLoad(feed)
        feed.advanceAfterPlaybackEnded(bvid: seed.bvid)
        XCTAssertTrue(feed.selectSubmission(bvid: "BVChosen"))
        XCTAssertEqual(model.detail.bvid, seed.bvid)
        presenter.finishPending()
        XCTAssertEqual(model.detail.bvid, "BVChosen")
        XCTAssertEqual(feed.currentIndex, 2)
        XCTAssertEqual(model.portraitFeedTopToolbarModel.uploader?.title.suffix, "的更多投稿 (3/3)")
    }

    func testUnknownCountWaitsForLastPageAndNeverCountsOnlyAnEmptySeed() async throws {
        let seed = video("BVSeed", owner: owner)
        let first = (1...6).map { video("BV\($0)") }
        for empty in [true, false] {
            let model = makeModel(seed)
            defer { model.stopPlaybackForDeallocation() }
            XCTAssertTrue(model.enterUploaderFeed { page, _ in
                UploaderVideoPageResult(
                    videos: empty || page == 2 ? [] : first, totalCount: nil,
                    hasMore: !empty && page == 1, nextCursor: nil)
            })
            let feed = try XCTUnwrap(model.portraitFeed)
            await waitForLoad(feed)
            XCTAssertNil(feed.totalCount)
            XCTAssertEqual(model.portraitFeedTopToolbarModel.uploader?.title.suffix, "的更多投稿")
            feed.loadMore()
            await waitForLoad(feed)
            XCTAssertFalse(feed.canLoadMore)
            XCTAssertEqual(feed.totalCount, empty ? nil : 7)
        }
    }

    func testStreamTransitionOnlyOnCommittedChangesAndNoTranslationWithReduceMotion() throws {
        let model = makeModel(video("BV1", owner: owner))
        defer { model.stopPlaybackForDeallocation() }
        let presenter = FakePagingPresenter()
        let outer = try XCTUnwrap(model.portraitFeed)
        outer.pagingPresenter = presenter
        XCTAssertTrue(model.enterUploaderFeed { _, _ in nil })
        XCTAssertFalse(model.enterUploaderFeed())
        XCTAssertEqual(presenter.streamTransitions, [.enterUploader])
        XCTAssertTrue(model.handleUploaderFeedBack())
        XCTAssertFalse(model.handleUploaderFeedBack())
        XCTAssertEqual(presenter.streamTransitions, [.enterUploader, .returnToFeed])
        let entry = PortraitFeedStreamTransition.enterUploader.offsets(width: 390, reduceMotion: false)
        let back = PortraitFeedStreamTransition.returnToFeed.offsets(width: 390, reduceMotion: false)
        XCTAssertEqual(entry.incoming, 390)
        XCTAssertLessThan(entry.outgoing, 0)
        XCTAssertEqual(entry.incoming, back.outgoing)
        XCTAssertEqual(entry.outgoing, back.incoming)
        for transition in presenter.streamTransitions {
            let reduced = transition.offsets(width: 390, reduceMotion: true)
            XCTAssertEqual(reduced.incoming, 0)
            XCTAssertEqual(reduced.outgoing, 0)
        }
    }

    func testInteractiveGeometryClampsAndMirrorsCommitCancel() {
        let push = PortraitFeedStreamTransition.enterUploader
        let pop = PortraitFeedStreamTransition.returnToFeed
        for (operation, sign) in [(push, CGFloat(-1)), (pop, CGFloat(1))] {
            XCTAssertEqual(operation.progress(dx: -sign * 50, width: 400), 0)
            XCTAssertEqual(operation.progress(dx: sign * 500, width: 400), 1)
            XCTAssertEqual(operation.progress(dx: sign * 100, width: 400), 0.25)
            let m = operation.layers(progress: 0.25, width: 400, reduceMotion: false)
            XCTAssertEqual(m.front, operation == push ? 300 : 100, accuracy: 0.01)
            XCTAssertEqual(m.back, operation == push ? -28 : -84, accuracy: 0.01)
            XCTAssertEqual(m.backAlpha, operation == push ? 0.9125 : 0.7375, accuracy: 0.0001)
            let reduced = operation.layers(progress: 0.25, width: 400, reduceMotion: true)
            XCTAssertEqual(reduced.front, 0)
            XCTAssertEqual(reduced.back, 0)
            XCTAssertFalse(operation.commits(dx: 5 * sign, vx: 0, cancelled: false))
            XCTAssertFalse(operation.commits(dx: 200 * sign, vx: 1300 * sign, cancelled: true))
            XCTAssertTrue(operation.commits(dx: 200 * sign, vx: 1300 * sign, cancelled: false))
            XCTAssertEqual(operation.duration(remaining: 400, speed: 0), 0.28)
            XCTAssertEqual(operation.duration(remaining: 2, speed: 1000), 0.16)
        }
    }

    func testInteractiveCommitSkipsBothCannedAnimationsAndPassesSavedFrameToDifferentVideoReturn() async throws {
        let seed = video("BVStart", owner: owner)
        let model = makeModel(seed)
        defer { model.stopPlaybackForDeallocation() }
        let outer = try XCTUnwrap(model.portraitFeed)
        let presenter = FakePagingPresenter()
        outer.pagingPresenter = presenter
        presenter.isHorizontalPageActive = true
        XCTAssertFalse(outer.beginPagingGesture())
        outer.page(.next)
        XCTAssertEqual(outer.currentVideo?.bvid, seed.bvid)
        XCTAssertFalse(model.enterUploaderFeed(animated: false))
        XCTAssertNil(model.portraitFeedStack.saved)
        presenter.isHorizontalPageActive = false
        let anchor = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let next = video("BVNext")
        XCTAssertTrue(model.enterUploaderFeed(animated: false, departureFrame: anchor) { _, _ in
            UploaderVideoPageResult(videos: [seed, next], totalCount: 2, hasMore: false, nextCursor: nil)
        })
        XCTAssertTrue(model.portraitFeedStack.saved?.frame === anchor)
        XCTAssertFalse(model.canEnterUploaderFeed)
        let feed = try XCTUnwrap(model.portraitFeed)
        await waitForLoad(feed)
        feed.pageWithoutPlayer(.next)
        XCTAssertEqual(model.detail.bvid, next.bvid)
        XCTAssertTrue(model.handleUploaderFeedBack(animated: false))
        XCTAssertTrue(model.portraitFeed === outer)
        XCTAssertEqual(presenter.lastReturnBVID, seed.bvid)
        XCTAssertTrue(presenter.lastReturnFrame === anchor)
        XCTAssertTrue(presenter.streamTransitions.isEmpty)
    }

    private func waitForLoad(_ session: PortraitFeedSession) async {
        for _ in 0..<2_000 {
            if !session.isLoadingMore { return }
            await Task.yield()
        }
        XCTFail("投稿分页未结束")
    }

    func testProviderStopsOnEmptyOrInvalidatedResults() async throws {
        let results: [UploaderVideoPageResult?] = [
            nil, UploaderVideoPageResult(videos: [], totalCount: nil, hasMore: true, nextCursor: nil),
        ]
        for result in results {
            var calls = 0
            let provider = UploaderSubmissionPageProvider(owner: owner) { _, _ in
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
}

@MainActor private final class UnexpectedRecommendationProvider: PortraitFeedPageProvider {
    func nextPortraitFeedPage(excluding knownBVIDs: Set<String>) async throws -> PortraitFeedPage {
        XCTFail("作品流不应请求其他来源")
        return .exhausted
    }
}
