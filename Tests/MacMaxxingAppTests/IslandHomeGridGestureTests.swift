import SwiftUI
import XCTest
@testable import MacMaxxingApp

/// Ana karonun sürükleme jesti yalnızca düzenlemede açılır. Normal modda karo içeriğinin kendi
/// jestleri (widget düğmeleri, başlığa tıklayınca detay) çalışmaya devam etmelidir; `GestureMask.none`
/// alt görünümlerin jestlerini de kapattığı için orada kullanılamaz.
final class IslandHomeGridGestureTests: XCTestCase {
    func testDragMaskLeavesTileButtonsActiveOutsideEditing() {
        XCTAssertEqual(IslandHomeGridView.dragGestureMask(editing: false), .subviews)
    }

    func testDragMaskEnablesDragWhileEditing() {
        XCTAssertEqual(IslandHomeGridView.dragGestureMask(editing: true), .all)
    }
}
