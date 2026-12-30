import ApplicationServices
import CoreGraphics
import Foundation

public struct InputEvent: Decodable, Equatable {
    public let type: String
    public let x: Double?
    public let y: Double?
    public let dx: Double?
    public let dy: Double?

    public init(type: String, x: Double? = nil, y: Double? = nil, dx: Double? = nil, dy: Double? = nil) {
        self.type = type
        self.x = x
        self.y = y
        self.dx = dx
        self.dy = dy
    }
}

/// Translates normalized iPad touch events (0...1) into macOS CGEvents on the virtual display.
public final class InputInjector {
    private let displayID: CGDirectDisplayID
    private let enabled: Bool
    private var warnedAccessibility = false

    public init(displayID: CGDirectDisplayID, enabled: Bool) {
        self.displayID = displayID
        self.enabled = enabled
    }

    public var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public static func requestAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public func handle(_ event: InputEvent) {
        guard enabled else { return }
        guard AXIsProcessTrusted() else {
            if !warnedAccessibility {
                warnedAccessibility = true
                fputs("[input] Accessibility permission is required for touch control. Enable it in System Settings -> Privacy & Security -> Accessibility.\n", stderr)
            }
            return
        }

        let bounds = CGDisplayBounds(displayID)
        guard bounds.width > 0, bounds.height > 0 else { return }

        switch event.type {
        case "move":
            guard let x = event.x, let y = event.y else { return }
            let point = Self.mapNormalizedPoint(x: x, y: y, into: bounds)
            postMouse(type: .mouseMoved, at: point)
        case "down":
            guard let x = event.x, let y = event.y else { return }
            let point = Self.mapNormalizedPoint(x: x, y: y, into: bounds)
            postMouse(type: .leftMouseDown, at: point)
        case "drag":
            guard let x = event.x, let y = event.y else { return }
            let point = Self.mapNormalizedPoint(x: x, y: y, into: bounds)
            postMouse(type: .leftMouseDragged, at: point)
        case "up":
            guard let x = event.x, let y = event.y else { return }
            let point = Self.mapNormalizedPoint(x: x, y: y, into: bounds)
            postMouse(type: .leftMouseUp, at: point)
        case "click":
            guard let x = event.x, let y = event.y else { return }
            let point = Self.mapNormalizedPoint(x: x, y: y, into: bounds)
            postMouse(type: .mouseMoved, at: point)
            postMouse(type: .leftMouseDown, at: point)
            postMouse(type: .leftMouseUp, at: point)
        case "scroll":
            if let x = event.x, let y = event.y {
                let point = Self.mapNormalizedPoint(x: x, y: y, into: bounds)
                postMouse(type: .mouseMoved, at: point)
            }
            let deltaY = Int32((event.dy ?? 0).rounded())
            let deltaX = Int32((event.dx ?? 0).rounded())
            guard deltaX != 0 || deltaY != 0 else { return }
            if let scrollEvent = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 2,
                wheel1: deltaY,
                wheel2: deltaX,
                wheel3: 0
            ) {
                scrollEvent.post(tap: .cghidEventTap)
            }
        default:
            break
        }
    }

    public static func mapNormalizedPoint(x: Double, y: Double, into bounds: CGRect) -> CGPoint {
        let clampedX = min(max(x, 0.0), 1.0)
        let clampedY = min(max(y, 0.0), 1.0)
        return CGPoint(
            x: bounds.origin.x + clampedX * bounds.width,
            y: bounds.origin.y + clampedY * bounds.height
        )
    }

    private func postMouse(type: CGEventType, at point: CGPoint) {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else {
            return
        }
        event.post(tap: .cghidEventTap)
    }
}
