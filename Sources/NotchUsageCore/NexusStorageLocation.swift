import Foundation

public enum NexusStorageLocation {
    public static let directoryName = name(for: Bundle.main.bundleIdentifier)

    public static func name(for bundleIdentifier: String?) -> String {
        bundleIdentifier == "com.lucasfong.nexus.trial" ? "Nexus Trial" : "Nexus"
    }

    public static func directory(in parent: URL) -> URL {
        parent.appendingPathComponent(directoryName, isDirectory: true)
    }
}
