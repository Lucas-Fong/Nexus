import Foundation

public enum DSHExecutableLocator {
    public static func locate() -> String? {
        preferredPath(
            environment: ProcessInfo.processInfo.environment,
            candidates: defaultCandidates,
            isExecutable: FileManager.default.isExecutableFile(atPath:)
        )
    }

    public static func preferredPath(
        environment: [String: String],
        candidates: [String],
        isExecutable: (String) -> Bool
    ) -> String? {
        let override = environment["DSH_BIN"].flatMap { $0.isEmpty ? nil : $0 }
        return ([override].compactMap { $0 } + candidates).first(where: isExecutable)
    }

    private static var defaultCandidates: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh",
            "/opt/homebrew/bin/dsh",
            "/usr/local/bin/dsh",
            "\(home)/.local/bin/dsh",
            "\(home)/bin/dsh"
        ]
    }
}
