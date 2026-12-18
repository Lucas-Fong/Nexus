import NotchUsageCore
import SwiftUI

struct NexusErrorLogSettingsView: View {
    let log: NexusErrorLog
    let onDownload: () -> Void
    @State private var errors: [NexusErrorLog.RecentError] = []

    var body: some View {
        GroupBox("错误日志") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if errors.isEmpty {
                        Text("本次运行暂无错误")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("最近 \(errors.count) 条错误")
                            .font(.body.weight(.semibold))
                    }
                    Spacer()
                    Button("下载错误日志…", action: onDownload)
                        .buttonStyle(.borderedProminent)
                }
                ForEach(errors) { error in
                    Divider()
                    errorRow(error)
                        .textSelection(.enabled)
                }
                Divider()
                Text("可下载最近 100 条诊断记录，包含处理过程。日志已脱敏，不会自动上传。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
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
