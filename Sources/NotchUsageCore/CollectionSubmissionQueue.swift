import Foundation

public struct CollectionQueueProgress: Equatable, Sendable {
    public let current: Int
    public let total: Int

    public init(current: Int, total: Int) {
        let normalizedTotal = max(1, total)
        self.total = normalizedTotal
        self.current = min(max(1, current), normalizedTotal)
    }
}

public enum CollectionQueueKind: Hashable, Sendable {
    case web, transcription
}

/// A shared in-memory queue. Each kind runs one task at a time in submission order.
/// A webpage can start while a video is still being transcribed.
public struct CollectionSubmissionQueue<Item: Sendable>: Sendable {
    private var pendingItems: [Item] = []
    private var activeItems: [CollectionQueueKind: Item] = [:]
    private var completedCount = 0
    private var totalCount = 0
    private let kind: @Sendable (Item) -> CollectionQueueKind
    private let deduplicationKey: @Sendable (Item) -> String?

    public init(
        kind: @escaping @Sendable (Item) -> CollectionQueueKind = { _ in .web },
        deduplicationKey: @escaping @Sendable (Item) -> String? = { _ in nil }
    ) {
        self.kind = kind
        self.deduplicationKey = deduplicationKey
    }

    public var progress: CollectionQueueProgress? {
        guard !activeItems.isEmpty else { return nil }
        return .init(current: completedCount + 1, total: totalCount)
    }

    public func isProcessing(_ kind: CollectionQueueKind) -> Bool {
        activeItems[kind] != nil
    }

    /// A deduplication key is reserved only while its item is waiting or running.
    @discardableResult
    public mutating func enqueue(_ item: Item) -> Bool {
        if let key = deduplicationKey(item),
           activeItems.values.contains(where: { deduplicationKey($0) == key })
            || pendingItems.contains(where: { deduplicationKey($0) == key }) {
            return false
        }
        if activeItems.isEmpty && pendingItems.isEmpty {
            completedCount = 0
            totalCount = 0
        }
        pendingItems.append(item)
        totalCount += 1
        return true
    }

    /// Starts the earliest queued item whose kind is available.
    public mutating func startNext() -> Item? {
        guard let index = pendingItems.firstIndex(where: { !isProcessing(kind($0)) }) else { return nil }
        let item = pendingItems.remove(at: index)
        activeItems[kind(item)] = item
        return item
    }

    /// Returns true when the completed item has no queued successors of that kind.
    @discardableResult
    public mutating func finishCurrent(in finishedKind: CollectionQueueKind = .web) -> Bool {
        guard activeItems.removeValue(forKey: finishedKind) != nil else { return false }
        completedCount += 1
        return !pendingItems.contains { kind($0) == finishedKind }
    }
}
