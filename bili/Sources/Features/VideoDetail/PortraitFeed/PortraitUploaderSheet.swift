import SwiftUI

/// Keep presentation outside the immersive player surface, just like the portrait comment sheet.
struct PortraitUploaderSheetModifier: ViewModifier {
    @ObservedObject var model: PortraitFeedTopToolbarModel
    let interactionStore: VideoDetailInteractionRenderStore
    @State private var pending: (id: UUID, action: PortraitUploaderSheetAction)?

    func body(content: Content) -> some View {
        content.appFullWidthCommentSheet(item: $model.uploaderSheet, onDismiss: finishDismissal) { uploader in
            if let viewModel = uploader.session.owner {
                PortraitUploaderSheet(
                    session: uploader.session, interactionStore: interactionStore,
                    uploader: uploader, viewModel: viewModel
                ) { action in
                    guard model.uploaderSheet?.id == uploader.id else { return }
                    Haptics.light()
                    pending = (uploader.id, action)
                    model.uploaderSheet = nil
                }
                .presentationDetents([.fraction(0.68), .large])
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.scrolls)
            }
        }
    }

    private func finishDismissal() {
        defer { pending = nil }
        guard let pending, let uploader = model.uploader, pending.id == uploader.id,
            let viewModel = uploader.session.owner, viewModel.portraitFeed === uploader.session,
            viewModel.allowsPortraitFeedPaging
        else { return }
        switch pending.action {
        case .close: break
        case .space: viewModel.portraitFeedDetailActions?.openUploaderSpace(uploader.owner)
        case .play(let bvid): uploader.session.selectSubmission(bvid: bvid)
        }
    }
}

private enum PortraitUploaderSheetAction {
    case close, space, play(String)
}

