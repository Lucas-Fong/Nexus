import Foundation
import NotchUsageCore

struct WorkspaceAttachmentDraft {
    var files: [URL] = []
    var notice: String?
    var pickerReturnID: UUID?

    var isVisible: Bool { !files.isEmpty || notice != nil }

    mutating func add(_ selected: [URL]) {
        notice = nil
        for file in selected.map(\.standardizedFileURL) where !files.contains(file) {
            if CodexChatAttachments.isReadableFile(file) {
                files.append(file)
            } else {
                notice = "无法添加“\(file.lastPathComponent)”，请选择可读取的文件"
            }
        }
    }

    mutating func remove(_ file: URL) {
        files.removeAll { $0 == file }
        notice = nil
    }

    mutating func clear() {
        files = []
        notice = nil
    }

    mutating func restore(_ previous: [URL]) {
        files = previous + files.filter { !previous.contains($0) }
    }
}
