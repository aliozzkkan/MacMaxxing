import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// Thin wrappers over Accessibility and the window server. Everything that decides something
// lives in ElementCaptureGeometry.swift; this file only reads the live system.

/// One Accessibility element. Frames are in global CG space (top-left origin), like the window list.
struct AXElementNode: AccessibilityElementNode, @unchecked Sendable {
    let element: AXUIElement
    static let timeout: Float = 0.25

    var frame: CGRect? {
        var rawPosition: CFTypeRef?
        var rawSize: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &rawPosition) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &rawSize) == .success,
              let rawPosition, let rawSize,
              CFGetTypeID(rawPosition) == AXValueGetTypeID(), CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPosition as! AXValue, .cgPoint, &point), // swiftlint:disable:this force_cast
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size) else { return nil } // swiftlint:disable:this force_cast
        return CGRect(origin: point, size: size)
    }

    var role: String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &raw) == .success else { return nil }
        return raw as? String
    }

    func parentNode() -> AXElementNode? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let parent = raw as! AXUIElement // swiftlint:disable:this force_cast
        AXUIElementSetMessagingTimeout(parent, Self.timeout)
        return AXElementNode(element: parent)
    }

    /// The element under `point`. The overlay itself would answer a system-wide query, so the
    /// query goes to the application that owns the window under the pointer instead.
    static func element(at point: CGPoint, windows: [[String: Any]], ownPID: Int32) -> AXElementNode? {
        let owner = windows.compactMap { entry -> Int32? in
            guard let pid = (entry["kCGWindowOwnerPID"] as? NSNumber)?.int32Value, pid != ownPID,
                  (entry["kCGWindowLayer"] as? NSNumber)?.intValue ?? 0 >= 0,
                  ((entry["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? 1) > 0.01,
                  let bounds = entry["kCGWindowBounds"] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue, let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let w = (bounds["Width"] as? NSNumber)?.doubleValue, let h = (bounds["Height"] as? NSNumber)?.doubleValue,
                  CGRect(x: x, y: y, width: w, height: h).contains(point) else { return nil }
            return pid
        }.first
        var found: AXUIElement?
        if let owner {
            let application = AXUIElementCreateApplication(owner)
            AXUIElementSetMessagingTimeout(application, timeout)
            AXUIElementCopyElementAtPosition(application, Float(point.x), Float(point.y), &found)
        }
        if found == nil {
            let systemWide = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(systemWide, timeout)
            AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &found)
        }
        guard let found else { return nil }
        AXUIElementSetMessagingTimeout(found, timeout)
        return AXElementNode(element: found)
    }
}

enum CaptureSystem {
    static var ownPID: Int32 { ProcessInfo.processInfo.processIdentifier }
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// On-screen windows, front to back, without desktop elements.
    static func windowList() -> [[String: Any]] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        return (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
    }

    static func displays() -> [CaptureDisplay] {
        let height = primaryHeight
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return CaptureDisplay(id: number.uint32Value,
                                  frame: CaptureGeometry.flip(screen.frame, primaryHeight: height),
                                  scale: screen.backingScaleFactor)
        }
    }

    /// Mouse position in global CG space.
    static func pointerLocation() -> CGPoint {
        CaptureGeometry.flip(NSEvent.mouseLocation, primaryHeight: primaryHeight)
    }

    /// Never prompts.
    static var hasScreenAccess: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks the system the first time a capture is performed; reports the resulting state.
    static func requestScreenAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        return CGRequestScreenCaptureAccess()
    }
}
