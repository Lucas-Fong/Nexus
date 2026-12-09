import Foundation

public enum FeishuUserAuthorizationError: LocalizedError, Equatable, Sendable {
    case required
    case denied
    case expired
    case missingScopes
    case incompleteConsent
    case extraScopes
    case rejected(Int)

    public var errorDescription: String? {
        switch self {
        case .required: "请在「工具 → 飞书」授权飞书账号。"
        case .denied: "飞书账号未授权。可以返回 Nexus 重新发起授权。"
        case .expired: "飞书账号授权已过期，请重新授权。"
        case .missingScopes: "飞书应用的所需权限还未生效。请联系应用管理员确认。"
        case .incompleteConsent: "飞书账号已确认，所需权限还未授齐。请重新授权，并在网页保留「新增需授予的权限」的勾选。"
        case .extraScopes: "飞书未能换发仅含所需权限的凭证。请在飞书应用授权管理中撤销此应用的授权，再重新授权所需权限。"
        case let .rejected(code): "飞书账号授权失败（\(code)）。请检查应用状态和用户身份权限，再重试。"
        }
    }
}

public struct FeishuDeviceAuthorization: Sendable {
    public let verificationURL: URL
    public let userCode: String?
    fileprivate let appID: String
    fileprivate let deviceCode: String
    fileprivate let interval: Int
    fileprivate let expiresAt: Date
}

