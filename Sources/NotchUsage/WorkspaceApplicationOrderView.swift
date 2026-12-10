import SwiftUI
import UniformTypeIdentifiers
import NotchUsageCore

private enum WorkspaceOrderRow: Hashable, Sendable {
    case section(WorkspaceCardSection)
    case conversation(WorkspaceTranscriptSource)

    var title: String {
        switch self {
        case .section(let section): section.title
        case .conversation(let source): source.settingsSection.rawValue
        }
    }

    var icon: PopupWorkspaceSettingsSidebarIcon {
        switch self {
        case .section(.aiChat): .system("bubble.left.and.bubble.right")
        case .section(.tickTick): PopupWorkspaceSettingsSection.tickTick.sidebarIcon
        case .section(.notion): PopupWorkspaceSettingsSection.notion.sidebarIcon
        case .section(.calendar): PopupWorkspaceSettingsSection.calendar.sidebarIcon
        case .section(.quickCapture): PopupWorkspaceSettingsSection.quickCapture.sidebarIcon
        case .conversation(let source): source.settingsSection.sidebarIcon
        }
    }

    var identifier: String {
        switch self {
        case .section(let section): section.rawValue
        case .conversation(let source): source.rawValue
        }
    }

    func isSibling(of other: Self) -> Bool {
        switch (self, other) {
        case (.section, .section), (.conversation, .conversation): true
        default: false
        }
    }
}

private struct WorkspaceApplicationDragSession: Sendable {
    let row: WorkspaceOrderRow
    let token = UUID()

    var payload: Data {
        Data("nexus-application-order:\(token.uuidString):\(row.identifier)".utf8)
    }
}

struct WorkspaceApplicationOrderView: View {
    typealias PreferenceChange = @MainActor @Sendable (inout PopupWorkspacePreferences) -> Void

    let preferences: PopupWorkspacePreferences
    let onUpdate: @MainActor @Sendable (PreferenceChange) -> Void
    @State private var dropTarget: WorkspaceOrderRow?
    @State private var dragSession: WorkspaceApplicationDragSession?
    private let rowHeight: CGFloat = 44

    var body: some View {
        GroupBox("工作台应用顺序") {
            VStack(alignment: .leading, spacing: 8) {
                Text("拖动区块或点击上下箭头调整工作台顺序。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(spacing: 6) {
                    let sections = preferences.sectionOrder
                    ForEach(sections) { section in
                        VStack(spacing: 6) {
                            orderRow(.section(section), isFirst: sections.first == section, isLast: sections.last == section)
                            if section == .aiChat {
                                conversationRows
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .accessibilityIdentifier("workspace-application-order")
    }

    private var conversationRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("按组内顺序显示前 \(PopupWorkspacePreferences.visibleConversationLimit) 个已开启的 AI。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
                .padding(.bottom, 2)
            let conversations = preferences.conversationOrder
            ForEach(conversations) { source in
                orderRow(
                    .conversation(source),
                    isFirst: conversations.first == source,
                    isLast: conversations.last == source
                )
            }
        }
        .padding(.leading, 24)
        .accessibilityIdentifier("workspace-conversation-order")
    }

    private func status(for row: WorkspaceOrderRow) -> String? {
        switch row {
        case .section(.aiChat):
            "\(preferences.visibleConversationSources.count) / \(PopupWorkspacePreferences.visibleConversationLimit) 个 AI"
        case .section(let section):
            section.isVisible(in: preferences) ? nil : "未显示"
        case .conversation(let source):
            if !source.isEnabled(in: preferences) { "未开启" }
            else if preferences.visibleConversationSources.contains(source) { "显示中" }
            else { "超出上限" }
        }
    }

    private func orderRow(_ row: WorkspaceOrderRow, isFirst: Bool, isLast: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .help("拖拽调整顺序")
            WorkspaceApplicationIconView(icon: row.icon)
            Text(row.title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let status = status(for: row) {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                move(row, by: -1)
            } label: {
                Image(systemName: "chevron.up")
                    .frame(width: 22, height: 24)
            }
            .disabled(isFirst)
            .help("上移 \(row.title)")
            .accessibilityLabel("上移 \(row.title)")
            Button {
                move(row, by: 1)
            } label: {
                Image(systemName: "chevron.down")
                    .frame(width: 22, height: 24)
            }
            .disabled(isLast)
            .help("下移 \(row.title)")
            .accessibilityLabel("下移 \(row.title)")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .frame(height: rowHeight)
        .background(dropTarget == row ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onDrag {
            let session = WorkspaceApplicationDragSession(row: row)
            dragSession = session
            let payload = session.payload
            let provider = NSItemProvider()
            provider.registerDataRepresentation(
                forTypeIdentifier: UTType.utf8PlainText.identifier,
                visibility: .all
            ) { completion in
                completion(payload, nil)
                return nil
            }
            return provider
        }
        .onDrop(of: [.utf8PlainText], delegate: WorkspaceApplicationDropDelegate(
            target: row,
            rowHeight: rowHeight,
            dragSession: $dragSession,
            dropTarget: $dropTarget,
            onMove: { source, after in
                move(source, relativeTo: row, after: after)
            }
        ))
        .accessibilityIdentifier("workspace-order-\(row.identifier)")
    }

    private func move(_ row: WorkspaceOrderRow, by offset: Int) {
        onUpdate { preferences in
            switch row {
            case .section(let section): preferences.moveSection(section, by: offset)
            case .conversation(let source): preferences.moveConversation(source, by: offset)
            }
        }
    }

    private func move(_ source: WorkspaceOrderRow, relativeTo target: WorkspaceOrderRow, after: Bool) {
        onUpdate { preferences in
            switch (source, target) {
            case (.section(let source), .section(let target)):
                preferences.moveSection(source, relativeTo: target, after: after)
            case (.conversation(let source), .conversation(let target)):
                preferences.moveConversation(source, relativeTo: target, after: after)
            default:
                break
            }
        }
    }
}

private struct WorkspaceApplicationDropDelegate: DropDelegate {
    let target: WorkspaceOrderRow
    let rowHeight: CGFloat
    @Binding var dragSession: WorkspaceApplicationDragSession?
    @Binding var dropTarget: WorkspaceOrderRow?
    let onMove: @MainActor @Sendable (WorkspaceOrderRow, Bool) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        dragSession?.row.isSibling(of: target) == true && info.hasItemsConforming(to: [.utf8PlainText])
    }

    func dropEntered(info: DropInfo) {
        dropTarget = target
    }

    func dropExited(info: DropInfo) {
        if dropTarget == target { dropTarget = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let session = dragSession, session.row != target, session.row.isSibling(of: target),
              let provider = info.itemProviders(for: [.utf8PlainText]).first else {
            dragSession = nil
            dropTarget = nil
            return false
        }
        let expectedPayload = session.payload
        let source = session.row
        let after = info.location.y > rowHeight / 2
        let onMove = onMove
        dragSession = nil
        dropTarget = nil
        // Use a system-recognized drag type, but only accept this internal
        // session's payload. An unrelated text drop cannot reorder applications.
        provider.loadDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier) { data, _ in
            guard data == expectedPayload else { return }
            Task { @MainActor in onMove(source, after) }
        }
        return true
    }
}
