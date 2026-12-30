import CoreVideo
import Foundation
import WebRTC

/// macOS VideoToolbox の H.264 エンコードを使って `CVPixelBuffer` を WebRTC 配信するクラス。
/// Safari 側との接続手順を単純化・安定化するため、HTTP `POST /offer` による Vanilla ICE（非 trickle）を採用している。
final class WebRTCStreamer {
    private let config: AppConfig
    private let factory: RTCPeerConnectionFactory
    private let videoSource: RTCVideoSource
    private let videoTrack: RTCVideoTrack
    private let dummyCapturer: RTCVideoCapturer

    private let lock = NSLock()
    private var peers: [ObjectIdentifier: PeerSession] = [:]

    var hasActivePeer: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !peers.isEmpty
    }

    var activePeerCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return peers.count
    }

    init(config: AppConfig) {
        self.config = config
        RTCInitializeSSL()

        let encoderFactory = H264PreferredEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        let factory = RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
        self.factory = factory

        let videoSource = factory.videoSource(forScreenCast: true)
        let outputWidth = Int32(config.hiDPI ? config.width * 2 : config.width)
        let outputHeight = Int32(config.hiDPI ? config.height * 2 : config.height)
        videoSource.adaptOutputFormat(toWidth: outputWidth, height: outputHeight, fps: Int32(config.fps))
        self.videoSource = videoSource

        self.videoTrack = factory.videoTrack(with: videoSource, trackId: "screen0")
        self.dummyCapturer = RTCVideoCapturer(delegate: videoSource)
    }

    /// キャプチャしたフレームを WebRTC の `RTCVideoSource` へ投入する（ピア 0 台時は何もしない）。
    func push(pixelBuffer: CVPixelBuffer, timeStampNs: Int64) {
        guard hasActivePeer else { return }
        let rtcBuffer = RTCCVPixelBuffer(pixelBuffer: pixelBuffer)
        let frame = RTCVideoFrame(buffer: rtcBuffer, rotation: ._0, timeStampNs: timeStampNs)
        videoSource.capturer(dummyCapturer, didCapture: frame)
    }

    func handleOffer(sdp: String) async throws -> String {
        // 再接続時に古いセッションが残らないよう、新規接続時は既存ピアを閉じて常に最新 1 本のみ保持する。
        stop()

        let rtcConfig = RTCConfiguration()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.iceServers = []
        rtcConfig.continualGatheringPolicy = .gatherOnce
        rtcConfig.candidateNetworkPolicy = .all

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peerConnection = factory.peerConnection(with: rtcConfig, constraints: constraints, delegate: nil) else {
            throw NSError(
                domain: "WebRTCStreamer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to create RTCPeerConnection."]
            )
        }

        let session = PeerSession(peerConnection: peerConnection) { [weak self] id, reason in
            self?.removePeer(id: id, reason: reason)
        }
        peerConnection.delegate = session

        let id = ObjectIdentifier(session)
        let count = registerPeer(id: id, session: session)
        print("[webrtc] peer added (active: \(count))")

        do {
            // ブラウザ側 Offer の transceiver 方向（recvonly）と整合させるため、先に RemoteDescription を適用する。
            let offer = RTCSessionDescription(type: .offer, sdp: sdp)
            try await session.setRemoteDescription(offer)

            guard let sender = peerConnection.add(videoTrack, streamIds: ["screen-stream"]) else {
                throw NSError(
                    domain: "WebRTCStreamer",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "Failed to add video track to RTCPeerConnection."]
                )
            }
            configureSenderParameters(sender)

            let answer = try await session.createAnswer()
            let h264AnswerSDP = Self.prioritizeH264(inSDP: answer.sdp)
            let localAnswer = RTCSessionDescription(type: .answer, sdp: h264AnswerSDP)
            try await session.setLocalDescription(localAnswer)

            // Vanilla ICE のため、Candidate を SDP に含めて返却できるよう収集完了（またはタイムアウト）を待つ。
            await session.waitForICEGatheringComplete(timeoutSeconds: 1.5)

            guard let finalSDP = peerConnection.localDescription?.sdp else {
                throw NSError(
                    domain: "WebRTCStreamer",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "Missing local SDP after ICE gathering."]
                )
            }
            return finalSDP
        } catch {
            removePeer(id: id, reason: "negotiation failed: \(error.localizedDescription)")
            session.close()
            throw error
        }
    }

    func stop() {
        lock.lock()
        let activeSessions = Array(peers.values)
        peers.removeAll()
        lock.unlock()

        for session in activeSessions {
            session.close()
        }
    }

    private func registerPeer(id: ObjectIdentifier, session: PeerSession) -> Int {
        lock.lock()
        defer { lock.unlock() }
        peers[id] = session
        return peers.count
    }

    private func removePeer(id: ObjectIdentifier, reason: String) {
        lock.lock()
        guard peers.removeValue(forKey: id) != nil else {
            lock.unlock()
            return
        }
        let remaining = peers.count
        lock.unlock()
        print("[webrtc] peer removed (\(reason), active: \(remaining))")
    }

    /// テキストや UI の可読性を維持するため、`maintainResolution` を指定して解像度低下よりも FPS 調整を優先する。
    private func configureSenderParameters(_ sender: RTCRtpSender) {
        let params = sender.parameters
        if let encoding = params.encodings.first {
            encoding.maxBitrateBps = NSNumber(value: config.bitrateKbps * 1000)
            encoding.minBitrateBps = NSNumber(value: min(1_500_000, config.bitrateKbps * 500))
            encoding.maxFramerate = NSNumber(value: config.fps)
            encoding.scaleResolutionDownBy = 1.0
        }
        params.degradationPreference = NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
        sender.parameters = params
    }

    /// 旧 iPad のハードウェアデコードを活用するため、`m=video` 行のペイロード番号を H.264 優先に並び替える。
    static func prioritizeH264(inSDP sdp: String) -> String {
        let lines = sdp.components(separatedBy: "\r\n")
        var h264Payloads = Set<String>()
        for line in lines where line.hasPrefix("a=rtpmap:") && line.uppercased().contains(" H264/") {
            let afterPrefix = line.dropFirst("a=rtpmap:".count)
            if let pt = afterPrefix.split(separator: " ").first {
                h264Payloads.insert(String(pt))
            }
        }
        guard !h264Payloads.isEmpty else { return sdp }

        var output: [String] = []
        output.reserveCapacity(lines.count)
        for line in lines {
            if line.hasPrefix("m=video ") {
                let parts = line.split(separator: " ").map(String.init)
                if parts.count > 3 {
                    let header = parts[0..<3]
                    let payloads = parts[3...]
                    let h264 = payloads.filter { h264Payloads.contains($0) }
                    let others = payloads.filter { !h264Payloads.contains($0) }
                    output.append((Array(header) + h264 + others).joined(separator: " "))
                    continue
                }
            }
            output.append(line)
        }
        return output.joined(separator: "\r\n")
    }
}

