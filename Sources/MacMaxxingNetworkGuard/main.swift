import Foundation
import NetworkExtension

// The Network Guard system extension: the providers are named in its Info.plist.
GuardXPCServer.start()
autoreleasepool {
    NEProvider.startSystemExtensionMode()
}
dispatchMain()
