import AppKit
import NotchUsageCore
import SwiftUI

struct ObsidianConfigurationView: View {
    let store: FileObsidianCollectionStore
    let onConfigurationChanged: () -> Void
    let openCollection: () -> Void
    let openNotes: () -> Void
    let openQuickCapture: () -> Void
    @State private var vaults: [String] = []
    @State private var searched = false
    @State private var vault = ""
    @State private var folder = "网页收藏"
    @State private var noteFolder = "笔记"
    @State private var meetingFolder = "会议纪要"
    @State private var quickCaptureFolder = "速记"
    @State private var saved: ObsidianCollectionConfiguration?
    @State private var error: String?

    private var draft: ObsidianCollectionConfiguration {
        .init(vaultPath: vault, folder: folder, noteFolder: noteFolder, meetingFolder: meetingFolder,
              quickCaptureFolder: quickCaptureFolder)
    }

    var body: some View {
        GroupBox("本地仓库") {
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
                Text("可填写多级目录，首次写入时自动创建。留空将保存到仓库根目录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                if let error {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                HStack {
                    if saved == draft && error != nil {
                        Text("请检查连接").foregroundStyle(.orange)
                    } else if saved == draft {
                        Label("已连接", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Text(saved == nil ? "未连接" : "更改尚未保存").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if saved != nil {
                        Button("断开连接", role: .destructive, action: disconnect)
                    }
                    Button(saved == draft ? "检查连接" : "保存并连接", action: save)
                        .buttonStyle(.borderedProminent)
                        .disabled(vault.isEmpty)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onAppear(perform: load)

        GroupBox("功能入口") {
            VStack(alignment: .leading, spacing: 10) {
                Text("内容均保存为 Markdown 文件。文章和速记的图片保存在同级「附件」目录，文章图片下载失败时保留原图链接。")
                HStack {
                    Button("网页收藏", action: openCollection)
                    Button("笔记与会议纪要", action: openNotes)
                    Button("速记", action: openQuickCapture)
                }
                Text("在对应入口选择 Obsidian 后生效。断开连接会保留仓库里的文件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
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
        do {
            saved = try store.load()
            selectVault(saved?.vaultPath ?? vaults.first ?? "")
            folder = saved?.folder ?? "网页收藏"
            noteFolder = saved?.noteFolder ?? "笔记"
            meetingFolder = saved?.meetingFolder ?? "会议纪要"
            quickCaptureFolder = saved?.quickCaptureFolder ?? "速记"
            try saved?.validate()
        } catch {
            self.error = (error as? ObsidianCollectionError)?.localizedDescription ?? "无法读取 Obsidian 设置。"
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
        } catch {
            self.error = (error as? ObsidianCollectionError)?.localizedDescription ?? "无法保存 Obsidian 设置。"
        }
    }

    private func disconnect() {
        do {
            try store.clear()
            saved = nil
            if NexusEdition.current == .beta { load() }
            onConfigurationChanged()
            error = nil
        } catch {
            self.error = "无法移除 Obsidian 设置。"
        }
    }
}
