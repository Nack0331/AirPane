import CGVirtualDisplayBridge
import CoreGraphics
import Foundation

/// Objective-C の `VirtualDisplayBridge` を Swift 側で安全に扱うためのラッパー。
/// インスタンス破棄時（`deinit`）に確実に仮想ディスプレイを解放し、ゴースト画面の残存を防ぐ。
final class VirtualDisplay {
    private let bridge: VirtualDisplayBridge

    /// macOS WindowServer が割り当てたディスプレイ ID（ScreenCaptureKit や CGEvent の指定に使用）。
    var displayID: CGDirectDisplayID { bridge.displayID }
    var width: Int { Int(bridge.width) }
    var height: Int { Int(bridge.height) }

    init(config: AppConfig) throws {
        self.bridge = try VirtualDisplayBridge(
            name: config.displayName,
            width: UInt(config.width),
            height: UInt(config.height),
            refreshRate: Double(config.fps),
            hiDPI: config.hiDPI
        )
    }

    /// 仮想ディスプレイを WindowServer から即座に削除する（複数回呼び出し可能）。
    func invalidate() {
        bridge.invalidate()
    }

    deinit {
        invalidate()
    }
}
