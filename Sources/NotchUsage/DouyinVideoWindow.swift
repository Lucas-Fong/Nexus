import AppKit
import NotchUsageCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class DouyinVideoWindow: NSObject, NSWindowDelegate {
    private let model: DouyinVideoModel
    private let onReviewChanged: (() -> Void)?
    private var didClose = false
    private lazy var window: NSWindow = {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "抖音视频转录"
        window.minSize = CGSize(width: 610, height: 430)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        window.delegate = self
        let onDiscard: (() -> Void)? = onReviewChanged.map { _ in
            { [weak self] in self?.discardPreview() }
        }
        window.contentViewController = NSHostingController(
            rootView: DouyinVideoView(model: model, onDiscard: onDiscard)
        )
        window.center()
        return window
    }()

    init(
        configurationStore: any NotionCollectionConfigurationStoring,
        onSpeechModeSelected: @escaping (DouyinSpeechMode) -> Void,
        onReviewChanged: (() -> Void)? = nil
    ) {
        model = DouyinVideoModel(
            configurationStore: configurationStore,
            onSpeechModeSelected: onSpeechModeSelected,
            onReviewChanged: onReviewChanged ?? {}
        )
        self.onReviewChanged = onReviewChanged
        super.init()
    }

    var pendingReviewTitle: String? {
        model.pageURL == nil ? model.note?.title : nil
    }

    var canReleaseAfterClosing: Bool {
        didClose && pendingReviewTitle == nil && model.stage == nil
    }

    func transcribePastedLink(
        _ link: URL, defaultSpeechMode: DouyinSpeechMode,
        onStage: @escaping @MainActor (String) -> Void,
        onFinished: @escaping @MainActor (Bool) -> Void
    ) {
        model.acceptPastedLink(link, defaultSpeechMode: defaultSpeechMode, onStage: onStage) { [weak self] in
            guard let self else { return }
            showPreview()
            onFinished(model.note != nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        didClose = true
        onReviewChanged?()
    }

    func importFromMenu(defaultSpeechMode: DouyinSpeechMode) {
        showPreview()
        guard model.stage == nil else { return }
        model.applyDefaultSpeechMode(defaultSpeechMode)
        model.importMedia(standalone: true)
        updateTitle()
    }

    func showPreview() {
        didClose = false
        updateTitle()
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    private func discardPreview() {
        guard model.stage == nil else { return }
        model.resetPreview()
        window.close()
    }

    private func updateTitle() {
        window.title = model.sourceURL == nil ? "音频与视频转录" : "抖音视频转录"
    }
}

@MainActor
private final class DouyinVideoModel: ObservableObject {
    private enum Input {
        case douyin(URL)
        case local(URL, sourceURL: URL?)
    }

    @Published var shareText = "" {
        didSet {
            if shareText != oldValue, note == nil || sourceURL != DouyinVideoLink.parse(oldValue) {
                resetPreview()
            }
        }
    }
    @Published var title = ""
    @Published private(set) var speechMode: DouyinSpeechMode = .mandarin
    @Published var serviceSettings: DouyinSpeechMode?
    @Published private(set) var note: DouyinVideoNote? {
        didSet { onReviewChanged() }
    }
    @Published private(set) var pageURL: URL? {
        didSet { onReviewChanged() }
    }
    @Published private(set) var stage: String? {
        didSet {
            if stage == nil, oldValue != nil {
                onReviewChanged()
            }
        }
    }
    @Published private(set) var errorMessage: String?
    @Published private(set) var saveErrorMessage: String?
    @Published private(set) var isProcessing = false

    let speechStore = DouyinSpeechConfigurationStore()
    private let configurationStore: any NotionCollectionConfigurationStoring
    private let onSpeechModeSelected: (DouyinSpeechMode) -> Void
    private let onReviewChanged: () -> Void
    private var processingTask: Task<Void, Never>?

    init(
        configurationStore: any NotionCollectionConfigurationStoring,
        onSpeechModeSelected: @escaping (DouyinSpeechMode) -> Void,
        onReviewChanged: @escaping () -> Void
    ) {
        self.configurationStore = configurationStore
        self.onSpeechModeSelected = onSpeechModeSelected
        self.onReviewChanged = onReviewChanged
    }

    var sourceURL: URL? { DouyinVideoLink.parse(shareText) }
    var canSave: Bool { note != nil && pageURL == nil && stage == nil && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func acceptPastedLink(
        _ link: URL, defaultSpeechMode: DouyinSpeechMode,
        onStage: @escaping @MainActor (String) -> Void, onFinished: @escaping () -> Void
    ) {
        shareText = link.absoluteString
        applyDefaultSpeechMode(defaultSpeechMode)
        if note != nil {
            pageURL = nil
            onFinished()
            return
        }
        start(.douyin(link), onStage: onStage, onFinished: onFinished)
    }

    func applyDefaultSpeechMode(_ mode: DouyinSpeechMode) {
        speechMode = mode
    }

    func selectSpeechMode(_ mode: DouyinSpeechMode) {
        guard stage == nil, mode != speechMode else { return }
        speechMode = mode
        onSpeechModeSelected(mode)
    }

    func resetPreview() {
        note = nil
        pageURL = nil
        errorMessage = nil
        saveErrorMessage = nil
    }

    func importMedia(standalone: Bool = false) {
        guard stage == nil else { return }
        let picker = NSOpenPanel()
        picker.title = "选择要转录的音频或视频"
        picker.prompt = speechMode.isCloud ? "上传音轨并转录" : "转录"
        picker.allowedContentTypes = [.audio, .movie]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let mediaURL = picker.url else { return }
        if standalone { shareText = "" }
        start(.local(mediaURL, sourceURL: sourceURL))
    }

    func startFromShareLink() {
        guard let sourceURL else { return }
        shareText = sourceURL.absoluteString
        start(.douyin(sourceURL))
    }

    private func start(
        _ input: Input, onStage: @escaping @MainActor (String) -> Void = { _ in },
        onFinished: (() -> Void)? = nil
    ) {
        guard stage == nil else { return }
        guard #available(macOS 26, *) else {
            errorMessage = DouyinVideoProcessingError.osVersion.localizedDescription
            onFinished?()
            return
        }
        let route: DouyinSpeechRoute
        do {
            let configuration = speechMode.isCloud ? try speechStore.load() : DouyinSpeechConfiguration()
            route = try configuration.route(for: speechMode)
        } catch is DouyinCloudSpeechError {
            serviceSettings = speechMode
            onFinished?()
            return
        } catch {
            errorMessage = "无法读取本机的转录服务凭证。"
            onFinished?()
            return
        }
        resetPreview()
        stage = "正在准备转录"
        isProcessing = true
        processingTask = Task {
            defer {
                stage = nil
                isProcessing = false
                processingTask = nil
                onFinished?()
            }
            let update: @Sendable (String) async -> Void = { [weak self] value in
                await self?.showStage(value)
                await onStage(value)
            }
            do {
                let prepared: DouyinVideoNote
                switch input {
                case let .local(mediaURL, sourceURL):
                    let access = mediaURL.startAccessingSecurityScopedResource()
                    defer { if access { mediaURL.stopAccessingSecurityScopedResource() } }
                    let coverJPEG = await DouyinPublicVideo.coverJPEG(for: sourceURL)
                    try Task.checkCancellation()
                    prepared = try await DouyinVideoProcessor.process(
                        mediaURL: mediaURL, sourceURL: sourceURL,
                        title: mediaURL.deletingPathExtension().lastPathComponent,
                        requiresVideo: false, speech: route, coverJPEG: coverJPEG, onStage: update
                    )
                case let .douyin(sourceURL):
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
            saveErrorMessage = "请在 Nexus 设置的 Notion 网页收藏中连接并选择「收藏笔记」。"
            return
        }
        let editedNote = note.withTitle(title)
        saveErrorMessage = nil
        stage = "正在保存到 Notion"
        Task {
            defer { stage = nil }
            do {
                let writer = NotionPageWriter(configuration: configuration, transport: NotionVideoHTTPTransport())
                let receipt = try await writer.writeDouyinVideo(editedNote)
                pageURL = URL(string: "https://www.notion.so/\(receipt.pageID.replacingOccurrences(of: "-", with: ""))")
            } catch let error as NotionPageWriterError {
                saveErrorMessage = Self.saveError(error)
            } catch {
                saveErrorMessage = "Notion 保存失败。预览已保留，可以重试。"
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
            "Notion 封面、正文或画面与提交内容不一致。预览已保留，可以重试。"
        case .videoCreateUnconfirmed:
            "Notion 未确认新笔记是否创建。请先查看「收藏笔记」，再决定是否重试。"
        default:
            "Notion 保存未能确认。预览已保留，可以重试。"
        }
    }
}

private struct DouyinVideoView: View {
    @ObservedObject var model: DouyinVideoModel
    let onDiscard: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("粘贴抖音分享链接或分享文字", text: $model.shareText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            if !model.speechMode.isCloud { model.startFromShareLink() }
                        }
                    Button("导入音频或视频…") { model.importMedia() }
                        .fixedSize()
                }
                .disabled(model.stage != nil)
                HStack {
                    Picker("转录方式", selection: Binding(
                        get: { model.speechMode },
                        set: { model.selectSpeechMode($0) }
                    )) {
                        ForEach(DouyinSpeechMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(model.stage != nil)
                    if model.speechMode.isCloud {
                        Button {
                            model.serviceSettings = model.speechMode
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("设置转录服务")
                        .help("设置转录服务")
                        .disabled(model.stage != nil)
                        Text("云端按时长计费")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.isProcessing {
                        Button("取消", action: model.cancelProcessing)
                    } else {
                        Button(model.note == nil ? "转录" : "重新转录", action: model.startFromShareLink)
                            .buttonStyle(.borderedProminent)
                            .help(model.speechMode.isCloud ? "上传音轨并转录" : "在本机转录")
                            .keyboardShortcut(model.speechMode.isCloud ? nil : .defaultAction)
                            .disabled(model.sourceURL == nil || model.stage != nil)
                    }
                }
                if model.sourceURL == nil, !model.shareText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("请粘贴抖音作品链接，可在作品的「分享」菜单复制。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let stage = model.stage, model.isProcessing {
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
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("收藏标题", text: $model.title, axis: .vertical)
                            .font(.title3.bold())
                            .textFieldStyle(.plain)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                            .disabled(model.stage != nil || model.pageURL != nil)
                        preview(note)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                previewFooter(note)
            } else {
                Spacer()
                if #unavailable(macOS 26) {
                    Text("转录需要 macOS 26 或更新版本。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding([.top, .horizontal], 22)
        .padding(.bottom, model.note == nil ? 22 : 14)
        .frame(minWidth: 600, minHeight: 400)
        .sheet(item: $model.serviceSettings) { mode in
            DouyinSpeechSettingsView(mode: mode, store: model.speechStore)
        }
    }

    private func previewFooter(_ note: DouyinVideoNote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 10) {
                Text(note.previewDetails)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("时长 \(note.previewDetails)")
                Spacer()
                if let pageURL = model.pageURL {
                    Link(destination: pageURL) {
                        Label("在 Notion 打开", systemImage: "checkmark.circle")
                    }
                    .accessibilityLabel("已保存到 Notion，在 Notion 打开")
                } else if let stage = model.stage, !model.isProcessing {
                    ProgressView().controlSize(.small)
                    Text(stage).foregroundStyle(.secondary)
                } else {
                    if let onDiscard {
                        Button("放弃收藏", role: .destructive, action: onDiscard)
                            .disabled(model.stage != nil)
                    }
                    Button("保存到收藏笔记", action: model.save)
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canSave)
                }
            }
            if let error = model.saveErrorMessage {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
    }

    private func preview(_ note: DouyinVideoNote) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            if let coverJPEG = note.coverJPEG, let image = NSImage(data: coverJPEG) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 240)
                    .accessibilityLabel("抖音原视频封面")
            } else if note.sourceURL != nil {
                Text("未能读取抖音原封面")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("完整转录").font(.headline)
                if note.speechMode == .qwen {
                    Text("时间为段落的大致起点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(Array(note.timeline.enumerated()), id: \.offset) { _, entry in
                switch entry {
                case let .transcript(segment):
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(segment.timeLabel ?? "—")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 48, alignment: .leading)
                            .accessibilityLabel(Text(segment.timeLabel ?? "此段无时间戳"))
                            .help(segment.isLocallyAligned ? "本机对齐的近似时间" : (segment.timeLabel == nil ? "此段未能对齐时间" : "段落起点"))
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
