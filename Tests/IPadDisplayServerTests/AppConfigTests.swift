import CoreGraphics
import XCTest
@testable import IPadDisplayServer

/// 設定解析、HTTP ヘッダ解析、座標変換、WebSocket プロトコル、SDP 並び替えを検証する単体テスト。
final class AppConfigTests: XCTestCase {
    func testDefaultConfigIsValid() throws {
        let config = try XCTUnwrap(AppConfig.parse(arguments: []))
        XCTAssertEqual(config.width, 1280)
        XCTAssertEqual(config.height, 960)
        XCTAssertEqual(config.fps, 60)
        XCTAssertEqual(config.bitrateKbps, 8000)
        XCTAssertEqual(config.mode, .webrtc)
        XCTAssertTrue(config.inputEnabled)
        XCTAssertFalse(config.menubar)
        XCTAssertEqual(config.port, 8080)
        XCTAssertFalse(config.hiDPI)
    }

    func testCustomArgumentsParse() throws {
        let config = try XCTUnwrap(AppConfig.parse(arguments: [
            "--menubar",
            "--no-input",
            "--mode", "mjpeg",
            "--width", "1536",
            "--height", "1152",
            "--fps", "24",
            "--bitrate", "12000",
            "--quality", "0.75",
            "--port", "9090",
            "--name", "My iPad",
            "--hidpi"
        ]))
        XCTAssertTrue(config.menubar)
        XCTAssertFalse(config.inputEnabled)
        XCTAssertEqual(config.mode, .mjpeg)
        XCTAssertEqual(config.width, 1536)
        XCTAssertEqual(config.height, 1152)
        XCTAssertEqual(config.fps, 24)
        XCTAssertEqual(config.bitrateKbps, 12000)
        XCTAssertEqual(config.jpegQuality, 0.75, accuracy: 0.001)
        XCTAssertEqual(config.port, 9090)
        XCTAssertEqual(config.displayName, "My iPad")
        XCTAssertTrue(config.hiDPI)
    }

    func testHelpReturnsNil() throws {
        XCTAssertNil(try AppConfig.parse(arguments: ["--help"]))
        XCTAssertNil(try AppConfig.parse(arguments: ["-h"]))
    }

    func testInvalidValuesThrow() {
        XCTAssertThrowsError(try AppConfig.parse(arguments: ["--fps", "120"]))
        XCTAssertThrowsError(try AppConfig.parse(arguments: ["--bitrate", "100"]))
        XCTAssertThrowsError(try AppConfig.parse(arguments: ["--mode", "rtmp"]))
        XCTAssertThrowsError(try AppConfig.parse(arguments: ["--quality", "1.5"]))
        XCTAssertThrowsError(try AppConfig.parse(arguments: ["--port", "70000"]))
        XCTAssertThrowsError(try AppConfig.parse(arguments: ["--unknown"]))
    }

    func testHTTPHeaderHelpers() {
        let request = "POST /offer?v=1 HTTP/1.1\r\nHost: 192.168.0.10:8080\r\nContent-Length: 1420\r\n\r\n"
        XCTAssertEqual(MJPEGServer.extractMethod(from: request), "POST")
        XCTAssertEqual(MJPEGServer.extractPath(from: request), "/offer")
        XCTAssertEqual(MJPEGServer.extractContentLength(from: request), 1420)
    }

    func testNormalizedPointMappingClampsToDisplayBounds() {
        let bounds = CGRect(x: 1920, y: 100, width: 1280, height: 960)
        let center = InputInjector.mapNormalizedPoint(x: 0.5, y: 0.5, into: bounds)
        XCTAssertEqual(center, CGPoint(x: 2560, y: 580))

        let clamped = InputInjector.mapNormalizedPoint(x: -0.2, y: 1.5, into: bounds)
        XCTAssertEqual(clamped, CGPoint(x: 1920, y: 1060))
    }

    func testWebSocketAcceptKeyMatchesRFC6455Example() {
        // RFC 6455 Section 1.3 に記載された公式テストベクタと完全一致することを検証する。
        let accept = WebSocketProtocol.acceptKey(for: "dGhlIHNhbXBsZSBub25jZQ==")
        XCTAssertEqual(accept, "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    }

    func testWebSocketDecodeMaskedTextFrame() {
        let message = Array("{\"type\":\"click\"}".utf8)
        let mask: [UInt8] = [0x37, 0xFA, 0x21, 0x3D]
        var frame = Data([0x81, UInt8(0x80 | message.count)])
        frame.append(contentsOf: mask)
        for (i, byte) in message.enumerated() {
            frame.append(byte ^ mask[i % 4])
        }
        let decoded = WebSocketProtocol.decodeFrame(from: frame)
        XCTAssertEqual(decoded?.opcode, 0x1)
        XCTAssertEqual(String(data: decoded?.payload ?? Data(), encoding: .utf8), "{\"type\":\"click\"}")
        XCTAssertEqual(decoded?.totalLength, frame.count)
    }

    func testPrioritizeH264MovesH264PayloadsFirst() {
        let sdp = [
            "v=0",
            "m=video 9 UDP/TLS/RTP/SAVPF 96 98 102",
            "a=rtpmap:96 VP8/90000",
            "a=rtpmap:98 VP9/90000",
            "a=rtpmap:102 H264/90000",
            ""
        ].joined(separator: "\r\n")
        let result = WebRTCStreamer.prioritizeH264(inSDP: sdp)
        XCTAssertTrue(result.contains("m=video 9 UDP/TLS/RTP/SAVPF 102 96 98"))
    }

    func testWebSocketEncodeTextFrameRoundTrip() {
        let encoded = WebSocketProtocol.encodeTextFrame("{\"type\":\"reload\"}")
        let decoded = WebSocketProtocol.decodeFrame(from: encoded)
        XCTAssertEqual(decoded?.opcode, 0x1)
        XCTAssertEqual(String(data: decoded?.payload ?? Data(), encoding: .utf8), "{\"type\":\"reload\"}")
        XCTAssertEqual(decoded?.totalLength, encoded.count)
    }
}
