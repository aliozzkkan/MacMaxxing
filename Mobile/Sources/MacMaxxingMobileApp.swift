import SwiftUI

@main
struct MacMaxxingMobileApp: App {
    var body: some Scene {
        WindowGroup {
            MobileTeleprompterView()
                .preferredColorScheme(.dark)
        }
    }
}
