import CoreGraphics
import Foundation
import Network

/// `Network.framework` 上で動作する単一ポートの HTTP / WebSocket / MJPEG サーバー。
/// ビューア HTML・Manifest・WebRTC シグナリング（`/offer`）・タッチ入力（`/ws`）・MJPEG（`/stream`）を一括提供する。
final class MJPEGServer {
    private let config: AppConfig
    private let displayID: CGDirectDisplayID
    private let viewerHTMLData: Data
    private let offerHandler: ((String) async throws -> String)?
    private let inputHandler: ((InputEvent) -> Void)?
    private let webrtcPeerCountProvider: () -> Int
    private let queue = DispatchQueue(label: "ipad-display.server", qos: .userInteractive)
    private let boundary = "frame"

    private var listener: NWListener?
    private var streamClients: [ObjectIdentifier: StreamClient] = [:]
    private var wsClients: [ObjectIdentifier: NWConnection] = [:]
    private var lastJPEGPacket: Data?
    private let clientsLock = NSLock()

    var hasClients: Bool {
        clientsLock.lock()
        defer { clientsLock.unlock() }
        return !streamClients.isEmpty
    }

    var clientCount: Int {
        clientsLock.lock()
        defer { clientsLock.unlock() }
        return streamClients.count
    }

    init(
        config: AppConfig,
        displayID: CGDirectDisplayID,
        webrtcPeerCountProvider: @escaping () -> Int = { 0 },
        offerHandler: ((String) async throws -> String)? = nil,
        inputHandler: ((InputEvent) -> Void)? = nil
    ) {
        self.config = config
        self.displayID = displayID
        self.webrtcPeerCountProvider = webrtcPeerCountProvider
        self.offerHandler = offerHandler
        self.inputHandler = inputHandler
        self.viewerHTMLData = Data(ViewerHTML.render(config: config).utf8)
    }

    func start() throws {
        guard let nwPort = NWEndpoint.Port(rawValue: config.port) else {
            throw NSError(
                domain: "MJPEGServer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid port: \(config.port)"]
            )
        }

        // Nagle アルゴリズムを無効化（TCP_NODELAY）し、タッチ入力やシグナリング応答の遅延を抑える。
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true

