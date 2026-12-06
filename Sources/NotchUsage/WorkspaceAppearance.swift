import AppKit
import NotchUsageCore

@MainActor
enum WorkspaceAppearanceApplier {
    static func apply(_ appearance: WorkspaceAppearance, to window: NSWindow) {
        switch appearance {
        case .system:
            window.appearance = nil
        case .dark:
            window.appearance = NSAppearance(named: .darkAqua)
        case .light:
            window.appearance = NSAppearance(named: .aqua)
        }
    }
}
