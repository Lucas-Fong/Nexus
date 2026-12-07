import Foundation

public struct CodexModelCatalog: Sendable {
    private struct Model: Decodable {
        let model: String
        let displayName: String
        let description: String?
        let hidden: Bool?
    }

    private struct Response: Decodable {
        struct Page: Decodable {
            let data: [Model]
            let nextCursor: String?
        }

        let result: Page
    }

    private let executablePath: String?
    private let environment: [String: String]

    public init(executablePath: String? = nil) {
        self.executablePath = executablePath ?? CodexTaskExecutableLocator.locate()
        environment = LocalCLIEnvironment.resolved()
    }

    public func fetch() async throws -> [WorkspaceModelOption] {
        guard let executablePath else { throw UsageClientError.cliNotFound }
        return try await Task.detached(priority: .utility) {
            try LocalJSONRPCConnection.withCodex(
                executablePath: executablePath, environment: environment, timeout: 8
            ) { connection in
                try connection.notifyInitialized()
                var options: [WorkspaceModelOption] = []
                var seenModels: Set<String> = []
                var seenCursors: Set<String> = []
                var cursor: String?
                var requestID = 2
                repeat {
                    var params: [String: Any] = ["includeHidden": false]
                    if let cursor { params["cursor"] = cursor }
                    let response = try connection.request(id: requestID, method: "model/list", params: params)
                    guard let page = try? JSONDecoder().decode(Response.self, from: response).result else {
                        throw UsageClientError.invalidResponse
                    }
                    for model in page.data where model.hidden != true && !model.model.isEmpty && seenModels.insert(model.model).inserted {
                        options.append(.init(id: model.model, displayName: model.displayName, description: model.description))
                    }
                    cursor = page.nextCursor
                    if let cursor, !seenCursors.insert(cursor).inserted { throw UsageClientError.invalidResponse }
                    requestID += 1
                } while cursor != nil
                return options
            }
        }.value
    }
}
