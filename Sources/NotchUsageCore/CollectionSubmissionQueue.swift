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
    private var activeKinds: Set<CollectionQueueKind> = []
    private var completedCount = 0
    private var totalCount = 0
    private let kind: @Sendable (Item) -> CollectionQueueKind

    public init(kind: @escaping @Sendable (Item) -> CollectionQueueKind = { _ in .web }) {
        self.kind = kind
    }

    public var progress: CollectionQueueProgress? {
        guard !activeKinds.isEmpty else { return nil }
        return .init(current: completedCount + 1, total: totalCount)
    }

    public func isProcessing(_ kind: CollectionQueueKind) -> Bool {
        activeKinds.contains(kind)
    }

    public mutating func enqueue(_ item: Item) {
        if activeKinds.isEmpty && pendingItems.isEmpty {
            completedCount = 0
            totalCount = 0
        }
        pendingItems.append(item)
        totalCount += 1
    }

    /// Starts the earliest queued item whose kind is available.
    public mutating func startNext() -> Item? {
        guard let index = pendingItems.firstIndex(where: { !activeKinds.contains(kind($0)) }) else { return nil }
        let item = pendingItems.remove(at: index)
        activeKinds.insert(kind(item))
        return item
    }

    /// Returns true when the completed item has no queued successors of that kind.
    @discardableResult
    public mutating func finishCurrent(in finishedKind: CollectionQueueKind = .web) -> Bool {
        guard activeKinds.remove(finishedKind) != nil else { return false }
        completedCount += 1
        return !pendingItems.contains { kind($0) == finishedKind }
    }
}