/// VideoToolbox による H.264 エンコードを先頭候補として提示するカスタムファクトリ。
private final class H264PreferredEncoderFactory: NSObject, RTCVideoEncoderFactory {
    private let baseFactory = RTCDefaultVideoEncoderFactory()

    func createEncoder(_ info: RTCVideoCodecInfo) -> (any RTCVideoEncoder)? {
        baseFactory.createEncoder(info)
    }

    func supportedCodecs() -> [RTCVideoCodecInfo] {
        let codecs = baseFactory.supportedCodecs()
        let h264 = codecs.filter { $0.name.uppercased() == "H264" }
        let others = codecs.filter { $0.name.uppercased() != "H264" }
        return h264 + others
    }
}

private final class PeerSession: NSObject, RTCPeerConnectionDelegate, @unchecked Sendable {
    private let peerConnection: RTCPeerConnection
    private let onClosed: (ObjectIdentifier, String) -> Void
    private let lock = NSLock()
    private var iceContinuation: CheckedContinuation<Void, Never>?
    private var isClosed = false

    init(peerConnection: RTCPeerConnection, onClosed: @escaping (ObjectIdentifier, String) -> Void) {
        self.peerConnection = peerConnection
        self.onClosed = onClosed
    }

    func setRemoteDescription(_ sdp: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peerConnection.setRemoteDescription(sdp) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func createAnswer() async throws -> RTCSessionDescription {
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: ["OfferToReceiveVideo": "false", "OfferToReceiveAudio": "false"],
            optionalConstraints: nil
        )
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RTCSessionDescription, Error>) in
            peerConnection.answer(for: constraints) { sdp, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let sdp {
                    continuation.resume(returning: sdp)
                } else {
                    continuation.resume(throwing: NSError(
                        domain: "WebRTCStreamer",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Failed to generate SDP answer."]
                    ))
                }
            }
        }
    }

    func setLocalDescription(_ sdp: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peerConnection.setLocalDescription(sdp) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func waitForICEGatheringComplete(timeoutSeconds: TimeInterval) async {
        if peerConnection.iceGatheringState == .complete {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if peerConnection.iceGatheringState == .complete || isClosed {
                lock.unlock()
                continuation.resume()
                return
            }
            iceContinuation = continuation
            lock.unlock()

            DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                self?.finishICEGathering()
            }
        }
    }

    func close() {
        lock.lock()
        guard !isClosed else {
            lock.unlock()
            return
        }
        isClosed = true
        let cont = iceContinuation
        iceContinuation = nil
        lock.unlock()

        cont?.resume()
        peerConnection.close()
    }

    private func finishICEGathering() {
        lock.lock()
        let cont = iceContinuation
        iceContinuation = nil
        lock.unlock()
        cont?.resume()
    }

    private func notifyClosed(reason: String) {
        close()
        onClosed(ObjectIdentifier(self), reason)
    }

    // MARK: - RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        switch newState {
        case .connected, .completed:
            print("[webrtc] ICE connected")
        case .failed:
            notifyClosed(reason: "ICE failed")
        case .closed:
            notifyClosed(reason: "ICE closed")
        default:
            break
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        if newState == .complete {
            finishICEGathering()
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
