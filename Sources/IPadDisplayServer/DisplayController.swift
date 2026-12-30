import CoreGraphics
import Foundation

/// Owns the runtime lifecycle of the virtual display, WebRTC/MJPEG server, capturer, and input injector.
/// Shared by both CLI mode and macOS menu bar mode.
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
        let ip = NetworkAddress.localIPv4Addresses().first ?? "<your-mac-ip>"
        return "http://\(ip):\(config.port)"
    }

    var allURLs: [String] {
        let ips = NetworkAddress.localIPv4Addresses()
        if ips.isEmpty {
            return ["http://<your-mac-ip>:\(config.port)"]
        }
        return ips.map { "http://\($0):\(config.port)" }
    }

    var currentStatus: Status {
        Status(
            isRunning: isRunning,
            displayID: virtualDisplay?.displayID ?? 0,
            url: primaryURL,
            allURLs: allURLs,
            webrtcPeers: webrtcStreamer?.activePeerCount ?? 0,
            mjpegClients: server?.clientCount ?? 0,
            config: config
        )
    }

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

    func switchPreset(_ preset: DisplayPreset) async throws {
        var next = config
        next.apply(preset: preset)
        config = next
        UserDefaults.standard.set(preset.title, forKey: Self.presetDefaultsKey)
        if isRunning {
            server?.notifyPresetChanged()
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
