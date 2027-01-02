import Foundation

Task { @MainActor in
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "antigravity-chat" {
        await AntigravityChatTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "nexus-updates" {
        await NexusUpdateTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "screen-awake" {
        await ScreenAwakeSessionTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "navi-chat" {
        NaviDesktopTranscriptTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "quick-capture" {
        await QuickCaptureTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "feishu" {
        await FeishuTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "muse-chat" {
        MuseChatTests.run()
        await MuseReconnectTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "workspace-paste" {
        WorkspacePasteTests.run()
        PopupWorkspaceSettingsNavigationTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "collection-configuration" {
        CollectionConfigurationTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "collection-qa-campaign" {
        CollectionQACampaignTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "application-order" {
        WorkspaceApplicationOrderTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "floating-ball" {
        FloatingBallTests.run()
        PopupWorkspacePreferencesTests.run()
        NotchCardLayoutTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notch-hover" {
        await NotchOverlayStateTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notch-card-layout" {
        NotchCardLayoutTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "codex-composer-presentation" {
        CodexComposerPresentationTests.run()
        NotchCardLayoutTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "canvas-report" {
        CanvasReportCaptureTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "collection-request" {
        await CollectionRequestTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "collection-drop-state" {
        CollectionDropStateTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "collection-submission-queue" {
        CollectionSubmissionQueueTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "collection-configuration-presentation" {
        CollectionConfigurationPresentationTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "obsidian" {
        await ObsidianCollectionTests.run()
        await ObsidianNoteTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "collection-destination" {
        CollectionDestinationTests.run()
        await ObsidianCollectionTests.run()
        NotionCollectionConfigurationTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "web-article" {
        WebArticleTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "web-content-capture-policy" {
        WebContentCapturePolicyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "web-image-source-selector" {
        WebImageSourceSelectorTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "web-content-root" {
        await WebContentRootSelectorTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "wechat-picture-page" {
        WeChatPicturePageCapturePolicyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "web-capture-recovery" {
        WebCaptureNavigationRecoveryPolicyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "web-capture-user-agent" {
        WebCaptureUserAgentPolicyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "web-capture-verification" {
        WebCaptureVerificationPagePolicyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "web-capture-render-viewport" {
        WebCaptureRenderViewportTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "ifeng-article-url-resolver" {
        IfengArticleURLResolverTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "picgo-uploader" {
        await PicGoImageUploaderTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "picgo-core-worker" {
        await PicGoCoreWorkerTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "picgo-github-config" {
        PicGoGitHubConfigurationTests.run()
        NotionCollectionConfigurationTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-cli-authorizer" {
        await NotionCLIAuthorizerTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-data-sources" {
        await NotionDataSourceDiscovererTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "douyin-video" {
        DouyinVideoTests.run()
        await DouyinCloudSpeechTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-writer" {
        await NotionPageWriterTests.run()
        await NotionCollectionCoordinatorTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-meeting-database" {
        await NotionMeetingNotesDatabaseDiscovererTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-meeting-create" {
        await NotionMeetingNotesPageCreatorTests.run()
        await NotionMeetingNotesLauncherTests.run()
        NotionMeetingNotesGlobalHotKeyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-quick-note" {
        await NotionNotePageCreatorTests.run()
        await NotionNoteLauncherTests.run()
        NotionNoteLaunchPresentationTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-template-routing" {
        await NotionDataSourceTemplateResolverTests.run()
        await NotionPageCreationMetadataCacheTests.run()
        await NotionMeetingNotesPageCreatorTests.run()
        await NotionNotePageCreatorTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-meeting-notes" {
        await NotionMeetingNotesLauncherTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-meeting-hotkey" {
        NotionMeetingNotesGlobalHotKeyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "notion-shortcuts" {
        PopupWorkspacePreferencesTests.run()
        NotionMeetingNotesGlobalHotKeyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "nexus-error-log" {
        NexusErrorLogTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "launch-presentation" {
        LaunchPresentationPolicyTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "ticktick-notch-presentation" {
        TickTickNotchPresentationTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ["shared-model", "chat-model"].contains(ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] ?? "") {
        SharedModelTests.run()
        WorkspaceAIChatStatusTests.run()
        PopupWorkspacePreferencesTests.run()
        NotchCardLayoutTests.run()
        PopupWorkspaceSettingsNavigationTests.run()
        WorkspaceApplicationOrderTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    if ProcessInfo.processInfo.environment["NEXUS_TEST_FOCUS"] == "dsh" {
        await DSHTaskRunnerTests.run()
        PopupWorkspacePreferencesTests.run()
        NotchCardLayoutTests.runSharedModelLayout()
        PopupWorkspaceSettingsNavigationTests.run()
        exit(TestCase.failureCount == 0 ? 0 : 1)
    }
    await NexusUpdateTests.run()
    SharedModelTests.run()
    WorkspaceAIChatStatusTests.run()
    NaviDesktopTranscriptTests.run()
    await AntigravityChatTests.run()
    MuseChatTests.run()
    await MuseReconnectTests.run()
    UsageSnapshotTests.run()
    CodexComposerPresentationTests.run()
    TickTickModelsTests.run()
    PasteShortcutTests.run()
    WorkspacePasteTests.run()
    PopupWorkspacePreferencesTests.run()
    PopupWorkspaceSettingsNavigationTests.run()
    WorkspaceApplicationOrderTests.run()
    LaunchPresentationPolicyTests.run()
    // Exercise the real IOKit assertions on a local Mac when requested.
    if ProcessInfo.processInfo.environment["NEXUS_STATUS_ITEM_INTEGRATION"] == "1" {
        await ScreenAwakeSessionTests.run()
    }
    FloatingBallTests.run()
    // Creating an NSStatusItem registers the test executable in macOS menu-bar settings.
    // Run the native integration test only when explicitly requested.
    if ProcessInfo.processInfo.environment["NEXUS_STATUS_ITEM_INTEGRATION"] == "1" {
        StatusItemTests.run()
    }
    NotchCardLayoutTests.run()
    LocalCalendarEventCreationTests.run()
    WeComCalendarTests.run()
    await WeComCalendarCreationTests.run()
    await WeComCLICalendarTests.run()
    DidaMCPCredentialsTests.run()
        await MCPStreamableHTTPClientTests.run()
        DidaMCPManifestTests.run()
        await DidaMCPTaskGatewayTests.run()
        await DidaOpenAPITaskGatewayTests.run()
        await DidaMCPStoreTests.run()
        await DidaMCPConnectionTesterTests.run()
        MCPReleaseTests.run()
    await TickTickStoreTests.run()
    await UsageStoreTests.run()
    LocalCLIEnvironmentTests.run()
    CodexUsageClientTests.run()
    await CodexUsageClientProcessTests.run()
    await CodexModelCatalogTests.run()
    await CodexTaskDispatcherTests.run()
    await DSHTaskRunnerTests.run()
    await WorkBuddyConnectionCheckerTests.run()
    await WorkBuddyChatTests.run()
    CollectionConfigurationTests.run()
    CollectionQACampaignTests.run()
    CanvasReportCaptureTests.run()
    await CollectionRequestTests.run()
    CollectionDropStateTests.run()
    CollectionSubmissionQueueTests.run()
    CollectionConfigurationPresentationTests.run()
    CollectionDestinationTests.run()
    await ObsidianCollectionTests.run()
    await ObsidianNoteTests.run()
    NotionCollectionConfigurationTests.run()
    NotionConnectionStatusTests.run()
    PicGoGitHubConfigurationTests.run()
    await NotionCLIAuthorizerTests.run()
    await NotionDataSourceDiscovererTests.run()
    await WebContentRootSelectorTests.run()
    WeChatPicturePageCapturePolicyTests.run()
    WebCaptureNavigationRecoveryPolicyTests.run()
    WebCaptureUserAgentPolicyTests.run()
    WebCaptureVerificationPagePolicyTests.run()
    IfengArticleURLResolverTests.run()
    WebContentCapturePolicyTests.run()
    WebImageSourceSelectorTests.run()
    WebArticleTests.run()
    await PicGoImageUploaderTests.run()
    DouyinVideoTests.run()
    await DouyinCloudSpeechTests.run()
    await NotionPageWriterTests.run()
    await NotionCollectionCoordinatorTests.run()
    await NotionMeetingNotesDatabaseDiscovererTests.run()
    await NotionMeetingNotesPageCreatorTests.run()
    await NotionMeetingNotesLauncherTests.run()
    await NotionDataSourceTemplateResolverTests.run()
    await NotionPageCreationMetadataCacheTests.run()
    await NotionNotePageCreatorTests.run()
    await NotionNoteLauncherTests.run()
    NotionNoteLaunchPresentationTests.run()
    NotionMeetingNotesGlobalHotKeyTests.run()
    NexusErrorLogTests.run()
    await FeishuTests.run()
    await QuickCaptureTests.run()
    await NotchOverlayStateTests.run()
    exit(TestCase.failureCount == 0 ? 0 : 1)
}

RunLoop.main.run()
