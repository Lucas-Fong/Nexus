import Darwin
import Foundation

/// The signed bundle identity selects both storage and update policy. Renaming an
/// app, passing a launch argument or changing preferences cannot switch editions.
public enum NexusEdition: String, Sendable {
    case local
    case beta

    public static let current = NexusEdition(bundleIdentifier: Bundle.main.bundleIdentifier)

    public init(bundleIdentifier: String?) {
        self = bundleIdentifier == Self.beta.bundleIdentifier ? .beta : .local
    }

    public var bundleIdentifier: String {
        switch self {
        case .local: "com.lucasfong.codex-notch"
        case .beta: "com.lucasfong.codex-notch.beta"
        }
    }

    public var displayName: String {
        resolvedDisplayName(in: Bundle.main.infoDictionary ?? [:])
    }

    package func resolvedDisplayName(in info: [String: Any]) -> String {
        if self == .beta { return "Nexus（内测版）" }
        // 正式版与本地开发版共用 Bundle ID，只有签名前标记为 local 的应用包显示开发版名称。
        if info["CFBundleIdentifier"] as? String == bundleIdentifier, info["NexusEdition"] as? String != rawValue {
            return "Nexus"
        }
        return "Nexus（本地开发版）"
    }

    public var applicationFileName: String {
        self == .beta ? "\(displayName).app" : "Nexus.app"
    }

    // Keep the original directory and defaults domain in place for local upgrades.
    public var dataDirectoryName: String { self == .beta ? "Nexus-Beta" : "Nexus" }

    /// Local development keeps its existing discovery behavior. Beta requires an
    /// opt-in for each integration, including when opening its settings page.
    public func allowsAutomaticDiscovery(isEnabled: Bool) -> Bool {
        self == .local || isEnabled
    }

    public func dataDirectory(in root: URL) -> URL {
        root.appendingPathComponent(dataDirectoryName, isDirectory: true)
    }

    /// Create the new private root before a nested store (e.g. ChatModel) creates
    /// its own subdirectory. Never follow a beta directory linked to local data.
    public func prepareDataDirectory(in root: URL) throws {
        guard self == .beta else { return }
        let parent = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard parent >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(parent) }
        guard mkdirat(parent, dataDirectoryName, 0o700) == 0 || errno == EEXIST else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let directory = openat(parent, dataDirectoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard directory >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(directory) }
        var info = stat()
        guard fstat(directory, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o777 == 0o700 else {
            throw CocoaError(.fileReadNoPermission)
        }
    }

    public func allowsOnlineUpdate(at application: URL, home: URL) -> Bool {
        guard self == .beta, application.isFileURL, application.lastPathComponent == applicationFileName else {
            return false
        }
        let parent = application.deletingLastPathComponent().standardizedFileURL.path
        return parent == "/Applications" || parent == home.appendingPathComponent("Applications").standardizedFileURL.path
    }

    /// Reject mispackaged copies before initializing any stores or stopping a sibling.
    /// Legacy local installations and unbundled tools have no edition marker.
    public func acceptsBundle(identifier: String?, marker: String?, fileName: String) -> Bool {
        guard marker == nil || marker == rawValue else { return false }
        if self == .beta {
            return identifier == bundleIdentifier && marker == rawValue && fileName != Self.local.applicationFileName
        }
        return (identifier == bundleIdentifier || (identifier == nil && marker == nil))
            && fileName != Self.beta.applicationFileName
    }
}
