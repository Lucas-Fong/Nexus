import SwiftUI

struct SettingsPrimaryControl<Content: View>: View {
    @Environment(\.workspaceAccent) private var accent
    let title: String
    var detail: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            content.fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct SettingsListGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    // In the classic palette the window and list can share the same background.
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
        }
    }
}

struct SettingsRowDivider: View {
    var body: some View { Divider().padding(.leading, 60) }
}

struct SettingsRowIcon: View {
    @Environment(\.workspaceAccent) private var accent
    let symbol: String
    var active = true

    var body: some View {
        let color = active ? accent : Color.secondary
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 32, height: 32)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

struct SettingsControlRow<Control: View>: View {
    let symbol: String
    let title: String
    let detail: String
    var active = true
    var detailLineLimit: Int? = 1
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            SettingsRowIcon(symbol: symbol, active: active)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.medium)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(detailLineLimit)
            }
            Spacer(minLength: 0)
            control.fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

struct SettingsDetailRow: View {
    @Environment(\.workspaceAccent) private var accent
    @State private var hovering = false
    let symbol: String
    let title: String
    let detail: String
    let status: String
    var active = true
    var statusColor: Color? = nil
    var detailLineLimit: Int? = 1
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsControlRow(symbol: symbol, title: title, detail: detail, active: active,
                               detailLineLimit: detailLineLimit) {
                Text(status).font(.callout.weight(.medium))
                    .foregroundStyle(statusColor ?? (active ? accent : .secondary))
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .background(hovering ? accent.opacity(0.06) : Color.clear)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue("\(status)，\(detail)")
        .help(detail)
    }
}

struct SettingsDetailSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var doneShortcut: KeyboardShortcut = .defaultAction
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(doneShortcut)
            }
            content
        }
        .padding(22)
        .frame(width: 460)
    }
}
