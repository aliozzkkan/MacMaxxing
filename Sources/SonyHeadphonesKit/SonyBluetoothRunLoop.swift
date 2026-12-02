import Foundation
import MacMaxxingCore

/// Keeps IOBluetooth objects and their callbacks on one long-lived run loop.
/// Tahoe's RFCOMM implementation is unreliable when synchronous opens are made
/// from a short-lived GCD worker without a run loop.
final class SonyBluetoothRunLoop: @unchecked Sendable { // Immutable after init; work is forwarded to one dedicated run-loop thread.
    static let shared = SonyBluetoothRunLoop()

    private final class WorkItem: NSObject {
        let action: () -> Void

        init(_ action: @escaping () -> Void) {
            self.action = action
        }
    }

    private final class Runner: NSObject {
        @objc func execute(_ item: WorkItem) {
            item.action()
        }
    }

    private let markerKey = "com.local.MacMaxxing.SonyBluetoothRunLoop"
    private let runner = Runner()
    private let thread: Thread

    private init() {
        let ready = BlockingLatch()
        let markerKey = markerKey
        thread = Thread {
            Thread.current.threadDictionary[markerKey] = true
            let runLoop = RunLoop.current
            let keepAlivePort = Port()
            runLoop.add(keepAlivePort, forMode: .default)
            ready.signal()
            while !Thread.current.isCancelled {
                autoreleasepool {
                    _ = runLoop.run(mode: .default, before: .distantFuture)
                }
            }
        }
        thread.name = "MacMaxxing.SonyBluetooth"
        thread.qualityOfService = .userInitiated
        thread.start()
        ready.wait()
    }

    var isCurrent: Bool {
        Thread.current.threadDictionary[markerKey] as? Bool == true
    }

    func async(_ action: @escaping () -> Void) {
        if isCurrent {
            action()
            return
        }
        runner.perform(
            #selector(Runner.execute(_:)),
            on: thread,
            with: WorkItem(action),
            waitUntilDone: false,
            modes: [RunLoop.Mode.default.rawValue]
        )
    }
}
