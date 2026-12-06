import Foundation

@MainActor
enum TestCase {
    private(set) static var failureCount = 0

    static func run(_ name: String, _ body: () throws -> Void) {
        do {
            try body()
            print("PASS: \(name)")
        } catch {
            failureCount += 1
            fputs("FAIL: \(name): \(error)\n", stderr)
        }
    }

    static func run(_ name: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            print("PASS: \(name)")
        } catch {
            failureCount += 1
            fputs("FAIL: \(name): \(error)\n", stderr)
        }
    }

    static func expectEqual<T: Equatable>(
        _ actual: T,
        _ expected: T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard actual != expected else { return }
        failureCount += 1
        fputs("FAIL: \(file):\(line): expected \(expected), got \(actual)\n", stderr)
    }

    static func expectNil<T>(
        _ value: T?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard value != nil else { return }
        failureCount += 1
        fputs("FAIL: \(file):\(line): expected nil, got \(String(describing: value))\n", stderr)
    }
}
