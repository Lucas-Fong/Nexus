import Foundation

public struct UsageSnapshot: Equatable, Sendable {
    public let remainingPercent: Int?
    public let resetAt: Date?
    public let resetCredits: Int?
    public let fetchedAt: Date

    public init(
        remainingPercent: Int?,
        resetAt: Date?,
        resetCredits: Int?,
        fetchedAt: Date
    ) {
        self.remainingPercent = remainingPercent
        self.resetAt = resetAt
        self.resetCredits = resetCredits
        self.fetchedAt = fetchedAt
    }

    public var remainingText: String {
        remainingPercent.map { "剩余 \($0)%" } ?? "剩余 —"
    }

    public var resetCreditsText: String {
        resetCredits.map { "可用重置 \($0) 次" } ?? "可用重置 —"
    }

    public func resetText(now: Date) -> String {
        guard let resetAt else { return "重置时间 —" }
        if resetAt <= now { return "正在重置…" }
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "重置于 \(formatter.string(from: resetAt))"
    }

    public func fetchedText() -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: fetchedAt)
    }
}

public enum UsagePayloadDecoderError: Error, Equatable, Sendable {
    case jsonRPCError
    case missingResult
}

public enum UsagePayloadDecoder {
    public static func decode(_ data: Data, now: Date) throws -> UsageSnapshot {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.error == nil else { throw UsagePayloadDecoderError.jsonRPCError }
        guard let result = response.result else { throw UsagePayloadDecoderError.missingResult }

        let primary = result.rateLimits?.primary
        let usedPercent = primary?.usedPercent.flatMap { (0...100).contains($0) ? $0 : nil }
        let resetCredits = result.rateLimitResetCredits?.availableCount.flatMap {
            $0 >= 0 ? $0 : nil
        }

        return UsageSnapshot(
            remainingPercent: usedPercent.map { 100 - $0 },
            resetAt: primary?.resetsAt.map(Date.init(timeIntervalSince1970:)),
            resetCredits: resetCredits,
            fetchedAt: now
        )
    }

    private struct Response: Decodable {
        let result: PayloadResult?
        let error: JSONRPCError?
    }

    private struct JSONRPCError: Decodable {
    }

    private struct PayloadResult: Decodable {
        let rateLimits: RateLimits?
        let rateLimitResetCredits: ResetCredits?
    }

    private struct RateLimits: Decodable {
        let primary: RateLimitWindow?
    }

    private struct RateLimitWindow: Decodable {
        let usedPercent: Int?
        let resetsAt: TimeInterval?
    }

    private struct ResetCredits: Decodable {
        let availableCount: Int?
    }
}

public enum JSONRPCResponseValidator {
    public static func validateSuccess(_ data: Data) throws {
        guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UsagePayloadDecoderError.missingResult
        }
        if let error = response["error"], !(error is NSNull) {
            throw UsagePayloadDecoderError.jsonRPCError
        }
        guard let result = response["result"], !(result is NSNull) else {
            throw UsagePayloadDecoderError.missingResult
        }
    }
}
