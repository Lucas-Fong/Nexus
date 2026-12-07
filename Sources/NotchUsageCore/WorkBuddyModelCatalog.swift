import Foundation

public struct WorkBuddyModelCatalog: Sendable {
    private let executablePath: String?

    public init(executablePath: String? = nil) {
        self.executablePath = executablePath ?? WorkBuddyExecutableLocator.locate()
    }

    public func fetch() async throws -> [WorkspaceModelOption] {
        guard let executablePath else { throw UsageClientError.cliNotFound }
        return try await Task.detached(priority: .utility) {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            var environment = LocalCLIEnvironment.resolved()
            environment["DISABLE_AUTOUPDATER"] = "1"
            return try LocalJSONRPCConnection.withProcess(
                executablePath: executablePath,
                arguments: ["--acp"] + WorkBuddyChatRunner.restrictedArguments,
                directory: directory,
                environment: environment,
                timeout: 12,
                usesJSONRPCVersion: true
            ) { connection in
                let hello = try connection.request(id: 1, method: "initialize", params: [
                    "protocolVersion": 1, "clientCapabilities": [:]
                ])
                try JSONRPCResponseValidator.validateSuccess(hello)
                let response = try connection.request(id: 2, method: "session/new", params: [
                    "cwd": directory.path, "mcpServers": []
                ])
                return try Self.modelOptions(in: response)
            }
        }.value
    }

    private static func modelOptions(in data: Data) throws -> [WorkspaceModelOption] {
        try JSONRPCResponseValidator.validateSuccess(data)
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = envelope["result"] as? [String: Any] else { throw UsageClientError.invalidResponse }

        let configOptions = result["configOptions"] as? [[String: Any]]
        let modelConfig = configOptions?.first { $0["id"] as? String == "model" }
        let sessionModels = result["models"] as? [String: Any]
        guard let models = modelConfig?["options"] as? [[String: Any]] ?? sessionModels?["availableModels"] as? [[String: Any]] else {
            throw UsageClientError.invalidResponse
        }

        var seen: Set<String> = []
        return models.compactMap { model in
            guard let id = model["value"] as? String ?? model["modelId"] as? String,
                  !id.isEmpty, seen.insert(id).inserted else { return nil }
            return .init(id: id, displayName: model["name"] as? String ?? id, description: model["description"] as? String)
        }
    }
}
