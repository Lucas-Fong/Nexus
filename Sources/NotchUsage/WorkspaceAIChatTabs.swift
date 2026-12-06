import AppKit
import NotchUsageCore
import SwiftUI

struct WorkspaceChatStatus: View {
    let color: Color
    let detail: String

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .help(detail)
            .accessibilityLabel("对话状态")
            .accessibilityValue(detail)
    }
}

struct WorkspaceAIChatTabs: View {
    struct Tab: Identifiable {
        let id: WorkspaceTranscriptSource
        let title: String
        let icon: PopupWorkspaceSettingsSidebarIcon
        let status: WorkspaceChatStatus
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
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                        Spacer(minLength: 4)
                        tab.status.accessibilityHidden(true)
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: NotchCardLayout.aiChatTabsHeight)
                    .background(
                        shape.fill(isSelected ? Color.accentColor.opacity(0.19) : Color.primary.opacity(isHovered ? 0.16 : 0.10))
                    )
                    .overlay {
                        shape.strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.75) : Color.primary.opacity(isHovered ? 0.36 : 0.24),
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
