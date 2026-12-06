import Foundation
import NotchUsageCore

@MainActor
enum CodexUsageClientTests {
    static func run() {
        TestCase.run("locator prefers executable CODEX_BIN override") {
            let path = CodexExecutableLocator.preferredPath(
                environment: ["CODEX_BIN": "/custom/codex"],
                candidates: ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"],
                isExecutable: { $0 == "/custom/codex" }
            )

            TestCase.expectEqual(path, "/custom/codex")
        }

        TestCase.run("locator skips unavailable paths") {
            let path = CodexExecutableLocator.preferredPath(
                environment: ["CODEX_BIN": "/missing/codex"],
                candidates: ["/also-missing/codex"],
                isExecutable: { _ in false }
            )

            TestCase.expectNil(path)
        }

        TestCase.run("duplicate resolver selects only another matching instance") {
            let processIDs = DuplicateInstanceResolver.processIdentifiersToTerminate(
                bundleIdentifier: "com.lucasfong.codex-notch",
                currentProcessIdentifier: 30,
                instances: [
                    ApplicationInstance(bundleIdentifier: "com.lucasfong.codex-notch", processIdentifier: 30),
                    ApplicationInstance(bundleIdentifier: "com.lucasfong.codex-notch", processIdentifier: 20),
                    ApplicationInstance(bundleIdentifier: "com.example.other", processIdentifier: 10),
                    ApplicationInstance(bundleIdentifier: nil, processIdentifier: 5)
                ]
            )

            TestCase.expectEqual(processIDs, [20])
        }
    }
}
