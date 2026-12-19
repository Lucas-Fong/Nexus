import Combine
import EventKit
import Foundation
import NotchUsageCore

@MainActor
final class LocalCalendarModel: ObservableObject {
    @Published private(set) var sources: [LocalCalendarSource] = []
    @Published private(set) var events: [WorkspaceCalendarEvent] = []
    @Published private(set) var authorization: EKAuthorizationStatus = .notDetermined
    @Published private(set) var allowsSourceDiscovery = NexusEdition.current == .local
    @Published private(set) var isRequestingAccess = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var calendarMessage: String?

    @Published private var sourceEnabled = false
    @Published private var currentSourceIDs: Set<String> = []
    private var changeObserver: AnyCancellable?

    init() {
        if allowsSourceDiscovery { refreshAuthorization() }
    }

    private lazy var store: EKEventStore = {
        let store = EKEventStore()
        changeObserver = NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.allowsSourceDiscovery else { return }
                    if !self.sources.isEmpty { self.loadSources() }
                    self.refresh(sourceIDs: self.currentSourceIDs)
                }
            }
        return store
    }()

    // macOS may already grant access. The beta still needs its own source selection.
    func setSourceEnabled(_ enabled: Bool) {
        // Local builds can discover calendars even when the user has disabled the source.
        if sourceEnabled != enabled { sourceEnabled = enabled }
        let allowed = NexusEdition.current.allowsAutomaticDiscovery(isEnabled: enabled)
        guard allowed != allowsSourceDiscovery else { return }
        allowsSourceDiscovery = allowed
        if allowed {
            refreshAuthorization()
        } else {
            currentSourceIDs = []
            sources = []
            updateEvents([], message: nil)
        }
    }

    var canRead: Bool {
        if #available(macOS 14, *) { return authorization == .fullAccess }
        return authorization == .authorized
    }

    var canRequestAccess: Bool {
        if #available(macOS 14, *), authorization == .writeOnly { return true }
        return authorization == .notDetermined
    }

    func loadSources() {
        refreshAuthorization()
        guard allowsSourceDiscovery, canRead else { return }
        let available = store.calendars(for: .event).map { calendar in
            LocalCalendarSource(id: calendar.calendarIdentifier, calendarTitle: calendar.title,
                                accountTitle: calendar.source.title,
                                allowsContentModifications: calendar.allowsContentModifications,
                                color: Self.calendarColor(for: calendar))
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if available != sources { sources = available }
    }

    var creationDestinations: LocalCalendarDestinations {
        LocalCalendarDestinations(sourceEnabled: sourceEnabled && allowsSourceDiscovery, hasFullAccess: canRead,
                                  selectedIDs: currentSourceIDs, sources: sources)
    }

    func reloadCreationDestinations() {
        guard sourceEnabled, allowsSourceDiscovery else { return }
        if currentSourceIDs.isEmpty { refreshAuthorization() }
        else { loadSources() }
    }

    func createEvent(from draft: LocalCalendarEventDraft) throws -> Bool {
        reloadCreationDestinations()
        return try draft.submit(to: creationDestinations) { id, value in
            // Resolve the exact identifier again. Never let EventKit choose a default calendar.
            guard let target = store.calendar(withIdentifier: id), target.calendarIdentifier == id,
                  target.allowsContentModifications, target.allowedEntityTypes.contains(.event) else {
                throw LocalCalendarCreationError.destinationUnavailable
            }
            let event = EKEvent(eventStore: store)
            event.calendar = target
            event.title = value.title
            event.isAllDay = value.isAllDay
            event.startDate = value.start
            event.endDate = value.end
            event.location = value.location
            event.notes = value.notes
            try store.save(event, span: .thisEvent, commit: true)
        } refresh: {
            refresh(sourceIDs: currentSourceIDs)
        }
    }

    func requestAccess() async {
        refreshAuthorization()
        guard canRequestAccess, !isRequestingAccess else { return }
        isRequestingAccess = true
        errorMessage = nil
        defer { isRequestingAccess = false }
        do {
            let _: Bool = try await withCheckedThrowingContinuation { continuation in
                let complete: @Sendable (Bool, (any Error)?) -> Void = { allowed, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: allowed) }
                }
                if #available(macOS 14, *) {
                    store.requestFullAccessToEvents(completion: complete)
                } else {
                    store.requestAccess(to: .event, completion: complete)
                }
            }
        } catch {
            errorMessage = "macOS 暂时无法请求日历授权，请检查系统设置。"
        }
        loadSources()
        refresh(sourceIDs: currentSourceIDs)
    }

    func refresh(sourceIDs: Set<String>) {
        guard allowsSourceDiscovery else { return }
        if currentSourceIDs != sourceIDs { currentSourceIDs = sourceIDs }
        refreshAuthorization()
        guard canRead else {
            updateEvents([], message: nil)
            return
        }
        guard !sourceIDs.isEmpty else {
            updateEvents([], message: "请选择要在工作台显示的日历")
            return
        }
        let calendars = store.calendars(for: .event).filter { sourceIDs.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else {
            updateEvents([], message: "本地日历暂不可用，请重新选择")
            return
        }
        let range = WorkspaceCalendarAgenda.localQueryRange()
        let predicate = store.predicateForEvents(withStart: range.lowerBound, end: range.upperBound, calendars: calendars)
        let available = store.events(matching: predicate).compactMap(workspaceEvent).sorted(by: WorkspaceCalendarEvent.ordered)
        updateEvents(available, message: nil)
    }

    func matchingCalendarItemID(for event: WorkspaceCalendarEvent, sourceIDs: Set<String>) -> String? {
        guard allowsSourceDiscovery else { return nil }
        refreshAuthorization()
        guard canRead, !sourceIDs.isEmpty else { return nil }
        let calendars = store.calendars(for: .event).filter { sourceIDs.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return nil }
        let predicate = store.predicateForEvents(withStart: event.start.addingTimeInterval(-1),
                                                 end: event.end.addingTimeInterval(1), calendars: calendars)
        return event.matchingLocalCalendarItemID(in: store.events(matching: predicate).compactMap(workspaceEvent))
    }

    private func workspaceEvent(_ event: EKEvent) -> WorkspaceCalendarEvent? {
        guard event.status != .canceled, let start = event.startDate, let end = event.endDate else { return nil }
        let attendees = event.attendees?.compactMap { participant -> String? in
            guard participant.participantType != .room, participant.participantType != .resource else { return nil }
            return WorkspaceCalendarEvent.attendeeDisplayName(name: participant.name, address: participant.url)
        } ?? []
        return WorkspaceCalendarEvent(title: event.title ?? "", start: start, end: end,
                                      isAllDay: event.isAllDay, url: event.url, location: event.location, notes: event.notes,
                                      calendarName: event.calendar.title, calendarItemID: event.calendarItemIdentifier,
                                      attendees: attendees, calendarColor: Self.calendarColor(for: event.calendar))
    }

    /// EventKit hands out extended-range CGColors (often Display P3); normalize to sRGB RGBA.
    private static func calendarColor(for calendar: EKCalendar?) -> CalendarColor? {
        guard let cgColor = calendar?.cgColor else { return nil }
        let converted = CGColorSpace(name: CGColorSpace.sRGB)
            .flatMap { cgColor.converted(to: $0, intent: .defaultIntent, options: nil) } ?? cgColor
        guard let components = converted.components else { return nil }
        if components.count == 2 {
            return CalendarColor(red: components[0], green: components[0], blue: components[0], alpha: components[1])
        }
        guard components.count >= 3 else { return nil }
        return CalendarColor(red: components[0], green: components[1], blue: components[2],
                             alpha: components.count > 3 ? components[3] : 1)
    }

    func refreshAuthorization() {
        let status = EKEventStore.authorizationStatus(for: .event)
        if authorization != status { authorization = status }
        if !canRead {
            if !sources.isEmpty { sources = [] }
            updateEvents([], message: "请授权完全访问 macOS 本地日历")
        }
    }

    private func updateEvents(_ available: [WorkspaceCalendarEvent], message: String?) {
        if events != available { events = available }
        if calendarMessage != message { calendarMessage = message }
    }
}
