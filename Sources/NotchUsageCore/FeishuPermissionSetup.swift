import Foundation

public enum FeishuPermissionSetup {
    static let createDocumentScope = "docx:document:create"
    static let writeDocumentScope = "docx:document:write_only"
    static let uploadDocumentMediaScope = "docs:document.media:upload"
    static let listFolderScope = "space:document:retrieve"
    static let userScopes = [createDocumentScope, writeDocumentScope, uploadDocumentMediaScope, listFolderScope]
    static let authorizationScopes = userScopes + ["offline_access"]

    public static let appsURL = URL(string: "https://open.feishu.cn/app")!

    public static func userPermissionURL(appID: String) -> URL {
        let url = managementURL(appID: appID)
        guard url != appsURL else { return url }
        return url.appending(queryItems: [
            .init(name: "q", value: authorizationScopes.joined(separator: ",")),
            .init(name: "op_from", value: "openapi"),
            .init(name: "token_type", value: "user")
        ])
    }

    public static func managementURL(appID: String, scope: String? = nil) -> URL {
        let identifier = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard identifier.hasPrefix("cli_"), identifier.count > 4,
              FeishuResourceLink.isToken(identifier) else { return appsURL }
        let url = appsURL.appendingPathComponent(identifier).appendingPathComponent("auth")
        guard let scope else { return url }
        return url.appending(queryItems: [.init(name: "q", value: scope)])
    }
}
