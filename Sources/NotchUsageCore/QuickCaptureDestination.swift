import Foundation

extension QuickCaptureDestination {
    // The composer and settings share this key independently of the notes provider.
    public static func load(from defaults: UserDefaults) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .flomo
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
    }
}
