import Foundation
import Combine
import NotchUsageCore

@MainActor
final class WeComCalendarModel: ObservableObject {
    @Published private(set) var sources: [WeComCalendarSource] = []
    @Published private(set) var events: [WorkspaceCalendarEvent] = []
    @Published private(set) var isConnecting = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var needsCredentials = false
    @Published private(set) var settingsMessage: String?
    @Published private(set) var calendarMessage: String?

    private let client = WeComCalendarClient()
    private let credentialStore = FileWeComCalendarCredentialStore()
    private var credential: WeComCalendarCredential?
    private var currentSourceID: String?
    private var lastRequest: Date?
    private var refreshTask: Task<Void, Never>?
    private var refreshID = UUID()

    func loadSources() async {
        guard sources.isEmpty else { return }
        await connect(using: {
            if let credential { return credential }
            return try credentialStore.load()
        }, save: false)
    }

    func connect(account: String, password: String) async -> Bool {
        await connect { .init(account: account, password: password) }
    }

    @discardableResult
    private func connect(
        using fetchCredential: () throws -> WeComCalendarCredential?, save: Bool = true
    ) async -> Bool {
        guard !isConnecting else { return false }
        isConnecting = true
        settingsMessage = nil
        defer { isConnecting = false }
        do {
            guard let candidate = try fetchCredential() else {
                needsCredentials = true
                return false
            }
            let found = try await client.calendars(credential: candidate)
            if save { try credentialStore.save(candidate) }
            if save || needsCredentials { cancelRefresh() }
            needsCredentials = false
            credential = candidate
            sources = found
            calendarMessage = nil
            settingsMessage = save ? "连接已保存，找到 \(found.count) 个企微日历。" : nil
            refresh(sourceID: currentSourceID, force: true)
            return true
        } catch {
            if !save, requiresCredentialEntry(after: error) {
                needsCredentials = true
            }
            settingsMessage = message(for: error)
            return false
        }
    }

    func refresh(sourceID: String?, force: Bool = false) {
        if sourceID != currentSourceID {
            cancelRefresh()
            currentSourceID = sourceID
            events = []
            calendarMessage = nil
            lastRequest = nil
        }
        guard let sourceID, refreshTask == nil else { return }
        if !force, let lastRequest, Date().timeIntervalSince(lastRequest) < 60 { return }

        let id = UUID()
        refreshID = id
        lastRequest = .now
        isRefreshing = true
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.refreshID == id {
                    self.refreshTask = nil
                    self.isRefreshing = false
                }
            }
            do {
                guard let credential = try self.credential ?? self.credentialStore.load() else {
                    self.needsCredentials = true
                    self.calendarMessage = "请填写企微日历同步账号和同步密码。"
                    return
                }
                self.credential = credential
                let fetched = try await self.client.events(credential: credential, sourceID: sourceID)
                guard self.refreshID == id else { return }
                self.needsCredentials = false
                self.events = fetched
                self.calendarMessage = nil
            } catch {
                guard self.refreshID == id else { return }
                if self.requiresCredentialEntry(after: error) {
                    self.needsCredentials = true
                }
                self.calendarMessage = self.message(for: error)
            }
        }
    }

    func disconnect() -> Bool {
        do {
            try credentialStore.clear()
            cancelRefresh()
            credential = nil
            sources = []
            events = []
            needsCredentials = true
            calendarMessage = nil
            settingsMessage = nil
            return true
        } catch {
            settingsMessage = message(for: error)
            return false
        }
    }

    private func requiresCredentialEntry(after error: Error) -> Bool {
        if case .credentialsRejected? = error as? WeComCalendarError { return true }
        return error is WeComCalendarCredentialStoreError
    }

    func cancelRefresh() {
        refreshID = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
    }

    private func message(for error: Error) -> String {
        if (error as? URLError)?.code == .timedOut { return "企业微信同步超时，稍后自动重试" }
        return (error as? LocalizedError)?.errorDescription ?? "企业微信日历暂时无法读取，请重试。"
    }
}
