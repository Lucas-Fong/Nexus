import AppKit

@MainActor
public enum StatusItemFactory {
    public static func make(autosaveName: String) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = autosaveName
        // The app's enabled preference takes precedence over an old system-hidden state.
        item.isVisible = true
        item.behavior = [.removalAllowed]
        item.button?.image = ribbonTemplate
        item.button?.imagePosition = .imageOnly
        item.button?.toolTip = NexusEdition.current.displayName
        if NexusEdition.current == .beta {
            item.length = NSStatusItem.variableLength
            item.button?.imagePosition = .imageLeading
            item.button?.title = "内测"
        }
        return item
    }

    private static let ribbonTemplate: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let ribbon = NSBezierPath()
            ribbon.move(to: NSPoint(x: 1.6, y: 7.6))
            ribbon.curve(to: NSPoint(x: 2.4, y: 12.4), controlPoint1: NSPoint(x: 0.6, y: 9.4), controlPoint2: NSPoint(x: 0.9, y: 11.2))
            ribbon.curve(to: NSPoint(x: 12, y: 17), controlPoint1: NSPoint(x: 5.1, y: 14.6), controlPoint2: NSPoint(x: 9.6, y: 17))
            ribbon.curve(to: NSPoint(x: 14.8, y: 15.5), controlPoint1: NSPoint(x: 13.2, y: 17), controlPoint2: NSPoint(x: 14, y: 16.5))
            ribbon.line(to: NSPoint(x: 16.8, y: 12.5))
            ribbon.curve(to: NSPoint(x: 16.1, y: 7.7), controlPoint1: NSPoint(x: 17.9, y: 10.8), controlPoint2: NSPoint(x: 17.5, y: 9.1))
            ribbon.line(to: NSPoint(x: 12.2, y: 2.2))
            ribbon.curve(to: NSPoint(x: 8, y: 1.6), controlPoint1: NSPoint(x: 11.1, y: 0.8), controlPoint2: NSPoint(x: 9.6, y: 0.7))
            ribbon.curve(to: NSPoint(x: 1.6, y: 7.6), controlPoint1: NSPoint(x: 5, y: 3), controlPoint2: NSPoint(x: 2.9, y: 5.5))
            ribbon.close()

            ribbon.move(to: NSPoint(x: 5.5, y: 8.7))
            ribbon.curve(to: NSPoint(x: 12.8, y: 13.3), controlPoint1: NSPoint(x: 7.4, y: 10.7), controlPoint2: NSPoint(x: 10.8, y: 12.7))
            ribbon.curve(to: NSPoint(x: 11.4, y: 5.2), controlPoint1: NSPoint(x: 12.5, y: 10.9), controlPoint2: NSPoint(x: 12, y: 7.2))
            ribbon.curve(to: NSPoint(x: 5.5, y: 8.7), controlPoint1: NSPoint(x: 9.3, y: 5.9), controlPoint2: NSPoint(x: 7, y: 7.3))
            ribbon.close()

            ribbon.windingRule = .evenOdd
            NSColor.black.setFill()
            ribbon.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = NexusEdition.current.displayName
        return image
    }()
}
