import Combine
import Foundation

// The file order encodes last-watch order, oldest first. No wall clock or expiry.
nonisolated struct PortraitWatchedIndex: Sendable {
    static let limit = 100_000
    private(set) var ids = Set<String>()
    private var queue: [String] = []
    private var latest: [String: Int] = [:]
    private var head = 0

    mutating func touch(_ id: String) {
        ids.insert(id)
        latest[id] = queue.count
        queue.append(id)
        while ids.count > Self.limit {
            let oldest = queue[head]
            if latest[oldest] == head {
                latest.removeValue(forKey: oldest)
                ids.remove(oldest)
            }
            head += 1
        }
        if queue.count > ids.count * 2 + 1024 {
            queue = orderedIDs
            latest = Dictionary(uniqueKeysWithValues: queue.enumerated().map { ($0.element, $0.offset) })
            head = 0
        }
    }

    var orderedIDs: [String] {
        queue.indices.compactMap { latest[queue[$0]] == $0 ? queue[$0] : nil }
    }
}

private actor PortraitWatchedDisk {
    let directory: URL
    private var pending: [String: PortraitWatchedIndex] = [:]
    private var debounce: Task<Void, Never>?

    init(directory: URL) { self.directory = directory }

    func load(_ key: String) -> PortraitWatchedIndex {
        if let value = pending[key] { return value }
        var result = PortraitWatchedIndex()
        if let text = try? String(contentsOf: directory.appendingPathComponent(key), encoding: .utf8) {
            for line in text.split(separator: "\n") { result.touch(String(line)) }
        }
        return result
    }

    func schedule(_ key: String, snapshot: PortraitWatchedIndex, merge: Bool, immediate: Bool) {
        if merge {
            var value = load(key)
            for id in snapshot.orderedIDs { value.touch(id) }
            pending[key] = value
        } else {
            pending[key] = snapshot
        }
        debounce?.cancel()
        if immediate { flush(); return }
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    func flush() {
        debounce?.cancel()
        debounce = nil
        for (key, value) in pending {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let data = Data(value.orderedIDs.joined(separator: "\n").utf8)
                try data.write(to: directory.appendingPathComponent(key), options: .atomic)
                pending.removeValue(forKey: key)
            } catch {
                // Keep the dirty snapshot for the next flush.
                NSLog("Portrait watched save failed (%ld)", (error as NSError).code)
            }
        }
    }
}

@MainActor final class PortraitWatchedVideoStore: ObservableObject {
    private let disk: PortraitWatchedDisk
    private var namespace: String?
    private var index = PortraitWatchedIndex()
    private(set) var loading = false
    private var staged = false
    private var tail: Task<Void, Never>?
    @Published private(set) var generation = 0
    @Published private(set) var count = 0
    var ids: Set<String> { index.ids }
    var isPrivate: Bool { namespace == nil }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("PortraitWatchedVideos")) {
        disk = PortraitWatchedDisk(directory: directory)
    }

    // Chain submissions before crossing actors. A fast A → B → A must read after A's last save.
    func select(mid: Int?, guest: Bool, incognito: Bool) {
        let name = !guest && (mid ?? 0) > 0 ? "mid-\(mid ?? 0)" : "guest"
        let next: String? = incognito ? nil : name
        guard namespace != next else { return }
        if staged { save(immediate: false) }
        namespace = next
        generation &+= 1
        index = PortraitWatchedIndex()
        count = 0
        loading = next != nil
        guard let next else { return }
        let token = generation
        tail = Task { [weak self, tail, disk] in
            await tail?.value
            guard self?.generation == token else { return }
            var loaded = await disk.load(next)
            guard let self, self.generation == token else { return }
            for id in self.index.orderedIDs { loaded.touch(id) }
            self.index = loaded
            self.count = loaded.ids.count
            self.loading = false
        }
    }

    func ready() async { await tail?.value }

    func record(_ raw: String, generation token: Int) {
        guard namespace != nil, token == generation else { return }
        let id = BiliVideoID.canonicalPlayableID(raw)
        guard !id.isEmpty, !id.contains(where: { $0.isNewline }) else { return }
        index.touch(id)
        count = index.ids.count
        guard !staged else { return }
        staged = true
        tail = Task { [weak self, tail, disk] in
            await tail?.value
            guard let self, self.generation == token, self.staged, let key = self.namespace else { return }
            self.staged = false
            await disk.schedule(key, snapshot: self.index, merge: false, immediate: false)
        }
    }

    func clear() {
        guard namespace != nil else { return }
        generation &+= 1
        loading = false
        index = PortraitWatchedIndex()
        count = 0
        save(immediate: true)
    }

    private func save(immediate: Bool) {
        staged = false
        guard let namespace else { return }
        tail = Task { [tail, disk, index, loading] in
            await tail?.value
            await disk.schedule(namespace, snapshot: index, merge: loading, immediate: immediate)
        }
    }

    func flush() {
        tail = Task { [tail, disk] in
            await tail?.value
            await disk.flush()
        }
    }
}