        let listener = try NWListener(using: params, on: nwPort)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleNewConnection(connection)
        }
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                fputs("[server] listener failed: \(error.localizedDescription)\n", stderr)
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        clientsLock.lock()
        let clients = Array(streamClients.values)
        let sockets = Array(wsClients.values)
        streamClients.removeAll()
        wsClients.removeAll()
        clientsLock.unlock()

        for client in clients {
            client.cancel()
        }
        for socket in sockets {
            socket.cancel()
        }
        listener?.cancel()
        listener = nil
    }

    /// 接続中の全 WebSocket クライアントへ再読み込み通知を送り、解像度切替に自動追従させる。
    func notifyPresetChanged() {
        clientsLock.lock()
        let sockets = Array(wsClients.values)
        clientsLock.unlock()
        guard !sockets.isEmpty else { return }

        let frame = WebSocketProtocol.encodeTextFrame("{\"type\":\"reload\"}")
        for socket in sockets {
            socket.send(content: frame, completion: .contentProcessed { _ in })
        }
    }

    func broadcast(jpegData: Data) {
        var packet = Data()
        let header = "--\(boundary)\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpegData.count)\r\n\r\n"
        packet.reserveCapacity(header.utf8.count + jpegData.count + 2)
        packet.append(contentsOf: header.utf8)
        packet.append(jpegData)
        packet.append(contentsOf: "\r\n".utf8)

        clientsLock.lock()
        lastJPEGPacket = packet
        let clients = Array(streamClients.values)
        clientsLock.unlock()
        guard !clients.isEmpty else { return }

        for client in clients {
            client.enqueue(packet)
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }

            // 想定外クライアントからの無限データ受信によるメモリ枯渇を防ぐため上限を 256KB に制限する。
            if accumulated.count > 262_144 {
                self.sendResponse(
                    on: connection,
                    status: "413 Payload Too Large",
                    contentType: "text/plain; charset=utf-8",
                    body: Data("Payload Too Large".utf8)
                )
                return
            }

            if let headerEnd = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerText = String(decoding: accumulated[..<headerEnd.lowerBound], as: UTF8.self)
                let contentLength = Self.extractContentLength(from: headerText)
                let bodyStart = headerEnd.upperBound
                let receivedBodyCount = accumulated.count - bodyStart

                if receivedBodyCount >= contentLength || isComplete {
                    let bodyData = accumulated[bodyStart..<min(accumulated.count, bodyStart + contentLength)]
                    self.routeRequest(on: connection, headerText: headerText, body: Data(bodyData))
                    return
                }
            } else if isComplete {
                connection.cancel()
                return
            }

            self.receiveHTTPRequest(on: connection, buffer: accumulated)
        }
    }

    private func routeRequest(on connection: NWConnection, headerText: String, body: Data) {
        let method = Self.extractMethod(from: headerText)
        let path = Self.extractPath(from: headerText)

        switch (method, path) {
        case ("GET", "/"), ("GET", "/index.html"):
            sendResponse(
                on: connection,
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: viewerHTMLData
            )
        case ("GET", "/apple-touch-icon.png"):
            if let iconData = Self.loadAppIconPNG() {
                sendResponse(
                    on: connection,
                    status: "200 OK",
                    contentType: "image/png",
                    body: iconData
                )
            } else {
                sendResponse(
                    on: connection,
                    status: "404 Not Found",
                    contentType: "text/plain; charset=utf-8",
                    body: Data("Icon not found".utf8)
                )
            }
        case ("GET", "/manifest.webmanifest"):
            let manifest = """
            {"name":"AirPane","short_name":"AirPane","start_url":"/","display":"standalone","orientation":"landscape","background_color":"#000000","theme_color":"#000000","icons":[{"src":"/apple-touch-icon.png","sizes":"1024x1024","type":"image/png"}]}
            """
            sendResponse(
                on: connection,
                status: "200 OK",
                contentType: "application/manifest+json; charset=utf-8",
                body: Data(manifest.utf8)
            )
        case ("GET", "/health"):
            struct HealthPayload: Encodable {
                let status: String
                let mode: String
                let displayId: CGDirectDisplayID
                let width: Int
                let height: Int
                let fps: Int
                let bitrateKbps: Int
                let webrtcPeers: Int
                let mjpegClients: Int
            }
            let payload = HealthPayload(
                status: "ok",
                mode: config.mode.rawValue,
                displayId: displayID,
                width: config.width,
                height: config.height,
                fps: config.fps,
                bitrateKbps: config.bitrateKbps,
                webrtcPeers: webrtcPeerCountProvider(),
                mjpegClients: clientCount
            )
            let body = (try? JSONEncoder().encode(payload)) ?? Data("{\"status\":\"ok\"}".utf8)
            sendResponse(
                on: connection,
                status: "200 OK",
                contentType: "application/json",
                body: body
            )
        case ("GET", "/stream"):
            startMJPEGStream(on: connection)
        case ("GET", "/ws"):
            startWebSocket(on: connection, headerText: headerText)
        case ("POST", "/offer"):
            handleOfferRequest(on: connection, body: body)
        default:
            sendResponse(
                on: connection,
                status: "404 Not Found",
                contentType: "text/plain; charset=utf-8",
                body: Data("Not Found".utf8)
            )
        }
    }

    private func handleOfferRequest(on connection: NWConnection, body: Data) {
        guard let offerHandler else {
            sendJSONError(on: connection, status: "503 Service Unavailable", message: "WebRTC is not enabled.")
            return
        }

        struct OfferPayload: Decodable {
            let sdp: String
        }
        struct AnswerPayload: Encodable {
            let type: String
            let sdp: String
        }

        guard let payload = try? JSONDecoder().decode(OfferPayload.self, from: body),
              !payload.sdp.isEmpty else {
            sendJSONError(on: connection, status: "400 Bad Request", message: "Invalid offer JSON.")
            return
        }

        Task { [weak self] in
            do {
                let answerSDP = try await offerHandler(payload.sdp)
                let responseBody = try JSONEncoder().encode(AnswerPayload(type: "answer", sdp: answerSDP))
                self?.sendResponse(
                    on: connection,
                    status: "200 OK",
                    contentType: "application/json",
                    body: responseBody
                )
            } catch {
                self?.sendJSONError(on: connection, status: "500 Internal Server Error", message: error.localizedDescription)
            }
        }
    }

    private func startWebSocket(on connection: NWConnection, headerText: String) {
        guard let key = WebSocketProtocol.extractHeader(named: "Sec-WebSocket-Key", from: headerText) else {
            sendResponse(
                on: connection,
                status: "400 Bad Request",
                contentType: "text/plain; charset=utf-8",
                body: Data("Missing Sec-WebSocket-Key".utf8)
            )
            return
        }

        let accept = WebSocketProtocol.acceptKey(for: key)
        let response = [
            "HTTP/1.1 101 Switching Protocols",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Accept: \(accept)",
            "",
            ""
        ].joined(separator: "\r\n")

        let wsID = ObjectIdentifier(connection)
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] error in
            if error != nil {
                connection.cancel()
                return
            }
            guard let self else { return }
            self.clientsLock.lock()
            self.wsClients[wsID] = connection
            self.clientsLock.unlock()
            self.receiveWebSocketLoop(on: connection, wsID: wsID, buffer: Data())
        })
    }

    private func removeWebSocket(id: ObjectIdentifier) {
        clientsLock.lock()
        wsClients.removeValue(forKey: id)
        clientsLock.unlock()
    }

    private func receiveWebSocketLoop(on connection: NWConnection, wsID: ObjectIdentifier, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                self.removeWebSocket(id: wsID)
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }

            while let frame = WebSocketProtocol.decodeFrame(from: accumulated) {
                accumulated.removeFirst(frame.totalLength)
                switch frame.opcode {
                case 0x1: // Text frame
                    if let inputHandler = self.inputHandler,
                       let event = try? JSONDecoder().decode(InputEvent.self, from: frame.payload) {
                        inputHandler(event)
                    }
                case 0x8: // Close frame
                    self.removeWebSocket(id: wsID)
                    let closeFrame = WebSocketProtocol.encodeControlFrame(opcode: 0x8)
                    connection.send(content: closeFrame, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    return
                case 0x9: // Ping -> Pong
                    let pongFrame = WebSocketProtocol.encodeControlFrame(opcode: 0xA, payload: frame.payload)
                    connection.send(content: pongFrame, completion: .contentProcessed { _ in })
                default:
                    break
                }
            }

            if isComplete {
                self.removeWebSocket(id: wsID)
                connection.cancel()
                return
            }
            self.receiveWebSocketLoop(on: connection, wsID: wsID, buffer: accumulated)
        }
    }

    private func sendJSONError(on connection: NWConnection, status: String, message: String) {
        let body = (try? JSONEncoder().encode(["error": message])) ?? Data("{\"error\":\"Unknown error\"}".utf8)
        sendResponse(
            on: connection,
            status: status,
            contentType: "application/json",
            body: body
        )
    }

    private func startMJPEGStream(on connection: NWConnection) {
        let header = [
            "HTTP/1.1 200 OK",
            "Content-Type: multipart/x-mixed-replace; boundary=\(boundary)",
            "Cache-Control: no-store, no-cache, must-revalidate, max-age=0",
            "Pragma: no-cache",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        let client = StreamClient(connection: connection) { [weak self] id in
            guard let self else { return }
            self.clientsLock.lock()
            self.streamClients.removeValue(forKey: id)
            let remaining = self.streamClients.count
            self.clientsLock.unlock()
            print("[server] mjpeg client disconnected (active: \(remaining))")
        }

        let id = ObjectIdentifier(client)
        clientsLock.lock()
        streamClients[id] = client
        let count = streamClients.count
        let initialPacket = lastJPEGPacket
        clientsLock.unlock()
        print("[server] mjpeg client connected (active: \(count))")

        connection.send(content: Data(header.utf8), completion: .contentProcessed { error in
            if error != nil {
                client.cancel()
            } else if let initialPacket {
                client.enqueue(initialPacket)
            }
        })
    }

    private func sendResponse(on connection: NWConnection, status: String, contentType: String, body: Data) {
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    static func extractMethod(from request: String) -> String {
        guard let firstLine = request.split(separator: "\r\n", maxSplits: 1).first else {
            return "GET"
        }
        let parts = firstLine.split(separator: " ")
        guard let method = parts.first else { return "GET" }
        return method.uppercased()
    }

    static func extractPath(from request: String) -> String {
        guard let firstLine = request.split(separator: "\r\n", maxSplits: 1).first else {
            return "/"
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return "/" }
        let target = String(parts[1])
        return target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
    }

    static func extractContentLength(from headerText: String) -> Int {
        guard let value = WebSocketProtocol.extractHeader(named: "Content-Length", from: headerText) else {
            return 0
        }
        return max(0, Int(value) ?? 0)
    }

    /// `.app` バンドル内のアイコンを優先し、開発時の `swift run` 実行時のみ作業ディレクトリの `assets/` にフォールバックする。
    private static func loadAppIconPNG() -> Data? {
        if let bundleURL = Bundle.main.url(forResource: "apple-touch-icon", withExtension: "png"),
           let data = try? Data(contentsOf: bundleURL) {
            return data
        }
        let devURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("assets/app-icon.png")
        return try? Data(contentsOf: devURL)
    }
}

/// クライアントの受信が追いつかない場合に中間フレームを破棄し、最新フレームで上書きすることで遅延蓄積を防ぐ。
private final class StreamClient {
    private let connection: NWConnection
    private let onDisconnect: (ObjectIdentifier) -> Void
    private let lock = NSLock()
    private var isSending = false
    private var closed = false
    private var pendingFrame: Data?

    init(connection: NWConnection, onDisconnect: @escaping (ObjectIdentifier) -> Void) {
        self.connection = connection
        self.onDisconnect = onDisconnect
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.closeOnce()
            default:
                break
            }
        }
    }

    func enqueue(_ frame: Data) {
        lock.lock()
        guard !closed else {
            lock.unlock()
            return
        }
        if isSending {
            pendingFrame = frame
            lock.unlock()
            return
        }
        isSending = true
        lock.unlock()
        send(frame)
    }

    private func send(_ frame: Data) {
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil {
                self.cancel()
                return
            }
            self.lock.lock()
            if let next = self.pendingFrame, !self.closed {
                self.pendingFrame = nil
                self.lock.unlock()
                self.send(next)
            } else {
                self.isSending = false
                self.lock.unlock()
            }
        })
    }

    func cancel() {
        connection.cancel()
        closeOnce()
    }

    private func closeOnce() {
        lock.lock()
        guard !closed else {
            lock.unlock()
            return
        }
        closed = true
        pendingFrame = nil
        lock.unlock()
        onDisconnect(ObjectIdentifier(self))
    }
}
