import Foundation
import NotchUsageCore

@MainActor
enum LocalCLIEnvironmentTests {
    static func run() {
        TestCase.run("local CLI environment preserves variables and prepends Node lookup paths") {
            let environment = LocalCLIEnvironment.resolved(
                current: [
                    "PATH": "/usr/bin:/bin",
                    "UNCHANGED": "value"
                ],
                homeDirectory: "/Users/fixture"
            )

            TestCase.expectEqual(environment["UNCHANGED"], "value")
            TestCase.expectEqual(
                environment["PATH"],
                "/opt/homebrew/bin:/usr/local/bin:/Users/fixture/.local/bin:/Users/fixture/bin:/usr/bin:/bin"
            )
        }
    }
}
