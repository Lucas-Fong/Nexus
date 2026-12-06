import Foundation

public enum CodexExecutableLocator {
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
        let override = environment["CODEX_BIN"].flatMap { $0.isEmpty ? nil : $0 }
        return ([override].compactMap { $0 } + candidates).first(where: isExecutable)
    }

    private static var defaultCandidates: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.local/bin/codex",
            "\(home)/bin/codex"
        ]
    }
}
