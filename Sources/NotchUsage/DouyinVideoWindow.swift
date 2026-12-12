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

    func show(pastedShare: String, defaultSpeechMode: DouyinSpeechMode) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        model.acceptPastedShare(pastedShare, defaultSpeechMode: defaultSpeechMode)
    }
}

@MainActor
private final class DouyinVideoModel: ObservableObject {
    @Published var shareText = "" {
        didSet {
            if shareText != oldValue { resetPreview() }
        }
    }
    @Published var title = ""
    @Published var speechMode: DouyinSpeechMode = .mandarin
    @Published var serviceSettings: DouyinSpeechMode?
    @Published var existingPageLink = ""
    @Published var showsExistingPageField = false
    @Published private(set) var note: DouyinVideoNote?
    @Published private(set) var pageURL: URL?
    @Published private(set) var reusedExistingVideoPage = false
    @Published private(set) var stage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isProcessing = false

    let speechStore = DouyinSpeechConfigurationStore()
    private let configurationStore: any NotionCollectionConfigurationStoring
    private var processingTask: Task<Void, Never>?

    init(configurationStore: any NotionCollectionConfigurationStoring) {
        self.configurationStore = configurationStore
    }

    var sourceURL: URL? { DouyinVideoLink.parse(shareText) }
    var canSave: Bool { note != nil && pageURL == nil && stage == nil && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func acceptPastedShare(_ text: String, defaultSpeechMode: DouyinSpeechMode) {
        guard let link = DouyinVideoLink.parse(text) else { return }
        if stage != nil {
            if link != sourceURL {
                errorMessage = "当前视频正在处理，完成后可粘贴下一条。"
            }
            return
        }
        if link == sourceURL, note != nil {
            speechMode = defaultSpeechMode
            return
        }
        shareText = text
        speechMode = defaultSpeechMode
        if !speechMode.isCloud { start(sourceURL: link, videoURL: nil) }
    }

    private func resetPreview() {
        note = nil
        pageURL = nil
        reusedExistingVideoPage = false
        errorMessage = nil
        existingPageLink = ""
        showsExistingPageField = false
    }

    func importVideo() {
        guard let sourceURL, stage == nil else { return }
        let picker = NSOpenPanel()
        picker.title = "选择抖音原视频"
        picker.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let videoURL = picker.url else { return }
        start(sourceURL: sourceURL, videoURL: videoURL, allowsCloudUpload: true)
    }

    func startFromShareLink() {
        guard let sourceURL else { return }
        start(sourceURL: sourceURL, videoURL: nil, allowsCloudUpload: true)
    }

    private func start(sourceURL: URL, videoURL: URL?, allowsCloudUpload: Bool = false) {
        guard stage == nil, allowsCloudUpload || !speechMode.isCloud else { return }
        guard #available(macOS 26, *) else {
            errorMessage = DouyinVideoProcessingError.osVersion.localizedDescription
            return
        }
        let route: DouyinSpeechRoute
        do {
            let configuration = speechMode.isCloud ? try speechStore.load() : DouyinSpeechConfiguration()
            route = try configuration.route(for: speechMode)
        } catch is DouyinCloudSpeechError {
            serviceSettings = speechMode
            return
        } catch {
            errorMessage = "无法读取本机的转录服务凭证。"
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
                        title: videoURL.deletingPathExtension().lastPathComponent, speech: route, onStage: update
                    )
                } else {
                    prepared = try await DouyinPublicVideo.prepare(shareURL: sourceURL, speech: route, onStage: update)
                }
                try Task.checkCancellation()
                errorMessage = nil
                title = prepared.title
                note = prepared
            } catch {
                if Task.isCancelled || error is CancellationError {
                    errorMessage = "已取消等待转录。已提交的云端请求可能仍在运行。"
                    if !route.mode.isCloud { errorMessage = "已取消转录。" }
                } else if error is URLError, route.mode.isCloud {
                    errorMessage = "连接转录服务失败。请检查网络后重试。"
                } else {
                    errorMessage = error.localizedDescription
                }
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
        let preferredPage = existingPageLink.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingPageID = Self.notionPageID(from: preferredPage)
        guard preferredPage.isEmpty || existingPageID != nil else {
            errorMessage = "请输入有效的 Notion 笔记链接。"
            return
        }
        let editedNote = DouyinVideoNote(
            title: title, sourceURL: note.sourceURL, duration: note.duration,
            transcript: note.transcript, frames: note.frames, speechMode: note.speechMode
        )
        errorMessage = nil
        stage = "正在保存到 Notion"
        Task {
            defer { stage = nil }
            do {
                let writer = NotionPageWriter(configuration: configuration, transport: NotionVideoHTTPTransport())
                let receipt = try await writer.writeDouyinVideo(editedNote, existingPageID: existingPageID)
                reusedExistingVideoPage = receipt.reusedExistingVideoPage
                pageURL = URL(string: "https://www.notion.so/\(receipt.pageID.replacingOccurrences(of: "-", with: ""))")
            } catch let error as NotionPageWriterError {
                if error == .ambiguousVideoPage { showsExistingPageField = true }
                errorMessage = Self.saveError(error)
            } catch {
                errorMessage = "Notion 保存失败。预览已保留，可以重试。"
            }
        }
    }

    private static func notionPageID(from value: String) -> UUID? {
        if let id = UUID(uuidString: value) { return id }
        guard let url = URL(string: value), url.scheme == "https",
              ["notion.so", "www.notion.so", "app.notion.com"].contains(url.host?.lowercased() ?? "") else { return nil }
        let path = url.lastPathComponent
        let pattern = #"(?:[0-9a-fA-F]{32}|[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})$"#
        guard let range = path.range(of: pattern, options: .regularExpression),
              let normalized = NotionCollectionConfiguration.dataSourceID(from: String(path[range])) else { return nil }
        return UUID(uuidString: normalized)
    }

    private static func saveError(_ error: NotionPageWriterError) -> String {
        switch error {
        case .invalidConfiguration, .invalidSchema, .unauthorized, .forbidden:
            "无法写入收藏笔记。请检查 Notion 收藏配置和数据源访问权限。"
        case .rateLimited:
            "Notion 请求过于频繁。预览已保留，请稍后重试。"
        case .verificationFailed:
            "Notion 正文或画面与提交内容不一致。预览已保留，可以重试。"
        case .ambiguousVideoPage:
            "收藏笔记中有多条同链接记录。请指定要更新的 Notion 笔记。"
        case .mismatchedVideoPage:
            "指定页面的来源链接或收藏库与当前视频不一致。请核对笔记链接。"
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
                    .onSubmit {
                        if !model.speechMode.isCloud { model.startFromShareLink() }
                    }
                HStack {
                    Picker("转录方式", selection: $model.speechMode) {
                        ForEach(DouyinSpeechMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    .fixedSize()
                    if model.speechMode.isCloud {
                        Button("设置服务…") { model.serviceSettings = model.speechMode }
                    }
                }
                .disabled(model.stage != nil)
                if model.speechMode.isCloud {
                    Text("开始后会向所选服务上传音轨并按时长计费。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Button(model.speechMode.isCloud ? "导入视频并上传音轨…" : "导入本地视频…", action: model.importVideo)
                        .disabled(model.sourceURL == nil || model.stage != nil)
                    Spacer()
                    if model.isProcessing {
                        Button("取消", action: model.cancelProcessing)
                    }
                    Button(model.speechMode.isCloud ? "上传音轨并提取" : "提取原文和画面", action: model.startFromShareLink)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(model.speechMode.isCloud ? nil : .defaultAction)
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
                if model.showsExistingPageField, model.pageURL == nil {
                    TextField("粘贴已有 Notion 笔记链接", text: $model.existingPageLink)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.stage != nil)
                }
                if model.reusedExistingVideoPage {
                    Text("已复用原笔记，保留了其中的转录正文。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Text("视频时长 \(DouyinVideoNote.timeLabel(note.duration.rounded())) · \(note.frames.count) 张截图 · \(note.speechMode.noteLabel)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let pageURL = model.pageURL {
                        Link("在 Notion 打开", destination: pageURL)
                    } else {
                        if !model.showsExistingPageField {
                            Button("指定已有笔记…") { model.showsExistingPageField = true }
                                .disabled(model.stage != nil)
                        }
                        Button("保存到收藏笔记", action: model.save)
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.canSave)
                    }
                }
            } else {
                Spacer()
                Text("转录与选帧需要 macOS 26 或更新版本。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(22)
        .frame(minWidth: 600, minHeight: 400)
        .sheet(item: $model.serviceSettings) { mode in
            DouyinSpeechSettingsView(mode: mode, store: model.speechStore)
        }
    }

    private func preview(_ note: DouyinVideoNote) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("完整转录").font(.headline)
            ForEach(Array(note.timeline.enumerated()), id: \.offset) { _, entry in
                switch entry {
                case let .transcript(segment):
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(DouyinVideoNote.timeLabel(segment.seconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(segment.text)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case let .frame(index):
                    let frame = note.frames[index]
                    if let image = NSImage(data: frame.jpeg) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("截图取自 \(DouyinVideoNote.timeLabel(frame.seconds))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 240)
                        }
                        .padding(.leading, 43)
                    }
                }
            }

        }
        .padding(.vertical, 4)
    }
}
