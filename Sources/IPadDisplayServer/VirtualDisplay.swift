import CGVirtualDisplayBridge
import CoreGraphics
import Foundation

final class VirtualDisplay {
    private let bridge: VirtualDisplayBridge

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

    func invalidate() {
        bridge.invalidate()
    }

    deinit {
        invalidate()
    }
}
