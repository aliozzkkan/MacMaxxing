import Foundation

/// The default input device as far as muting is concerned. The system implementation lives in `CallSystem.swift`.
@MainActor
protocol CallInputDevice: AnyObject {
    /// The device exposes a settable input mute switch.
    var supportsMute: Bool { get }
    func isMuted() -> Bool?
    func setMuted(_ muted: Bool) -> Bool
    func volume() -> Double?
    func setVolume(_ volume: Double) -> Bool
}

/// System-level microphone mute: the mute property when the device has one, otherwise input volume 0 with the
/// previous volume restored. Remembers whether *we* muted so a call end only undoes our own change.
@MainActor
final class MicMuteController: ObservableObject {
    static let silentThreshold = 0.001
    static let fallbackRestoreVolume = 0.8

    @Published private(set) var isMuted = false
    @Published private(set) var canMute = false
    private(set) var mutedByUs = false
    private var savedVolume: Double?
    private let deviceProvider: () -> CallInputDevice?

    init(deviceProvider: @escaping () -> CallInputDevice?) {
        self.deviceProvider = deviceProvider
        refresh()
    }

    /// Re-reads the real device state; the card button always shows what the system says.
    func refresh() {
        guard let device = deviceProvider() else {
            canMute = false
            isMuted = false
            mutedByUs = false
            savedVolume = nil
            return
        }
        canMute = device.supportsMute || device.volume() != nil
        if device.supportsMute, let muted = device.isMuted() {
            isMuted = muted
        } else {
            isMuted = (device.volume() ?? 1) <= Self.silentThreshold
        }
        if !isMuted { mutedByUs = false; savedVolume = nil }
    }

    @discardableResult
    func toggle() -> Bool {
        refresh()
        return isMuted ? unmute() : mute()
    }

    @discardableResult
    func mute() -> Bool {
        guard let device = deviceProvider() else { return false }
        refresh()
        if isMuted { return true }
        if device.supportsMute {
            guard device.setMuted(true) else { return false }
            savedVolume = nil
        } else {
            guard let current = device.volume(), device.setVolume(0) else { return false }
            savedVolume = current
        }
        mutedByUs = true
        refresh()
        return true
    }

    @discardableResult
    func unmute() -> Bool {
        guard let device = deviceProvider() else { return false }
        refresh()
        guard isMuted else { return true }
        if device.supportsMute {
            guard device.setMuted(false) else { return false }
        } else {
            guard device.setVolume(savedVolume ?? Self.fallbackRestoreVolume) else { return false }
        }
        mutedByUs = false
        savedVolume = nil
        refresh()
        return true
    }

    /// Call ended: only undo a mute that we applied.
    func unmuteIfWeMuted() {
        guard mutedByUs else { return }
        unmute()
    }
}
