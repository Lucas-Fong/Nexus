import NotchUsageCore
import SwiftUI

struct FeatureDestinationSection<PickerContent: View, Summary: View>: View {
    let title: String
    let service: PopupWorkspaceSettingsSection
    let openService: (PopupWorkspaceSettingsSection) -> Void
    @ViewBuilder let picker: PickerContent
    @ViewBuilder let summary: Summary

    var body: some View {
        SettingsListGroup(title: title) {
            HStack(spacing: 12) {
                SettingsRowIcon(symbol: "tray.and.arrow.down")
                picker.labelsHidden().pickerStyle(.segmented)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            SettingsRowDivider()
            HStack(spacing: 12) {
                SettingsRowIcon(symbol: "folder")
                VStack(alignment: .leading, spacing: 4) {
                    summary
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                Spacer(minLength: 0)
                Button("设置 \(service.rawValue)") { openService(service) }
                    .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }
}

struct FeatureShortcutRow: View {
    let symbol: String
    let label: String
    let scope: String
    let shortcut: NotionMeetingNotesShortcut
    let defaultValue: NotionMeetingNotesShortcut
    let update: (NotionMeetingNotesShortcut) -> Void

    var body: some View {
        HStack(spacing: 12) {
            SettingsRowIcon(symbol: symbol)
            VStack(alignment: .leading, spacing: 4) {
                Text(label).fontWeight(.medium)
                Text(scope).font(.callout).foregroundStyle(.secondary)
            }
            .frame(width: 104, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            MeetingNotesShortcutRecorder(label: label, shortcut: shortcut, onShortcutCaptured: update)
                .frame(minWidth: 130, idealWidth: 210, maxWidth: 210)
                .frame(height: 30)
                .help(shortcut.displayName)
            Button("恢复默认") { update(defaultValue) }
                .buttonStyle(.bordered)
                .fixedSize()
                .accessibilityLabel("恢复\(label)的默认快捷键")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}
