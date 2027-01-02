import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import NotchUsageCore

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        NotchFirstMousePolicy.acceptsFirstClick(panelIsKey: window?.isKeyWindow ?? false)
    }
}

@main
struct NotchUsageApp {
    static func main() {
        let bundle = Bundle.main
        if bundle.bundleURL.pathExtension == "app" {
            ProcessInfo.processInfo.processName = NexusEdition.current.displayName
        }
        let app = NSApplication.shared
        guard NexusEdition.current.acceptsBundle(
            identifier: bundle.bundleIdentifier,
            marker: bundle.infoDictionary?["NexusEdition"] as? String,
            fileName: bundle.bundleURL.lastPathComponent
        ), NexusEdition.current != .beta || NexusBetaVersion(info: bundle.infoDictionary ?? [:]) != nil else {
            let alert = NSAlert()
            alert.messageText = "Nexus 安装包的版本标识不一致"
            alert.informativeText = "请检查应用名称和安装来源，重新安装对应版本。"
            alert.runModal()
            return
        }
        if NexusEdition.current == .beta {
            do {
                let root = try FileManager.default.url(
                    for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
                )
                try NexusEdition.beta.prepareDataDirectory(in: root)
            } catch {
                let alert = NSAlert()
                alert.messageText = "无法打开内测版数据目录"
                alert.informativeText = "请检查「Application Support」中的 Nexus-Beta 是否为当前用户独享的目录，且没有链接到其他版本。"
                alert.runModal()
                return
            }
        }
        if CommandLine.arguments.contains("--collection-qa") {
            app.setActivationPolicy(.regular)
            let runner = CollectionQualityAssuranceRunner()
            Task { @MainActor in
                _ = await runner.run()
                app.terminate(nil)
            }
            app.run()
            return
        }
        if CommandLine.arguments.contains("--picgo-core-worker-check") {
            app.setActivationPolicy(.prohibited)
            Task.detached {
                let worker = PicGoCoreWorker()
                do {
                    try await worker.ensureReady()
                    await worker.shutdown()
                    print("picgo-core-worker=ready")
                    exit(EXIT_SUCCESS)
                } catch {
                    await worker.shutdown()
                    print("picgo-core-worker=failed:\(String(describing: error))")
                    exit(EXIT_FAILURE)
                }
            }
            app.run()
            return
        }
        if let probeIndex = CommandLine.arguments.firstIndex(of: "--canvas-capture-check"),
           CommandLine.arguments.indices.contains(probeIndex + 1),
           let url = URL(string: CommandLine.arguments[probeIndex + 1]) {
            app.setActivationPolicy(.regular)
            Task { @MainActor in
                defer { app.terminate(nil) }
                do {
                    let article = try await WebCaptureSession().capture(url: url)
                    let imageCount = article.nodes.reduce(into: 0) { count, node in
                        if case .image = node { count += 1 }
                    }
                    let videoCount = article.nodes.reduce(into: 0) { count, node in
                        if case .video = node { count += 1 }
                    }
                    let assets = article.nodes.compactMap { node -> CanvasCaptureAsset? in
                        guard case let .canvasPage(asset) = node else { return nil }
                        return asset
                    }
                    let fileSizes = assets.compactMap { asset -> Int? in
                        (try? asset.fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
                    }
                    print(
                        "web-capture title=\(article.metadata.title) nodes=\(article.nodes.count) images=\(imageCount) videos=\(videoCount) canvasPages=\(assets.count) canvasSizes=\(fileSizes)"
                    )
                    CanvasCaptureAsset.removeBatch(containing: assets)
                } catch {
                    print("canvas-capture failed=\(String(describing: error))")
                }
            }
            app.run()
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let permissionSettingsRequested = Notification.Name("NexusPermissionSettingsRequested")
    // macOS sends this distributed notification when the session locks.
    private static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")

    private lazy var usageStore = UsageStore(fetcher: CodexUsageClient())
    private lazy var workBuddyConnectionChecker = WorkBuddyConnectionChecker()
    private let usageCardModel = UsageCardModel()
    private let workBuddyCardModel = WorkBuddyCardModel()
    private let localCalendarModel = LocalCalendarModel()
    private let weComCalendarModel = WeComCalendarModel()
    private let weComCLICalendarModel = WeComCLICalendarModel()
    private let calendarEventWindow = CalendarEventWindowController()
    private let codexDispatchModel = CodexDispatchModel()
    private let transcriptModel = ConversationTranscriptModel()
    private let museChatModel = MuseChatModel()
    private let dshChatModel = DSHChatModel()
    private let naviConversation = NaviConversation()
    private let antigravityConversation = AntigravityConversation()
    private let collectionStatusModel = CollectionStatusModel()
    private let notionConnectionCardModel = NotionConnectionCardModel()
    private var cardHostingView: FirstMouseHostingView<UsageCardView>?
    private enum QueuedCollection: Sendable {
        case web(CollectionSubmission)
        case transcription(link: URL, mode: DouyinSpeechMode)

        var kind: CollectionQueueKind {
            switch self {
            case .web: .web
            case .transcription: .transcription
            }
        }
    }
    private var collectionSubmissionQueue = CollectionSubmissionQueue<QueuedCollection>(
        kind: { $0.kind },
        deduplicationKey: { item in
            guard case let .web(submission) = item else { return nil }
            return submission.queueURLKey
        }
    )
    private var queuedDouyinLinks: Set<URL> = []
    private var activeDouyinStage = ""
    private var recentDouyinStatus: CollectionDropState = .idle
    private var douyinStatusDismissTask: Task<Void, Never>?
    private var douyinPreviewWindows: [(id: UUID, window: DouyinVideoWindow)] = []
    private var collectionQueueFailureCount = 0
    private var backgroundCollectionStatus: CollectionDropState = .idle
    private var activeTaskStatus: CollectionDropState?
    private var activeCollectionDomain = ""
    private var activeCollectionArticleTitle = ""
    private var activeCollectionLogTask: NexusCollectionLogTask?
    private var clipboardStatusDismissTask: Task<Void, Never>?
    private var taskRecognitionTask: Task<Void, Never>?
    private var taskRecognitionID = UUID()
    private lazy var codexDispatcher = CodexTaskDispatcher()
    private let sharedModelClient = SharedModelClient()
    private var sharedModelConfiguration: SharedModelConfiguration?
    private let imageTextRecognizer = ImageTextRecognizer()
    private let didaOpenAPITokenStore = UserDefaultsDidaMCPTokenStore()
    private let collectionDestinationStore = FileCollectionDestinationStore()
    private let obsidianStore = FileObsidianCollectionStore()
    private let collectionConfigurationStore = FileCollectionConfigurationStore()
    private let notionCollectionConfigurationStore = FileNotionCollectionConfigurationStore()
    private lazy var douyinVideoWindow = makeDouyinVideoWindow()
    private let feishuConfigurationStore = FileFeishuConfigurationStore()
    private let feishuClient = FeishuClient()
    private let flomoConfigurationStore = FileFlomoConfigurationStore()
    private lazy var quickCaptureService = QuickCaptureService(
        flomoStore: flomoConfigurationStore, notionQuickCaptureStore: notionQuickCaptureConfigurationStore,
        feishuStore: feishuConfigurationStore, feishuClient: feishuClient
    )
    private lazy var quickCaptureModel = QuickCaptureModel(
        loadTargets: { [service = quickCaptureService] in service.targets() },
        activateFromHover: { [weak self] in self?.overlay.activateChatComposer() ?? false },
        saveNote: { [service = quickCaptureService] note, destination in
            try await service.save(note, to: destination)
        }
    )
    private var isCreatingFeishuEntry = false
    private var isCreatingObsidianEntry = false
    private let notionMeetingNotesConfigurationStore = FileNotionMeetingNotesConfigurationStore()
    private let notionNoteConfigurationStore = FileNotionMeetingNotesConfigurationStore(destination: .note)
    private let notionQuickCaptureConfigurationStore = FileNotionMeetingNotesConfigurationStore(destination: .quickCapture)
    private let picGoCollectionConfigurationStore = FilePicGoCollectionConfigurationStore()
    private let picGoRuntimeConfigurationStore = PicGoRuntimeConfigurationStore()
    private let picGoCoreWorker = PicGoCoreWorker()
    private let notionMeetingNotesGlobalHotKey = NotionMeetingNotesGlobalHotKey()
    private let notionNoteGlobalHotKey = NotionMeetingNotesGlobalHotKey(identifier: 2)
    private let webCaptureSession = WebCaptureSession()
    private let errorLog = NexusErrorLog()
    private let workspacePreferencesStore: UserDefaultsPopupWorkspacePreferencesStore
    private var workspacePreferences: PopupWorkspacePreferences
    private var isCreatingNotionMeetingRecord = false
    private var isCreatingNotionNote = false
    private let notionPageCreationMetadataCache = NotionPageCreationMetadataCache()
    private let tickTickCardModel = TickTickCardModel()
    private lazy var tickTickStore = TickTickStore(
        fetcher: DidaOpenAPITaskGateway(tokenStore: didaOpenAPITokenStore, includeAllTasksInSnapshot: true),
        tokenStore: didaOpenAPITokenStore
    )
    private lazy var collectionSubmissionService = CollectionSubmissionService(
        configurationStore: collectionConfigurationStore
    )
    private lazy var notionMeetingNotesLauncher = NotionMeetingNotesLauncher(
        store: notionMeetingNotesConfigurationStore,
        pageCreator: NotionMeetingNotesPageCreator(metadataCache: notionPageCreationMetadataCache),
        opener: { Self.openNotionMeetingNotesURL($0) }
    )
    private lazy var notionNoteLauncher = NotionNoteLauncher(
        store: notionNoteConfigurationStore,
        pageCreator: NotionNotePageCreator(metadataCache: notionPageCreationMetadataCache),
        opener: { Self.openNotionMeetingNotesURL($0) }
    )
    private lazy var overlay = NotchOverlayController(
        onExpanded: { [weak self] in
            self?.refresh(force: false)
        },
        onDropSourceText: { [weak self] sourceText in
            self?.cancelTaskRecognition()
            self?.setTaskStatus(.idle)
            self?.submitCollection(sourceText)
        },
        onDropTaskContent: { [weak self] content in
            self?.processIncomingContent(content)
        },
        isCollectionEnabled: { [weak self] in
            self?.workspacePreferences.webCollectionEnabled ?? false
        },
        isCollectionConfigured: { [weak self] in
            self?.hasCollectionConfiguration ?? false
        },
        isTaskInputAvailable: { [weak self] in
            self?.isTaskInputAvailable ?? false
        },
        onCollectionStatusChanged: { [weak self] state in
            self?.setCollectionStatus(state)
        },
        onTaskStatusChanged: { [weak self] state in
            self?.setTaskStatus(state)
        }
    )
    private let screenAwakeSession = ScreenAwakeSession()
    private var statusItem: NSStatusItem?
    private var betaUpdateObservation: AnyCancellable?
    private var betaUpdateTask: Task<Void, Never>?
    private weak var screenAwakeMenuItem: NSMenuItem?
    private weak var notionMeetingNotesMenuItem: NSMenuItem?
    private weak var notionNoteMenuItem: NSMenuItem?
    private var refreshTimer: Timer?
    private var cliCalendarTimer: Timer?
    private var calendarWakeObserver: AnyCancellable?
    private var workBuddyConnectionCheckID = 0
    private var tickTickSettingsWindow: TickTickSettingsWindowController?
    private var popupWorkspaceSettingsWindow: PopupWorkspaceSettingsWindowController?
    private var codexDirectoryPanel: NSOpenPanel?
    private var chatAttachmentPanel: NSOpenPanel?
    private var isChoosingCodexDirectory = false

    override init() {
        let store = UserDefaultsPopupWorkspacePreferencesStore()
        workspacePreferencesStore = store
        workspacePreferences = (try? store.load()) ?? .default
        super.init()
        localCalendarModel.setSourceEnabled(workspacePreferences.calendarProviders.contains(.local))
        if workspacePreferences.dshChatEnabled { dshChatModel.prepareForUse() }
        if workspacePreferences.naviComposerEnabled { naviConversation.refreshAvailability() }
        codexDispatchModel.directory = workspacePreferences.codexDefaultDirectoryURL
        refreshNotionConnectionStatus()
        refreshFeishuConnectionStatus()
        refreshObsidianConnectionStatus()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateOtherInstances()
        configureApplicationMenu()
        NotificationCenter.default.addObserver(
            self, selector: #selector(openWorkspacePermissionSettings(_:)),
            name: Self.permissionSettingsRequested, object: nil
        )
        screenAwakeSession.onChange = { [weak self] in self?.updateScreenAwakeMenuItem() }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenDidLock(_:)),
            name: Self.screenLockedNotification, object: nil, suspensionBehavior: .deliverImmediately
        )
        let layout = currentCardLayout
        overlay.onCardContentTopInsetChanged = { [weak self] inset in
            guard let model = self?.usageCardModel, model.topInset != inset else { return }
            model.topInset = inset
        }
        overlay.onTranscriptPlacementChanged = { [weak self] side, topInset in
            guard let model = self?.transcriptModel else { return }
            if model.side != side { model.side = side }
            if model.topInset != topInset { model.topInset = topInset }
        }
        overlay.onFloatingBallPositionChanged = { [weak self] position, displayID in
            self?.saveFloatingBallPosition(position, displayID: displayID)
        }
        overlay.onOpenConfiguration = { [weak self] in
            self?.openPopupWorkspaceSettings()
        }
        overlay.onDismissed = { [weak self] in
            self?.quickCaptureModel.collapse(suppressHover: false)
        }
        refreshOverlayLayout()
        rebuildCardContent(cardHeight: layout.cardHeight)
        if workspacePreferences.museComposerEnabled {
            museChatModel.connectOnFirstUse()
        }
        _ = registerNotionMeetingNotesHotKey(workspacePreferences.notionMeetingNotesShortcut)
        _ = registerNotionNoteHotKey(workspacePreferences.notionNoteShortcut)
        configureApplicationMenu()
        configureStatusItem()
        if NexusEdition.current == .beta {
            betaUpdateTask = Task { @MainActor in
                while !Task.isCancelled {
                    await NexusBetaUpdateModel.shared.check(automatic: true)
                    do { try await Task.sleep(for: .seconds(6 * 60 * 60)) }
                    catch { return }
                }
            }
        }
        if LaunchPresentationPolicy.shouldOpenSettings(
            isReopen: false,
            hasVisibleEntry: statusItem?.isVisible == true
        ) {
            openPopupWorkspaceSettings()
        }
        refresh(force: false)
        prewarmNotionPageCreationMetadata()
        if NexusEdition.current.allowsAutomaticDiscovery(isEnabled: workspacePreferences.codexUsageEnabled) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                _ = self?.preparedCodexDirectoryPanel()
            }
        }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(force: false) }
        }
        cliCalendarTimer = Timer.scheduledTimer(withTimeInterval: WeComCLICalendarRefreshPolicy.automaticInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshCLICalendar() }
        }
        calendarWakeObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshCLICalendar() }
            }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        refreshOverlayLayout()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if workspacePreferences.activeCalendarProviders.contains(.local) {
            localCalendarModel.refresh(sourceIDs: workspacePreferences.localCalendarSourceIDs)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        betaUpdateTask?.cancel()
        DistributedNotificationCenter.default().removeObserver(
            self, name: Self.screenLockedNotification, object: nil
        )
        screenAwakeSession.stop()
        refreshTimer?.invalidate()
        cliCalendarTimer?.invalidate()
        calendarWakeObserver?.cancel()
        weComCalendarModel.cancelRefresh()
        weComCLICalendarModel.cancelRefresh()
        weComCLICalendarModel.cancelAuthorization()
        museChatModel.shutdown()
        dshChatModel.stop()
        dshChatModel.finishConnectionTest()
        cancelTaskRecognition()
        notionMeetingNotesGlobalHotKey.stop()
        notionNoteGlobalHotKey.stop()
        overlay.stop()
        let worker = picGoCoreWorker
        let didStopWorker = DispatchSemaphore(value: 0)
        Task.detached {
            await worker.shutdown()
            didStopWorker.signal()
        }
        _ = didStopWorker.wait(timeout: .now() + 0.5)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if LaunchPresentationPolicy.shouldOpenSettings(
            isReopen: true,
            hasVisibleEntry: statusItem?.isVisible == true
        ) {
            openPopupWorkspaceSettings()
        }
        return false
    }

    private func configureApplicationMenu() {
        let mainMenu = NSMenu()
        let application = NSMenuItem()
        application.title = NexusEdition.current.displayName
        let menu = NSMenu(title: NexusEdition.current.displayName)
        addQuickCaptureItem(to: menu)
        addTranscriptionItem(to: menu)
        let settings = menu.addItem(
            withTitle: "配置弹出工作台…",
            action: #selector(openPopupWorkspaceSettingsFromMenu),
            keyEquivalent: ","
        )
        settings.target = self
        menu.addItem(.separator())
        let quitItem = menu.addItem(withTitle: "退出 \(NexusEdition.current.displayName)", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        application.submenu = menu
        mainMenu.addItem(application)

        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let edit = NSMenuItem()
        edit.submenu = editMenu
        mainMenu.addItem(edit)

        NSApp.mainMenu = mainMenu
    }

    private func configureStatusItem() {
        guard workspacePreferences.menuBarIconEnabled else {
            betaUpdateObservation = nil
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
            screenAwakeMenuItem = nil
            notionMeetingNotesMenuItem = nil
            notionNoteMenuItem = nil
            return
        }
        guard statusItem == nil else {
            updateNotionMeetingNotesMenuShortcut()
            updateNotionNoteMenuShortcut()
            return
        }

        let item = StatusItemFactory.make(autosaveName: "\(NexusEdition.current.bundleIdentifier).status-item")

        let menu = NSMenu()
        menu.addItem(withTitle: NexusEdition.current.displayName, action: nil, keyEquivalent: "")
        if NexusEdition.current == .beta {
            let updateItem = menu.addItem(withTitle: "", action: #selector(showBetaUpdate), keyEquivalent: "")
            updateItem.target = self
            betaUpdateObservation = NexusBetaUpdateModel.shared.$state.sink { [weak updateItem] state in
                if case let .available(update) = state {
                    updateItem?.title = "发现内测版 \(update.version.text)，查看更新…"
                    updateItem?.isHidden = false
                } else {
                    updateItem?.isHidden = true
                }
            }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "立即刷新", action: #selector(refreshNow), keyEquivalent: "r")

        let screenAwake = menu.addItem(withTitle: "", action: #selector(toggleScreenAwake), keyEquivalent: "")
        screenAwake.target = self
        screenAwakeMenuItem = screenAwake
        updateScreenAwakeMenuItem()

        let openMeetingNotes = menu.addItem(
            withTitle: "新建 Notion 会议记录",
            action: #selector(createNotionMeetingRecord),
            keyEquivalent: ""
        )
        openMeetingNotes.target = self
        notionMeetingNotesMenuItem = openMeetingNotes
        updateNotionMeetingNotesMenuShortcut()

        let openNote = menu.addItem(
            withTitle: "新建 Notion 笔记",
            action: #selector(createNotionNote),
            keyEquivalent: ""
        )
        openNote.target = self
        notionNoteMenuItem = openNote
        updateNotionNoteMenuShortcut()

        addQuickCaptureItem(to: menu)
        addTranscriptionItem(to: menu)

        let openCodex = menu.addItem(withTitle: "打开 Codex", action: #selector(openCodex), keyEquivalent: "")
        openCodex.isEnabled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") != nil

        menu.addItem(.separator())
        menu.addItem(withTitle: "配置弹出工作台…", action: #selector(openPopupWorkspaceSettingsFromMenu), keyEquivalent: ",")

        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 \(NexusEdition.current.displayName)", action: #selector(quit), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func showBetaUpdate() {
        openPopupWorkspaceSettings(section: .support)
    }

    private func updateScreenAwakeMenuItem() {
        guard let item = screenAwakeMenuItem else { return }
        guard let expiresAt = screenAwakeSession.expiresAt else {
            item.title = "暂缓锁屏"
            item.state = .off
            return
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm"
        item.title = "暂缓锁屏 · 至 \(formatter.string(from: expiresAt))"
        item.state = .on
    }

    @objc private func toggleScreenAwake() {
        guard !screenAwakeSession.toggle() else { return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        let action = screenAwakeSession.expiresAt == nil ? "开启" : "关闭"
        alert.messageText = "无法\(action)暂缓锁屏"
        alert.informativeText = "macOS 暂时无法完成操作，请稍后重试。"
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func screenDidLock(_ notification: Notification) {
        if !screenAwakeSession.stop() {
            screenAwakeSession.stop()
        }
    }

    private func addQuickCaptureItem(to menu: NSMenu) {
        let item = menu.addItem(withTitle: "速记…", action: #selector(openQuickCapture), keyEquivalent: "")
        item.target = self
    }

    private func addTranscriptionItem(to menu: NSMenu) {
        let item = menu.addItem(withTitle: "转录音频或视频…", action: #selector(openMediaTranscription), keyEquivalent: "")
        item.target = self
    }

    @objc private func openMediaTranscription() {
        douyinVideoWindow.importFromMenu(defaultSpeechMode: workspacePreferences.douyinSpeechMode)
    }

    private func makeDouyinVideoWindow(onReviewChanged: (() -> Void)? = nil) -> DouyinVideoWindow {
        DouyinVideoWindow(
            configurationStore: notionCollectionConfigurationStore,
            onReviewChanged: onReviewChanged
        )
    }

    private func updateNotionMeetingNotesMenuShortcut() {
        guard let menuItem = notionMeetingNotesMenuItem else { return }
        menuItem.title = "新建 \(workspacePreferences.notesProvider.title) 会议记录"
        applyMenuShortcut(workspacePreferences.notionMeetingNotesShortcut, to: menuItem)
    }

    private func updateNotionNoteMenuShortcut() {
        guard let menuItem = notionNoteMenuItem else { return }
        menuItem.title = "新建 \(workspacePreferences.notesProvider.title) 笔记"
        applyMenuShortcut(workspacePreferences.notionNoteShortcut, to: menuItem)
    }

    private func applyMenuShortcut(_ shortcut: NotionMeetingNotesShortcut, to menuItem: NSMenuItem) {
        guard let keyEquivalent = shortcut.menuKeyEquivalent else {
            menuItem.keyEquivalent = ""
            return
        }

        menuItem.keyEquivalent = keyEquivalent
        var modifierMask: NSEvent.ModifierFlags = []
        if shortcut.includesControl { modifierMask.insert(.control) }
        if shortcut.includesOption { modifierMask.insert(.option) }
        if shortcut.includesShift { modifierMask.insert(.shift) }
        if shortcut.includesCommand { modifierMask.insert(.command) }
        menuItem.keyEquivalentModifierMask = modifierMask
    }

    @objc private func refreshNow() {
        refresh(force: true)
    }

    @objc private func openCodex() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func createNotionMeetingRecord() {
        launchNotesAction(.meetingRecord, calendarContext: nil)
    }

    private func launchNotionMeetingRecord(calendarContext: NotionCalendarPageContext?) {
        guard !isCreatingNotionMeetingRecord else { return }
        // Menu-bar and global-shortcut paths do not flow through UsageCardView's action
        // callback. Hide the nonactivating panel before launching Notion in every path.
        overlay.dismissCardAfterAction()
        isCreatingNotionMeetingRecord = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isCreatingNotionMeetingRecord = false }
            let result = await notionMeetingNotesLauncher.createAndOpenMeeting(calendarContext: calendarContext)
            if result == .templateFailed {
                showNotionTemplateWarning()
            } else if result.requiresConfiguration {
                openPopupWorkspaceSettings(section: .notion)
            }
        }
    }

    @objc private func createNotionNote() {
        launchNotesAction(.note, calendarContext: nil)
    }

    private func launchNotionNote(calendarContext: NotionCalendarPageContext?) {
        guard !isCreatingNotionNote else { return }
        // Keep the Nexus panel from remaining above the Notion window while the page opens.
        overlay.dismissCardAfterAction()
        isCreatingNotionNote = true
        notionConnectionCardModel.noteActionStatus = "正在新建 Notion 笔记…"
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isCreatingNotionNote = false }
            let result = await notionNoteLauncher.createAndOpenNote(calendarContext: calendarContext)
            switch result {
            case .opened:
                notionConnectionCardModel.noteActionStatus = "已新建 Notion 笔记"
            case .notConfigured, .invalidConfiguration, .creationFailed:
                notionConnectionCardModel.noteActionStatus = "请先配置 Notion 笔记数据库"
                openPopupWorkspaceSettings(section: .notion)
            case .openFailed:
                notionConnectionCardModel.noteActionStatus = "笔记已创建，但无法自动打开"
            case .templateFailed:
                notionConnectionCardModel.noteActionStatus = "已保存日程信息，Notion 模板未能套用"
                showNotionTemplateWarning()
            }
        }
    }

    private func launchNotesAction(
        _ action: NotionQuickActionShortcutTarget, calendarContext: NotionCalendarPageContext?
    ) {
        switch workspacePreferences.notesProvider {
        case .notion:
            switch action {
            case .meetingRecord: launchNotionMeetingRecord(calendarContext: calendarContext)
            case .note: launchNotionNote(calendarContext: calendarContext)
            }
        case .feishu: launchFeishuNotesAction(action, calendarContext: calendarContext)
        case .obsidian: launchObsidianNotesAction(action, calendarContext: calendarContext)
        }
    }

    private func refreshObsidianConnectionStatus() {
        guard let configuration = try? obsidianStore.load() else {
            notionConnectionCardModel.obsidianStatus = .init(state: .unconfigured, detail: "请先连接 Obsidian 仓库")
            return
        }
        do {
            try configuration.validateNoteFolders()
            notionConnectionCardModel.obsidianStatus = .init(state: .ready, detail: "已连接本地仓库")
        } catch {
            notionConnectionCardModel.obsidianStatus = .init(state: .error, detail: error.localizedDescription)
        }
    }

    private func launchObsidianNotesAction(
        _ action: NotionQuickActionShortcutTarget, calendarContext: NotionCalendarPageContext?
    ) {
        guard !isCreatingObsidianEntry else { return }
        overlay.dismissCardAfterAction()
        guard let configuration = try? obsidianStore.load() else {
            refreshObsidianConnectionStatus()
            openPopupWorkspaceSettings(section: .obsidian)
            return
        }
        isCreatingObsidianEntry = true
        let label = action == .note ? "笔记" : "会议纪要"
        notionConnectionCardModel.obsidianStatus = .init(state: .busy, detail: "正在创建\(label)…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isCreatingObsidianEntry = false }
            let document: ObsidianNoteWriter.Document
            do {
                document = try await ObsidianNoteWriter(store: obsidianStore).create(
                    action, configuration: configuration, calendarContext: calendarContext
                )
            } catch {
                let reason = (error as? ObsidianCollectionError ?? .cannotWrite).localizedDescription
                notionConnectionCardModel.obsidianStatus = .init(state: .error, detail: reason)
                openPopupWorkspaceSettings(section: .obsidian)
                showNotesAlert("无法创建 Obsidian \(label)", detail: reason)
                return
            }
            // A running vault resolves open requests against its index. The file watcher
            // needs a moment after the atomic rename, especially for iCloud folders.
            let bundleID = "md.obsidian"
            if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
                try? await Task.sleep(for: .milliseconds(500))
            }
            // Once published, never create a second file to recover from a launch failure.
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               let url = document.openURL,
               (try? await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())) != nil {
                notionConnectionCardModel.obsidianStatus = .init(state: .ready, detail: "已新建\(label)")
            } else {
                notionConnectionCardModel.obsidianStatus = .init(state: .warning, detail: "\(label)已保存，自动打开失败")
                NSWorkspace.shared.activateFileViewerSelecting([document.fileURL])
                showNotesAlert("\(label)已保存", detail: "未能打开 Obsidian，已在访达中定位文件。")
            }
        }
    }

    private func refreshFeishuConnectionStatus() {
        let configuration = try? feishuConfigurationStore.load()
        notionConnectionCardModel.feishuNotesReady = configuration?.noteDocumentsEnabled == true && configuration?.meetingNotesEnabled == true
    }

    private func launchFeishuNotesAction(
        _ kind: NotionQuickActionShortcutTarget, calendarContext: NotionCalendarPageContext?
    ) {
        guard !isCreatingFeishuEntry else { return }
        overlay.dismissCardAfterAction()
        let isNote = kind == .note
        let destination = FeishuDocumentDestination(notesAction: kind)
        guard let configuration = try? feishuConfigurationStore.load(),
              configuration.documentsEnabled(for: destination) else {
            openPopupWorkspaceSettings(section: .feishu)
            return
        }
        isCreatingFeishuEntry = true
        notionConnectionCardModel.feishuActionStatus = isNote ? "正在新建飞书笔记…" : "正在创建飞书会议纪要…"
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isCreatingFeishuEntry = false }
            do {
                let document = try await feishuClient.createDocument(kind, calendarContext: calendarContext, configuration: configuration)
                let opened = NSWorkspace.shared.open(document.url)
                let message = document.contentAdded ? "已创建飞书文档" : "飞书文档已创建，部分正文未写入"
                notionConnectionCardModel.feishuActionStatus = opened ? message : message + "，自动打开失败"
                if !opened {
                    showNotesAlert(message, detail: document.url.absoluteString)
                } else if !document.contentAdded {
                    showNotesAlert(message, detail: "已打开文档，可在飞书中补写。")
                }
            } catch {
                let message = error is URLError || error as? FeishuError == .invalidResponse
                    ? "创建状态未确认，请先检查飞书\(destination.title)文件夹。"
                    : error.localizedDescription
                notionConnectionCardModel.feishuActionStatus = message
                showNotesAlert(isNote ? "无法完成飞书笔记创建" : "无法完成飞书会议纪要创建", detail: message)
            }
        }
    }

    private func showNotesAlert(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "好")
        if let window = calendarEventWindow.window, window.isVisible {
            alert.beginSheetModal(for: window)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private func showNotionTemplateWarning() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "日程信息已保存，Notion 模板未能套用"
        alert.informativeText = "可以从原来的 Notion 数据库打开这条记录。"
        alert.addButton(withTitle: "好")
        if let window = calendarEventWindow.window, window.isVisible {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private static func openNotionMeetingNotesURL(_ url: URL) -> Bool {
        if let notionApplication = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "notion.id") {
            let configuration = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open(
                [url],
                withApplicationAt: notionApplication,
                configuration: configuration
            )
            return true
        }
        return NSWorkspace.shared.open(url)
    }

    @objc private func openWorkspacePermissionSettings(_ notification: Notification) {
        openPopupWorkspaceSettings(section: .permissions)
    }

    @objc private func openQuickCapture() {
        guard overlay.showCardForEditing() else {
            openPopupWorkspaceSettings(section: .display)
            return
        }
        quickCaptureModel.expand()
    }

    private func closeQuickCapture() {
        quickCaptureModel.collapse()
        overlay.releaseEditingHold()
    }

    @objc private func openPopupWorkspaceSettingsFromMenu() {
        openPopupWorkspaceSettings()
    }

    private func openPopupWorkspaceSettings(section: PopupWorkspaceSettingsSection? = nil) {
        if let popupWorkspaceSettingsWindow {
            popupWorkspaceSettingsWindow.update(
                preferences: workspacePreferences,
                codexConnectionState: codexConnectionState,
                workBuddyConnectionState: workBuddyConnectionState,
                tickTickConnectionState: tickTickConnectionState
            )
            popupWorkspaceSettingsWindow.show(section: section)
            NSApp.activate(ignoringOtherApps: true)
            refreshWorkBuddyConnection()
            return
        }

        let controller = PopupWorkspaceSettingsWindowController(
            initialPreferences: workspacePreferences,
            museChatModel: museChatModel,
            dshChatModel: dshChatModel,
            antigravityConversation: antigravityConversation,
            localCalendarModel: localCalendarModel,
            weComCalendarModel: weComCalendarModel,
            weComCLICalendarModel: weComCLICalendarModel,
            codexConnectionState: codexConnectionState,
            workBuddyConnectionState: workBuddyConnectionState,
            tickTickConnectionState: tickTickConnectionState,
            onPreferencesChanged: { [weak self] preferences in
                self?.updateWorkspacePreferences(preferences)
            },
            onSelectCodexDefaultDirectory: { [weak self] in
                self?.selectCodexDirectory(isDefault: true)
            },
            onTestCodexConnection: { [weak self] in
                self?.refreshCodex(force: true)
            },
            onTestWorkBuddyConnection: { [weak self] in
                self?.refreshWorkBuddyConnection(explicitTest: true)
            },
            onSharedModelConfigurationChanged: { [weak self] in
                self?.refreshSharedModelConfiguration()
            },
            onConfigureTickTick: { [weak self] in
                self?.openTickTickSettings()
            },
            onMeetingNotesShortcutChanged: { [weak self] shortcut in
                self?.updateNotionMeetingNotesShortcut(shortcut) ?? false
            },
            onNoteShortcutChanged: { [weak self] shortcut in
                self?.updateNotionNoteShortcut(shortcut) ?? false
            },
            quickCaptureModel: quickCaptureModel,
            onNotionConfigurationChanged: { [weak self] in
                self?.refreshNotionConnectionStatus()
                self?.prewarmNotionPageCreationMetadata()
            },
            collectionDestinationStore: collectionDestinationStore,
            obsidianStore: obsidianStore,
            onObsidianConfigurationChanged: { [weak self] in self?.refreshObsidianConnectionStatus() },
            collectionConfigurationStore: collectionConfigurationStore,
            notionCollectionConfigurationStore: notionCollectionConfigurationStore,
            picGoCollectionConfigurationStore: picGoCollectionConfigurationStore,
            feishuConfigurationStore: feishuConfigurationStore,
            flomoConfigurationStore: flomoConfigurationStore,
            onFeishuConfigurationChanged: { [weak self] in self?.refreshFeishuConnectionStatus() },
            notionNoteConfigurationStore: notionNoteConfigurationStore,
            notionMeetingNotesConfigurationStore: notionMeetingNotesConfigurationStore,
            notionQuickCaptureConfigurationStore: notionQuickCaptureConfigurationStore,
            onDisconnect: { [weak self] in
                self?.disconnectTickTick()
            },
            errorLog: errorLog,
            onDownloadErrorLog: { [weak self] in
                self?.downloadErrorLog()
            }
        )
        popupWorkspaceSettingsWindow = controller
        controller.show(section: section)
        NSApp.activate(ignoringOtherApps: true)
        refreshWorkBuddyConnection()
    }

    private func registerNotionMeetingNotesHotKey(_ shortcut: NotionMeetingNotesShortcut) -> Bool {
        notionMeetingNotesGlobalHotKey.start(shortcut: shortcut) { [weak self] in
            Task { @MainActor in self?.createNotionMeetingRecord() }
        }
    }

    private func registerNotionNoteHotKey(_ shortcut: NotionMeetingNotesShortcut) -> Bool {
        notionNoteGlobalHotKey.start(shortcut: shortcut) { [weak self] in
            Task { @MainActor in self?.createNotionNote() }
        }
    }

    private func prewarmNotionPageCreationMetadata() {
        let stores = [notionMeetingNotesConfigurationStore, notionNoteConfigurationStore]
        let cache = notionPageCreationMetadataCache
        Task.detached(priority: .utility) {
            for store in stores {
                guard let configuration = try? store.load(), configuration.isReady else { continue }
                await cache.prewarm(configuration: configuration)
            }
        }
    }

    private func refreshNotionConnectionStatus() {
        let collectionConfiguration = try? notionCollectionConfigurationStore.load()
        let meetingNotesConfiguration = (try? notionMeetingNotesConfigurationStore.load()) ?? .init()
        notionConnectionCardModel.status = NotionConnectionStatus(
            collectionConfiguration: collectionConfiguration ?? nil,
            meetingNotesConfiguration: meetingNotesConfiguration,
            noteConfiguration: try? notionNoteConfigurationStore.load()
        )
    }

    private func updateNotionMeetingNotesShortcut(_ shortcut: NotionMeetingNotesShortcut) -> Bool {
        let previous = workspacePreferences.notionMeetingNotesShortcut
        guard registerNotionMeetingNotesHotKey(shortcut) else {
            _ = registerNotionMeetingNotesHotKey(previous)
            return false
        }
        var updatedPreferences = workspacePreferences
        updatedPreferences.notionMeetingNotesShortcut = shortcut
        updateWorkspacePreferences(updatedPreferences)
        return true
    }

    private func updateNotionNoteShortcut(_ shortcut: NotionMeetingNotesShortcut) -> Bool {
        let previous = workspacePreferences.notionNoteShortcut
        guard registerNotionNoteHotKey(shortcut) else {
            _ = registerNotionNoteHotKey(previous)
            return false
        }
        var updatedPreferences = workspacePreferences
        updatedPreferences.notionNoteShortcut = shortcut
        updateWorkspacePreferences(updatedPreferences)
        return true
    }

    private func openTickTickSettings() {
        let snapshot = tickTickCardModel.state.snapshot
        let controller = TickTickSettingsWindowController(
            projects: snapshot?.projects ?? [],
            selectedProjectID: snapshot?.defaultProjectID,
            appearance: workspacePreferences.appearance,
            onTestConnection: { [weak self] token in
                guard let self else { return .failed("应用已退出") }
                return await self.testTickTickConnection(token: token)
            }
        ) { [weak self] token, projectID in
            self?.saveTickTickSettings(token: token, projectID: projectID)
        }
        tickTickSettingsWindow = controller
        controller.showWindow(self)
        controller.window?.makeKeyAndOrderFront(self)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func disconnectTickTick() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            setTickTickCardState(await tickTickStore.disconnect())
        }
    }

    private var activeCollectionDestination: CollectionDestination {
        guard workspacePreferences.webCollectionEnabled else { return .disabled }
        return (try? collectionDestinationStore.load()) ?? .disabled
    }

    private var hasCollectionConfiguration: Bool {
        collectionTarget != .unconfigured
    }

    private var collectionTarget: CollectionSubmission.Target {
        switch activeCollectionDestination {
        case .disabled:
            return .unconfigured
        case .cubox:
            guard let configuration = try? collectionConfigurationStore.load() else { return .unconfigured }
            return .cubox(configuration)
        case .notion:
            guard let configuration = try? notionCollectionConfigurationStore.load(), configuration.isReady else { return .unconfigured }
            return .notion(configuration)
        case .obsidian:
            guard let configuration = try? obsidianStore.load() else { return .unconfigured }
            return .obsidian(configuration)
        case .feishu:
            guard let configuration = try? feishuConfigurationStore.load(), configuration.collectionDocumentsEnabled else { return .unconfigured }
            return .feishu(configuration)
        }
    }

    private func submitCollection(_ sourceText: String) {
        guard workspacePreferences.webCollectionEnabled,
              URL(string: sourceText)?.host != nil else { return }
        let submission = CollectionSubmission(sourceText: sourceText, target: collectionTarget)
        guard collectionSubmissionQueue.enqueue(.web(submission)) else { return }
        startNextCollectionSubmissions()
    }

    private func pasteWorkspaceContent() {
        let pasteboard = NSPasteboard.general
        let intent = WorkspacePasteIntent.resolve(rawText: pasteboard.string(forType: .string)) {
            IncomingContentReader.read(from: pasteboard)
        }
        guard let intent else {
            showClipboardCollectionStatus(.clipboardEmpty)
            return
        }
        if let disabled = workspacePreferences.pasteRouting.disabledRoute(for: intent.route) {
            showClipboardCollectionStatus(.clipboardRouteDisabled(disabled))
            return
        }

        switch intent {
        case let .douyin(shareText):
            guard workspacePreferences.webCollectionEnabled else {
                showClipboardCollectionStatus(.clipboardNotConfigured)
                return
            }
            guard let link = DouyinVideoLink.parse(shareText) else { return }
            cancelTaskRecognition()
            setTaskStatus(.idle)
            if queuedDouyinLinks.insert(link).inserted {
                collectionSubmissionQueue.enqueue(.transcription(link: link, mode: workspacePreferences.douyinSpeechMode))
                startNextCollectionSubmissions()
            }
        case let .content(.httpsURL(url)):
            let validator = CollectionDropMachine(
                isCollectionEnabled: { [weak self] in self?.workspacePreferences.webCollectionEnabled ?? false },
                isConfigured: { [weak self] in self?.hasCollectionConfiguration ?? false }
            )
            guard validator.dropped(url: url.absoluteString) else {
                switch validator.state {
                case .invalidLink:
                    showClipboardCollectionStatus(.clipboardInvalidLink)
                case .idle, .notConfigured:
                    showClipboardCollectionStatus(.clipboardNotConfigured)
                default:
                    showClipboardCollectionStatus(.clipboardInvalidLink)
                }
                return
            }
            processIncomingContent(.httpsURL(url))
        case let .content(content):
            processIncomingContent(content)
        }
    }

    private var isTaskInputAvailable: Bool {
        sharedModelConfiguration != nil && tickTickCardModel.state.canWriteTasks
    }

    private func processIncomingContent(_ content: IncomingContent) {
        switch content {
        case let .httpsURL(url):
            cancelTaskRecognition()
            setTaskStatus(.idle)
            submitCollection(url.absoluteString)
        case .invalidURL:
            cancelTaskRecognition()
            setTaskStatus(.idle)
            showClipboardCollectionStatus(.clipboardInvalidLink)
        case let .text(text):
            beginTaskRecognition(text: text)
        case let .images(images):
            beginTaskRecognition(images: images)
        case .invalidImage:
            cancelTaskRecognition()
            setTaskStatus(.idle)
            overlay.setTaskStatus(.unreadableImage)
        }
    }

    private func beginTaskRecognition(text: String) {
        cancelTaskRecognition()
        guard isTaskInputAvailable else {
            overlay.setTaskStatus(.taskInputUnavailable)
            return
        }
        let recognitionID = UUID()
        taskRecognitionID = recognitionID
        overlay.setTaskStatus(.recognizingTask)
        taskRecognitionTask = Task { @MainActor [weak self] in
            await self?.runTaskExtraction(text: text, recognitionID: recognitionID)
        }
    }

    private func beginTaskRecognition(images: [Data]) {
        cancelTaskRecognition()
        guard isTaskInputAvailable else {
            overlay.setTaskStatus(.taskInputUnavailable)
            return
        }
        let recognitionID = UUID()
        taskRecognitionID = recognitionID
        overlay.setTaskStatus(.recognizingTask)
        let recognizer = imageTextRecognizer
        taskRecognitionTask = Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                var recognizedTexts: [String] = []
                var readableImageCount = 0
                var failedToReadImage = false
                for image in images {
                    let text: String
                    do {
                        text = try recognizer.recognizeText(in: image)
                    } catch {
                        failedToReadImage = true
                        break
                    }
                    readableImageCount += 1
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { recognizedTexts.append(trimmed) }
                }
                return (recognizedTexts.joined(separator: "\n\n"), readableImageCount, failedToReadImage)
            }.value
            guard let self, self.taskRecognitionID == recognitionID else { return }
            guard !result.2 else {
                self.finishTaskRecognition(.unreadableImage, recognitionID: recognitionID)
                return
            }
            guard result.1 > 0 else {
                self.finishTaskRecognition(.unreadableImage, recognitionID: recognitionID)
                return
            }
            guard !result.0.isEmpty else {
                self.finishTaskRecognition(.imageTextNotFound, recognitionID: recognitionID)
                return
            }
            await self.runTaskExtraction(text: result.0, recognitionID: recognitionID)
        }
    }

    private func runTaskExtraction(text: String, recognitionID: UUID) async {
        guard taskRecognitionID == recognitionID, !Task.isCancelled else { return }
        guard let configuration = sharedModelConfiguration else {
            finishTaskRecognition(.taskInputUnavailable, recognitionID: recognitionID)
            return
        }
        do {
            let response = try await sharedModelClient.complete(
                configuration: configuration,
                prompt: TaskContentRecognition.prompt(for: text)
            )
            guard taskRecognitionID == recognitionID, !Task.isCancelled else { return }
            switch TaskContentRecognition.result(from: response) {
            case let .task(title, description, scheduledDate):
                await addRecognizedTickTickTask(
                    title, description: description, scheduledDate: scheduledDate, recognitionID: recognitionID
                )
            case .noActionableTask:
                finishTaskRecognition(.noActionableTask, recognitionID: recognitionID)
            case .invalidResponse:
                finishTaskRecognition(.taskFailed, recognitionID: recognitionID)
            }
        } catch {
            guard !Task.isCancelled else { return }
            finishTaskRecognition(.taskFailed, recognitionID: recognitionID)
        }
    }

    private func addRecognizedTickTickTask(
        _ title: String,
        description: String?,
        scheduledDate: Date?,
        recognitionID: UUID
    ) async {
        guard taskRecognitionID == recognitionID, !Task.isCancelled else { return }
        let state = await tickTickStore.add(
            title: title,
            description: description,
            scheduledDate: scheduledDate,
            now: .now
        )
        guard taskRecognitionID == recognitionID, !Task.isCancelled else { return }
        setTickTickCardState(state)
        if case .loaded = state {
            finishTaskRecognition(.taskAdded(title: title), recognitionID: recognitionID)
        } else {
            finishTaskRecognition(.taskFailed, recognitionID: recognitionID)
        }
    }

    private func cancelTaskRecognition() {
        taskRecognitionID = UUID()
        taskRecognitionTask?.cancel()
        taskRecognitionTask = nil
    }

    private func finishTaskRecognition(_ state: CollectionDropState, recognitionID: UUID) {
        guard taskRecognitionID == recognitionID else { return }
        taskRecognitionID = UUID()
        taskRecognitionTask = nil
        overlay.setTaskStatus(state)
    }

    private func showClipboardCollectionStatus(_ state: CollectionDropState) {
        clipboardStatusDismissTask?.cancel()
        setCollectionStatus(state)

        clipboardStatusDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled, let self else { return }
            defer { self.clipboardStatusDismissTask = nil }
            guard self.backgroundCollectionStatus == state else { return }
            self.setCollectionStatus(.idle)
        }
    }

    private func startNextCollectionSubmissions() {
        while let item = collectionSubmissionQueue.startNext() {
            switch item {
            case let .web(submission):
                startWebCollection(submission)
            case let .transcription(link, mode):
                startDouyinSubmission(link: link, mode: mode)
            }
        }
        refreshCollectionStatusPresentation()
    }

    private func startDouyinSubmission(link: URL, mode: DouyinSpeechMode) {
        let id = UUID()
        activeDouyinStage = "正在准备转录"
        let preview = makeDouyinVideoWindow { [weak self] in
            self?.refreshDouyinPreviews()
        }
        // The next job has its own window, so it cannot replace an unsaved preview.
        douyinPreviewWindows.append((id, preview))
        preview.transcribePastedLink(link, defaultSpeechMode: mode) { [weak self] stage in
            self?.activeDouyinStage = stage
            self?.refreshCollectionStatusPresentation()
        } onFinished: { [weak self] succeeded in
            Task { @MainActor [weak self] in
                guard let self else { return }
                queuedDouyinLinks.remove(link)
                if collectionSubmissionQueue.finishCurrent(in: .transcription) {
                    showDouyinStatus(succeeded ? .transcriptionReady : .transcriptionFailed)
                }
                startNextCollectionSubmissions()
            }
        }
    }

    private func showDouyinStatus(_ state: CollectionDropState) {
        douyinStatusDismissTask?.cancel()
        recentDouyinStatus = state
        refreshCollectionStatusPresentation()
        douyinStatusDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1_800))
            guard !Task.isCancelled, let self else { return }
            douyinStatusDismissTask = nil
            recentDouyinStatus = .idle
            refreshCollectionStatusPresentation()
        }
    }

    private func refreshDouyinPreviews() {
        douyinPreviewWindows.removeAll { $0.window.canReleaseAfterClosing }
        let pending = douyinPreviewWindows.compactMap { preview -> CollectionStatusModel.PendingPreview? in
            guard let title = preview.window.pendingReviewTitle else { return nil }
            return .init(id: preview.id, title: title)
        }
        guard collectionStatusModel.pendingPreviews != pending else { return }
        collectionStatusModel.pendingPreviews = pending
        refreshOverlayLayout()
    }

    private func openDouyinPreview(_ id: UUID) {
        guard let preview = douyinPreviewWindows.first(where: { $0.id == id }),
              preview.window.pendingReviewTitle != nil else { return }
        overlay.dismissCardAfterAction()
        preview.window.showPreview()
    }

    private func startWebCollection(_ submission: CollectionSubmission) {
        backgroundCollectionStatus = .idle
        let sourceText = submission.sourceText
        activeCollectionDomain = URL(string: sourceText)?.host ?? "网页"
        activeCollectionArticleTitle = ""
        let queueProgress = collectionSubmissionQueue.progress
        let logTask = URL(string: sourceText).map {
            errorLog.beginCollectionTask(
                sourceURL: $0,
                queuePosition: queueProgress?.current,
                queueTotal: queueProgress?.total
            )
        }
        activeCollectionLogTask = logTask
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.performCollectionSubmission(submission, task: logTask) { [weak self] title in
                guard let self else { return }
                self.activeCollectionArticleTitle = title
                self.refreshCollectionStatusPresentation()
            }
            guard !Task.isCancelled else { return }
            self.finishQueuedCollectionSubmission(result)
        }
    }

    private func finishQueuedCollectionSubmission(_ result: CollectionSubmissionResult) {
        if let activeCollectionLogTask {
            errorLog.finish(activeCollectionLogTask, outcome: .init(result))
        }
        activeCollectionLogTask = nil
        if !isSuccessfulCollectionSubmission(result) {
            collectionQueueFailureCount += 1
        }
        if collectionSubmissionQueue.finishCurrent(in: .web) {
            activeCollectionDomain = ""
            activeCollectionArticleTitle = ""
            let terminalResult: CollectionSubmissionResult
            if case .failedWithMessage = result {
                terminalResult = result
            } else {
                terminalResult = collectionQueueFailureCount == 0 ? result : .failed
            }
            collectionQueueFailureCount = 0
            overlay.finishCollectionSubmission(terminalResult)
        }
        startNextCollectionSubmissions()
    }

    private func isSuccessfulCollectionSubmission(_ result: CollectionSubmissionResult) -> Bool {
        switch result {
        case .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu, .savedLinkOnly:
            true
        case .notConfigured, .invalidLink, .inProgress, .unconfirmed, .failed, .failedWithMessage:
            false
        }
    }

    private func performCollectionSubmission(
        _ submission: CollectionSubmission,
        task: NexusCollectionLogTask?,
        onArticleCaptured: @escaping @MainActor (String) -> Void = { _ in }
    ) async -> CollectionSubmissionResult {
        guard workspacePreferences.webCollectionEnabled else { return .notConfigured }
        let sourceText = submission.sourceText
        switch submission.target {
        case .unconfigured:
            return .notConfigured
        case let .cubox(configuration):
            guard (try? collectionConfigurationStore.load())?.apiURL == configuration.apiURL else { return .notConfigured }
            errorLog.record(.cuboxSubmissionStarted, task: task)
            let result = await collectionSubmissionService.submit(sourceText: sourceText, configuration: configuration)
            if case .unconfirmed = result {
                errorLog.record(.cuboxSubmissionFailed, task: task)
            } else if case .failed = result {
                errorLog.record(.cuboxSubmissionFailed, task: task)
            }
            return result
        case let .notion(configuration):
            guard let current = try? notionCollectionConfigurationStore.load(), current.token == configuration.token else {
                return .notConfigured
            }
            return await submitNotionCollection(sourceText, configuration: configuration, task: task, onArticleCaptured: onArticleCaptured)
        case let .obsidian(configuration):
            guard configuration.hasSameArticleDestination(as: try? obsidianStore.load()) else { return .notConfigured }
            return await submitObsidianCollection(sourceText, configuration: configuration, task: task, onArticleCaptured: onArticleCaptured)
        case let .feishu(configuration):
            guard let current = try? feishuConfigurationStore.load(),
                  current.appID == configuration.appID, current.appSecret == configuration.appSecret else { return .notConfigured }
            return await submitFeishuCollection(sourceText, configuration: configuration, task: task, onArticleCaptured: onArticleCaptured)
        }
    }

    private func submitObsidianCollection(
        _ sourceText: String,
        configuration: ObsidianCollectionConfiguration,
        task: NexusCollectionLogTask?,
        onArticleCaptured: @escaping @MainActor (String) -> Void
    ) async -> CollectionSubmissionResult {
        guard CollectionURLValidation.isPublicHTTPSLink(sourceText), let url = URL(string: sourceText) else {
            return .invalidLink
        }
        errorLog.record(.webCaptureStarted, task: task)
        let article: WebArticle
        do {
            article = try await webCaptureSession.capture(url: url)
        } catch {
            errorLog.record(.webCaptureFailed, task: task)
            return .failedWithMessage("未获取网页正文，未保存到 Obsidian")
        }
        errorLog.record(.webCaptureSucceeded, task: task, title: article.metadata.title)
        onArticleCaptured(article.metadata.title)
        errorLog.record(.obsidianCollectionWriteStarted, task: task)
        do {
            let receipt = try await ObsidianArticleWriter(store: obsidianStore).save(article, to: configuration)
            errorLog.record(.obsidianCollectionWriteSucceeded, task: task)
            return .savedToObsidian(externalImageCount: receipt.externalImageCount)
        } catch {
            errorLog.record(.obsidianCollectionWriteFailed, task: task)
            let failure = error as? ObsidianCollectionError ?? .cannotWrite
            return .failedWithMessage(failure.localizedDescription)
        }
    }

    private func submitFeishuCollection(
        _ sourceText: String,
        configuration: FeishuConfiguration,
        task: NexusCollectionLogTask?,
        onArticleCaptured: @escaping @MainActor (String) -> Void
    ) async -> CollectionSubmissionResult {
        guard CollectionURLValidation.isPublicHTTPSLink(sourceText), let url = URL(string: sourceText) else {
            return .invalidLink
        }
        errorLog.record(.webCaptureStarted, task: task)
        let article = try? await webCaptureSession.capture(url: url)
        guard !Task.isCancelled else { return .unconfirmed }
        guard let article else {
            errorLog.record(.webCaptureFailed, task: task)
            return .failedWithMessage("未获取网页正文，请重新收藏")
        }
        errorLog.record(.webCaptureSucceeded, task: task, title: article.metadata.title)
        onArticleCaptured(article.metadata.title)
        errorLog.record(.feishuCollectionWriteStarted, task: task)
        do {
            let document = try await feishuClient.createArticleDocument(article, configuration: configuration)
            guard document.contentAdded else {
                errorLog.record(
                    .feishuCollectionWriteFailed, task: task,
                    detail: document.contentIssue.map(NexusCollectionLogDetail.feishuWriteFailure)
                )
                return .failedWithMessage("飞书文档已创建，部分内容未写入")
            }
            errorLog.record(.feishuCollectionWriteSucceeded, task: task)
            return .savedToFeishu(linkOnly: false)
        } catch let error as FeishuError {
            errorLog.record(.feishuCollectionWriteFailed, task: task, detail: .feishuWriteFailure(error))
            if case let .resourceForbidden(_, resource, writes, _) = error {
                return .failedWithMessage("飞书应用需要\(resource)的\(writes ? "编辑" : "阅读")权限")
            }
            if case let .missingScopes(_, _, scope) = error, let scope {
                return .failedWithMessage("飞书应用缺少权限 \(scope)")
            }
            if case .personalFolderForbidden = error {
                return .failedWithMessage(error.localizedDescription)
            }
            return .failed
        } catch let error as FeishuUserAuthorizationError {
            errorLog.record(.feishuCollectionWriteFailed, task: task)
            return .failedWithMessage(error.localizedDescription)
        } catch {
            errorLog.record(.feishuCollectionWriteFailed, task: task)
            return .failed
        }
    }

    private func submitNotionCollection(
        _ sourceText: String,
        configuration: NotionCollectionConfiguration,
        task: NexusCollectionLogTask?,
        onArticleCaptured: @escaping @MainActor (String) -> Void
    ) async -> CollectionSubmissionResult {
        guard let sourceURL = URL(string: sourceText) else {
            return .notConfigured
        }
        let writer = NotionPageWriter(configuration: configuration)
        errorLog.record(.notionSchemaCheckStarted, task: task)
        do {
            try await writer.validateSchema()
        } catch {
            let failure = error as? NotionPageWriterError ?? .transportFailed
            errorLog.record(.notionSchemaCheckFailed, task: task, detail: .notionSchemaCheckFailure(failure))
            if failure == .requestTimedOut {
                return .failedWithMessage("Notion 读取收藏库字段超时")
            }
            return .failed
        }
        let article: WebArticle
        do {
            errorLog.record(.webCaptureStarted, task: task)
            article = try await webCaptureSession.capture(url: sourceURL)
            let notionBatches = article.notionBlockBatches()
            errorLog.record(
                .webCaptureSucceeded,
                task: task,
                title: article.metadata.title,
                detail: .webCaptureOutput(
                    nodeCount: article.nodes.count,
                    imageCount: article.nodes.reduce(into: 0) { count, node in
                        if case .image = node { count += 1 }
                    },
                    videoCount: article.nodes.reduce(into: 0) { count, node in
                        if case .video = node { count += 1 }
                    },
                    notionBlockCount: notionBatches.reduce(0) { $0 + $1.count },
                    notionBatchCount: notionBatches.count
                )
            )
            onArticleCaptured(article.metadata.title)
        } catch {
            if let captureError = error as? WebCaptureSessionError,
               case let .captureFailed(stage) = captureError {
                errorLog.record(stage.errorLogEvent, task: task)
            } else {
                errorLog.record(.webCaptureFailed, task: task)
            }
            if XiaohongshuNoteLink.isNoteSource(sourceURL) {
                if case WebCaptureSessionError.xiaohongshuLoginRequired = error {
                    return .failedWithMessage("请在 Nexus 中登录小红书后重试")
                }
                return .failedWithMessage("未能读取小红书笔记正文和图片")
            }
            guard let fallback = WebArticle.validated(
                metadata: .init(title: sourceURL.host ?? "网页收藏", sourceURL: sourceURL),
                nodes: [.paragraph("正文未能解析，已保存原始链接。")]
            ) else {
                return .invalidLink
            }
            do {
                errorLog.record(.notionFallbackWriteStarted, task: task)
                let result = try await writer.writeMinimumLink(article: fallback)
                guard result == .minimumLinkSaved else {
                    errorLog.record(.notionFallbackWriteFailed, task: task)
                    return .failed
                }
                errorLog.record(.notionFallbackWriteSucceeded, task: task)
                return .savedLinkOnly
            } catch {
                errorLog.record(.notionFallbackWriteFailed, task: task)
                return .failed
            }
        }

        let notionBatches = article.notionBlockBatches()
        let notionWriteDetail = NexusCollectionLogDetail.notionWriteInput(
            blockCount: notionBatches.reduce(0) { $0 + $1.count },
            batchCount: notionBatches.count
        )
        let canvasAssets = article.nodes.compactMap { node -> CanvasCaptureAsset? in
            guard case let .canvasPage(asset) = node else { return nil }
            return asset
        }
        let requiresImageHandling = !canvasAssets.isEmpty || !article.imageURLsForHosting.isEmpty
        let uploader: PicGoImageUploader?
        do {
            uploader = requiresImageHandling ? try await makePicGoUploaderIfEnabled(task: task) : nil
        } catch {
            CanvasCaptureAsset.removeBatch(containing: canvasAssets)
            return .failed
        }
        defer {
            if uploader != nil { try? picGoRuntimeConfigurationStore.clear() }
        }

        let savesLinkOnly = uploader == nil && !canvasAssets.isEmpty
        if savesLinkOnly {
            errorLog.record(.notionFallbackWriteStarted, task: task)
        } else {
            errorLog.record(.notionCollectionWriteStarted, task: task, detail: notionWriteDetail)
        }
        let result = await NotionCollectionCoordinator(
            imageUploader: uploader,
            canvasAssetUploader: uploader,
            writer: writer,
            onImageUploadStarted: { [errorLog, task] imageCount in
                errorLog.record(
                    .picGoImageUploadStarted,
                    task: task,
                    detail: .picGoImageInput(imageCount: imageCount)
                )
            },
            onImageUploadSucceeded: { [errorLog, task] imageCount in
                errorLog.record(
                    .picGoImageUploadSucceeded,
                    task: task,
                    detail: .picGoImageOutput(imageCount: imageCount)
                )
            },
            onImageUploadFailure: { [errorLog, task] imageCount in
                errorLog.record(
                    .picGoImageUploadFailed,
                    task: task,
                    detail: .picGoImageInput(imageCount: imageCount)
                )
            },
            onFullWriteFailure: { [errorLog, task] error in
                errorLog.record(
                    .notionCollectionWriteFailed,
                    task: task,
                    detail: .notionWriteFailure(error)
                )
            }
        ).save(article)
        if savesLinkOnly {
            errorLog.record(result == .savedLinkOnly ? .notionFallbackWriteSucceeded : .notionFallbackWriteFailed, task: task)
        } else if result == .savedToNotion {
            errorLog.record(.notionCollectionWriteSucceeded, task: task, detail: notionWriteDetail)
        }
        return result
    }

    private func makePicGoUploaderIfEnabled(task: NexusCollectionLogTask?) async throws -> PicGoImageUploader? {
        let configuration: PicGoCollectionConfiguration
        do {
            configuration = try picGoCollectionConfigurationStore.load()
        } catch {
            errorLog.record(.picGoCollectionConfigurationFailed, task: task)
            throw error
        }
        guard configuration.isEnabled else { return nil }
        do {
            try await picGoCoreWorker.ensureReady()
        } catch {
            errorLog.record(.picGoImageUploadFailed, task: task)
            throw error
        }
        errorLog.record(.picGoRuntimeConfigurationStarted, task: task)
        do {
            let url = try picGoRuntimeConfigurationStore.write(configuration.github)
            return PicGoImageUploader(picGoConfigPath: url.path, imageHost: picGoCoreWorker)
        } catch {
            errorLog.record(.picGoRuntimeConfigurationFailed, task: task)
            throw error
        }
    }

    private func downloadErrorLog() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Nexus-error-log-\(formatter.string(from: .now)).txt"
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                guard let data = self.errorLog.exportText().data(using: .utf8) else {
                    self.errorLog.record(.errorLogExportFailed)
                    return
                }
                try data.write(to: url, options: .atomic)
            } catch {
                self.errorLog.record(.errorLogExportFailed)
            }
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func saveTickTickSettings(token: String, projectID: String?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            setTickTickCardState(.loading(nil))
            setTickTickCardState(await tickTickStore.replaceToken(token))
            if projectID != nil {
                setTickTickCardState(await tickTickStore.setDefaultProject(projectID))
            }
            tickTickSettingsWindow?.close()
        }
    }

    private func testTickTickConnection(token: String) async -> TickTickConnectionTestOutcome {
        let temporaryStore = EphemeralDidaMCPTokenStore(token: token)
        let gateway = DidaOpenAPITaskGateway(tokenStore: temporaryStore)
        let tester = DidaMCPConnectionTester(fetcher: gateway)
        do {
            return .connected(try await tester.test(now: .now, calendar: .current))
        } catch let error as DidaOpenAPIError {
            return .failed(connectionTestMessage(for: error))
        } catch {
            return .failed("暂时无法连接滴答清单 Open API")
        }
    }

    private func connectionTestMessage(for error: DidaOpenAPIError) -> String {
        switch error {
        case .unauthorized:
            "Open API Token 无效或已失效"
        case .unavailable:
            "暂时无法连接滴答清单 Open API"
        case .invalidResponse:
            "滴答清单 Open API 返回的任务数据无法解析"
        case .rejectedRequest:
            "滴答清单 Open API 拒绝了请求"
        case .notConnected:
            "请输入 Open API Token 后再测试"
        }
    }

    private func refresh(force: Bool) {
        refreshSharedModelConfiguration()
        refreshCodex(force: force)
        refreshTasksAndCalendar(force: force)
        refreshWorkBuddyConnection(force: force)
    }

    private func refreshTasksAndCalendar(force: Bool) {
        refreshTickTick(force: force)
        refreshWorkspaceCalendar(force: force)
    }

    private func refreshWorkspaceCalendar(force: Bool = false) {
        let preferences = workspacePreferences
        let readsLocal = preferences.activeCalendarProviders.contains(.local)
        let readsWeCom = preferences.activeCalendarProviders.contains(.weCom)
        localCalendarModel.refresh(sourceIDs: readsLocal ? preferences.localCalendarSourceIDs : [])
        weComCalendarModel.refresh(sourceIDs: readsWeCom ? preferences.weComCalendarSourceIDs : [], force: force)
        refreshCLICalendar(force: force)
    }

    private func refreshCLICalendar(force: Bool = false) {
        let preferences = workspacePreferences
        let readsCLI = preferences.activeCalendarProviders.contains(.weComCLI)
        weComCLICalendarModel.refresh(sourceID: readsCLI ? preferences.weComCLICalendarSourceID : nil, force: force)
    }

    private func refreshWorkBuddyConnection(force: Bool = false, explicitTest: Bool = false) {
        guard explicitTest || PopupWorkspaceRefreshPolicy.allows(
            .workBuddyStatus, preferences: workspacePreferences, force: force
        ) else {
            workBuddyConnectionCheckID += 1
            workBuddyConnectionState = .unchecked
            updatePopupWorkspaceSettingsWindow()
            return
        }
        workBuddyConnectionCheckID += 1
        let checkID = workBuddyConnectionCheckID
        workBuddyConnectionState = .checking
        updatePopupWorkspaceSettingsWindow()

        Task { [weak self] in
            guard let self else { return }
            let status = await workBuddyConnectionChecker.check()
            guard checkID == workBuddyConnectionCheckID else { return }

            switch status {
            case let .available(version):
                workBuddyConnectionState = .available(version)
            case let .unavailable(message):
                workBuddyConnectionState = .unavailable(message)
            }
            updatePopupWorkspaceSettingsWindow()
        }
    }

    private var workBuddyConnectionState: WorkBuddyConnectionState {
        get { workBuddyCardModel.state }
        set { workBuddyCardModel.state = newValue }
    }

    private func refreshCodex(force: Bool) {
        guard PopupWorkspaceRefreshPolicy.allows(.codexUsage, preferences: workspacePreferences) else { return }
        setCodexCardState(.loading(usageCardModel.state.snapshot))
        Task { [weak self] in
            guard let self else { return }
            let state: LoadState
            if force {
                state = await usageStore.refresh(now: .now)
            } else {
                state = await usageStore.refreshIfStale(now: .now, maxAge: 300)
            }
            guard PopupWorkspaceRefreshPolicy.allows(.codexUsage, preferences: workspacePreferences) else { return }
            setCodexCardState(state)
        }
    }

    private func refreshTickTick(force: Bool) {
        guard PopupWorkspaceRefreshPolicy.allows(.tickTickTasks, preferences: workspacePreferences) else { return }
        setTickTickCardState(.loading(tickTickCardModel.state.snapshot))
        Task { [weak self] in
            guard let self else { return }
            let state = await tickTickStore.refreshIfStale(now: .now, maxAge: force ? 0 : 300)
            guard PopupWorkspaceRefreshPolicy.allows(.tickTickTasks, preferences: workspacePreferences) else { return }
            setTickTickCardState(state)
        }
    }

    private func openTickTickTask(_ task: TickTickTask) {
        var allowedIDCharacters = CharacterSet.alphanumerics
        allowedIDCharacters.insert(charactersIn: "-_")
        guard let projectID = task.projectID.addingPercentEncoding(withAllowedCharacters: allowedIDCharacters),
              let taskID = task.id.addingPercentEncoding(withAllowedCharacters: allowedIDCharacters) else { return }
        guard var taskURL = URLComponents(string: "https://dida365.com/webapp/") else { return }
        taskURL.fragment = "p/\(projectID)/tasks/\(taskID)"
        guard let url = taskURL.url else { return }
        NSWorkspace.shared.open(url)
    }

    private func completeTickTickTask(_ task: TickTickTask) {
        guard PopupWorkspaceRefreshPolicy.allows(.tickTickTasks, preferences: workspacePreferences) else { return }
        setTickTickCardState(.loading(tickTickCardModel.state.snapshot))
        Task { [weak self] in
            guard let self else { return }
            let state = await tickTickStore.complete(task)
            guard PopupWorkspaceRefreshPolicy.allows(.tickTickTasks, preferences: workspacePreferences) else { return }
            setTickTickCardState(state)
        }
    }

    private func addTickTickTask(_ title: String, projectID: String) {
        guard PopupWorkspaceRefreshPolicy.allows(.tickTickTasks, preferences: workspacePreferences),
              workspacePreferences.showsQuickAdd,
              !tickTickCardModel.isAddingTask else { return }
        tickTickCardModel.isAddingTask = true
        Task { [weak self] in
            guard let self else { return }
            defer { tickTickCardModel.isAddingTask = false }
            let state = await tickTickStore.add(title: title, projectID: projectID, now: .now)
            guard PopupWorkspaceRefreshPolicy.allows(.tickTickTasks, preferences: workspacePreferences) else { return }
            setTickTickCardState(state)
        }
    }

    private var currentCardLayout: NotchCardLayout {
        let visibleTasks = TickTickNotchPresentation.visibleTasks(
            for: tickTickCardModel.state,
            range: workspacePreferences.tickTickTaskRange,
            includesOverdue: workspacePreferences.tickTickIncludesOverdue
        )
        let agenda = WorkspaceCalendarAgenda(eventsByProvider: [
            .local: localCalendarModel.events,
            .weCom: weComCalendarModel.events,
            .weComCLI: weComCLICalendarModel.events
        ], activeProviders: workspacePreferences.activeCalendarProviders)
        let activeChat = workspacePreferences.activeConversation(preferred: transcriptModel.selectedChat)
        return NotchCardLayout.resolve(
            preferences: workspacePreferences,
            taskCount: visibleTasks.count,
            hasTickTickMessage: tickTickMessage != nil,
            showsTickTickContent: showsTickTickContent,
            collectionStatusRowCount: collectionStatusModel.rowCount,
            calendarEventCount: agenda.count,
            showsChatAttachmentRow: activeChat.flatMap { chatAttachmentDraft(for: $0) }?.wrappedValue.isVisible == true,
            quickCaptureExpanded: quickCaptureModel.isExpanded,
            quickCaptureHasWarning: quickCaptureModel.warning != nil
        )
    }

    private var showsTickTickContent: Bool {
        TickTickNotchPresentation.showsTaskContent(for: tickTickCardModel.state)
    }

    private var tickTickMessage: String? {
        TickTickNotchPresentation.secondaryMessage(for: tickTickCardModel.state)
    }

    private func refreshOverlayLayout() {
        let layout = currentCardLayout
        overlay.apply(
            preferences: workspacePreferences,
            cardHeight: layout.cardHeight,
            appearance: workspacePreferences.appearance
        )
    }

    private func setTickTickCardState(_ state: TickTickLoadState) {
        tickTickCardModel.state = state
        refreshOverlayLayout()
        updatePopupWorkspaceSettingsWindow()
    }

    private func setCollectionStatus(_ state: CollectionDropState) {
        if case .submitting = state { return }
        backgroundCollectionStatus = state
        refreshCollectionStatusPresentation()
    }

    private func setTaskStatus(_ state: CollectionDropState) {
        activeTaskStatus = state == .idle ? nil : state
        refreshCollectionStatusPresentation()
    }

    private func refreshCollectionStatusPresentation() {
        let webIsRunning = collectionSubmissionQueue.isProcessing(.web)
        let transcriptionIsRunning = collectionSubmissionQueue.isProcessing(.transcription)
        let webDetail = activeCollectionArticleTitle.isEmpty ? activeCollectionDomain : activeCollectionArticleTitle
        let progressState: CollectionDropState = switch (webIsRunning, transcriptionIsRunning) {
        case (true, true): .submitting(domain: "抖音转录 · 网页 \(webDetail)")
        case (true, false): .submitting(domain: webDetail)
        case (false, true): .transcribing(detail: activeDouyinStage)
        case (false, false): .idle
        }
        let rows: [CollectionStatusModel.Row] = [
            .init(id: .task, state: activeTaskStatus ?? .idle, fontApplication: .tickTick),
            .init(
                id: .queue, state: progressState, queueProgress: collectionSubmissionQueue.progress,
                fontApplication: webIsRunning ? collectionFontApplication : .notion
            ),
            .init(id: .web, state: backgroundCollectionStatus, fontApplication: collectionFontApplication),
            .init(
                id: .transcription, state: transcriptionIsRunning ? .idle : recentDouyinStatus,
                fontApplication: .notion
            )
        ].filter { $0.state.showsBottomStatus }
        guard rows != collectionStatusModel.rows else { return }
        collectionStatusModel.rows = rows
        refreshOverlayLayout()
    }

    private var collectionFontApplication: WorkspaceFontApplication? {
        switch activeCollectionDestination {
        case .cubox: .cubox
        case .notion, .feishu: .notion
        case .obsidian: nil
        case .disabled: nil
        }
    }

    private func setCodexCardState(_ state: LoadState) {
        usageCardModel.state = state
        refreshOverlayLayout()
        updatePopupWorkspaceSettingsWindow()
    }

    private func updatePopupWorkspaceSettingsWindow() {
        popupWorkspaceSettingsWindow?.update(
            preferences: workspacePreferences,
            codexConnectionState: codexConnectionState,
            workBuddyConnectionState: workBuddyConnectionState,
            tickTickConnectionState: tickTickConnectionState
        )
    }

    private var tickTickConnectionState: TickTickConnectionState {
        switch tickTickCardModel.state {
        case .disconnected:
            .unconfigured
        case .loading:
            .checking
        case .loaded:
            .connected
        case .failed, .incompatible, .reconnectRequired:
            .reconnectRequired
        }
    }

    private var codexConnectionState: CodexConnectionState {
        guard workspacePreferences.codexUsageEnabled else { return .disabled }
        switch usageCardModel.state {
        case .loading:
            return .checking
        case .loaded:
            return .connected
        case let .failed(cached: _, message: message):
            return .unavailable(message)
        }
    }

    private func saveFloatingBallPosition(_ position: FloatingBallPosition, displayID: String?) {
        workspacePreferences.floatingBallPosition = position
        workspacePreferences.floatingBallDisplayID = displayID
        try? workspacePreferencesStore.save(workspacePreferences)
        updatePopupWorkspaceSettingsWindow()
    }

    private func updateWorkspacePreferences(_ preferences: PopupWorkspacePreferences) {
        var contentPreferences = preferences
        contentPreferences.useWorkspaceOrder(from: workspacePreferences)
        contentPreferences.codexDefaultModel = workspacePreferences.codexDefaultModel
        contentPreferences.workBuddyDefaultModel = workspacePreferences.workBuddyDefaultModel
        contentPreferences.tickTickTaskRange = workspacePreferences.tickTickTaskRange
        contentPreferences.tickTickIncludesOverdue = workspacePreferences.tickTickIncludesOverdue
        contentPreferences.fontSizes = workspacePreferences.fontSizes
        contentPreferences.palette = workspacePreferences.palette
        contentPreferences.workspaceEntryMode = workspacePreferences.workspaceEntryMode
        contentPreferences.floatingBallPosition = workspacePreferences.floatingBallPosition
        contentPreferences.floatingBallDisplayID = workspacePreferences.floatingBallDisplayID
        let updatesOnlyCardPresentation = contentPreferences == workspacePreferences
        let overlayLayoutChanged = workspacePreferences.tickTickTaskRange != preferences.tickTickTaskRange
            || workspacePreferences.tickTickIncludesOverdue != preferences.tickTickIncludesOverdue
            || workspacePreferences.fontSizes != preferences.fontSizes
            || workspacePreferences.workspaceCardSections.first != preferences.workspaceCardSections.first
            || workspacePreferences.workspaceEntryMode != preferences.workspaceEntryMode
            || workspacePreferences.floatingBallPosition != preferences.floatingBallPosition
            || workspacePreferences.floatingBallDisplayID != preferences.floatingBallDisplayID
        let defaultDirectoryChanged = workspacePreferences.codexDefaultDirectoryPath != preferences.codexDefaultDirectoryPath
        let calendarSourceChanged = workspacePreferences.calendarProviders != preferences.calendarProviders
            || workspacePreferences.calendarEnabled != preferences.calendarEnabled
            || workspacePreferences.localCalendarSourceIDs != preferences.localCalendarSourceIDs
            || workspacePreferences.weComCalendarSourceIDs != preferences.weComCalendarSourceIDs
            || workspacePreferences.weComCLICalendarSourceID != preferences.weComCLICalendarSourceID
        if preferences.notesProvider == .obsidian && workspacePreferences.notesProvider != .obsidian {
            refreshObsidianConnectionStatus()
        }
        if preferences.dshChatEnabled && !workspacePreferences.dshChatEnabled {
            dshChatModel.prepareForUse()
        }
        if preferences.naviComposerEnabled && !workspacePreferences.naviComposerEnabled {
            naviConversation.refreshAvailability()
        }
        workspacePreferences = preferences
        localCalendarModel.setSourceEnabled(preferences.calendarProviders.contains(.local))
        if calendarSourceChanged { refreshWorkspaceCalendar() }
        if let selected = transcriptModel.selectedChat {
            transcriptModel.selectedChat = preferences.activeConversation(preferred: selected)
        }
        if let source = transcriptModel.source, !preferences.canShowTranscript(source, preferred: transcriptModel.selectedChat) {
            setTranscript(nil)
        }
        if defaultDirectoryChanged {
            codexDispatchModel.directory = preferences.codexDefaultDirectoryURL
        }
        try? workspacePreferencesStore.save(preferences)
        if updatesOnlyCardPresentation, let cardHostingView {
            var content = cardHostingView.rootView
            content.preferences = preferences
            cardHostingView.rootView = content
            if overlayLayoutChanged { refreshOverlayLayout() }
            updatePopupWorkspaceSettingsWindow()
            return
        }
        configureStatusItem()
        refreshOverlayLayout()
        rebuildCardContent()
        tickTickSettingsWindow?.applyAppearance(preferences.appearance)
        updatePopupWorkspaceSettingsWindow()
        refresh(force: false)
    }

    private func rebuildCardContent(cardHeight: CGFloat? = nil) {
        let layout = currentCardLayout
        overlay.onSelectTranscript = { [weak self] in
            guard let self, let source = transcriptModel.source else { return false }
            let hasMessages = switch source {
            case .codex: !codexDispatchModel.turns.isEmpty
            case .workBuddy: !workBuddyCardModel.conversation.turns.isEmpty
            case .muse: !museChatModel.transcript.messages.isEmpty
            case .dsh: !dshChatModel.conversation.turns.isEmpty
            case .navi: !naviConversation.model.turns.isEmpty
            case .antigravity: !antigravityConversation.model.turns.isEmpty
            }
            guard hasMessages else { return false }
            transcriptModel.selectsText = true
            return true
        }
        let hostingView = FirstMouseHostingView(rootView: UsageCardView(
                model: usageCardModel,
                tickTickModel: tickTickCardModel,
                workBuddyModel: workBuddyCardModel,
                codexDispatchModel: codexDispatchModel,
                transcriptModel: transcriptModel,
                museChatModel: museChatModel,
                dshChatModel: dshChatModel,
                naviConversation: naviConversation,
                antigravityConversation: antigravityConversation,
                collectionStatusModel: collectionStatusModel,
                notionConnectionModel: notionConnectionCardModel,
                quickCaptureModel: quickCaptureModel,
                localCalendarModel: localCalendarModel,
                weComCalendarModel: weComCalendarModel,
                weComCLICalendarModel: weComCLICalendarModel,
                preferences: workspacePreferences,
                onOpenConfiguration: { [weak self] in self?.openPopupWorkspaceSettings() },
                onOpenQuickCapture: { [weak self] in self?.openQuickCapture() },
                onCloseQuickCapture: { [weak self] in self?.closeQuickCapture() },
                onActivateQuickCapture: { [weak self] in self?.overlay.showCardForEditing() ?? false },
                onOpenCalendarSettings: { [weak self] in self?.openPopupWorkspaceSettings(section: .calendar) },
                onOpenCalendarEvent: { [weak self] event, provider in
                    guard let self else { return }
                    let localCalendarItemID = provider != .local ? self.localCalendarModel.matchingCalendarItemID(
                        for: event, sourceIDs: self.workspacePreferences.localCalendarSourceIDs
                    ) : nil
                    let invitationReply: CalendarInvitationReply?
                    if provider == .weCom, event.calDAVInvitation != nil, let sourceID = event.calDAVSourceID {
                        invitationReply = { [weak self] response in
                            guard let self, self.workspacePreferences.activeCalendarProviders.contains(.weCom),
                                  self.workspacePreferences.weComCalendarSourceIDs.contains(sourceID) else {
                                throw WeComCalendarReplyError.unavailable
                            }
                            try await self.weComCalendarModel.reply(to: event, with: response)
                        }
                    } else {
                        invitationReply = nil
                    }
                    self.calendarEventWindow.show(
                        event, provider: provider, appearance: self.workspacePreferences.appearance,
                        localCalendarItemID: localCalendarItemID,
                        notesProvider: self.workspacePreferences.notesProvider,
                        onReply: invitationReply,
                        onCreateNotionMeetingRecord: { [weak self] in
                            self?.launchNotesAction(.meetingRecord, calendarContext: .init(event: event, provider: provider))
                        },
                        onCreateNotionNote: { [weak self] in
                            self?.launchNotesAction(.note, calendarContext: .init(event: event, provider: provider))
                        }
                    )
                },
                onComplete: { [weak self] task in self?.completeTickTickTask(task) },
                onOpenTickTickTask: { [weak self] task in self?.openTickTickTask(task) },
                onRefreshTasksAndCalendar: { [weak self] in self?.refreshTasksAndCalendar(force: true) },
                onAdd: { [weak self] title, projectID in self?.addTickTickTask(title, projectID: projectID) },
                onCreateNotionMeetingRecord: { [weak self] in self?.createNotionMeetingRecord() },
                onCreateNotionNote: { [weak self] in self?.createNotionNote() },
                onPasteClipboard: { [weak self] in self?.pasteWorkspaceContent() },
                onOpenCollectionPreview: { [weak self] in self?.openDouyinPreview($0) },
                onSendCodex: { [weak self] prompt, attachments in
                    guard let self else { return false }
                    return await self.sendCodexTask(prompt, attachments: attachments)
                },
                onChooseChatAttachments: { [weak self] source in self?.chooseChatAttachments(for: source) },
                onOpenMuseSettings: { [weak self] in self?.openPopupWorkspaceSettings(section: .muse) },
                onOpenNaviSettings: { [weak self] in self?.openPopupWorkspaceSettings(section: .navi) },
                onOpenAntigravitySettings: { [weak self] in self?.openPopupWorkspaceSettings(section: .antigravity) },
                onOpenPermissionSettings: { [weak self] in self?.openPopupWorkspaceSettings(section: .permissions) },
                onActionTriggered: { [weak self] in self?.overlay.dismissCardAfterAction() },
                onComposerFocusChanged: { [weak self] isFocused in self?.overlay.setComposerFocused(isFocused) },
                onActivateChatComposer: { [weak self] in self?.overlay.activateChatComposer() ?? false },
                onCardHeightChanged: { [weak self] height in
                    self?.overlay.scheduleCardHeight(height)
                },
                onTranscriptVisibilityChanged: { [weak self] source in self?.setTranscript(source) }
            ))
        cardHostingView = hostingView
        overlay.setCardContent(
            hostingView,
            cardHeight: cardHeight ?? layout.cardHeight
        )
    }

    private func preparedCodexDirectoryPanel() -> NSOpenPanel {
        if let panel = codexDirectoryPanel { return panel }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择目录"
        codexDirectoryPanel = panel
        return panel
    }

    private func selectCodexDirectory(isDefault: Bool) {
        guard !isChoosingCodexDirectory, chatAttachmentPanel == nil else { return }
        isChoosingCodexDirectory = true
        overlay.setModalInteractionActive(true)
        let panel = preparedCodexDirectoryPanel()
        panel.message = isDefault ? "选择 Codex 任务默认工作目录" : "选择 Codex 任务的工作目录"
        panel.directoryURL = isDefault ? workspacePreferences.codexDefaultDirectoryURL : codexDispatchModel.directory
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.isChoosingCodexDirectory = false
                self.overlay.setModalInteractionActive(false)
                guard result == .OK, let directory = panel.url else { return }
                if isDefault {
                    var preferences = self.workspacePreferences
                    preferences.codexDefaultDirectoryPath = directory.path
                    self.updateWorkspacePreferences(preferences)
                } else {
                    self.codexDispatchModel.directory = directory
                }
            }
        }
    }

    private func chatAttachmentDraft(for source: WorkspaceTranscriptSource) -> Binding<WorkspaceAttachmentDraft>? {
        switch source {
        case .codex:
            Binding(get: { self.codexDispatchModel.attachmentDraft }, set: { self.codexDispatchModel.attachmentDraft = $0 })
        case .dsh:
            Binding(get: { self.dshChatModel.conversation.attachmentDraft }, set: { self.dshChatModel.conversation.attachmentDraft = $0 })
        case .navi:
            Binding(get: { self.naviConversation.model.attachmentDraft }, set: { self.naviConversation.model.attachmentDraft = $0 })
        case .workBuddy, .muse, .antigravity: nil
        }
    }

    private func chooseChatAttachments(for source: WorkspaceTranscriptSource) {
        guard chatAttachmentPanel == nil, !isChoosingCodexDirectory,
              let draft = chatAttachmentDraft(for: source) else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        let title = source == .dsh ? "DSH" : source.settingsSection.rawValue
        panel.message = "为 \(title) 消息选择附件"
        panel.prompt = "添加"
        chatAttachmentPanel = panel
        overlay.setModalInteractionActive(true)
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] result in
            Task { @MainActor in
                guard let self, let panel = self.chatAttachmentPanel else { return }
                if result == .OK { draft.wrappedValue.add(panel.urls) }
                self.chatAttachmentPanel = nil
                self.overlay.restoreChatComposerAfterModal()
                draft.wrappedValue.pickerReturnID = UUID()
            }
        }
    }

    private func setTranscript(_ source: WorkspaceTranscriptSource?) {
        if let source {
            guard workspacePreferences.canShowTranscript(source, preferred: transcriptModel.selectedChat) else { return }
            if workspacePreferences.visibleConversationSources.contains(source) { transcriptModel.selectedChat = source }
        }
        transcriptModel.selectsText = false
        overlay.positionTranscript(source)
        transcriptModel.source = source
    }

    private func sendCodexTask(_ prompt: String, attachments: [URL]) async -> Bool {
        guard let directory = codexDispatchModel.directory, !codexDispatchModel.isSending else { return false }
        codexDispatchModel.toolbarStatus = nil
        codexDispatchModel.replyFailed = false
        if workspacePreferences.codexDefaultDirectoryPath == nil && directory == workspacePreferences.codexDefaultDirectoryURL {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                codexDispatchModel.replyStatus = "无法创建默认目录，请选择其他目录"
                codexDispatchModel.replyFailed = true
                setTranscript(.codex)
                return false
            }
        }
        let control = CodexChatControl()
        codexDispatchModel.chatControl = control
        codexDispatchModel.isSending = true
        defer {
            codexDispatchModel.isSending = false
            codexDispatchModel.isStopping = false
            codexDispatchModel.chatControl = nil
            if codexDispatchModel.directory != directory { codexDispatchModel.resetConversation() }
        }
        codexDispatchModel.turns.append(ChatModelTurn(prompt: prompt, attachmentNames: attachments.map(\.lastPathComponent)))
        setTranscript(.codex)
        let index = codexDispatchModel.turns.count - 1
        codexDispatchModel.replyStatus = "正在发送…"
        let threadID = codexDispatchModel.threadID
        let model = threadID == nil ? workspacePreferences.codexDefaultModel : codexDispatchModel.threadModel
        var accepted = false
        var needsAttention = false
        do {
            for try await event in codexDispatcher.chat(prompt: prompt, attachments: attachments, workingDirectory: directory,
                                                        threadID: threadID, model: model,
                                                        control: control) {
                switch event {
                case .accepted(let threadID):
                    accepted = true
                    codexDispatchModel.threadID = threadID
                    codexDispatchModel.threadModel = model
                    if !codexDispatchModel.isStopping { codexDispatchModel.replyStatus = "Codex 正在回复…" }
                case .delta(let text):
                    codexDispatchModel.turns[index].reply += text
                case .working(let active):
                    if !needsAttention && !codexDispatchModel.isStopping {
                        codexDispatchModel.replyStatus = active ? "Codex 正在用工具…" : "Codex 正在处理…"
                    }
                case .needsAttention:
                    needsAttention = true
                    codexDispatchModel.replyFailed = true
                    if !codexDispatchModel.isStopping { codexDispatchModel.replyStatus = "本轮需要额外确认" }
                }
            }
            if !needsAttention {
                codexDispatchModel.replyStatus = codexDispatchModel.turns[index].reply.isEmpty ? "已完成，未返回文本" : "可以继续追问"
            }
            return true
        } catch {
            let chatError = error as? CodexChatError
            let wasStopped = chatError == .interrupted && codexDispatchModel.isStopping
            codexDispatchModel.replyFailed = !wasStopped
            if !codexDispatchModel.isStopping { errorLog.record(.codexDispatchFailed) }
            if !accepted { codexDispatchModel.turns.removeLast() }
            if wasStopped {
                codexDispatchModel.replyStatus = "已停止本轮"
            } else if chatError == .timedOut {
                codexDispatchModel.replyStatus = "长时间无响应，可继续追问"
            } else if needsAttention {
                codexDispatchModel.replyStatus = "本轮需要额外确认"
            } else if (error as? CodexTaskDispatchError) == .invalidDirectory {
                codexDispatchModel.replyStatus = "目录不可用，请重新选择"
            } else if case .unreadableAttachment(let name) = error as? CodexTaskDispatchError {
                codexDispatchModel.replyStatus = "无法读取附件“\(name)”，请重新添加或移除后再发送"
            } else {
                codexDispatchModel.replyStatus = accepted ? "回复中断，可以继续追问" : "发送未确认，请重试"
            }
            return accepted
        }
    }

    private func refreshSharedModelConfiguration() {
        let configuration = SharedModelConfigurationStore().load()
        guard configuration != sharedModelConfiguration else { return }
        if taskRecognitionTask != nil {
            cancelTaskRecognition()
            overlay.setTaskStatus(.idle)
        }
        sharedModelConfiguration = configuration
    }

    private func terminateOtherInstances() {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return }
        let currentProcessIdentifier = Int32(ProcessInfo.processInfo.processIdentifier)
        let applications = NSWorkspace.shared.runningApplications
        let processIdentifiers = Set(
            DuplicateInstanceResolver.processIdentifiersToTerminate(
                bundleIdentifier: bundleIdentifier,
                currentProcessIdentifier: currentProcessIdentifier,
                instances: applications.map {
                    ApplicationInstance(
                        bundleIdentifier: $0.bundleIdentifier,
                        processIdentifier: Int32($0.processIdentifier)
                    )
                }
            )
        )

        for application in applications where processIdentifiers.contains(Int32(application.processIdentifier)) {
            application.terminate()
        }
    }
}
