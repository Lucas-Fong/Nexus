import Foundation

public enum FeishuPermissionSetup {
    static let createDocumentScope = "docx:document:create"
    static let writeDocumentScope = "docx:document:write_only"
    static let uploadDocumentMediaScope = "docs:document.media:upload"
    static let listFolderScope = "space:document:retrieve"
    static let userScopes = [createDocumentScope, writeDocumentScope, uploadDocumentMediaScope, listFolderScope]
    static let authorizationScopes = userScopes + ["offline_access"]

    public static let appsURL = URL(string: "https://open.feishu.cn/app")!
}
