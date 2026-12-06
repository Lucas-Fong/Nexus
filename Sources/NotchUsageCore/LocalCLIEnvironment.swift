import Foundation

public enum LocalCLIEnvironment {
    public static func resolved(
        current: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [String: String] {
        let existingPaths = current["PATH"]?.split(separator: ":").map(String.init) ?? []
        let preferredPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(homeDirectory)/.local/bin",
            "\(homeDirectory)/bin"
        ]
        let path = Array(NSOrderedSet(array: preferredPaths + existingPaths))
            .compactMap { $0 as? String }
            .joined(separator: ":")

        var environment = current
        environment["PATH"] = path
        return environment
    }
}
