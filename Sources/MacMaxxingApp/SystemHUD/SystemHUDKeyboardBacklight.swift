import Darwin
import Foundation
import ObjectiveC

/// Keyboard backlight level through the private CoreBrightness `KeyboardBrightnessClient`.
///
/// Everything is resolved at runtime (dlopen + Objective-C runtime) and every call is guarded:
/// a missing framework, class, selector or keyboard makes `isAvailable` false and the HUD stays
/// silent. Resolved lazily, so nothing private is touched until a keyboard-light key is seen.
final class SystemHUDKeyboardBacklight {
    private typealias GetLevel = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetLevel = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
    private typealias CopyIDs = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?

    private var client: NSObject?
    private var getLevel: GetLevel?
    private var setLevel: SetLevel?
    private var keyboardID: UInt64 = 0
    private var resolved = false

    private static let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private static let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")
    private static let idsSelector = NSSelectorFromString("copyKeyboardBacklightIDs")

    private func resolve() {
        guard !resolved else { return }
        resolved = true
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return }
        let instance = type.init()
        guard instance.responds(to: Self.getSelector), instance.responds(to: Self.idsSelector) else { return }
        let copyIDs = unsafeBitCast(instance.method(for: Self.idsSelector), to: CopyIDs.self)
        guard let raw = copyIDs(instance, Self.idsSelector)?.takeRetainedValue() as? [Any],
              let first = raw.first as? NSNumber else { return }
        keyboardID = first.uint64Value
        getLevel = unsafeBitCast(instance.method(for: Self.getSelector), to: GetLevel.self)
        if instance.responds(to: Self.setSelector) {
            setLevel = unsafeBitCast(instance.method(for: Self.setSelector), to: SetLevel.self)
        }
        client = instance
    }

    var isAvailable: Bool { resolve(); return client != nil && getLevel != nil }

    func read() -> Double? {
        resolve()
        guard let client, let getLevel else { return nil }
        let value = getLevel(client, Self.getSelector, keyboardID)
        guard value.isFinite else { return nil }
        return Double(min(1, max(0, value)))
    }

    @discardableResult
    func write(_ level: Double) -> Bool {
        resolve()
        guard let client, let setLevel else { return false }
        return setLevel(client, Self.setSelector, Float(min(1, max(0, level))), keyboardID)
    }
}
