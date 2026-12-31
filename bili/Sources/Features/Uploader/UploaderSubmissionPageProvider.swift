import Foundation

/// One space, one viewer and publication order for the lifetime of the swipe feed.
@MainActor final class UploaderSubmissionPageProvider: PortraitFeedPageProvider {
    typealias Fetch = @MainActor (Int, UploaderVideoPageCursor?) async throws -> UploaderVideoPageResult?
    private let owner: VideoOwner
    private let fetch: Fetch
    private var page = 0
    private var cursor: UploaderVideoPageCursor?
    private var hasMore = true
    private var previousPageBVIDs: [String]?

    init(owner: VideoOwner, fetch: @escaping Fetch) {
        self.owner = owner
        self.fetch = fetch
    }

    convenience init(owner: VideoOwner, api: BiliAPIClient) {
        let viewer = UploaderSpaceRequestIdentity(api.requestSnapshot())
        self.init(owner: owner) { page, cursor in
            guard UploaderSpaceRequestIdentity(api.requestSnapshot()) == viewer else { return nil }
            let result = try await api.fetchUploaderVideoPage(
                mid: owner.mid, page: page, cursor: cursor, order: .pubdate)
            guard UploaderSpaceRequestIdentity(api.requestSnapshot()) == viewer else { return nil }
            return result
        }
    }

    func nextPortraitFeedPage(excluding knownBVIDs: Set<String>) async throws -> PortraitFeedPage {
        guard hasMore else { return .exhausted }
        try Task.checkCancellation()
        let nextPage = page + 1
        let result = try await fetch(nextPage, cursor)
        try Task.checkCancellation()
        guard let result else {
            hasMore = false
            return .exhausted
        }
        if result.videos.isEmpty {
            hasMore = false
            if result.hasMore && result.totalCount == nil { return .exhausted }
            return .submissions(
                [], firstPage: nextPage == 1, hasMore: false, totalCount: result.totalCount,
                reachedLastPage: !result.hasMore)
        }
        let pageBVIDs = result.videos.map(\.bvid)
        let stalledCursor = cursor != nil && cursor == result.nextCursor
        let repeatedPage = previousPageBVIDs == pageBVIDs
        hasMore = result.hasMore && !stalledCursor && !repeatedPage
        previousPageBVIDs = pageBVIDs
        page = nextPage
        cursor = result.nextCursor

        // The anchor is already in the session, but its position on page one is significant.
        let submissions = result.videos.filter {
            let mid = $0.owner?.mid ?? 0
            return mid <= 0 || mid == owner.mid
        }
        let videos = PortraitFeedPagingPolicy.freshItems(
            submissions, knownBVIDs: page == 1 ? [] : knownBVIDs, watchedBVIDs: []
        ).map { $0.fillingMissingOwner(owner) }
        return .submissions(
            videos, firstPage: page == 1, hasMore: hasMore, totalCount: result.totalCount,
            reachedLastPage: !result.hasMore)
    }
}
