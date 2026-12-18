import AppKit
import NotchUsageCore
import SwiftUI

struct WorkspaceApplicationIconView: View {
    let icon: PopupWorkspaceSettingsSidebarIcon
    var size: CGFloat = 20

    var body: some View {
        let visibleSize = size * 0.8
        Group {
            if case let .application(application) = icon,
               let image = Self.applicationIcon(for: application) {
                // The Notion and TickTick artwork fills its canvas. The other
                // app icons already include transparent margins of about 10% per edge.
                let artworkSize = switch application {
                case .notion, .tickTick: visibleSize
                default: size
                }
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: artworkSize, height: artworkSize)
            } else {
                Image(systemName: icon.fallbackSystemSymbolName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: visibleSize, height: visibleSize)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static func applicationIcon(
        for application: PopupWorkspaceSettingsConnectedApplication
    ) -> NSImage? {
        if application == .obsidian,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "md.obsidian") {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        let name = application.bundledIconResourceName
        let png = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "SidebarIcons")
        let svg = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "SidebarIcons")
        guard let resource = png ?? svg else { return nil }
        return NSImage(contentsOf: resource)
    }
}
