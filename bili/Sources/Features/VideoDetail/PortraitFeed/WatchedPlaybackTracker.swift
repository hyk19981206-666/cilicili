import AVFoundation
import UIKit

nonisolated struct WatchedPlaybackTracker: Sendable {
    private var baseline: (media: Double, clock: Double)?
    private(set) var accumulated = 0.0
    private(set) var recorded = false
    private var generation: Int?
    private var id: String?

    // AVPlayer can publish a paused transport before the end-of-item notification.
    private var stoppedAt: Double?

    func hasRecorded(generation: Int) -> Bool { recorded && self.generation == generation }

    mutating func interrupt() {
        baseline = nil
        stoppedAt = nil
    }

    mutating func sample(
        id: String, generation: Int, media: Double?, clock: Double, rate: Double = 1,
        eligible: Bool, naturalEnd: Bool = false, duration: Double? = nil, stopped: Bool = false
    ) -> Bool {
        if self.generation != generation || self.id != id {
            self = Self()
            self.generation = generation
            self.id = id
        }
        guard !recorded, eligible, let media, media.isFinite, media >= 0, rate > 0 else {
            interrupt()
            return false
        }
        let previous = baseline
        baseline = (naturalEnd || stopped) ? nil : (media, clock)
        let short = duration.map { $0 > 0 && $0 < 3 } ?? false
        guard let previous else {
            if naturalEnd, short, accumulated > 0, let stoppedAt, abs(stoppedAt - media) < 0.05 {
                recorded = true
                return true
            }
            if !stopped { stoppedAt = nil }
            return false
        }
        stoppedAt = nil
        let delta = media - previous.media
        let elapsed = clock - previous.clock
        // Reject discontinuities even for seeks initiated outside the scrub UI.
        guard elapsed >= 0, delta >= 0, delta <= elapsed * rate + 0.08 else { return false }
        accumulated += delta
        if stopped { stoppedAt = media }
        let shortEnd = naturalEnd && accumulated > 0 && short
        recorded = accumulated >= 3 || shortEnd
        return recorded
    }
}

extension PlayerStateViewModel {
    func samplePortraitWatch(
        _ snapshot: PlayerPlaybackSnapshot? = nil, naturalEnd: Bool = false, transportStopped: Bool = false
    ) {
        guard let owner = portraitWatchOwner, owner.stablePlayerViewModel === self,
            let feed = owner.portraitFeed, feed.isPresentationActive, feed.allowsVerticalPaging,
            feed.origin != .dailyPicks, owner.playbackContentMode == .video,
            !portraitWatch.hasRecorded(generation: owner.libraryStore.portraitWatched.generation),
            !owner.didTransferToSystemMiniPlayer, !isPictureInPictureActive, !isNativeFullScreenPresented,
            hasPresentedPlayback, isCurrentPlaybackSurfaceReadyForDisplay,
            let view = surfaceView, !view.isHidden, view.alpha > 0,
            let window = view.window, window.windowScene?.activationState == .foregroundActive,
            window.bounds.intersects(view.convert(view.bounds, to: window)),
            UIApplication.shared.applicationState == .active,
            !isUserSeeking, pendingSeekRecoveryMetric == nil, activeUserScrubSource == nil,
            !isAwaitingAppBackgroundSurfaceRecovery, !isBuffering, !isTerminated,
            ActivePlaybackCoordinator.shared.isActive(self)
        else {
            portraitWatch.interrupt()
            return
        }
        let store = owner.libraryStore.portraitWatched
        let id = BiliVideoID.canonicalPlayableID(owner.detail.bvid)
        guard !store.isPrivate, BiliVideoID.canonicalPlayableID(metricsID) == id else {
            portraitWatch.interrupt()
            return
        }
        let state = snapshot ?? playbackSnapshot()
        let transportPlaying = danmakuSyncPlayer.map { $0.timeControlStatus == .playing } ?? state.isPlaying
        let playing = !transportStopped && transportPlaying && state.isPlaying && isPlaying && playbackPhase == .playing
        // A stopped sample may close the previous playing interval, never start a new one.
        if portraitWatch.sample(
            id: id, generation: store.generation, media: state.currentTime, clock: CACurrentMediaTime(),
            rate: Double(playbackRate.rawValue), eligible: true,
            naturalEnd: naturalEnd, duration: state.duration ?? duration, stopped: !playing)
        {
            store.record(id, generation: store.generation)
        }
    }
}
