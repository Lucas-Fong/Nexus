import Foundation

public enum DSHConfigurationError: LocalizedError, Equatable {
    case missingAPIKeyPath
    case emptyAPIKey
    case apiKeyPathIsSymbolicLink
    case apiKeyUnavailable

    public var errorDescription: String? {
        switch self {
        case .missingAPIKeyPath:
            "请先填写 DeepSeek API Key 文件位置"
        case .emptyAPIKey:
            "请输入 DeepSeek API Key"
        case .apiKeyPathIsSymbolicLink:
            "API Key 文件不能是符号链接"
        case .apiKeyUnavailable:
            "DSH 未获得 DeepSeek API Key。请在 Harness 的模型设置保存，或在 Nexus 的 DeepSeek Harness 设置补充。"
        }
    }
}

public enum DSHPermissionMode: String, Sendable {
    case readOnly = "read-only"
}

public enum DSHErrorPresentation {
    public static func message(for error: String?) -> String {
        let message = error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalized = message.lowercased()
        if normalized.contains("no api key") || normalized.contains("missing_credential") {
            return "DSH 未获得 DeepSeek API Key。请在 Harness 的模型设置保存，或在 Nexus 的 DeepSeek Harness 设置补充。"
        }
        return message.isEmpty ? "DSH 任务失败" : message
    }
}

/// 一次 DSH 调用的本机配置。敏感 API Key 始终保留在外部文件中。
public struct DSHConfiguration: Codable, Equatable, Sendable {
    public var executablePath: String
    public var profile: String
    public var workingDirectory: String
    public var apiKeyFile: String
    public var extraArguments: String

    public init(
        executablePath: String = "",
        profile: String = "headless",
        workingDirectory: String = "",
        apiKeyFile: String = "\(NSHomeDirectory())/.config/deepseek/api_key",
        extraArguments: String = ""
    ) {
        self.executablePath = executablePath
        self.profile = profile
        self.workingDirectory = workingDirectory
        self.apiKeyFile = apiKeyFile
        self.extraArguments = extraArguments
    }

    public static let `default` = DSHConfiguration()

    public var resolvedExecutable: String? {
        if !executablePath.isEmpty {
            return FileManager.default.isExecutableFile(atPath: executablePath) ? executablePath : nil
        }
        return DSHExecutableLocator.locate()
    }

    public var resolvedWorkingDirectory: String {
        DSHWorkspaceLocator.resolvedWorkingDirectory(configuredPath: workingDirectory)
    }

    public func arguments(
        task: String, permissionMode: DSHPermissionMode? = nil, sessionID: String? = nil,
        profilePatch: URL? = nil
    ) -> [String] {
        var arguments = ["--profile", profile]
        if let profilePatch { arguments.append(contentsOf: ["--patch", profilePatch.path]) }
        arguments.append("--json")
        if let permissionMode {
            // Restricted calls use only typed, enforced options. Arbitrary flags can end option
            // parsing or change the session and sandbox configuration.
            arguments.append(contentsOf: ["--permission-mode", permissionMode.rawValue, "--approval-policy", "never"])
        } else {
            arguments.append(contentsOf: extraArguments.split(whereSeparator: \ .isWhitespace).map(String.init))
        }
        if let sessionID { arguments.append(contentsOf: ["--session-id", sessionID]) }
        if permissionMode != nil || sessionID != nil { arguments.append("--") }
        arguments.append(task)
        return arguments
    }

    /// 继承原有环境；只有未配置环境变量时才读取用户指定的本地密钥文件。
    public func environment(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var environment = base
        if let existingKey = environment["DEEPSEEK_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !existingKey.isEmpty {
            environment["DEEPSEEK_API_KEY"] = existingKey
            return environment
        }
        guard !apiKeyFile.isEmpty,
              let key = try? String(contentsOfFile: apiKeyFile, encoding: .utf8)
        else {
            return environment
        }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            environment["DEEPSEEK_API_KEY"] = trimmed
        }
        return environment
    }

    public func hasAPIKey(base: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        let key = environment(base: base)["DEEPSEEK_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !(key?.isEmpty ?? true)
    }

    /// 写入用户指定的本地 API Key 文件；密钥不会进入 UserDefaults 或界面回显。
    public func saveAPIKey(_ apiKey: String, fileManager: FileManager = .default) throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DSHConfigurationError.emptyAPIKey }

        let path = apiKeyFile.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { throw DSHConfigurationError.missingAPIKeyPath }
        guard (try? fileManager.destinationOfSymbolicLink(atPath: path)) == nil else {
            throw DSHConfigurationError.apiKeyPathIsSymbolicLink
        }

        let url = URL(fileURLWithPath: path).standardizedFileURL
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try key.write(to: url, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public enum DSHConfigurationStore {
    public static let key = "dsh.configuration.v1"

    public static func load(
        from defaults: UserDefaults = .standard, fallback: DSHConfiguration = .default
    ) -> DSHConfiguration {
        guard let data = defaults.data(forKey: key),
              let configuration = try? JSONDecoder().decode(DSHConfiguration.self, from: data)
        else {
            return fallback
        }
        return configuration
    }

    public static func save(_ configuration: DSHConfiguration, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: key)
    }
}
