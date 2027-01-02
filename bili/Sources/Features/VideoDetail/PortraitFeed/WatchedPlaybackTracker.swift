nonisolated enum PortraitWatchImpressionPolicy {
    static func shouldRecord(
        allowsVerticalPaging: Bool, isPresentationActive: Bool, origin: PortraitFeedOrigin,
        isVideo: Bool, isPrivate: Bool
    ) -> Bool {
        allowsVerticalPaging && isPresentationActive && origin != .dailyPicks && isVideo && !isPrivate
    }
}
