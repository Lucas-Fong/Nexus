import AppKit
import NotchUsageCore
import SwiftUI

struct ObsidianConfigurationView: View {
    let store: FileObsidianCollectionStore
    let onConfigurationChanged: () -> Void
    let openCollection: () -> Void
    let openNotes: () -> Void
    @State private var vaults: [String] = []
    @State private var searched = false
    @State private var vault = ""
    @State private var folder = "网页收藏"
    @State private var noteFolder = "笔记"
    @State private var meetingFolder = "会议纪要"
    @State private var quickCaptureFolder = "速记"
    @State private var saved: ObsidianCollectionConfiguration?
    @State private var error: String?
    @State private var connectionError: String?
    @State private var showsVaultSettings = false
    @State private var confirmsDisconnect = false

    private var draft: ObsidianCollectionConfiguration {
        .init(vaultPath: vault, folder: folder, noteFolder: noteFolder, meetingFolder: meetingFolder,
              quickCaptureFolder: quickCaptureFolder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsListGroup(title: "连接") {
                SettingsDetailRow(symbol: "externaldrive", title: "本地仓库与保存目录", detail: vaultSummary,
                                  status: vaultStatus, active: saved != nil && connectionError == nil,
                                  statusColor: connectionError == nil ? nil : .orange, detailLineLimit: 2) {
                    showsVaultSettings = true
                }
                SettingsRowDivider()
                SettingsControlRow(symbol: "arrow.turn.down.right", title: "功能入口",
                                   detail: "选择 Obsidian 作为保存服务。", detailLineLimit: 2) {
                    HStack(spacing: 8) {
                        Button("网页收藏", action: openCollection)
                        Button(PopupWorkspaceSettingsSection.notes.rawValue, action: openNotes)
                    }
                }
            }

            SettingsListGroup(title: "保存去向") {
                folderSummary("网页收藏", symbol: "bookmark", folder: saved?.folder)
                SettingsRowDivider()
                folderSummary("笔记", symbol: "note.text", folder: saved?.noteFolder)
                SettingsRowDivider()
                folderSummary("会议纪要", symbol: "calendar", folder: saved?.meetingFolder)
                SettingsRowDivider()
                folderSummary("速记", symbol: "square.and.pencil", folder: saved?.quickCaptureFolder)
            }
        }
        .onAppear(perform: load)
        .sheet(isPresented: $showsVaultSettings) {
            SettingsDetailSheet(title: "本地仓库与保存目录", doneShortcut: .cancelAction) { vaultSettings }
        }
    }

    private var vaultSummary: String {
        if let connectionError { return connectionError }
        guard let saved else { return "选择本机仓库并设置 Markdown 保存目录。" }
        return (saved.vaultPath as NSString).lastPathComponent
    }

    private var vaultStatus: String {
        if connectionError != nil { return "请检查" }
        return saved == nil ? "未连接" : "已连接"
    }

    private func folderSummary(_ title: String, symbol: String, folder: String?) -> some View {
        let summary = folder.map { $0.isEmpty ? "仓库根目录" : $0 } ?? "尚未设置"
        return SettingsControlRow(symbol: symbol, title: title, detail: summary, active: folder != nil,
                                  detailLineLimit: 2) { EmptyView() }
            .help(summary)
    }

