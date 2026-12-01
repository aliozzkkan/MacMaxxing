import Combine
import Foundation
import MacMaxxingCore

/// The app's view of the signed revocation list. The catalog client feeds it (`update`); the package host
/// and the installer ask it. Passing `nil` means "no list is known" and clears every revocation: the
/// client keeps the last good list on network errors, so it only passes `nil` when it has none.
@MainActor
final class WidgetRevocationGate {
    private var list: WidgetRevocationList?
    private let subject = PassthroughSubject<Void, Never>()

    /// Fires after an update that changed the list.
    var changes: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    func update(_ list: WidgetRevocationList?) {
        guard list != self.list else { return }
        self.list = list
        subject.send()
    }

    func revocation(for id: WidgetPackageID, version: String) -> WidgetRevocation? {
        list?.revocation(for: id, version: version)
    }
}
