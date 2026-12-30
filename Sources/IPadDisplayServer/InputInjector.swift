import ApplicationServices
import CoreGraphics
import Foundation

/// iPad 側から WebSocket 経由で受信するタッチ/スクロール操作イベント。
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

/// iPad から送られた正規化座標（0.0〜1.0）を仮想ディスプレイの座標系へ変換し、`CGEvent` として発火する。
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

    /// macOS のアクセシビリティ権限ダイアログを表示し、現在の許可状態を返す。
    @discardableResult
    public static func requestAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public func handle(_ event: InputEvent) {
        guard enabled else { return }
        // 権限未許可のまま CGEvent を送っても macOS に無視されるため、警告を 1 度だけ出力して安全にスキップする。
        guard AXIsProcessTrusted() else {
            if !warnedAccessibility {
                warnedAccessibility = true
                fputs("[input] Accessibility permission is required for touch control. Enable it in System Settings -> Privacy & Security -> Accessibility.\n", stderr)
            }
            return
        }

        // マルチディスプレイ構成でも対象仮想ディスプレイ内に正しく反映するため、都度 bounds を取得する。
        let bounds = CGDisplayBounds(displayID)
        guard bounds.width > 0, bounds.height > 0 else { return }

        switch event.type {
        case "move", "down", "drag", "up":
            guard let x = event.x, let y = event.y else { return }
            let eventType: CGEventType
            switch event.type {
            case "move": eventType = .mouseMoved
            case "down": eventType = .leftMouseDown
            case "drag": eventType = .leftMouseDragged
            default: eventType = .leftMouseUp
            }
            postMouse(type: eventType, at: Self.mapNormalizedPoint(x: x, y: y, into: bounds))
        case "click":
            guard let x = event.x, let y = event.y else { return }
            let point = Self.mapNormalizedPoint(x: x, y: y, into: bounds)
            // 一部アプリはホバー位置を参照してクリック対象を判定するため、先に mouseMoved を送る。
            postMouse(type: .mouseMoved, at: point)
            postMouse(type: .leftMouseDown, at: point)
            postMouse(type: .leftMouseUp, at: point)
        case "scroll":
            // カーソル下のウィンドウを確実にスクロールさせるため、座標指定があれば先にポインタを移動する。
            if let x = event.x, let y = event.y {
                let point = Self.mapNormalizedPoint(x: x, y: y, into: bounds)
                postMouse(type: .mouseMoved, at: point)
            }
            let deltaY = Int32((event.dy ?? 0).rounded())
            let deltaX = Int32((event.dx ?? 0).rounded())
            guard deltaX != 0 || deltaY != 0 else { return }
            // 行単位ではなくピクセル単位にすることで、iPad の指スライド量に近い滑らかなスクロールにする。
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

    /// 範囲外の座標による隣接ディスプレイへの誤クリックを防ぐため、0.0〜1.0 にクランプしてから境界内へ写像する。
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
