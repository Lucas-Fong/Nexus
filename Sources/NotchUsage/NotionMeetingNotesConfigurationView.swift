import SwiftUI
import NotchUsageCore

/// Configuration for the separate Meeting Notes workflow. Authorization and database discovery
/// happen only when the user presses the explicit button below; no page is created from here.
struct NotionMeetingNotesConfigurationView: View {
    let store: any NotionMeetingNotesConfigurationStoring
    let authorizer: any NotionCLIAuthorizing
    let databaseDiscoverer: any NotionMeetingNotesDatabaseDiscovering
    let onConfigurationChanged: () -> Void

    @State private var accessToken: String
    @State private var databases: [NotionMeetingNotesDatabaseChoice]
    @State private var selectedDataSourceID: String
    @State private var statusMessage = ""
    @State private var isReadingDatabases = false

    init(
        store: any NotionMeetingNotesConfigurationStoring,
        authorizer: any NotionCLIAuthorizing = NotionCLIAuthorizer(),
        databaseDiscoverer: any NotionMeetingNotesDatabaseDiscovering = NotionMeetingNotesDatabaseDiscoverer(),
        onConfigurationChanged: @escaping () -> Void = {}
    ) {
        self.store = store
        self.authorizer = authorizer
        self.databaseDiscoverer = databaseDiscoverer
        self.onConfigurationChanged = onConfigurationChanged
        let configuration = (try? store.load()) ?? .init()
        _accessToken = State(initialValue: configuration.token)
        _selectedDataSourceID = State(initialValue: configuration.dataSourceID)
        _databases = State(initialValue: configuration.dataSourceID.isEmpty ? [] : [
            .init(
                dataSourceID: configuration.dataSourceID,
                title: configuration.dataSourceTitle,
                titleProperty: configuration.titleProperty
            )
        ])
    }

    var body: some View {
        GroupBox("Notion AI Meeting Notes") {
            VStack(alignment: .leading, spacing: 12) {
                Text("选择一个 Notion 数据库，用于创建“会议记录 @Now”与“New task”模板的新页面。")
                    .font(.body)

                Picker("Notion 数据库", selection: $selectedDataSourceID) {
                    Text("请选择数据库").tag("")
                    ForEach(databases) { database in
                        Text(database.title).tag(database.dataSourceID)
                    }
                }
                .pickerStyle(.menu)
                .disabled(isReadingDatabases)

                HStack(spacing: 10) {
                    Button(readButtonTitle) { readDatabases() }
                        .buttonStyle(.bordered)
                        .disabled(isReadingDatabases)
                    Button("保存") { save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isReadingDatabases || selectedDatabase == nil || accessToken.isEmpty)
                    Button("清除", role: .destructive) { clear() }
                        .disabled(isReadingDatabases || (!hasSavedConfiguration && selectedDataSourceID.isEmpty))
                }

                if isReadingDatabases {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(accessToken.isEmpty ? "正在授权并读取数据库…" : "正在读取数据库…")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("一次性设置：请确认该数据库已共享给 Nexus，并保留“会议记录 @Now”和“New task”两个模板。会议记录模板应包含 /meet（AI Meeting Notes）；Nexus 不保存音频，也不会代替你确认“开始转写”。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var selectedDatabase: NotionMeetingNotesDatabaseChoice? {
        databases.first(where: { $0.dataSourceID == selectedDataSourceID })
    }

    private var hasSavedConfiguration: Bool {
        (try? store.load().isPersistable) ?? false
    }

    private var readButtonTitle: String {
        accessToken.isEmpty ? "授权并读取数据库" : "刷新数据库"
    }

    private func readDatabases() {
        isReadingDatabases = true
        statusMessage = ""
        let currentToken = accessToken
        Task {
            do {
                let token = currentToken.isEmpty ? try await authorizer.authorize() : currentToken
                let discovered = try await databaseDiscoverer.discover(accessToken: token)
                accessToken = token
                databases = discovered
                if !discovered.contains(where: { $0.dataSourceID == selectedDataSourceID }) {
                    selectedDataSourceID = discovered.first?.dataSourceID ?? ""
                }
                statusMessage = discovered.isEmpty
                    ? "未找到可写入的 Notion 数据库；请确认已在 Notion 中共享该数据库。"
                    : "已读取 \(discovered.count) 个可用数据库，请选择后保存。"
            } catch {
                // A stored token can expire or lose access. Do not keep presenting it as a
                // reusable authorization; the next explicit button press must reauthorize.
                if !currentToken.isEmpty {
                    accessToken = ""
                }
                statusMessage = currentToken.isEmpty
                    ? "Notion 授权或数据库读取失败，请完成授权后重试。"
                    : "无法读取数据库，请重新授权后重试。"
            }
            isReadingDatabases = false
        }
    }

    private func save() {
        guard let database = selectedDatabase,
              !accessToken.isEmpty else {
            statusMessage = "请先授权并选择一个 Notion 数据库。"
            return
        }
        do {
            try store.save(.init(
                token: accessToken,
                dataSourceID: database.dataSourceID,
                dataSourceTitle: database.title,
                titleProperty: database.titleProperty
            ))
            onConfigurationChanged()
            statusMessage = "已保存 Notion 数据库设置。"
        } catch {
            statusMessage = "暂时无法保存会议纪要配置，请稍后重试。"
        }
    }

    private func clear() {
        do {
            try store.clear()
            accessToken = ""
            databases = []
            selectedDataSourceID = ""
            statusMessage = "已清除 Notion 授权与数据库设置。"
            onConfigurationChanged()
        } catch {
            statusMessage = "暂时无法清除设置，请稍后重试。"
        }
    }
}
