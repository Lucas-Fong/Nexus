import Foundation
import NotchUsageCore

@MainActor
enum UsageSnapshotTests {
    static func run() {
        TestCase.run("decoder computes remaining usage and credits") {
            try decoderComputesRemainingUsageAndCredits()
        }
        TestCase.run("decoder represents missing usage as unknown") {
            try decoderRepresentsMissingUsageAsUnknown()
        }
        TestCase.run("decoder rejects out of range usage") {
            try decoderRejectsOutOfRangeUsage()
        }
        TestCase.run("decoder rejects JSON-RPC errors") {
            try decoderRejectsJSONRPCErrors()
        }
        TestCase.run("missing reset time formats as dash") {
            missingResetTimeFormatsAsDash()
        }
    }

    private static func decoderComputesRemainingUsageAndCredits() throws {
        let payload = """
        {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":3,"resetsAt":1790952331}},"rateLimitResetCredits":{"availableCount":3}}}
        """.data(using: .utf8)!

        let snapshot = try UsagePayloadDecoder.decode(
            payload,
            now: Date(timeIntervalSince1970: 1_790_000_000)
        )

        TestCase.expectEqual(snapshot.remainingPercent, 97)
        TestCase.expectEqual(snapshot.resetCredits, 3)
        TestCase.expectEqual(snapshot.resetAt?.timeIntervalSince1970, 1_790_952_331)
    }

    private static func decoderRepresentsMissingUsageAsUnknown() throws {
        let payload = "{\"id\":2,\"result\":{\"rateLimits\":{\"primary\":null}}}".data(using: .utf8)!

        let snapshot = try UsagePayloadDecoder.decode(payload, now: .distantPast)

        TestCase.expectNil(snapshot.remainingPercent)
        TestCase.expectNil(snapshot.resetAt)
        TestCase.expectNil(snapshot.resetCredits)
        TestCase.expectEqual(snapshot.remainingText, "剩余 —")
        TestCase.expectEqual(snapshot.resetCreditsText, "可用重置 —")
    }

    private static func decoderRejectsOutOfRangeUsage() throws {
        let payload = """
        {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":101,"resetsAt":1790952331}},"rateLimitResetCredits":{"availableCount":-1}}}
        """.data(using: .utf8)!

        let snapshot = try UsagePayloadDecoder.decode(payload, now: .distantPast)

        TestCase.expectNil(snapshot.remainingPercent)
        TestCase.expectNil(snapshot.resetCredits)
    }

    private static func decoderRejectsJSONRPCErrors() throws {
        let payload = """
        {"id":2,"error":{"code":-32000,"message":"not logged in"}}
        """.data(using: .utf8)!

        let didThrow: Bool
        do {
            _ = try UsagePayloadDecoder.decode(payload, now: .distantPast)
            didThrow = false
        } catch {
            didThrow = true
        }

        TestCase.expectEqual(didThrow, true)
    }

    private static func missingResetTimeFormatsAsDash() {
        let snapshot = UsageSnapshot(
            remainingPercent: 97,
            resetAt: nil,
            resetCredits: 3,
            fetchedAt: .distantPast
        )

        TestCase.expectEqual(snapshot.resetText(now: .now), "重置时间 —")
    }
}
