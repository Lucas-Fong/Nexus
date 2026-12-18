import AppKit
import NotchUsageCore
import SwiftUI

/// The workspace card can be dismissed or rebuilt while the user changes calendar settings.
@MainActor
final class CalendarEventCreationWindow: NSObject, NSWindowDelegate {
    static let shared = CalendarEventCreationWindow()
    private var window: NSWindow?
    private weak var model: LocalCalendarModel?
    private var draft: LocalCalendarEventDraft?

    func show(
        model: LocalCalendarModel, appearance: WorkspaceAppearance, palette: WorkspacePalette,
        openCalendarSettings: @escaping () -> Void, openPermissions: @escaping () -> Void
    ) {
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        model.reloadCreationDestinations()
        self.model = model
        let draft = LocalCalendarEventDraft(destinations: model.creationDestinations)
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
            model: model, draft: draft,
            palette: palette, openCalendarSettings: openCalendarSettings, openPermissions: openPermissions,
            close: { [weak window] in window?.close() }
        ))
        WorkspaceAppearanceApplier.apply(appearance, to: window)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model?.reloadCreationDestinations()
    }

    func windowWillClose(_ notification: Notification) {
        draft?.cancel()
        draft = nil
        model = nil
        window = nil
    }
}

private struct CalendarEventCreationForm: View {
    @ObservedObject var model: LocalCalendarModel
    @ObservedObject var draft: LocalCalendarEventDraft
    let palette: WorkspacePalette
    let openCalendarSettings: () -> Void
    let openPermissions: () -> Void
    let close: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var titleFocused: Bool
    @State private var saveError: String?

    private var destinations: LocalCalendarDestinations { model.creationDestinations }
    private var components: DatePickerComponents { draft.isAllDay ? .date : [.date, .hourAndMinute] }

    var body: some View {
        let issue = draft.validationIssue(in: destinations)
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("标题", text: $draft.title, prompt: Text("日程标题（必填）"))
                        .focused($titleFocused)
                    Picker("所属日历", selection: Binding(
                        get: { destinations.contains(draft.calendarID) ? draft.calendarID : nil },
                        set: { draft.calendarID = $0 }
                    )) {
                        Text(destinations.choices.isEmpty ? "暂无可写日历" : "请选择日历").tag(nil as String?)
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
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if let issue {
                    Text(issue.localizedDescription)
                        .foregroundStyle(.secondary)
                } else if let saveError {
                    Label(saveError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                } else {
                    Text("工作台只显示今天起 7 天内未结束的日程。")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    if let unavailable = destinations.issue {
                        if unavailable == .accessRequired {
                            Button("管理日历权限", action: openPermissions)
                        } else {
                            Button("打开日历设置", action: openCalendarSettings)
                        }
                    }
                    Spacer()
                    Button("取消", action: close)
                        .keyboardShortcut(.cancelAction)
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
        .onAppear { titleFocused = true }
        .onChange(of: draft.calendarID) { _ in saveError = nil }
        .onChange(of: destinations) { _ in saveError = nil }
    }

    private func save() {
        saveError = nil
        do {
            if try model.createEvent(from: draft) { close() }
        } catch {
            model.reloadCreationDestinations()
            saveError = "无法保存日程。\(error.localizedDescription)"
        }
    }
}