public actor FeishuUserAuthorization {
    public static let shared = FeishuUserAuthorization()

    private static let accountsURL = URL(string: "https://accounts.feishu.cn")!
    private static let deviceURL = accountsURL.appendingPathComponent("oauth/v1/device_authorization")
    private static let tokenURL = accountsURL.appendingPathComponent("oauth/v3/token")

    private let file: NexusPrivateJSONFile
    private let configurationStore: FileFeishuConfigurationStore
    private let send: FeishuClient.Transport
    private let pause: @Sendable (Int) async throws -> Void
    private var revision = UUID()
    private var refresh: (appID: String, task: Task<String, Error>)?

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        send: @escaping FeishuClient.Transport = { request in
            let (data, response) = try await FeishuOAuthNetwork.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw FeishuError.invalidResponse }
            return (data, http.statusCode)
        },
        pause: @escaping @Sendable (Int) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        }
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "feishu-user.json", expectedUserID: getuid())
        configurationStore = .init(applicationSupportRoot: applicationSupportRoot)
        self.send = send
        self.pause = pause
    }

    public func hasSession(for appID: String) -> Bool {
        guard let session = try? load(), session.appID == appID else { return false }
        return session.refreshExpiresAt > .now || session.expiresAt > .now
    }

    public func begin(for configuration: FeishuConfiguration) async throws -> FeishuDeviceAuthorization {
        guard configuration.hasCredentials else { throw FeishuError.credentials }
        let scopes = FeishuPermissionSetup.authorizationScopes.joined(separator: " ")
        var request = Self.formRequest(Self.deviceURL, fields: [
            "client_id": configuration.appID, "scope": scopes
        ])
        let credentials = Data("\(configuration.appID):\(configuration.appSecret)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        let (data, status) = try await send(request)
        let reply = try Self.decode(DeviceReply.self, from: data)
        if reply.error == "invalid_scope" { throw FeishuUserAuthorizationError.missingScopes }
        guard (200..<300).contains(status), reply.error == nil, (reply.code ?? 0) == 0 else {
            throw FeishuUserAuthorizationError.rejected(reply.code ?? status)
        }
        guard let deviceCode = reply.device_code, !deviceCode.isEmpty,
              let link = reply.verification_uri_complete ?? reply.verification_uri,
              let url = URLComponents(string: link), url.scheme == "https",
              let host = url.host, ["accounts.feishu.cn", "open.feishu.cn"].contains(host),
              url.user == nil, url.password == nil, url.port == nil,
              let verificationURL = url.url else { throw FeishuError.invalidResponse }
        return .init(
            verificationURL: verificationURL, userCode: reply.verification_uri_complete == nil ? reply.user_code : nil,
            appID: configuration.appID, deviceCode: deviceCode, interval: min(60, max(1, reply.interval ?? 5)),
            expiresAt: .now.addingTimeInterval(Double(min(900, max(1, reply.expires_in ?? 240))))
        )
    }

    public func complete(_ authorization: FeishuDeviceAuthorization, for configuration: FeishuConfiguration) async throws {
        guard configuration.hasCredentials, authorization.appID == configuration.appID else { throw FeishuError.credentials }
        var interval = authorization.interval
        let expectedRevision = revision
        while Date.now < authorization.expiresAt {
            try await pause(interval)
            try Task.checkCancellation()
            guard Date.now < authorization.expiresAt else { break }
            let request = Self.formRequest(Self.tokenURL, fields: [
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                "client_id": configuration.appID, "client_secret": configuration.appSecret,
                "device_code": authorization.deviceCode
            ])
            let (data, status) = try await send(request)
            let reply = try Self.decode(TokenReply.self, from: data)
            switch reply.error {
            case "authorization_pending": continue
            case "slow_down":
                interval += 5
                continue
            default: break
            }
            try Task.checkCancellation()
            let session: Session
            do {
                session = try Self.session(reply, status: status, appID: configuration.appID)
            } catch let error as FeishuUserAuthorizationError where error == .extraScopes || error == .incompleteConsent {
                guard let token = reply.refresh_token, !token.isEmpty else {
                    throw error
                }
                session = try await limitedSession(for: configuration, refreshToken: token)
            }
            try Task.checkCancellation()
            guard expectedRevision == revision else { throw CancellationError() }
            try saveConnection(session, configuration: configuration)
            invalidateRefresh()
            return
        }
        throw FeishuUserAuthorizationError.expired
    }

    func accessToken(for configuration: FeishuConfiguration) async throws -> String {
        guard configuration.hasCredentials else { throw FeishuError.credentials }
        guard let session = try load(), session.appID == configuration.appID else {
            throw FeishuUserAuthorizationError.required
        }
        if session.expiresAt > .now.addingTimeInterval(60) { return session.accessToken }
        guard let refreshToken = session.refreshToken, session.refreshExpiresAt > .now else {
            if session.expiresAt > .now { return session.accessToken }
            throw FeishuUserAuthorizationError.expired
        }
        if let refresh, refresh.appID == configuration.appID { return try await refresh.task.value }
        let expectedRevision = revision
        let task = Task {
            defer { if expectedRevision == revision { refresh = nil } }
            let next = try await limitedSession(for: configuration, refreshToken: refreshToken)
            try Task.checkCancellation()
            guard expectedRevision == revision else { throw CancellationError() }
            try save(next)
            return next.accessToken
        }
        refresh = (configuration.appID, task)
        return try await task.value
    }

    public func clear() throws {
        invalidateRefresh()
        try file.clear()
    }

    private func limitedSession(for configuration: FeishuConfiguration, refreshToken: String) async throws -> Session {
        var request = URLRequest(url: Self.tokenURL, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode([
            "grant_type": "refresh_token", "refresh_token": refreshToken,
            "client_id": configuration.appID, "client_secret": configuration.appSecret,
            "scope": FeishuPermissionSetup.authorizationScopes.joined(separator: " ")
        ])
        let (data, status) = try await send(request)
        let reply = try Self.decode(TokenReply.self, from: data)
        if reply.code == 20068 || reply.error == "invalid_scope" {
            throw FeishuUserAuthorizationError.incompleteConsent
        }
        if let code = reply.code, [20026, 20037, 20064, 20073].contains(code) {
            throw FeishuUserAuthorizationError.expired
        }
        return try Self.session(reply, status: status, appID: configuration.appID)
    }

    private func invalidateRefresh() {
        revision = UUID()
        refresh?.task.cancel()
        refresh = nil
    }

    private func load() throws -> Session? {
        guard let data = try file.load() else { return nil }
        return try JSONDecoder().decode(Session.self, from: data)
    }

    private func save(_ session: Session) throws {
        try file.save(JSONEncoder().encode(session))
    }

    private func saveConnection(_ session: Session, configuration: FeishuConfiguration) throws {
        let previous = try file.load()
        try save(session)
        do {
            try configurationStore.save(configuration)
        } catch {
            if let previous {
                try file.save(previous)
            } else {
                try file.clear()
            }
            throw error
        }
    }

    private static func formRequest(_ url: URL, fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = fields.sorted { $0.key < $1.key }.map { .init(name: $0.key, value: $0.value) }
        request.httpBody = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return request
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw FeishuError.invalidResponse }
        return value
    }

    private static func session(_ reply: TokenReply, status: Int, appID: String) throws -> Session {
        switch reply.error {
        case "access_denied": throw FeishuUserAuthorizationError.denied
        case "expired_token", "invalid_grant": throw FeishuUserAuthorizationError.expired
        case "invalid_scope": throw FeishuUserAuthorizationError.missingScopes
        default: break
        }
        guard (200..<300).contains(status), reply.error == nil, (reply.code ?? 0) == 0 else {
            throw FeishuUserAuthorizationError.rejected(reply.code ?? status)
        }
        guard let accessToken = reply.access_token, !accessToken.isEmpty,
              let lifetime = reply.expires_in, lifetime > 0,
              reply.token_type?.lowercased() ?? "bearer" == "bearer" else { throw FeishuError.invalidResponse }
        let scopes = Set((reply.scope ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
        guard scopes.isSuperset(of: FeishuPermissionSetup.userScopes) else {
            throw FeishuUserAuthorizationError.incompleteConsent
        }
        let permittedScopes = FeishuPermissionSetup.authorizationScopes + ["auth:user.id:read", "user_profile"]
        guard scopes.isSubset(of: Set(permittedScopes)) else { throw FeishuUserAuthorizationError.extraScopes }
        guard let refreshToken = reply.refresh_token, !refreshToken.isEmpty,
              let refreshLifetime = reply.refresh_token_expires_in, refreshLifetime > 0 else {
            throw FeishuUserAuthorizationError.incompleteConsent
        }
        let now = Date.now
        return .init(
            appID: appID, accessToken: accessToken, refreshToken: refreshToken,
            expiresAt: now.addingTimeInterval(Double(lifetime)),
            refreshExpiresAt: now.addingTimeInterval(Double(refreshLifetime))
        )
    }

    private struct Session: Codable, Sendable {
        let appID: String
        let accessToken: String
        let refreshToken: String?
        let expiresAt: Date
        let refreshExpiresAt: Date
    }

    private struct DeviceReply: Decodable {
        let code: Int?
        let error: String?
        let device_code: String?
        let user_code: String?
        let verification_uri: String?
        let verification_uri_complete: String?
        let expires_in: Int?
        let interval: Int?
    }

    private struct TokenReply: Decodable {
        let code: Int?
        let error: String?
        let access_token: String?
        let refresh_token: String?
        let token_type: String?
        let scope: String?
        let expires_in: Int?
        let refresh_token_expires_in: Int?
    }
}

public final class FeishuOAuthNetwork: NSObject, URLSessionTaskDelegate, Sendable {
    public static let session = URLSession(configuration: .ephemeral, delegate: FeishuOAuthNetwork(), delegateQueue: nil)

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
