import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reject encoded output while ImageIO writes it, before retaining an oversized
/// result. Image decoding has a separate source-byte and pixel budget.
enum BoundedImageEncoding {
    static func tiff(_ image: CGImage, maximumBytes: Int,
                     cancelled: @escaping @Sendable () -> Bool = { Task.isCancelled }) throws -> Data {
        guard maximumBytes > 0 else { throw CocoaError(.fileWriteOutOfSpace) }
        if cancelled() { throw CancellationError() }
        let output = Output(maximumBytes: maximumBytes, cancelled: cancelled)
        let retained = Unmanaged.passRetained(output)
        var callbacks = CGDataConsumerCallbacks(putBytes: { info, bytes, count in
            guard let info else { return 0 }
            return Unmanaged<Output>.fromOpaque(info).takeUnretainedValue().append(bytes, count: count)
        }, releaseConsumer: { info in
            if let info { Unmanaged<Output>.fromOpaque(info).release() }
        })
        guard let consumer = CGDataConsumer(info: retained.toOpaque(), cbks: &callbacks) else {
            retained.release()
            throw CocoaError(.fileWriteUnknown)
        }
        guard let destination = CGImageDestinationCreateWithDataConsumer(consumer, UTType.tiff.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        let completed = CGImageDestinationFinalize(destination)
        let data = try output.result()
        guard completed, !data.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        if cancelled() { throw CancellationError() }
        return data
    }

    final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private let maximumBytes: Int
        private let cancelled: @Sendable () -> Bool
        private var data = Data()
        private var failure: Error?

        init(maximumBytes: Int, cancelled: @escaping @Sendable () -> Bool) {
            self.maximumBytes = maximumBytes
            self.cancelled = cancelled
        }

        func append(_ bytes: UnsafeRawPointer, count: Int) -> Int {
            lock.withLock {
                guard failure == nil else { return 0 }
                if cancelled() { failure = CancellationError() }
                else if count < 0 || count > maximumBytes - data.count { failure = CocoaError(.fileWriteOutOfSpace) }
                if failure != nil { data.removeAll(keepingCapacity: false); return 0 }
                data.append(bytes.assumingMemoryBound(to: UInt8.self), count: count)
                return count
            }
        }

        func result() throws -> Data {
            try lock.withLock {
                if let failure { throw failure }
                return data
            }
        }
    }
}
