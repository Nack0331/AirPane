import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

/// `ScreenCaptureKit` を用いて仮想ディスプレイを NV12 形式でキャプチャするクラス。
/// WebRTC へは `CVPixelBuffer` をゼロコピーに近い形で渡し、MJPEG はクライアント接続時のみ JPEG 変換を行う。
final class ScreenCapturer: NSObject, SCStreamOutput, SCStreamDelegate {
    private let config: AppConfig
    private let displayID: CGDirectDisplayID
    private let shouldPushPixelBuffer: () -> Bool
    private let onPixelBuffer: (CVPixelBuffer, Int64) -> Void
    private let shouldEncodeJPEG: () -> Bool
    private let onJPEGFrame: (Data) -> Void

    private let sampleQueue = DispatchQueue(label: "ipad-display.capture", qos: .userInteractive)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let encodingLock = NSLock()
    private var isEncodingJPEG = false
    private var lastPixelBuffer: CVPixelBuffer?
    private var lastIdlePushTime: TimeInterval = 0
    private var stream: SCStream?

    init(
        displayID: CGDirectDisplayID,
        config: AppConfig,
        shouldPushPixelBuffer: @escaping () -> Bool,
        onPixelBuffer: @escaping (CVPixelBuffer, Int64) -> Void,
        shouldEncodeJPEG: @escaping () -> Bool,
        onJPEGFrame: @escaping (Data) -> Void
    ) {
        self.displayID = displayID
        self.config = config
        self.shouldPushPixelBuffer = shouldPushPixelBuffer
        self.onPixelBuffer = onPixelBuffer
        self.shouldEncodeJPEG = shouldEncodeJPEG
        self.onJPEGFrame = onJPEGFrame
    }

    func start() async throws {
        let scDisplay = try await waitForDisplay(displayID: displayID, timeoutSeconds: 6.0)
        let filter = SCContentFilter(display: scDisplay, excludingWindows: [])

        let streamConfig = SCStreamConfiguration()
        streamConfig.width = config.hiDPI ? config.width * 2 : config.width
        streamConfig.height = config.hiDPI ? config.height * 2 : config.height
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        // NV12 は VideoToolbox H.264 エンコーダのネイティブ入力形式のため、BGRA→YUV 変換コストを省ける。
        streamConfig.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        streamConfig.showsCursor = true
        // キューを浅く（2 フレーム）保つことで、遅延蓄積よりも低遅延表示を優先する。
        streamConfig.queueDepth = 2

        let stream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
    }

    /// 仮想ディスプレイ登録直後は `SCShareableContent` への反映に時差があるため、上限時間までリトライして待機する。
    private func waitForDisplay(displayID: CGDirectDisplayID, timeoutSeconds: TimeInterval) async throws -> SCDisplay {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            if let match = content.displays.first(where: { $0.displayID == displayID }) {
                return match
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw NSError(
            domain: "ScreenCapturer",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: "Timed out waiting for virtual display (id=\(displayID)) to appear in ScreenCaptureKit. Check Screen Recording permission in System Settings."
            ]
        )
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }

        // 視聴クライアントが 0 台の間はフレーム変換・送信を完全にスキップし、CPU/GPU 負荷を抑える。
        let wantRTC = shouldPushPixelBuffer()
        let wantJPEG = shouldEncodeJPEG()
        guard wantRTC || wantJPEG else { return }

        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw) else {
            return
        }

        if status == .complete, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            lastPixelBuffer = pixelBuffer
            if wantRTC {
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                let timeNs = pts.isValid && pts.isNumeric
                    ? Int64(CMTimeGetSeconds(pts) * 1_000_000_000)
                    : Int64(DispatchTime.now().uptimeNanoseconds)
                onPixelBuffer(pixelBuffer, timeNs)
            }
            if wantJPEG {
                encodeAndEmitJPEG(pixelBuffer)
            }
        } else if status == .idle, wantRTC, let cached = lastPixelBuffer {
            // 画面が静止している間も 0.5 秒ごとに直近フレームを再送し、新規接続時の画面真っ黒（初期フレーム欠落）を防ぐ。
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastIdlePushTime >= 0.5 {
                lastIdlePushTime = now
                onPixelBuffer(cached, Int64(DispatchTime.now().uptimeNanoseconds))
            }
        }
    }

    /// 前フレームの JPEG 変換中は新規フレームを破棄し、エンコード遅延が積み上がらないようにする。
    private func encodeAndEmitJPEG(_ pixelBuffer: CVPixelBuffer) {
        encodingLock.lock()
        if isEncodingJPEG {
            encodingLock.unlock()
            return
        }
        isEncodingJPEG = true
        encodingLock.unlock()

        defer {
            encodingLock.lock()
            isEncodingJPEG = false
            encodingLock.unlock()
        }

        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let options: [CIImageRepresentationOption: Any] = [
            kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: config.jpegQuality
        ]
        guard let jpegData = ciContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options) else {
            return
        }
        onJPEGFrame(jpegData)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        fputs("[capture] stream stopped with error: \(error.localizedDescription)\n", stderr)
    }
}
