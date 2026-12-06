import Foundation

/// DSH Desktop 维护当前默认工作区；headless 会话需从同一路径启动才能出现在该工作区中。
public enum DSHWorkspaceLocator {
    private struct WorkspaceState: Decodable {
        struct Global: Decodable {
            let defaultWorkspaceId: String?
        }

        struct Workspace: Decodable {
            let path: String?
        }

        struct Tables: Decodable {
            let workspaces: [String: Workspace]?
        }

        let global: Global
        let tables: Tables
    }

    public static let defaultStatePath = "\(NSHomeDirectory())/.dsh/storages/workspace.json"

    public static func defaultWorkspacePath(
        at path: String = defaultStatePath,
        fileManager: FileManager = .default
    ) -> String? {
        guard fileManager.fileExists(atPath: path),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path))
        else {
            return nil
        }
        return defaultWorkspacePath(data: data)
    }

    public static func defaultWorkspacePath(data: Data) -> String? {
        guard let state = try? JSONDecoder().decode(WorkspaceState.self, from: data),
              let identifier = state.global.defaultWorkspaceId,
              let path = state.tables.workspaces?[identifier]?.path,
              !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }
        return path
    }

    /// 空路径及早期版本默认写入的主目录均视为自动模式；手动指定的路径始终优先。
    public static func resolvedWorkingDirectory(
        configuredPath: String,
        homeDirectory: String = NSHomeDirectory(),
        detectedWorkspace: String? = nil
    ) -> String {
        let configuredPath = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard configuredPath.isEmpty || configuredPath == homeDirectory else {
            return configuredPath
        }
        let detectedWorkspace = detectedWorkspace ?? defaultWorkspacePath()
        return detectedWorkspace?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? detectedWorkspace!
            : homeDirectory
    }
}

public enum DSHStatusIndicator: Equatable, Sendable {
    case neutral
    case yellow
    case green

    /// 状态点仅用于提示连接/投递结果，不应抢占标题和操作区的视觉层级。
    public static let diameter: CGFloat = 8
}

public enum DSHDispatchStatus: Equatable, Sendable {
    case idle
    case sending
    case completed
    case warning

    public var indicator: DSHStatusIndicator {
        switch self {
        case .completed:
            .green
        case .warning:
            .yellow
        case .idle, .sending:
            .neutral
        }
    }
}
