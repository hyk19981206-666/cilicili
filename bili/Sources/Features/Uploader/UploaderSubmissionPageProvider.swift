import Foundation

/// Immutable selection at tap time. Neither paging nor a later category change mutates the other queue.
@MainActor struct UploaderSubmissionQuery {
    let owner: VideoOwner
    let category: UploaderSubmissionCategory
    let order: UploaderVideoOrder
    let sort: UploaderCollectionSortOrder

    func fetch(api: BiliAPIClient, page: Int, cursor: UploaderVideoPageCursor?) async throws -> UploaderVideoPageResult {
        switch category {
        case .allVideos:
            return try await api.fetchUploaderVideoPage(mid: owner.mid, page: page, cursor: cursor, order: order)
        case .charging:
            return try await api.fetchUploaderChargingVideoPage(mid: owner.mid, page: page, order: order)
        case .season(let collection), .series(let collection):
            return try await api.fetchUploaderCollectionArchivePage(
                mid: owner.mid, collection: collection, authorName: owner.name, page: page, sortOrder: sort)
        case .opus:
            return UploaderVideoPageResult(videos: [], totalCount: nil, hasMore: false, nextCursor: nil)
        }
    }
}

@MainActor final class UploaderSubmissionPageProvider: PortraitFeedPageProvider {
    typealias Fetch = @MainActor (Int, UploaderVideoPageCursor?) async throws -> UploaderVideoPageResult?
    private let owner: VideoOwner
    private let fetch: Fetch
    private var page: Int
    private var cursor: UploaderVideoPageCursor?
    private var hasMore: Bool
    private var previousPageBVIDs: [String]?

    init(owner: VideoOwner, loadedPage: Int, cursor: UploaderVideoPageCursor?, hasMore: Bool, fetch: @escaping Fetch) {
        self.owner = owner
        self.page = loadedPage
        self.cursor = cursor
        self.hasMore = hasMore
        self.fetch = fetch
    }

    func nextPortraitFeedPage(excluding knownBVIDs: Set<String>) async throws -> PortraitFeedPage {
        guard hasMore else { return .exhausted }
        let nextPage = page + 1
        let result = try await fetch(nextPage, cursor)
        try Task.checkCancellation()
        guard let result, !result.videos.isEmpty else {
            hasMore = false
            return .exhausted
        }
        let fresh = PortraitFeedPagingPolicy.freshItems(
            result.videos, knownBVIDs: knownBVIDs, watchedBVIDs: [])
        let pageBVIDs = result.videos.map(\.bvid)
        let stalledCursor = cursor != nil && cursor == result.nextCursor
        let repeatedPage = cursor == nil && fresh.isEmpty && previousPageBVIDs == pageBVIDs
        hasMore = result.hasMore && !stalledCursor && !repeatedPage
        previousPageBVIDs = pageBVIDs
        page = nextPage
        cursor = result.nextCursor
        // A numbered page may contain only overlaps. The session bounds retries even without a cursor.
        if fresh.isEmpty && !hasMore { return .exhausted }
        return .videos(fresh.map { $0.fillingMissingOwner(owner) })
    }
}
