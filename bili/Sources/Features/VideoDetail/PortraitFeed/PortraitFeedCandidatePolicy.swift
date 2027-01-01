import Foundation

nonisolated enum PortraitFeedOrigin: Sendable {
    case homeRecommendation, explicitSelection, dailyPicks, uploaderSubmissions

    var filtersRecommendations: Bool { self == .homeRecommendation || self == .explicitSelection }
}

nonisolated struct PortraitFeedCandidatePolicy: Sendable {
    static let watchedNotice = "暂时没有未看过的视频，上滑重新获取"
    let origin: PortraitFeedOrigin
    let watched: Set<String>

    func excludes(_ video: VideoItem) -> Bool {
        origin.filtersRecommendations && watched.contains(BiliVideoID.canonicalPlayableID(video.bvid))
    }

    func candidates(_ videos: [VideoItem], keeping selected: String? = nil) -> [VideoItem] {
        videos.filter { $0.bvid == selected || !excludes($0) }
    }

    func openingPool(_ videos: [VideoItem], verticalOnly: Bool = false) -> [VideoItem] {
        candidates(PortraitFeedPagingPolicy.eligibleItems(videos, verticalOnly: verticalOnly))
    }
}

nonisolated struct PortraitPageProgress {
    private var lastPage: [String]?
    private var lastCursor: Int?

    mutating func stalled(_ videos: [VideoItem], cursor: Int?) -> Bool {
        let ids = videos.map { BiliVideoID.canonicalPlayableID($0.bvid) }
        defer {
            lastPage = ids
            lastCursor = cursor
        }
        return (cursor != nil && cursor == lastCursor) || (!ids.isEmpty && ids == lastPage)
    }
}

/// Read exclusions after each response, including the final check after dimension hydration.
@MainActor final class PortraitOpeningCandidates {
    private let exclusions: @MainActor () -> Set<String>
    private(set) var excludedWatched = false

    init(exclusions: @escaping @MainActor () -> Set<String>) { self.exclusions = exclusions }

    func filtered(_ raw: [VideoItem], vertical: Bool = false) -> [VideoItem] {
        let rules = PortraitFeedCandidatePolicy(origin: .homeRecommendation, watched: exclusions())
        let eligible = PortraitFeedPagingPolicy.eligibleItems(raw, verticalOnly: vertical)
        let available = rules.candidates(eligible)
        if eligible.count > available.count { excludedWatched = true }
        return available
    }

    func story(vertical: Bool, fetch: @MainActor (Int) async throws -> [VideoItem]) async throws
        -> (videos: [VideoItem], next: Int)?
    {
        var progress = PortraitPageProgress()
        for displayID in 1...PortraitFeedLoadPolicy.maximumRequestsPerLoad {
            let page = try await fetch(displayID)
            let pool = filtered(page, vertical: vertical)
            if !pool.isEmpty { return (pool, displayID + 1) }
            if progress.stalled(page, cursor: displayID) { break }
        }
        return nil
    }
}
