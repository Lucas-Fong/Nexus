import AppKit
import NotchUsageCore
import SwiftUI

struct WorkspaceStatusDetail {
    let state: WorkspaceStatus
    let detail: String
}

extension WorkspaceAIChatStatus {
    var indicator: some View {
        HStack(spacing: 4) {
            ZStack {
                if let symbol = activity.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 11, height: 12)
            Circle()
                .fill(connection.color)
                .frame(width: 6, height: 6)
        }
        .contentShape(Rectangle())
        .help(detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("AI 状态")
        .accessibilityValue(detail)
    }
}

extension WorkspaceStatus {
    var color: Color {
        switch self {
        case .ready: .green
        case .unread: .blue
        case .busy, .warning: .orange
        case .unconfigured: .gray
        case .error: .red
        }
    }
}

struct WorkspaceAIChatTabs: View {
    @Environment(\.workspaceAccent) private var workspaceAccent
    struct Tab: Identifiable {
        let id: WorkspaceTranscriptSource
        let title: String
        let icon: PopupWorkspaceSettingsSidebarIcon
        let status: WorkspaceAIChatStatus
        let fontSize: WorkspaceFontSize
    }

    let tabs: [Tab]
    let selected: WorkspaceTranscriptSource
    let onSelect: (WorkspaceTranscriptSource) -> Void
    @State private var hoveredTab: WorkspaceTranscriptSource?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                let isSelected = tab.id == selected
                let isHovered = tab.id == hoveredTab
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                Button {
                    hoveredTab = nil
                    onSelect(tab.id)
                } label: {
                    HStack(spacing: 4) {
                        WorkspaceApplicationIconView(icon: tab.icon, size: 16)
                        Text(tab.title)
                            .font(.system(size: tab.fontSize.points(11), weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                        Spacer(minLength: 4)
                        tab.status.indicator.accessibilityHidden(true)
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: NotchCardLayout.aiChatTabsHeight)
                    .background(
                        shape.fill(isSelected ? workspaceAccent.opacity(0.19) : Color.primary.opacity(isHovered ? 0.16 : 0.10))
                    )
                    .overlay {
                        shape.strokeBorder(
                            isSelected ? workspaceAccent.opacity(0.75) : Color.primary.opacity(isHovered ? 0.36 : 0.24),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                    }
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .background {
                    WorkspaceTabHoverRegion { isInside in
                        if isInside {
                            hoveredTab = tab.id
                        } else if hoveredTab == tab.id {
                            hoveredTab = nil
                        }
                    }
                    .allowsHitTesting(false)
                }
                .accessibilityLabel(tab.title)
                .accessibilityValue(tab.status.detail)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("nexus-ai-tab-\(tab.title)")
                .help(tab.status.detail)
            }
        }
        .task(id: hoveredTab) {
            guard let target = hoveredTab, target != selected else { return }
            do {
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                return
            }
            guard !Task.isCancelled, hoveredTab == target else { return }
            onSelect(target)
        }
    }
}

private struct WorkspaceTabHoverRegion: NSViewRepresentable {
    let onHover: (Bool) -> Void

    final class Coordinator {
        var onHover: (Bool) -> Void

        init(onHover: @escaping (Bool) -> Void) {
            self.onHover = onHover
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onHover: onHover)
    }

    func makeNSView(context: Context) -> HoverTrackingView {
        let coordinator = context.coordinator
        return HoverTrackingView(
            frame: .zero,
            entered: { [weak coordinator] in coordinator?.onHover(true) },
            exited: { [weak coordinator] in coordinator?.onHover(false) }
        )
    }

    func updateNSView(_ view: HoverTrackingView, context: Context) {
        context.coordinator.onHover = onHover
    }
}
