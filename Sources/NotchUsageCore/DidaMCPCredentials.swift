import Foundation

public protocol DidaMCPTokenStoring: Sendable {
    func loadToken() throws -> String?
    func saveToken(_ token: String) throws
    func clearToken() throws
    func clearLegacyOAuthCredentials() throws
}

public enum DidaMCPTokenError: Error, Equatable, Sendable {
    case emptyToken
    case unavailable
}

public final class EphemeralDidaMCPTokenStore: DidaMCPTokenStoring, @unchecked Sendable {
    private var token: String?

    public init(token: String?) {
        self.token = token?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func loadToken() throws -> String? {
        token
    }

    public func saveToken(_ token: String) throws {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw DidaMCPTokenError.emptyToken }
        self.token = trimmedToken
    }

    public func clearToken() throws {
        token = nil
    }

    public func clearLegacyOAuthCredentials() throws {}
}

public final class UserDefaultsDidaMCPTokenStore: DidaMCPTokenStoring, @unchecked Sendable {
    private let defaults: UserDefaults
    private let tokenKey: String

    public init(
        defaults: UserDefaults = .standard,
        tokenKey: String = "com.lucasfong.codex-notch.dida-mcp-bearer-token"
    ) {
        self.defaults = defaults
        self.tokenKey = tokenKey
    }

    public func loadToken() throws -> String? {
        defaults.string(forKey: tokenKey)
    }

    public func saveToken(_ token: String) throws {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw DidaMCPTokenError.emptyToken }
        defaults.set(trimmedToken, forKey: tokenKey)
    }

    public func clearToken() throws {
        defaults.removeObject(forKey: tokenKey)
    }

    public func clearLegacyOAuthCredentials() throws {
        // This version intentionally does not access prior Keychain OAuth items.
        // It keeps the app from triggering any Keychain authorization prompts.
    }
}
