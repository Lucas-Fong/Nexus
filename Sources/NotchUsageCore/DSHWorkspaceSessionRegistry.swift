import Foundation

/// Nexus 仅会登记由自己刚创建的会话；不会扫描或移动 DSH 已有会话。
public enum DSHWorkspaceSessionRegistration: Equatable, Sendable {
    case attached
    case alreadyAttached
    case workspaceNotFound
    case workspacePathMismatch
}

public enum DSHWorkspaceSessionRegistryError: LocalizedError, Equatable {
    case invalidSessionID
    case invalidWorkspacePath
    case stateIsSymbolicLink
    case unreadableState
    case malformedState

    public var errorDescription: String? {
        switch self {
        case .invalidSessionID:
            "DSH 未返回有效会话 ID"
        case .invalidWorkspacePath:
            "DSH 当前工作区路径无效"
        case .stateIsSymbolicLink:
            "DSH 工作区状态文件不能是符号链接"
        case .unreadableState:
            "无法读取 DSH 工作区状态"
        case .malformedState:
            "DSH 工作区状态格式无效"
        }
    }
}

/// 将明确由 Nexus 启动的 headless 会话加入 DSH 当前默认工作区。
///
/// DSH 桌面端以 `sessionIds` 决定会话是否属于某个工作区；仅使用相同 cwd
/// 创建的 headless 会话不会自动出现在该列表中。
public enum DSHWorkspaceSessionRegistry {
    public static func register(
        sessionID rawSessionID: String,
        workspacePath rawWorkspacePath: String,
        statePath: String = DSHWorkspaceLocator.defaultStatePath,
        fileManager: FileManager = .default,
        now: Date = .now
    ) throws -> DSHWorkspaceSessionRegistration {
        let sessionID = rawSessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sessionID.isEmpty else { throw DSHWorkspaceSessionRegistryError.invalidSessionID }

        let workspacePath = rawWorkspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workspacePath.isEmpty else { throw DSHWorkspaceSessionRegistryError.invalidWorkspacePath }

        let stateURL = URL(fileURLWithPath: statePath).standardizedFileURL
        guard (try? fileManager.destinationOfSymbolicLink(atPath: stateURL.path)) == nil else {
            throw DSHWorkspaceSessionRegistryError.stateIsSymbolicLink
        }
        guard fileManager.fileExists(atPath: stateURL.path),
              let stateData = try? Data(contentsOf: stateURL),
              var state = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any],
              let global = state["global"] as? [String: Any],
              let defaultWorkspaceID = global["defaultWorkspaceId"] as? String,
              var tables = state["tables"] as? [String: Any],
              var workspaces = tables["workspaces"] as? [String: Any],
              var workspace = workspaces[defaultWorkspaceID] as? [String: Any]
        else {
            throw DSHWorkspaceSessionRegistryError.unreadableState
        }

        guard let storedWorkspacePath = workspace["path"] as? String else {
            return .workspaceNotFound
        }
        guard normalizedPath(storedWorkspacePath) == normalizedPath(workspacePath) else {
            return .workspacePathMismatch
        }

        let sessionIDs = workspace["sessionIds"] as? [String] ?? []
        guard !sessionIDs.contains(sessionID) else { return .alreadyAttached }

        workspace["sessionIds"] = sessionIDs + [sessionID]
        workspace["updatedAt"] = timestamp(for: now)
        workspaces[defaultWorkspaceID] = workspace
        tables["workspaces"] = workspaces
        state["tables"] = tables

        guard JSONSerialization.isValidJSONObject(state) else {
            throw DSHWorkspaceSessionRegistryError.malformedState
        }
        let originalPermissions = try? fileManager.attributesOfItem(atPath: stateURL.path)[.posixPermissions]
        let data = try JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: stateURL, options: .atomic)
        if let originalPermissions {
            try? fileManager.setAttributes([.posixPermissions: originalPermissions], ofItemAtPath: stateURL.path)
        }
        return .attached
    }

    private static func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static func timestamp(for date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
