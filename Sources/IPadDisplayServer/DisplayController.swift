import CoreGraphics
import Foundation

/// 仮想ディスプレイ・WebRTC/MJPEG サーバー・キャプチャ・入力注入のライフサイクルを一元管理する。
/// CLI モードとメニューバー常駐モードの双方から共通利用される。
final class DisplayController {
    struct Status {
        let isRunning: Bool
        let displayID: CGDirectDisplayID
        let url: String
        let allURLs: [String]
        let webrtcPeers: Int
        let mjpegClients: Int
        let config: AppConfig
    }

    private(set) var config: AppConfig
    private var virtualDisplay: VirtualDisplay?
    private var webrtcStreamer: WebRTCStreamer?
    private var server: MJPEGServer?
    private var capturer: ScreenCapturer?
    private var inputInjector: InputInjector?

    var onStatusChange: ((Status) -> Void)?
    private(set) var isRunning = false

    /// メニューバーで選択した解像度プリセットを次回起動時に復元するための `UserDefaults` キー。
    private static let presetDefaultsKey = "selectedPresetTitle"

    init(config: AppConfig, restoreSavedPreset: Bool = false) {
        var resolved = config
        if restoreSavedPreset,
           let savedTitle = UserDefaults.standard.string(forKey: Self.presetDefaultsKey),
           let preset = DisplayPreset.all.first(where: { $0.title == savedTitle }) {
            resolved.apply(preset: preset)
        }
        self.config = resolved
    }

    var primaryURL: String {
        allURLs[0]
    }

    var allURLs: [String] {
        let ips = NetworkAddress.localIPv4Addresses()
        if ips.isEmpty {
            return ["http://<your-mac-ip>:\(config.port)"]
        }
        return ips.map { "http://\($0):\(config.port)" }
    }

    var currentStatus: Status {
        let urls = allURLs
        return Status(
            isRunning: isRunning,
            displayID: virtualDisplay?.displayID ?? 0,
            url: urls[0],
            allURLs: urls,
            webrtcPeers: webrtcStreamer?.activePeerCount ?? 0,
            mjpegClients: server?.clientCount ?? 0,
            config: config
        )
    }

    /// 仮想ディスプレイ → WebRTC → 入力注入 → HTTP/WS サーバー → キャプチャの順で起動する。
    /// キャプチャ開始前にサーバーと WebRTC を待機状態にすることで、接続直後の取りこぼしを防ぐ。
    func start() async throws {
        if isRunning {
            await stop()
        }

        let display = try VirtualDisplay(config: config)
        virtualDisplay = display
        print("[display] created '\(config.displayName)' (id=\(display.displayID), \(config.width)x\(config.height)@\(config.fps)fps, hiDPI=\(config.hiDPI))")

        let streamer = WebRTCStreamer(config: config)
        webrtcStreamer = streamer
        print("[webrtc] H.264 streamer ready (maxBitrate=\(config.bitrateKbps)kbps)")

        let injector = InputInjector(displayID: display.displayID, enabled: config.inputEnabled)
        inputInjector = injector
        if config.inputEnabled {
            let trusted = injector.isAccessibilityTrusted
            print("[input] touch control enabled (accessibility trusted: \(trusted))")
        } else {
            print("[input] touch control disabled")
        }

        let httpServer = MJPEGServer(
            config: config,
            displayID: display.displayID,
            webrtcPeerCountProvider: { streamer.activePeerCount },
            offerHandler: { offerSDP in
                try await streamer.handleOffer(sdp: offerSDP)
            },
            inputHandler: { event in
                injector.handle(event)
            }
        )
        try httpServer.start()
        server = httpServer

        print("[server] listening on port \(config.port) (default mode: \(config.mode.rawValue))")
        for url in allURLs {
            print("[server] open \(url) in iPad Safari")
        }

        let screenCapturer = ScreenCapturer(
            displayID: display.displayID,
            config: config,
            shouldPushPixelBuffer: { streamer.hasActivePeer },
            onPixelBuffer: { pixelBuffer, timeNs in
                streamer.push(pixelBuffer: pixelBuffer, timeStampNs: timeNs)
            },
            shouldEncodeJPEG: { httpServer.hasClients },
            onJPEGFrame: { jpegData in
                httpServer.broadcast(jpegData: jpegData)
            }
        )
        capturer = screenCapturer
        try await screenCapturer.start()
        isRunning = true
        print("[capture] ScreenCaptureKit started (NV12).")
        emitStatus()
    }

    func stop() async {
        isRunning = false
        await capturer?.stop()
        capturer = nil
        webrtcStreamer?.stop()
        webrtcStreamer = nil
        server?.stop()
        server = nil
        virtualDisplay?.invalidate()
        virtualDisplay = nil
        inputInjector = nil
        emitStatus()
    }

    /// 解像度プリセットを保存・適用し、稼働中であれば iPad 側へ再読み込みを通知してから再起動する。
    func switchPreset(_ preset: DisplayPreset) async throws {
        var next = config
        next.apply(preset: preset)
        config = next
        UserDefaults.standard.set(preset.title, forKey: Self.presetDefaultsKey)
        if isRunning {
            server?.notifyPresetChanged()
            // WebSocket の reload 通知が iPad 側へ届く猶予を確保してからサーバーを再起動する。
            try await Task.sleep(nanoseconds: 150_000_000)
            try await start()
        } else {
            emitStatus()
        }
    }

    private func emitStatus() {
        let status = currentStatus
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChange?(status)
        }
    }
}
