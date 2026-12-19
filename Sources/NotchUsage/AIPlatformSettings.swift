import NotchUsageCore
import SwiftUI

struct AIPlatformSettings<Actions: View, Options: View>: View {
    let title: String
    let displayDetail: String?
    @Binding var isDisplayed: Bool
    let connection: AIConnectionSummary
    var displayHint = ""
    var resultIdentifier: String? = nil
    @ViewBuilder let actions: Actions
    @ViewBuilder let options: Options

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsPrimaryControl(title: title, detail: displayDetail) {
                Toggle(title, isOn: $isDisplayed)
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityHint(displayDetail ?? displayHint)
            }
            SettingsListGroup(title: "本地连接") {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        status
                        Spacer(minLength: 0)
                        actions.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        status
                        actions
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            options
        }
    }

    private var status: some View {
        HStack(spacing: 12) {
            indicator
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(connection.title).fontWeight(.medium)
                let detail = Text(connection.detail)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let resultIdentifier {
                    detail.accessibilityIdentifier(resultIdentifier)
                } else {
                    detail
                }
            }
        }
    }

    @ViewBuilder
    private var indicator: some View {
        switch connection.indicator {
        case .idle:
            SettingsRowIcon(symbol: "minus.circle", active: false)
        case .checking:
            ProgressView().controlSize(.small)
        case .available:
            SettingsRowIcon(symbol: "desktopcomputer")
        case .connected:
            Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange)
        }
    }
}
