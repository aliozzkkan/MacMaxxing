import AppKit
import Foundation
import MacMaxxingCore

enum MediaRemoteNowPlayingReader {
    private static let callbackQueue = DispatchQueue(label: L10n.tr("com.macmaxxing.mediaremote.nowplaying"))

    private typealias GetNowPlayingInfo = @convention(c) (
        DispatchQueue,
        @escaping ([String: Any]?) -> Void
    ) -> Void

    private typealias GetNowPlayingApplicationPID = @convention(c) (
        DispatchQueue,
        @escaping (Int32) -> Void
    ) -> Void

    /// Lock-protected result slot. A MediaRemote callback can still fire after the wait timed
    /// out, so it must only ever touch this heap box (kept alive by the closure), never stack state.
    private final class ResultBox<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Value?
        func set(_ value: Value?) { lock.lock(); stored = value; lock.unlock() }
        func get() -> Value? { lock.lock(); defer { lock.unlock() }; return stored }
    }

    /// Opened once and never closed: a late callback may still execute framework code after
    /// a timeout, so unloading the image would be unsafe.
    /// Immutable after the one-time `dlopen`; the handle is only passed to `dlsym`, which is thread-safe.
    nonisolated(unsafe) private static let library: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote",
        RTLD_NOW
    )

    static func read(timeoutSeconds: TimeInterval = 0.6) -> NowPlayingSnapshot? {
        guard let library else {
            return nil
        }

        guard let infoSymbol = dlsym(library, "MRMediaRemoteGetNowPlayingInfo") else {
            return nil
        }

        let getInfo = unsafeBitCast(infoSymbol, to: GetNowPlayingInfo.self)
        let group = DispatchGroup()
        let infoBox = ResultBox<[String: Any]>()

        group.enter()
        getInfo(callbackQueue) { nowPlayingInfo in
            infoBox.set(normalizedInfo(nowPlayingInfo))
            group.leave()
        }

        guard group.wait(timeout: .now() + timeoutSeconds) == .success,
              let info = infoBox.get()
        else {
            return nil
        }

        let appName = readAppName(from: library, timeoutSeconds: timeoutSeconds)
        return SystemNowPlayingParser.snapshot(info: info, appName: appName)
    }

    private static func normalizedInfo(_ info: [String: Any]?) -> [String: Any]? {
        guard let info else {
            return nil
        }

        var normalized: [String: Any] = [:]
        for (key, value) in info {
            normalized[String(describing: key)] = value
        }
        return normalized
    }

    private static func readAppName(from library: UnsafeMutableRawPointer, timeoutSeconds: TimeInterval) -> String? {
        guard let pidSymbol = dlsym(library, "MRMediaRemoteGetNowPlayingApplicationPID") else {
            return nil
        }

        let getPID = unsafeBitCast(pidSymbol, to: GetNowPlayingApplicationPID.self)
        let group = DispatchGroup()
        let pidBox = ResultBox<Int32>()

        group.enter()
        getPID(callbackQueue) { nowPlayingPID in
            pidBox.set(nowPlayingPID)
            group.leave()
        }

        guard group.wait(timeout: .now() + timeoutSeconds) == .success,
              let pid = pidBox.get(), pid > 0
        else {
            return nil
        }

        return NSRunningApplication(processIdentifier: pid)?.localizedName
    }
}
