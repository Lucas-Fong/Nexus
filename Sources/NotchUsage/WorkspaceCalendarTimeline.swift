import SwiftUI
import NotchUsageCore

struct WorkspaceCalendarTimeline: View {
    @Environment(\.workspaceAccent) private var workspaceAccent
    let agenda: WorkspaceCalendarAgenda
    let now: Date
    let fontSize: WorkspaceFontSize
    let showsProvider: Bool
    let onOpenEvent: (WorkspaceCalendarEvent) -> Void

    private var rowHeight: CGFloat { NotchCardLayout.calendarRowHeight(fontSize: fontSize) }
    private let trackWidth: CGFloat = 8
    private let dateWidth: CGFloat = 44
    private let columnSpacing: CGFloat = 6
    private let rowSpacing: CGFloat = 10
    private let colorBarWidth: CGFloat = 3

    var body: some View {
        if agenda.count > NotchCardLayout.maximumVisibleCalendarRows {
            HStack(alignment: .top, spacing: 4) {
                ScrollView {
                    dayList
                }
                Menu {
                    ForEach(agenda.days) { day in
                        Section(day.date.formatted(.dateTime.month().day().weekday(.wide))) {
                            ForEach(day.events, id: \.self) { event in
                                Button("\(eventTime(event))  \(event.title)") { onOpenEvent(event) }
                            }
                        }
                    }
                } label: {
                    Text("共 \(agenda.count) 条")
                        .font(.system(size: fontSize.points(10)))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.top, 3)
                .help("按日期查看全部日程，也可在左侧滚动查看")
            }
            .frame(height: NotchCardLayout.calendarViewportHeight(eventCount: agenda.count, fontSize: fontSize))
        } else {
            dayList
        }
    }

    private var dayList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            // The same date can resume below the invitations in the first three rows.
            ForEach(agenda.daysForDisplay(visibleRows: NotchCardLayout.maximumVisibleCalendarRows),
                    id: \.events.first) { day in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(day.events, id: \.self) { event in
                        eventRow(event, day: day)
                    }
                }
                .overlay(alignment: .topLeading) {
                    HStack(alignment: .top, spacing: columnSpacing) {
                        timelineTrack(for: day)
                        dateLabel(for: day)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func timelineTrack(for day: WorkspaceCalendarAgenda.Day) -> some View {
        let color = day.isToday ? workspaceAccent : Color.secondary
        let markerCenter: CGFloat = 11
        let markerSize: CGFloat = 7
        let groupHeight = rowHeight * CGFloat(day.events.count)
        return ZStack(alignment: .top) {
            if day.events.count > 1 {
                Capsule()
                    .fill(color.opacity(0.40))
                    .frame(width: 1.5, height: groupHeight - markerCenter - 5)
                    .offset(y: markerCenter)
            }
            Circle()
                .fill(color)
                .frame(width: markerSize, height: markerSize)
                .offset(y: markerCenter - markerSize / 2)
        }
        .frame(width: trackWidth, height: groupHeight, alignment: .top)
    }

    private func dateLabel(for day: WorkspaceCalendarAgenda.Day) -> some View {
        let date = day.date.formatted(.dateTime.month(.defaultDigits).day())
        let weekday = day.date.formatted(.dateTime.weekday(.abbreviated))
        return VStack(alignment: .leading, spacing: 2) {
            Text(day.isToday ? "今天" : date)
                .font(.system(size: fontSize.points(11), weight: .semibold))
                .foregroundStyle(day.isToday ? workspaceAccent : .primary)
            Text(day.isToday ? date : weekday)
                .font(.system(size: fontSize.points(10)))
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .monospacedDigit()
        .frame(width: dateWidth, height: rowHeight, alignment: .leading)
    }

    private func eventRow(_ event: WorkspaceCalendarEvent, day: WorkspaceCalendarAgenda.Day) -> some View {
        let time = eventTime(event)
        var subtitleParts = [time]
        if let name = event.calendarName { subtitleParts.append(name) }
        if (showsProvider || event.calendarName == nil), let provider = event.sourceProvider {
            subtitleParts.append(provider.settingsTitle)
        }
        let subtitle = subtitleParts.joined(separator: " · ")
        let date = day.isToday ? "今天" : day.date.formatted(.dateTime.month().day().weekday(.wide))
        let eventColor = Color(calendarColor: event.calendarColor) ?? workspaceAccent
        return Button { onOpenEvent(event) } label: {
            HStack(spacing: rowSpacing) {
                Capsule()
                    .fill(eventColor)
                    .frame(width: colorBarWidth, height: rowHeight - 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .font(.system(size: fontSize.points(13), weight: day.isToday ? .medium : .regular))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: fontSize.points(11)))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            // Reserve the bar plus its spacing so the text keeps its original alignment.
            .padding(.leading, trackWidth + dateWidth + columnSpacing * 2 - colorBarWidth - rowSpacing)
            .padding(.trailing, 8)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看日程详情：\(event.title)")
        .accessibilityLabel("\(event.title)，\(date) \(subtitle)")
    }

    private func eventTime(_ event: WorkspaceCalendarEvent) -> String {
        if event.isAllDay { return "全天" }
        let format = Date.FormatStyle.dateTime.hour().minute()
        if event.start <= now && now < event.end {
            return "进行中 · \(event.end.formatted(format)) 结束"
        }
        return event.start.formatted(format)
    }
}
