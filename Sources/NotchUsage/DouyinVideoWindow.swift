import AppKit
import NotchUsageCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class DouyinVideoWindow {
    private let model: DouyinVideoModel
    private lazy var window: NSWindow = {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "抖音视频转录"
        window.minSize = CGSize(width: 610, height: 430)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: DouyinVideoView(model: model))
        window.center()
        return window
    }()

    init(configurationStore: any NotionCollectionConfigurationStoring) {
        model = DouyinVideoModel(configurationStore: configurationStore)
    }

    func show() {
        if model.shareText.isEmpty, let clipboard = NSPasteboard.general.string(forType: .string),
           DouyinVideoLink.parse(clipboard) != nil {
            model.shareText = clipboard
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
private final class DouyinVideoModel: ObservableObject {
    @Published var shareText = ""
    @Published var title = ""
    @Published private(set) var note: DouyinVideoNote?
    @Published private(set) var pageURL: URL?
    @Published private(set) var stage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isProcessing = false

    private let configurationStore: any NotionCollectionConfigurationStoring
    private var processingTask: Task<Void, Never>?

    init(configurationStore: any NotionCollectionConfigurationStoring) {
        self.configurationStore = configurationStore
    }

    var sourceURL: URL? { DouyinVideoLink.parse(shareText) }
    var canSave: Bool { note != nil && pageURL == nil && stage == nil && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func resetPreview() {
        note = nil
        pageURL = nil
        errorMessage = nil
    }

    func importVideo() {
        guard let sourceURL, stage == nil else { return }
        let picker = NSOpenPanel()
        picker.title = "选择抖音原视频"
        picker.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let videoURL = picker.url else { return }
        start(sourceURL: sourceURL, videoURL: videoURL)
    }

    func startFromShareLink() {
        guard let sourceURL else { return }
        start(sourceURL: sourceURL, videoURL: nil)
    }

    private func start(sourceURL: URL, videoURL: URL?) {
        guard stage == nil else { return }
        guard #available(macOS 26, *) else {
            errorMessage = DouyinVideoProcessingError.osVersion.localizedDescription
            return
        }
        resetPreview()
        stage = "正在准备视频"
        isProcessing = true
        processingTask = Task {
            defer {
                stage = nil
                isProcessing = false
                processingTask = nil
            }
            let update: @Sendable (String) async -> Void = { [weak self] value in
                await self?.showStage(value)
            }
            do {
                let prepared: DouyinVideoNote
                if let videoURL {
                    prepared = try await DouyinVideoProcessor.process(
                        videoURL: videoURL, sourceURL: sourceURL,
                        title: videoURL.deletingPathExtension().lastPathComponent, onStage: update
                    )
                } else {
                    prepared = try await DouyinPublicVideo.prepare(shareURL: sourceURL, onStage: update)
                }
                try Task.checkCancellation()
                title = prepared.title
                note = prepared
            } catch is CancellationError {
                errorMessage = "已取消转录。"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func showStage(_ stage: String) {
        self.stage = stage
    }

    func cancelProcessing() {
        processingTask?.cancel()
    }

    func save() {
        guard canSave, let note else { return }
        guard let configuration = try? configurationStore.load(),
              configuration.isReady,
              configuration.dataSourceTitle.isEmpty || configuration.dataSourceTitle == "收藏笔记" else {
            errorMessage = "请在 Nexus 设置的 Notion 网页收藏中连接并选择「收藏笔记」。"
            return
        }
        let editedNote = DouyinVideoNote(
            title: title, sourceURL: note.sourceURL, duration: note.duration,
            transcript: note.transcript, frames: note.frames
        )
        errorMessage = nil
        stage = "正在保存全文和画面到 Notion"
        Task {
            defer { stage = nil }
            do {
                let receipt = try await NotionPageWriter(configuration: configuration).writeDouyinVideo(editedNote)
                pageURL = URL(string: "https://www.notion.so/\(receipt.pageID.replacingOccurrences(of: "-", with: ""))")
            } catch let error as NotionPageWriterError {
                errorMessage = Self.saveError(error)
            } catch {
                errorMessage = "Notion 保存失败。预览已保留，可以重试。"
            }
        }
    }

    private static func saveError(_ error: NotionPageWriterError) -> String {
        switch error {
        case .invalidConfiguration, .invalidSchema, .unauthorized, .forbidden:
            "无法写入收藏笔记。请检查 Notion 收藏配置和数据源访问权限。"
        case .rateLimited:
            "Notion 请求过于频繁。预览已保留，请稍后重试。"
        case .verificationFailed:
            "Notion 正文或画面与提交内容不一致。预览已保留，可以重试。"
        default:
            "Notion 保存未能确认。预览已保留，可以重试。"
        }
    }
}

private struct DouyinVideoView: View {
    @ObservedObject var model: DouyinVideoModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("粘贴抖音分享链接或分享文字", text: $model.shareText)
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.stage != nil)
                    .onChange(of: model.shareText) { _ in model.resetPreview() }
                    .onSubmit { model.startFromShareLink() }
                HStack {
                    Button("导入本地视频…", action: model.importVideo)
                        .disabled(model.sourceURL == nil || model.stage != nil)
                    Spacer()
                    if model.isProcessing {
                        Button("取消", action: model.cancelProcessing)
                    }
                    Button("提取原文和画面", action: model.startFromShareLink)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.sourceURL == nil || model.stage != nil)
                }
                if model.sourceURL == nil {
                    Text("支持抖音短链和视频页链接。填写链接后也可导入本地 MP4 或 MOV。")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            }
            if let stage = model.stage {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(stage).font(.callout)
                }
            }
            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = model.note {
                Divider()
                TextField("收藏标题", text: $model.title)
                    .font(.title3.bold())
                    .textFieldStyle(.plain)
                    .disabled(model.stage != nil || model.pageURL != nil)
                ScrollView {
                    preview(note)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack {
                    Text("时长 \(DouyinVideoNote.timeLabel(note.duration)) · \(note.frames.count) 张画面")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let pageURL = model.pageURL {
                        Link("在 Notion 打开", destination: pageURL)
                    } else {
                        Button("保存到收藏笔记", action: model.save)
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.canSave)
                    }
                }
            } else {
                Spacer()
                Text("使用 macOS 26 本机普通话转录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(22)
        .frame(minWidth: 600, minHeight: 400)
    }

    private func preview(_ note: DouyinVideoNote) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("完整转录").font(.headline)
            ForEach(Array(note.transcript.enumerated()), id: \.offset) { _, segment in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(DouyinVideoNote.timeLabel(segment.seconds))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(segment.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("关键画面").font(.headline).padding(.top, 8)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                ForEach(Array(note.frames.enumerated()), id: \.offset) { _, frame in
                    if let image = NSImage(data: frame.jpeg) {
                        VStack(spacing: 5) {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(height: 168)
                            Text(DouyinVideoNote.timeLabel(frame.seconds))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
