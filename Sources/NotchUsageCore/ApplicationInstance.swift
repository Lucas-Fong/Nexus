import Foundation

public struct ApplicationInstance: Equatable, Sendable {
    public let bundleIdentifier: String?
    public let processIdentifier: Int32

    public init(bundleIdentifier: String?, processIdentifier: Int32) {
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
    }
}

public enum DuplicateInstanceResolver {
    public static func processIdentifiersToTerminate(
        bundleIdentifier: String,
        currentProcessIdentifier: Int32,
        instances: [ApplicationInstance]
    ) -> [Int32] {
        instances.compactMap { instance in
            guard instance.bundleIdentifier == bundleIdentifier,
                  instance.processIdentifier != currentProcessIdentifier else {
                return nil
            }
            return instance.processIdentifier
        }
    }
}