private struct PortraitUploaderSheet: View {
    @Environment(\.appThemeTintColor) private var tint
    @ObservedObject var session: PortraitFeedSession
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    let uploader: PortraitUploaderContext
    let viewModel: VideoDetailViewModel
    let dismiss: (PortraitUploaderSheetAction) -> Void
    @State private var profile: UploaderProfile?

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                        ForEach(session.items, id: \.bvid) { video in
                            let playing = video.bvid == session.currentVideo?.bvid
                            Button {
                                dismiss(playing ? .close : .play(video.bvid))
                            } label: {
                                PortraitSubmissionCard(video: video, playing: playing)
                            }
                            .buttonStyle(.plain)
                            .id(video.bvid)
                            .accessibilityAddTraits(playing ? .isSelected : [])
                            .accessibilityIdentifier("ui.player.portraitFeed.submission.\(video.bvid)")
                            .onScrollVisibilityChange(threshold: 0.1) { visible in
                                guard visible else { return }
                                Task { @MainActor in
                                    if session.items.suffix(6).contains(where: { $0.bvid == video.bvid }) {
                                        session.loadMore()
                                    }
                                }
                            }
                        }
                    }
                    footer.padding(.vertical, 18)
                }
                .contentMargins(.horizontal, 12, for: .scrollContent)
                .contentMargins(.top, 12, for: .scrollContent)
                .task(id: session.submissionPosition != nil) {
                    // A late first page can move the pinned seed into the middle of the grid.
                    await Task.yield()
                    guard !Task.isCancelled, let bvid = session.currentVideo?.bvid else { return }
                    proxy.scrollTo(bvid, anchor: .center)
                }
            }
        }
        .task(id: uploader.owner.mid) {
            let mid = uploader.owner.mid
            if viewModel.detail.owner?.mid == mid, let existing = viewModel.uploaderProfile {
                profile = existing
                if existing.visibleFollowerCount != nil && existing.visibleLikeCount != nil { return }
            }
            guard let result = try? await viewModel.api.fetchUploaderProfile(mid: mid),
                !Task.isCancelled, viewModel.portraitFeed === session
            else { return }
            profile = profile?.merged(with: result) ?? result
        }
    }

    private var header: some View {
        let owner = uploader.owner
        let following = interactionStore.interactionState.isFollowing(
            mid: owner.mid, primaryOwnerMID: viewModel.detail.owner?.mid)
        let myMID = viewModel.sessionStore.user?.mid ?? viewModel.sessionStore.mainAccountMID
        return HStack(spacing: 10) {
            PlaybackDetailOwnerAvatarImage(
                urlString: (owner.face?.trimmedNil ?? profile?.card?.face)?.normalizedBiliURL(),
                side: 48, pixelSize: 144, showsShadow: false, showsBorder: true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(uploader.name).font(.headline).lineLimit(1)
                    if owner.mid != myMID {
                        Button {
                            viewModel.followFromPortraitFeed(mid: owner.mid)
                        } label: {
                            Text(following ? "已关注" : "+ 关注")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(following ? tint : Color.white)
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(following ? tint.opacity(0.12) : tint, in: Capsule())
                        }
                        .buttonStyle(.plain).fixedSize()
                        .disabled(
                            interactionStore.isMutatingInteraction || interactionStore.mutatingFollowMIDs.contains(owner.mid))
                        .accessibilityIdentifier("ui.player.portraitFeed.submissions.follow")
                    }
                }
                if !stats.isEmpty {
                    Text(stats).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                dismiss(.space)
            } label: {
                HStack(spacing: 3) {
                    Text("进入空间")
                    Image(systemName: "chevron.right").imageScale(.small)
                }
                .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
            }
            .buttonStyle(.plain).fixedSize()
            .accessibilityIdentifier("ui.player.portraitFeed.submissions.space")
        }
    }

    private var stats: String {
        let fields = [
            (profile?.visibleFollowerCount, "粉丝"),
            (session.totalCount ?? profile?.visibleArchiveCount, "投稿"),
            (profile?.visibleLikeCount, "获赞"),
        ]
        return fields.compactMap { value, unit in
            value.map { BiliFormatters.compactCount($0) + unit }
        }.joined(separator: "  ")
    }

    @ViewBuilder private var footer: some View {
        if session.isLoadingMore {
            ProgressView().tint(tint)
        } else if session.canLoadMore {
            Button(session.loadMoreErrorMessage == nil ? "加载更多" : "加载失败，点击重试") {
                Haptics.light()
                session.loadMoreIfNeeded(force: true)
            }
            .font(.footnote).foregroundStyle(tint)
            .onScrollVisibilityChange(threshold: 0.5) { visible in
                if visible { Task { @MainActor in session.loadMore() } }
            }
        } else {
            Text(session.reachedLastPage ? "已加载全部投稿" : "暂无更多投稿")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct PortraitSubmissionCard: View {
    @Environment(\.appThemeTintColor) private var tint
    let video: VideoItem
    let playing: Bool

    var body: some View {
        let display = VideoCardDisplayModel(video: video)
        VStack(alignment: .leading, spacing: 7) {
            AdaptiveVideoCoverImage(
                display: display, style: .exactCrop, maximumPixelLength: 480,
                showsViewCount: false, showsDurationBadge: false
            )
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                VideoCoverBottomScrim(opacity: 0.72, heightFraction: 0.48)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 6) {
                    if video.stat?.view != nil {
                        HStack(spacing: 2) {
                            Image(systemName: "play.rectangle")
                            Text(display.viewText)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    if (video.pubdate ?? 0) > 0 {
                        Text(display.publishTimeText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                    if (video.duration ?? 0) > 0 {
                        VideoCoverDurationBadge(display.durationText, style: .lightweight).fixedSize()
                    }
                }
                .font(.caption2.monospacedDigit().weight(.medium)).foregroundStyle(.white)
                .lineLimit(1).padding(.horizontal, 6).padding(.bottom, 5)
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Group {
                if playing {
                    Text("\(Image(systemName: "waveform")) \(video.title)").foregroundStyle(tint)
                } else {
                    Text(video.title).foregroundStyle(.primary)
                }
            }
            .font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())
    }
}
