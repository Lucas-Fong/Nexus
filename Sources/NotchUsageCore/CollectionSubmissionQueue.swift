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

/// An in-memory FIFO queue for collection submissions. It deliberately has no persistence:
/// after an app restart Nexus must not continue writing a user's destination unattended.
public struct CollectionSubmissionQueue<Item: Sendable>: Sendable {
    private var pendingItems: [Item] = []
    private var isProcessingCurrent = false
    private var completedCount = 0
    private var totalCount = 0

    public init() {}

    public var progress: CollectionQueueProgress? {
        guard isProcessingCurrent else { return nil }
        return .init(current: 1, total: pendingItems.count + 1)
    }

    public mutating func enqueue(_ item: Item) {
        if isDrained {
            completedCount = 0
            totalCount = 0
        }
        pendingItems.append(item)
        totalCount += 1
    }

    /// Starts one item only. Callers must finish it before another source can be dequeued.
    public mutating func startNext() -> Item? {
        guard !isProcessingCurrent, !pendingItems.isEmpty else { return nil }
        isProcessingCurrent = true
        return pendingItems.removeFirst()
    }

    /// Returns true only when the completed item drained the current batch.
    @discardableResult
    public mutating func finishCurrent() -> Bool {
        guard isProcessingCurrent else { return false }
        isProcessingCurrent = false
        completedCount += 1
        return isDrained
    }

    private var isDrained: Bool {
        !isProcessingCurrent && pendingItems.isEmpty && totalCount > 0 && completedCount == totalCount
    }
}
