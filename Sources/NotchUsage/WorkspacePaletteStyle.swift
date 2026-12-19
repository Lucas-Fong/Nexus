import NotchUsageCore
import SwiftUI

struct WorkspacePaletteColors {
    let surface: Color
    let sidebar: Color
    let accent: Color
    let controlFill: Color

    init(surface: UInt32, sidebar: UInt32, accent: UInt32, controlFill: UInt32) {
        self.surface = Color(workspaceRGB: surface)
        self.sidebar = Color(workspaceRGB: sidebar)
        self.accent = Color(workspaceRGB: accent)
        self.controlFill = Color(workspaceRGB: controlFill)
    }
}

extension WorkspacePalette {
    var title: String {
        switch self {
        case .classic: "经典"
        case .mistBlue: "雾蓝"
        case .softMoss: "浅苔绿"
        case .mutedLavender: "灰紫"
        }
    }

    func colors(for scheme: ColorScheme) -> WorkspacePaletteColors? {
        switch (self, scheme) {
        case (.classic, _):
            nil
        case (.mistBlue, .dark):
            WorkspacePaletteColors(surface: 0x202A35, sidebar: 0x283643, accent: 0xA4BED2, controlFill: 0x416178)
        case (.mistBlue, _):
            WorkspacePaletteColors(surface: 0xF0F5F9, sidebar: 0xE4EDF4, accent: 0x416178, controlFill: 0x416178)
        case (.softMoss, .dark):
            WorkspacePaletteColors(surface: 0x242D26, sidebar: 0x2C382F, accent: 0xACC6AE, controlFill: 0x45664C)
        case (.softMoss, _):
            WorkspacePaletteColors(surface: 0xF1F5EF, sidebar: 0xE6EEE2, accent: 0x45664C, controlFill: 0x45664C)
        case (.mutedLavender, .dark):
            WorkspacePaletteColors(surface: 0x2A2531, sidebar: 0x352D3D, accent: 0xC4B0D2, controlFill: 0x68567A)
        case (.mutedLavender, _):
            WorkspacePaletteColors(surface: 0xF5F1F7, sidebar: 0xEEE7F2, accent: 0x68567A, controlFill: 0x68567A)
        }
    }
}

private struct WorkspacePaletteKey: EnvironmentKey {
    static let defaultValue: WorkspacePaletteColors? = nil
}

extension EnvironmentValues {
    fileprivate var workspacePaletteColors: WorkspacePaletteColors? {
        get { self[WorkspacePaletteKey.self] }
        set { self[WorkspacePaletteKey.self] = newValue }
    }

    var workspaceAccent: Color { workspacePaletteColors?.accent ?? .accentColor }
    var workspaceControlFill: Color { workspacePaletteColors?.controlFill ?? .accentColor }
}

extension View {
    func workspacePalette(_ colors: WorkspacePaletteColors?) -> some View {
        environment(\.workspacePaletteColors, colors)
            .tint(colors?.controlFill)
    }
}

extension Color {
    /// Nil means the provider has no calendar color; callers fall back to the workspace accent.
    init?(calendarColor: CalendarColor?) {
        guard let calendarColor else { return nil }
        self.init(.sRGB, red: calendarColor.red, green: calendarColor.green,
                  blue: calendarColor.blue, opacity: calendarColor.alpha)
    }
}

private extension Color {
    init(workspaceRGB rgb: UInt32) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
