import AppKit
import NotchUsageCore
import SwiftUI

struct ObsidianConfigurationView: View {
    let store: FileObsidianCollectionStore
    let openCollection: () -> Void
    @State private var vaults: [String] = []
    @State private var vault = ""
    @State private var folder = "网页收藏"
    @State private var saved: ObsidianCollectionConfiguration?
    @State private var error: String?

    private var draft: ObsidianCollectionConfiguration {
        .init(vaultPath: vault, folder: folder)
    }

    var body: some View {
        GroupBox("本地仓库") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    if vaults.isEmpty {
                        Text("未检测到仓库，请手动选择。").foregroundStyle(.secondary)
                    } else {
                        Picker("仓库", selection: $vault) {
                            ForEach(vaults, id: \.self) { path in
                                Text(vaults.count == 1 ? (path as NSString).lastPathComponent : shortPath(path)).tag(path)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    Spacer()
                    Button("选择仓库…") { chooseDirectory(root: true) }
                }
                if !vault.isEmpty {
                    Text(shortPath(vault))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                HStack {
                    Text("收藏目录")
                    TextField("留空保存到仓库根目录", text: $folder)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("收藏目录")
                    Button("浏览…") { chooseDirectory(root: false) }.disabled(vault.isEmpty)
                }
                Text("可填写多级目录，如「阅读/网页收藏」。首次收藏时会自动创建。")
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

        GroupBox("收藏文章") {
            VStack(alignment: .leading, spacing: 10) {
                Text("文章保存为 Markdown 笔记，包含正文、原文链接和收藏时间。图片下载到同级「附件」目录，无法下载时保留原图链接。")
                Text("无需 API 密钥或插件。断开连接会保留已收藏的文件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("前往网页收藏选择去向", action: openCollection)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private func shortPath(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    private func load() {
        vaults = store.suggestedVaults()
        do {
            saved = try store.load()
            selectVault(saved?.vaultPath ?? vaults.first ?? "")
            folder = saved?.folder ?? "网页收藏"
            try saved?.validate()
        } catch {
            self.error = (error as? ObsidianCollectionError)?.localizedDescription ?? "无法读取 Obsidian 设置。"
        }
    }

    private func selectVault(_ path: String) {
        if !path.isEmpty && !vaults.contains(path) { vaults.append(path) }
        vault = path
    }

    private func chooseDirectory(root: Bool) {
        let panel = NSOpenPanel()
        panel.title = root ? "选择 Obsidian 仓库根目录" : "选择仓库内的收藏目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = !root
        panel.allowsMultipleSelection = false
        if !vault.isEmpty { panel.directoryURL = URL(fileURLWithPath: vault) }
        guard panel.runModal() == .OK, let selected = panel.url else { return }
        let path = selected.resolvingSymlinksInPath().path
        if root {
            selectVault(path)
        } else {
            let base = URL(fileURLWithPath: vault).resolvingSymlinksInPath().path
            guard path == base || path.hasPrefix(base + "/") else {
                error = "所选文件夹不在当前仓库内。"
                return
            }
            folder = String(path.dropFirst(base.count + 1))
        }
        error = nil
    }

    private func save() {
        do {
            try store.save(draft)
            saved = draft
            error = nil
        } catch {
            self.error = (error as? ObsidianCollectionError)?.localizedDescription ?? "无法保存 Obsidian 设置。"
        }
    }

    private func disconnect() {
        do {
            try store.clear()
            saved = nil
            error = nil
        } catch {
            self.error = "无法移除 Obsidian 设置。"
        }
    }
}
