import Foundation

public struct FeishuSetupPermissions: Equatable, Sendable {
    public var bitable = true
    public var wikiLinks = true
    public var drivePicker = true
    public var meetingMinutes = true

    public init() {}

    public var tenantScopes: [String] {
        var scopes: [String] = []
        if bitable { scopes.append("bitable:app") }
        if bitable && wikiLinks { scopes.append("wiki:node:read") }
        if drivePicker || meetingMinutes { scopes.append("space:document:retrieve") }
        if meetingMinutes { scopes.append("docx:document") }
        return scopes
    }

    public func importJSON() throws -> String {
        let payload = ["scopes": ["tenant": tenantScopes, "user": []]]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}
