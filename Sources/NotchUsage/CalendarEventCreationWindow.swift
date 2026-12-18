import AppKit
import NotchUsageCore
import SwiftUI

/// The workspace card can be dismissed or rebuilt while the user changes calendar settings.
@MainActor
final class CalendarEventCreationWindow: NSObject, NSWindowDelegate {
    static let shared = CalendarEventCreationWindow()
    private var window: NSWindow?
    private weak var model: LocalCalendarModel?
    private weak var weCom: WeComCalendarModel?
    private var draft: LocalCalendarEventDraft?

    func show(
        model: LocalCalendarModel, weCom: WeComCalendarModel, appearance: WorkspaceAppearance, palette: WorkspacePalette,
        openCalendarSettings: @escaping () -> Void, openPermissions: @escaping () -> Void
    ) {
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        model.reloadCreationDestinations()
        weCom.reloadCreationDestinations()
        self.model = model
        self.weCom = weCom
        let destinations = weCom.creationDestinations(including: model.creationDestinations)
        let draft = LocalCalendarEventDraft(destinations: destinations)
        if weCom.isCheckingCreationAccess { draft.destination = nil }
        self.draft = draft
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 470),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true
        )
        self.window = window
        window.title = "添加日程"
        window.contentMinSize = NSSize(width: 410, height: 360)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior = .moveToActiveSpace
        window.contentView = NSHostingView(rootView: CalendarEventCreationForm(
            model: model, weCom: weCom, draft: draft,
            palette: palette, openCalendarSettings: openCalendarSettings, openPermissions: openPermissions,
            close: { [weak window] in window?.close() }
        ))
        WorkspaceAppearanceApplier.apply(appearance, to: window)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model?.reloadCreationDestinations()
        weCom?.reloadCreationDestinations()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        draft?.state != .saving
    }

    func windowWillClose(_ notification: Notification) {
        draft?.cancel()
        draft = nil
        model = nil
        weCom = nil
        window = nil
    }
}

private struct CalendarEventCreationForm: View {
    @ObservedObject var model: LocalCalendarModel
    @ObservedObject var weCom: WeComCalendarModel
    @ObservedObject var draft: LocalCalendarEventDraft
    let palette: WorkspacePalette
    let openCalendarSettings: () -> Void
    let openPermissions: () -> Void
    let close: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var titleFocused: Bool
    @State private var saveError: String?

    private var destinations: CalendarEventDestinations {
        weCom.creationDestinations(including: model.creationDestinations)
    }
    private var components: DatePickerComponents { draft.isAllDay ? .date : [.date, .hourAndMinute] }

    var body: some View {
        let destinations = self.destinations
        let issue = draft.validationIssue(in: destinations)
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("标题", text: $draft.title, prompt: Text("日程标题（必填）"))
                        .focused($titleFocused)
                    Picker("所属日历", selection: Binding(
                        get: { destinations.contains(draft.destination) ? draft.destination : nil },
                        set: { draft.destination = $0 }
                    )) {
                        Text(destinations.choices.isEmpty && !weCom.isCheckingCreationAccess ? "暂无可写日历" : "请选择日历")
                            .tag(nil as CalendarEventDestinations.Target?)
                        ForEach(destinations.choices) { source in
                            Text(source.title).tag(Optional(source.id))
                        }
                    }
                    .disabled(destinations.choices.isEmpty)
                }
                Section {
                    Toggle("全天", isOn: $draft.isAllDay)
                        .toggleStyle(.switch)
                    DatePicker(draft.isAllDay ? "开始日期" : "开始时间",
                               selection: Binding(get: { draft.start }, set: { draft.moveStart(to: $0) }),
                               displayedComponents: components)
                    DatePicker(draft.isAllDay ? "结束日期（含当天）" : "结束时间",
                               selection: $draft.end, displayedComponents: components)
                }
                Section {
                    TextField("地点", text: $draft.location, prompt: Text("可选"))
                    TextField("备注", text: $draft.notes, prompt: Text("可选"), axis: .vertical)
                        .lineLimit(2...5)
                }
            }
            .formStyle(.grouped)
            .disabled(draft.state != .editing)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if draft.state == .saving {
                    ProgressView("正在保存日程…").controlSize(.small)
                } else if draft.state == .unconfirmed {
                    Label(WeComCalendarCreationError.unconfirmed.localizedDescription, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if let saveError {
                    Label(saveError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                } else if weCom.isCheckingCreationAccess && draft.destination == nil {
                    ProgressView("正在核对企微日历权限…").controlSize(.small)
                } else if let issue {
                    Text(issue.localizedDescription)
                        .foregroundStyle(.secondary)
                } else {
                    Text("工作台只显示今天起 7 天内未结束的日程。")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    if draft.state == .editing && (destinations.issue != nil || issue == .destinationUnavailable) {
                        if destinations.issue == .accessRequired {
                            Button("管理日历权限", action: openPermissions)
                        }
                        Button("打开日历设置", action: openCalendarSettings)
                    }
                    Spacer()
                    Button(draft.state == .unconfirmed ? "关闭" : "取消", action: close)
                        .keyboardShortcut(.cancelAction)
                        .disabled(draft.state == .saving)
                    Button("保存", action: save)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .disabled(issue != nil || draft.state != .editing)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .workspacePalette(palette.colors(for: colorScheme))
        .onAppear {
            titleFocused = true
            selectOnlyDestinationIfAvailable()
        }
        .onChange(of: draft.destination) { _ in saveError = nil }
        .onChange(of: weCom.isCheckingCreationAccess) { checking in
            if !checking { selectOnlyDestinationIfAvailable() }
        }
    }

    private func selectOnlyDestinationIfAvailable() {
        guard !weCom.isCheckingCreationAccess, draft.state == .editing, draft.destination == nil else { return }
        let choices = destinations.choices
        if choices.count == 1 { draft.destination = choices.first?.id }
    }

    private func save() {
        guard draft.state == .editing, let target = draft.destination else { return }
        saveError = nil
        Task { @MainActor in
            guard draft.state == .editing, draft.destination == target else { return }
            do {
                let saved: Bool
                switch target {
                case .local:
                    saved = try model.createEvent(from: draft)
                case .weCom:
                    saved = try await draft.submitToWeCom(to: destinations, write: weCom.createEvent)
                }
                if saved { close() }
            } catch {
                if case .local = target { model.reloadCreationDestinations() }
                saveError = error.localizedDescription
            }
        }
    }
}
