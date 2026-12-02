import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Ayarlar'daki canlı aktivite gruplaması ve türlerin gerçekten kendi anahtarlarına bağlı olması.
@MainActor
final class LiveActivitySettingsTests: LocalizedTestCase {
    /// Yan bilgiler hariç her tür tam olarak bir grupta anahtar alır; yeni bir tür eklenip gruba
    /// konmazsa bu test düşer.
    func testEveryKindHasExactlyOneSettingsRow() {
        let grouped = LiveActivitySettingsGroup.allCases.flatMap(\.kinds)
        XCTAssertEqual(grouped.count, Set(grouped).count, "Bir tür iki grupta")
        XCTAssertEqual(Set(grouped), Set(LiveActivityKind.allCases).subtracting([.ambient]))
    }

    func testEveryKindHasSymbolAndDescription() {
        for kind in LiveActivityKind.allCases {
            XCTAssertFalse(LiveActivityKindPresentation.symbol(for: kind).isEmpty, "\(kind)")
            XCTAssertFalse(LiveActivityKindPresentation.subtitle(for: kind).isEmpty, "\(kind)")
        }
        for group in LiveActivitySettingsGroup.allCases {
            XCTAssertFalse(group.title.isEmpty)
        }
    }

    /// Ayrı bir özelliğe bağlı türlerin özellik kimliği kayıtta gerçekten vardır.
    func testRequiredFeaturesExistInRegistry() {
        let ids = Set(FeatureRegistry.makeAll().map(\.id))
        for kind in LiveActivityKind.allCases {
            guard let id = LiveActivityKindPresentation.requiredFeatureID(for: kind) else { continue }
            XCTAssertTrue(ids.contains(id), "\(kind) → \(id)")
        }
        XCTAssertEqual(LiveActivityKindPresentation.requiredFeatureID(for: .notifications), NotchNotificationsFeature.featureID)
    }

    /// LocalSend gelen dosya onayı "İndirmeler" türündedir: AI ajanları kapalıyken de görünür.
    func testLocalSendApprovalFollowsDownloadsToggle() {
        XCTAssertEqual(LocalSendReceiveController.approvalKind, .downloads)
        let center = LiveActivityCenter()
        var kinds = Set(LiveActivityKind.allCases)
        kinds.remove(.agents)
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true, enabledLiveActivities: kinds))
        XCTAssertTrue(center.isActive(LocalSendReceiveController.approvalKind))
        kinds.remove(.downloads)
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true, enabledLiveActivities: kinds))
        XCTAssertFalse(center.isActive(LocalSendReceiveController.approvalKind))
    }

    /// Claude Code izin istekleri yalnızca ajan hapı görünebiliyorsa bekletilir.
    func testAgentApprovalsRequireVisibleAgentsPill() {
        let center = LiveActivityCenter()
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true))
        XCTAssertTrue(AgentApprovalsFeature.acceptsRequests(center: center))
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true, enabledLiveActivities: [.media]))
        XCTAssertFalse(AgentApprovalsFeature.acceptsRequests(center: center))
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: false))
        XCTAssertFalse(AgentApprovalsFeature.acceptsRequests(center: center))
    }
}
