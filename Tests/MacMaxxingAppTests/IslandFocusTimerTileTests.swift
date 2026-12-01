import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

private final class MemoryFocusStore: FocusSessionStoring, @unchecked Sendable {
    func load() -> [FocusSessionRecord] { [] }
    func save(_ records: [FocusSessionRecord]) {}
}

@MainActor
final class IslandFocusTimerTileTests: LocalizedTestCase {
    private func makeService() -> FocusTimerService {
        FocusTimerService(
            now: { Date(timeIntervalSince1970: 1_000_000) },
            store: MemoryFocusStore(),
            loadConfig: { nil },
            saveConfig: { _ in },
            postActivity: { _ in },
            endActivity: { _ in },
            notify: { _, _ in },
            schedulesTicker: false
        )
    }

    func testPrimaryStartsPausesResumesAndStopResets() {
        let service = makeService()
        let model = IslandFocusTimerTileModel(service: service)
        XCTAssertEqual(model.snapshot.runState, .idle)
        model.primary()
        XCTAssertEqual(model.snapshot.runState, .running)
        model.primary()
        XCTAssertEqual(model.snapshot.runState, .paused)
        model.primary()
        XCTAssertEqual(model.snapshot.runState, .running)
        model.stop()
        XCTAssertEqual(model.snapshot.runState, .idle)
        XCTAssertEqual(model.snapshot.phase, .focus)
    }

    func testPresetStartsFocusOfThatLength() {
        let model = IslandFocusTimerTileModel(service: makeService())
        model.start(minutes: 50)
        XCTAssertEqual(model.snapshot.totalSeconds, 3000)
        XCTAssertEqual(model.snapshot.runState, .running)
    }

    func testObserverRefreshesSnapshotAndDetaches() {
        let service = makeService()
        let model = IslandFocusTimerTileModel(service: service)
        model.attach()
        service.start(minutes: 25)
        XCTAssertEqual(model.snapshot.runState, .running)
        model.detach()
        service.pause()
        XCTAssertEqual(model.snapshot.runState, .running, "ayrılınca güncellenmez")
    }

    func testTimeText() {
        XCTAssertEqual(IslandFocusTimerTileModel.timeText(1500), "25:00")
        XCTAssertEqual(IslandFocusTimerTileModel.timeText(65), "01:05")
        XCTAssertEqual(IslandFocusTimerTileModel.timeText(3725), "1:02:05")
        XCTAssertEqual(IslandFocusTimerTileModel.timeText(-3), "00:00")
    }
}
