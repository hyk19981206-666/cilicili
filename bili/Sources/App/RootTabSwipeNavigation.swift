import SwiftUI
import UIKit

@MainActor enum RootTabSwipePolicy {
    static let candidates: [AppTab] = [.home, .dynamic, .mine]

    static func available(visible: [AppTab], displayed: [AppTab]) -> [AppTab] {
        candidates.filter { visible.contains($0) && displayed.contains($0) }
    }

    static func target(from tab: AppTab, tabs: [AppTab], velocity: CGPoint) -> AppTab? {
        guard abs(velocity.x) > abs(velocity.y) * 1.25, let index = tabs.firstIndex(of: tab) else { return nil }
        let next = index + (velocity.x < 0 ? 1 : -1)
        return tabs.indices.contains(next) ? tabs[next] : nil
    }

    nonisolated static func allowsSwipe(
        compactPhone: Bool, verticalBar: Bool, atRoot: Bool, searching: Bool, blocked: Bool
    ) -> Bool {
        compactPhone && !verticalBar && atRoot && !searching && !blocked
    }

    nonisolated static func shouldCommit(
        left: Bool, distance: CGFloat, speed: CGFloat, width: CGFloat, cancelled: Bool
    ) -> Bool {
        let sign: CGFloat = left ? -1 : 1
        guard !cancelled, width > 0, distance * sign > 0, speed * sign > -180 else { return false }
        return distance * sign >= width * 0.25 || speed * sign >= 380
    }
}

@MainActor struct RootTabSwipeConfiguration {
    let source: AppTab
    let tabs: [AppTab]
    let tabSelection: Binding<AppTab>
    let allowsSwipe: @MainActor (Bool) -> Bool
}

@MainActor final class RootTabSwipeController: NSObject, UIGestureRecognizerDelegate {
    private var configuration: RootTabSwipeConfiguration?
    private var isActive: (@MainActor () -> Bool)?
    private var pending: (source: AppTab, target: AppTab, left: Bool)?
    private lazy var pan: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))
        gesture.maximumNumberOfTouches = 1
        gesture.delegate = self
        return gesture
    }()

    func update(_ config: RootTabSwipeConfiguration, in container: UIView, isActive: @escaping @MainActor () -> Bool) {
        if pan.view !== container || configuration?.source != config.source || configuration?.tabs != config.tabs {
            detach()
            container.addGestureRecognizer(pan)
        }
        configuration = config
        self.isActive = isActive
    }

    func detach() {
        pending = nil
        configuration = nil
        isActive = nil
        pan.view?.removeGestureRecognizer(pan)
    }

    private var current: RootTabSwipeConfiguration? {
        guard let configuration, configuration.tabSelection.wrappedValue == configuration.source,
            let traits = pan.view?.traitCollection, isActive?() == true,
            configuration.allowsSwipe(traits.userInterfaceIdiom == .phone && traits.horizontalSizeClass == .compact)
        else { return nil }
        return configuration
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard current != nil, let container = pan.view else { return false }
        var cursor = touch.view
        while let view = cursor, view !== container {
            if view is UIControl || view is UITextView || view is UINavigationBar || view is UIToolbar
                || view is UITabBar || view is UISearchBar { return false }
            if let scroll = view as? UIScrollView, Self.ownsHorizontalDrag(scroll) { return false }
            cursor = view.superview
        }
        return cursor === container
    }

    static func ownsHorizontalDrag(_ scroll: UIScrollView) -> Bool {
        if let collection = scroll as? UICollectionView,
            let flow = collection.collectionViewLayout as? UICollectionViewFlowLayout,
            flow.scrollDirection == .horizontal { return true }
        let inset = scroll.adjustedContentInset
        let width = max(scroll.bounds.width - inset.left - inset.right, 0)
        return scroll.alwaysBounceHorizontal || scroll.contentSize.width > width + 1
            || (scroll.isPagingEnabled && !scroll.alwaysBounceVertical
                && scroll.contentSize.height <= scroll.bounds.height + 1)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        pending = nil
        guard let config = current else { return false }
        let velocity = pan.velocity(in: pan.view)
        guard let target = RootTabSwipePolicy.target(from: config.source, tabs: config.tabs, velocity: velocity)
        else { return false }
        pending = (config.source, target, velocity.x < 0)
        return true
    }

    // Only ordinary vertical scrolling waits for us. Row actions and custom child pans go first.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        guard let container = pan.view, let scroll = other.view as? UIScrollView,
            scroll.isDescendant(of: container), other === scroll.panGestureRecognizer
        else { return false }
        return !Self.ownsHorizontalDrag(scroll)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer
    ) -> Bool {
        guard let container = pan.view, let child = other.view, child !== container,
            child.isDescendant(of: container), other is UIPanGestureRecognizer || other is UISwipeGestureRecognizer
        else { return false }
        if let scroll = child as? UIScrollView, other === scroll.panGestureRecognizer {
            return Self.ownsHorizontalDrag(scroll)
        }
        return true
    }

    @objc private func handleSwipe(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if current == nil { pending = nil }
        case .ended, .cancelled, .failed:
            let candidate = pending
            pending = nil
            guard let candidate, let config = current, candidate.source == config.source,
                config.tabs.contains(candidate.target), let container = gesture.view,
                RootTabSwipePolicy.shouldCommit(
                    left: candidate.left, distance: gesture.translation(in: container).x,
                    speed: gesture.velocity(in: container).x, width: container.bounds.width, cancelled: gesture.state != .ended)
            else { return }
            config.tabSelection.wrappedValue = candidate.target
        default:
            pending = nil
        }
    }
}
