import Foundation
import NotchUsageCore

@MainActor
enum TickTickModelsTests {
    static func run() {
        TestCase.run("TickTick selects overdue and today tasks") {
            selectsOverdueAndTodayTasks()
        }
        TestCase.run("TickTick excludes future and undated tasks") {
            excludesFutureAndUndatedTasks()
        }
        TestCase.run("TickTick orders overdue tasks before today tasks") {
            ordersOverdueBeforeTodayTasks()
        }
        TestCase.run("TickTick deduplicates task IDs") {
            deduplicatesTaskIDs()
        }
        TestCase.run("TickTick uses supplied calendar at midnight") {
            usesProvidedCalendarAtMidnight()
        }
        TestCase.run("TickTick shows the next three local calendar days in chronological order") {
            selectsNextThreeDays()
        }
        TestCase.run("TickTick includes a task whose date range covers today") {
            showsTasksSpanningToday()
        }
        TestCase.run("TickTick labels future all-day tasks by their actual day") {
            labelsFutureAllDayTasks()
        }
        TestCase.run("TickTick decodes API task dates") {
            try decodesAPITaskDates()
        }
    }

    private static func selectsOverdueAndTodayTasks() {
        let now = date(2026, 9, 29, 12)
        let tasks = [
            task(id: "overdue", due: date(2026, 9, 28, 23)),
            task(id: "today-start", start: date(2026, 9, 29, 9)),
            task(id: "today-due", due: date(2026, 9, 29, 18)),
            task(id: "future", due: date(2026, 9, 30, 9)),
        ]

        let selected = TickTickTaskSelection.select(tasks, now: now, calendar: calendar)

        TestCase.expectEqual(selected.map(\.id), ["overdue", "today-start", "today-due"])
    }

    private static func excludesFutureAndUndatedTasks() {
        let now = date(2026, 9, 29, 12)
        let tasks = [
            task(id: "future", start: date(2026, 9, 30, 9)),
            task(id: "undated"),
        ]

        let selected = TickTickTaskSelection.select(tasks, now: now, calendar: calendar)

        TestCase.expectEqual(selected.map(\.id), [])
    }

    private static func ordersOverdueBeforeTodayTasks() {
        let now = date(2026, 9, 29, 12)
        let tasks = [
            task(id: "today-late", due: date(2026, 9, 29, 20), sortOrder: 1),
            task(id: "overdue-recent", due: date(2026, 9, 28, 20), sortOrder: 1),
            task(id: "overdue-old", due: date(2026, 9, 27, 20), sortOrder: 1),
            task(id: "today-early", due: date(2026, 9, 29, 8), sortOrder: 1),
        ]

        let selected = TickTickTaskSelection.select(tasks, now: now, calendar: calendar)

        TestCase.expectEqual(selected.map(\.id), ["overdue-old", "overdue-recent", "today-early", "today-late"])
    }

    private static func deduplicatesTaskIDs() {
        let now = date(2026, 9, 29, 12)
        let tasks = [
            task(id: "duplicate", projectID: "project-a", due: date(2026, 9, 29, 8)),
            task(id: "duplicate", projectID: "project-b", due: date(2026, 9, 29, 9)),
        ]

        let selected = TickTickTaskSelection.select(tasks, now: now, calendar: calendar)

        TestCase.expectEqual(selected.map(\.id), ["duplicate"])
    }

