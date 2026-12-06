import Foundation

public struct CodexComposerPresentation: Equatable, Sendable {
    public let transcriptStatusText: String?
    public let toolbarStatusText: String?

    public static func resolve(
        replyStatus: String?,
        toolbarStatus: String?
    ) -> Self {
        Self(
            transcriptStatusText: visibleStatus(replyStatus),
            toolbarStatusText: visibleStatus(toolbarStatus)
        )
    }

    private static func visibleStatus(_ status: String?) -> String? {
        guard let text = status?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
