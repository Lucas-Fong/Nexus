import Foundation
import NotchUsageCore

@MainActor
enum TickTickNotchPresentationTests {
    static func run() {
        TestCase.run("background TickTick refresh does not add a temporary card row") {
            backgroundRefreshDoesNotAddTemporaryCardRow()
        }
    }

    private static func backgroundRefreshDoesNotAddTemporaryCardRow() {
        let snapshot = TickTickTaskSnapshot(
            tasks: [],
            projects: [],
            defaultProjectID: nil,
            fetchedAt: .now
        )

        let refreshing = TickTickLoadState.loading(snapshot)
        let loaded = TickTickLoadState.loaded(snapshot, warning: nil)
        let preferences = PopupWorkspacePreferences(workBuddyStatusEnabled: false)

        TestCase.expectNil(TickTickNotchPresentation.secondaryMessage(for: refreshing))
        TestCase.expectEqual(
            NotchCardLayout.resolve(
                preferences: preferences,
                taskCount: refreshing.snapshot?.tasks.count ?? 0,
                hasTickTickMessage: TickTickNotchPresentation.secondaryMessage(for: refreshing) != nil,
                showsTickTickContent: TickTickNotchPresentation.showsTaskContent(for: refreshing)
            ).cardHeight,
            NotchCardLayout.resolve(
                preferences: preferences,
                taskCount: loaded.snapshot?.tasks.count ?? 0,
                hasTickTickMessage: TickTickNotchPresentation.secondaryMessage(for: loaded) != nil,
                showsTickTickContent: TickTickNotchPresentation.showsTaskContent(for: loaded)
            ).cardHeight
        )
    }
}