    private var vaultSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if vaults.isEmpty {
                    Text(searched ? "未检测到仓库，请手动选择。" : "尚未选择仓库。")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("仓库", selection: $vault) {
                        if vault.isEmpty { Text("请选择仓库").tag("") }
                        ForEach(vaults, id: \.self) { path in
                            Text(vaults.count == 1 ? (path as NSString).lastPathComponent : shortPath(path)).tag(path)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Spacer()
                if NexusEdition.current == .beta {
                    Button("查找本机仓库") {
                        vaults = store.suggestedVaults()
                        searched = true
                        selectVault(vault)
                    }
                }
                Button("选择仓库…") { chooseDirectory() }
            }
            if !vault.isEmpty {
                Text(shortPath(vault))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                folderRow("网页收藏", folder: $folder)
                folderRow("笔记", folder: $noteFolder)
                folderRow("会议纪要", folder: $meetingFolder)
                folderRow("速记", folder: $quickCaptureFolder)
            }
            Text("目录可分多级，首次写入时自动创建。留空会保存到仓库根目录。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("内容保存为 Markdown。网页收藏和速记的图片保存在同级「附件」目录，网页图片下载失败时保留原图链接。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            if let error = error ?? connectionError {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            HStack {
                if saved != nil, error == nil, connectionError == nil {
                    Text(saved == draft ? "已连接" : "更改尚未保存")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if saved != nil {
                    Button("断开连接", role: .destructive) { confirmsDisconnect = true }
                }
                Button(saved == draft ? "检查连接" : "保存并连接", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(vault.isEmpty)
            }
        }
        .alert("断开 Obsidian 连接？", isPresented: $confirmsDisconnect) {
            Button("取消", role: .cancel) {}
            Button("断开连接", role: .destructive, action: disconnect)
        } message: {
            Text("Nexus 将移除本机的仓库和保存目录设置。仓库中的笔记和附件会保留。")
        }
    }

    private func folderRow(_ title: String, folder: Binding<String>) -> some View {
        GridRow {
            Text(title)
            TextField("仓库根目录", text: folder)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(title + "目录")
            Button("浏览…") { chooseDirectory(folder: folder) }
                .disabled(vault.isEmpty)
                .accessibilityLabel("选择" + title + "目录")
        }
    }

    private func shortPath(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    private func load() {
        vaults = store.initialVaultSuggestions()
        searched = NexusEdition.current == .local
        error = nil
        connectionError = nil
        do {
            saved = try store.load()
            selectVault(saved?.vaultPath ?? vaults.first ?? "")
            folder = saved?.folder ?? "网页收藏"
            noteFolder = saved?.noteFolder ?? "笔记"
            meetingFolder = saved?.meetingFolder ?? "会议纪要"
            quickCaptureFolder = saved?.quickCaptureFolder ?? "速记"
            try saved?.validate()
        } catch {
            connectionError = (error as? ObsidianCollectionError)?.localizedDescription ?? "无法读取 Obsidian 设置。"
        }
    }

    private func selectVault(_ path: String) {
        if !path.isEmpty && !vaults.contains(path) { vaults.append(path) }
        vault = path
    }

    private func chooseDirectory(folder: Binding<String>? = nil) {
        let panel = NSOpenPanel()
        panel.title = folder == nil ? "选择 Obsidian 仓库根目录" : "选择仓库内的保存目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = folder != nil
        panel.allowsMultipleSelection = false
        if !vault.isEmpty { panel.directoryURL = URL(fileURLWithPath: vault) }
        guard panel.runModal() == .OK, let selected = panel.url else { return }
        let path = selected.resolvingSymlinksInPath().path
        if let folder {
            let base = URL(fileURLWithPath: vault).resolvingSymlinksInPath().path
            guard path == base || path.hasPrefix(base + "/") else {
                error = "所选文件夹不在当前仓库内。"
                return
            }
            folder.wrappedValue = String(path.dropFirst(base.count + 1))
        } else {
            selectVault(path)
        }
        error = nil
    }

    private func save() {
        do {
            try store.save(draft)
            saved = draft
            onConfigurationChanged()
            error = nil
            connectionError = nil
        } catch {
            self.error = (error as? ObsidianCollectionError)?.localizedDescription ?? "无法保存 Obsidian 设置。"
            if saved == draft { connectionError = self.error }
        }
    }

    private func disconnect() {
        do {
            try store.clear()
            saved = nil
            connectionError = nil
            if NexusEdition.current == .beta { load() }
            onConfigurationChanged()
            error = nil
        } catch {
            self.error = "无法移除 Obsidian 设置。"
        }
    }
}
