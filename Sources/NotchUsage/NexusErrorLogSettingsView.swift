import NotchUsageCore
import SwiftUI

struct NexusErrorLogSettingsView: View {
    let log: NexusErrorLog
    let onDownload: () -> Void
    @State private var errors: [NexusErrorLog.RecentError] = []

    var body: some View {
        SettingsListGroup(title: "错误日志") {
            SettingsControlRow(symbol: "doc.text.magnifyingglass",
                               title: errors.isEmpty ? "本次运行暂无错误" : "最近 \(errors.count) 条错误",
                               detail: "可下载最近 100 条脱敏记录，包含处理过程") {
                Button("下载错误日志…", action: onDownload)
                    .buttonStyle(.bordered)
            }
            ForEach(errors) { error in
                SettingsRowDivider()
                errorRow(error)
                    .textSelection(.enabled)
                    .padding(.leading, 60)
                    .padding(.trailing, 16)
                    .padding(.vertical, 12)
            }
        }
        .onAppear { errors = log.recentErrors }
        .onReceive(log.errorRecorded.receive(on: DispatchQueue.main)) {
            errors = log.recentErrors
        }
    }

    private func errorRow(_ error: NexusErrorLog.RecentError) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(error.occurredAt, format: .dateTime.month(.twoDigits).day(.twoDigits).hour().minute().second())
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
            VStack(alignment: .leading, spacing: 3) {
                Text(error.message)
                if let reason = error.failureReason {
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let task = error.taskIdentifier {
                Text(task)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }
}