    private static func usesProvidedCalendarAtMidnight() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = utc.date(from: DateComponents(year: 2026, month: 9, day: 29, hour: 0, minute: 5))!
        let justBeforeToday = utc.date(from: DateComponents(year: 2026, month: 9, day: 28, hour: 23, minute: 59))!
        let justAfterToday = utc.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 0))!
        let tasks = [
            task(id: "overdue", due: justBeforeToday),
            task(id: "future", due: justAfterToday),
        ]

        let selected = TickTickTaskSelection.select(tasks, now: now, calendar: utc)

        TestCase.expectEqual(selected.map(\.id), ["overdue"])
    }

    private static func decodesAPITaskDates() throws {
        let payload = """
        {"id":"task","projectId":"project","title":"写周报","startDate":"2026-09-29T09:30:00+0000","dueDate":"2026-09-29T18:00:00+0000","isAllDay":false,"status":0,"sortOrder":2}
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(TickTickTask.self, from: payload)

        TestCase.expectEqual(decoded.id, "task")
        TestCase.expectEqual(decoded.projectID, "project")
        TestCase.expectEqual(decoded.startDate, date(2026, 9, 29, 9).addingTimeInterval(1_800))
        TestCase.expectEqual(decoded.dueDate, date(2026, 9, 29, 18))
    }

    private static func selectsNextThreeDays() {
        let now = date(2026, 9, 29, 12)
        let tasks = [
            task(id: "after-range", due: date(2026, 10, 2, 0)),
            task(id: "last-in-range", due: date(2026, 10, 1, 23)),
            task(id: "tomorrow", start: date(2026, 9, 30, 0)),
            task(id: "today-late", due: date(2026, 9, 29, 20)),
            task(id: "today-midnight", due: date(2026, 9, 29, 0)),
            task(id: "overdue", due: date(2026, 9, 28, 23)),
            task(id: "undated"),
            task(id: "completed", due: date(2026, 9, 30, 9), status: 2),
            task(id: "due-after-range", start: date(2026, 9, 29, 8), due: date(2026, 10, 2, 10)),
        ]

        let selected = TickTickTaskSelection.select(
            tasks, now: now, calendar: calendar, range: .nextThreeDays, includesOverdue: false
        )

        TestCase.expectEqual(selected.map(\.id), [
            "today-midnight", "today-late", "tomorrow", "last-in-range", "due-after-range",
        ])
    }

    private static func showsTasksSpanningToday() {
        let now = date(2026, 12, 9, 14)
        let ongoing = task(id: "ongoing", start: date(2026, 12, 7, 14), due: date(2026, 12, 11, 15))
        let tasks = [
            task(id: "past", start: date(2026, 12, 7, 14), due: date(2026, 12, 8, 15)),
            ongoing,
            task(id: "tomorrow", start: date(2026, 12, 10, 0), due: date(2026, 12, 10, 0)),
        ]
        let state = TickTickLoadState.loaded(
            TickTickTaskSnapshot(tasks: tasks, projects: [], defaultProjectID: nil, fetchedAt: now),
            warning: nil
        )

        let todayAndOverdue = TickTickNotchPresentation.visibleTasks(
            for: state, range: .today, includesOverdue: true, now: now, calendar: calendar
        )
        let today = TickTickNotchPresentation.visibleTasks(
            for: state, range: .today, includesOverdue: false, now: now, calendar: calendar
        )
        let deadlineLabel = TickTickNotchPresentation.taskDateLabel(for: ongoing, now: now, calendar: calendar)

        TestCase.expectEqual(todayAndOverdue.map(\.id), ["past", "ongoing"])
        TestCase.expectEqual(today.map(\.id), ["ongoing"])
        TestCase.expectEqual(deadlineLabel?.hasPrefix("后天"), true)
        TestCase.expectEqual(deadlineLabel?.hasSuffix("截止"), true)
    }

    private static func labelsFutureAllDayTasks() {
        let now = date(2026, 9, 29, 12)
        let expectedLabels = ["已逾期", "今天", "明天", "后天"]
        for (offset, expected) in expectedLabels.enumerated() {
            let dueDate = calendar.date(byAdding: .day, value: offset - 1, to: calendar.startOfDay(for: now))!
            let task = TickTickTask(id: expected, projectID: "project", title: expected, dueDate: dueDate, isAllDay: true)
            TestCase.expectEqual(TickTickNotchPresentation.taskDateLabel(for: task, now: now, calendar: calendar), expected)
        }
    }

    private static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private static func task(
        id: String,
        projectID: String = "project",
        start: Date? = nil,
        due: Date? = nil,
        status: Int = 0,
        sortOrder: Int64 = 0
    ) -> TickTickTask {
        TickTickTask(
            id: id,
            projectID: projectID,
            title: id,
            startDate: start,
            dueDate: due,
            isAllDay: false,
            status: status,
            sortOrder: sortOrder
        )
    }
}
