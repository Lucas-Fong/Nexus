import Foundation
import NotchUsageCore

@MainActor
enum DidaMCPCredentialsTests {
    static func run() {
        TestCase.run("Dida MCP temporary token store does not persist between instances") {
            try temporaryTokenStoreDoesNotPersist()
        }
        TestCase.run("Dida MCP token store persists only its token in local app settings") {
            try persistsTokenInLocalAppSettings()
        }
        TestCase.run("Dida MCP token store saves and clears only its token") {
            try savesAndClearsOnlyToken()
        }
        TestCase.run("Dida MCP token store clears legacy OAuth credentials") {
            try clearsLegacyOAuthCredentials()
        }
    }

    private static func temporaryTokenStoreDoesNotPersist() throws {
        let temporaryStore = EphemeralDidaMCPTokenStore(token: "temporary-token")
        let newTemporaryStore = EphemeralDidaMCPTokenStore(token: nil)

        TestCase.expectEqual(try temporaryStore.loadToken(), "temporary-token")
        TestCase.expectNil(try newTemporaryStore.loadToken())
    }

    private static func persistsTokenInLocalAppSettings() throws {
        let suiteName = "CodexNotchTests.DidaMCPToken.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw CredentialTestError.unavailable
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserDefaultsDidaMCPTokenStore(defaults: defaults)
        defaults.set("keep-me", forKey: "unrelated-setting")

        try store.saveToken("  local-token  ")

        TestCase.expectEqual(try store.loadToken(), "local-token")
        TestCase.expectEqual(defaults.string(forKey: "unrelated-setting"), "keep-me")

        try store.clearToken()

        TestCase.expectNil(try store.loadToken())
        TestCase.expectEqual(defaults.string(forKey: "unrelated-setting"), "keep-me")
    }

    private static func savesAndClearsOnlyToken() throws {
        let tokenStore = InMemoryDidaMCPTokenStore()
        let preferences = InMemoryDefaultProjectStore(projectID: "work")

        try tokenStore.saveToken("redacted-token")
        TestCase.expectEqual(try tokenStore.loadToken(), "redacted-token")

        try tokenStore.clearToken()
        TestCase.expectNil(try tokenStore.loadToken())
        TestCase.expectEqual(try preferences.loadDefaultProjectID(), "work")
    }

    private static func clearsLegacyOAuthCredentials() throws {
        let tokenStore = InMemoryDidaMCPTokenStore(legacyCredentialCount: 3)

        try tokenStore.clearLegacyOAuthCredentials()

        TestCase.expectEqual(tokenStore.legacyCredentialCount, 0)
    }
}

private enum CredentialTestError: Error {
    case unavailable
}

private final class InMemoryDidaMCPTokenStore: DidaMCPTokenStoring, @unchecked Sendable {
    private var token: String?
    private(set) var legacyCredentialCount: Int

    init(token: String? = nil, legacyCredentialCount: Int = 0) {
        self.token = token
        self.legacyCredentialCount = legacyCredentialCount
    }

    func loadToken() throws -> String? { token }
    func saveToken(_ token: String) throws { self.token = token }
    func clearToken() throws { token = nil }
    func clearLegacyOAuthCredentials() throws { legacyCredentialCount = 0 }
}

private final class InMemoryDefaultProjectStore: TickTickDefaultProjectStoring, @unchecked Sendable {
    private var projectID: String?

    init(projectID: String?) {
        self.projectID = projectID
    }

    func loadDefaultProjectID() throws -> String? { projectID }
    func saveDefaultProjectID(_ projectID: String?) throws { self.projectID = projectID }
}
