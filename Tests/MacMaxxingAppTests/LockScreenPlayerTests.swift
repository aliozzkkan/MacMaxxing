import Foundation
@testable import MacMaxxingApp
import XCTest

final class LockScreenPlayerTests: LocalizedTestCase {
    private static let allSymbols = [
        SkyLightLoader.Symbol.mainConnectionID, SkyLightLoader.Symbol.spaceCreate,
        SkyLightLoader.Symbol.spaceSetAbsoluteLevel, SkyLightLoader.Symbol.showSpaces,
        SkyLightLoader.Symbol.spaceAddWindows, SkyLightLoader.Symbol.hideSpaces, SkyLightLoader.Symbol.spaceDestroy
    ]

    /// Gerçek bir işlev işaretçisi; yalnızca çözümleme denenir, çağrılmaz.
    private var dummy: UnsafeMutableRawPointer {
        let function: @convention(c) () -> Int32 = { 0 }
        return unsafeBitCast(function, to: UnsafeMutableRawPointer.self)
    }

    func testLoaderReturnsNilWhenAnyRequiredSymbolIsMissing() {
        let required = Self.allSymbols.prefix(5)
        for missing in required {
            let result = SkyLightLoader.load { [dummy] name in name == missing ? nil : dummy }
            XCTAssertNil(result, "\(missing) eksikken nil beklenir")
        }
        XCTAssertNil(SkyLightLoader.load { _ in nil })
    }

    func testLoaderSucceedsWithoutOptionalCleanupSymbols() throws {
        let optional: Set<String> = [SkyLightLoader.Symbol.hideSpaces, SkyLightLoader.Symbol.spaceDestroy]
        let functions = try XCTUnwrap(SkyLightLoader.load { [dummy] name in optional.contains(name) ? nil : dummy })
        XCTAssertNil(functions.hideSpaces)
        XCTAssertNil(functions.spaceDestroy)
        let full = try XCTUnwrap(SkyLightLoader.load { [dummy] _ in dummy })
        XCTAssertNotNil(full.hideSpaces)
    }

    @MainActor
    func testControllerStaysInertWhenSymbolsAreMissing() {
        let center = NotificationCenter()
        var loads = 0
        let controller = LockScreenPlayerController(
            actions: NowPlayingSurfaceActions(),
            center: center,
            loadFunctions: { loads += 1; return nil },
            screenFrame: { CGRect(x: 0, y: 0, width: 1_000, height: 700) }
        )
        var polling: [Bool] = []
        controller.onPollingNeedChanged = { polling.append($0) }
        controller.setWidgetKinds([.nowPlaying])
        controller.setEnabled(true)
        center.post(name: LockScreenPlayerController.lockedNotification, object: nil)
        XCTAssertTrue(controller.isLocked)
        controller.update(snapshot: .init(state: .playing, title: "Şarkı", artist: nil, appName: nil))
        XCTAssertEqual(loads, 1)
        center.post(name: LockScreenPlayerController.unlockedNotification, object: nil)
        controller.setEnabled(false)
        XCTAssertEqual(polling, [true, false])
        XCTAssertFalse(controller.isLocked)
    }

    @MainActor
    func testDisabledControllerIgnoresLockNotifications() {
        let center = NotificationCenter()
        let controller = LockScreenPlayerController(
            actions: NowPlayingSurfaceActions(), center: center, loadFunctions: { nil }, screenFrame: { nil }
        )
        center.post(name: LockScreenPlayerController.lockedNotification, object: nil)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(controller.wantsPolling)
    }
}
