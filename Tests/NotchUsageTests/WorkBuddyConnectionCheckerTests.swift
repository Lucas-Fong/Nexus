import Foundation
import NotchUsageCore

@MainActor
enum WorkBuddyConnectionCheckerTests {
    static func run() async {
        TestCase.run("WorkBuddy locator prefers executable WORKBUDDY_BIN override") {
            let path = WorkBuddyExecutableLocator.preferredPath(
                environment: ["WORKBUDDY_BIN": "/custom/codebuddy"],
                candidates: ["/Applications/WorkBuddy.app/Contents/Resources/app.asar.unpacked/cli/bin/codebuddy"],
                isExecutable: { $0 == "/custom/codebuddy" }
            )

            TestCase.expectEqual(path, "/custom/codebuddy")
        }

        await TestCase.run("WorkBuddy connection check supplies the local Node path to its CLI") {
            let checker = WorkBuddyConnectionChecker(
                executablePath: "/fixture/codebuddy",
                processEnvironment: ["PATH": "/opt/homebrew/bin:/usr/bin:/bin"],
                versionReader: { _, _, environment in
                    guard environment["PATH"] == "/opt/homebrew/bin:/usr/bin:/bin" else {
                        throw WorkBuddyConnectionError.processFailed
                    }
                    return "1.2.3"
                }
            )

            TestCase.expectEqual(
                await checker.check(),
                .available(version: "1.2.3")
            )
        }

        await TestCase.run("WorkBuddy connection check explains a missing local CLI") {
            let checker = WorkBuddyConnectionChecker(
                executablePath: "/fixture/codebuddy",
                versionReader: { _, _, _ in throw WorkBuddyConnectionError.cliNotFound }
            )

            TestCase.expectEqual(
                await checker.check(),
                .unavailable(message: "未找到 CodeBuddy CLI")
            )
        }
    }
}
