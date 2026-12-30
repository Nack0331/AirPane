import CryptoKit
import Foundation

/// 外部ライブラリに依存せず、`/ws` で必要な最小限の RFC 6455 処理を提供するユーティリティ。
enum WebSocketProtocol {
    /// RFC 6455 で定められた固定 GUID（`Sec-WebSocket-Accept` 算出に必須）。
    private static let magicGUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

    /// クライアントの `Sec-WebSocket-Key` からハンドシェイク応答ヘッダ値を生成する。
    static func acceptKey(for clientKey: String) -> String {
        let combined = clientKey.trimmingCharacters(in: .whitespacesAndNewlines) + magicGUID
        let digest = Insecure.SHA1.hash(data: Data(combined.utf8))
        return Data(digest).base64EncodedString()
    }

    /// HTTP ヘッダ名を大文字・小文字を区別せずに検索し、値を取得する（HTTP ヘッダは大文字小文字非依存のため）。
    static func extractHeader(named target: String, from headerText: String) -> String? {
        let needle = target.lowercased() + ":"
        for line in headerText.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix(needle) {
                return line.dropFirst(needle.count).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    struct DecodedFrame: Equatable {
        let opcode: UInt8
        let payload: Data
        let totalLength: Int
    }

    /// 受信バッファの先頭から 1 フレーム分を解析する。データ不足時は `nil` を返して後続受信を待つ。
    static func decodeFrame(from buffer: Data) -> DecodedFrame? {
        guard buffer.count >= 2 else { return nil }
        let bytes = [UInt8](buffer)

        let opcode = bytes[0] & 0x0F
        let isMasked = (bytes[1] & 0x80) != 0
        var payloadLength = Int(bytes[1] & 0x7F)
        var offset = 2

        // 異常な巨大ペイロード長によるメモリ消費を防ぐため上限を 64KB に制限する。
        if payloadLength == 126 {
            guard bytes.count >= offset + 2 else { return nil }
            payloadLength = (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
            offset += 2
        } else if payloadLength == 127 {
            guard bytes.count >= offset + 8 else { return nil }
            var length: UInt64 = 0
            for i in 0..<8 {
                length = (length << 8) | UInt64(bytes[offset + i])
            }
            guard length <= 65536 else { return nil }
            payloadLength = Int(length)
            offset += 8
        }

        // RFC 6455 によりクライアント発フレームは XOR マスク必須のため、マスクキー分を復元しながら取り出す。
        let maskLength = isMasked ? 4 : 0
        guard bytes.count >= offset + maskLength + payloadLength else { return nil }

        var payload = Data(capacity: payloadLength)
        if isMasked {
            let mask = Array(bytes[offset..<(offset + 4)])
            offset += 4
            for i in 0..<payloadLength {
                payload.append(bytes[offset + i] ^ mask[i % 4])
            }
        } else {
            payload.append(contentsOf: bytes[offset..<(offset + payloadLength)])
        }

        return DecodedFrame(opcode: opcode, payload: payload, totalLength: offset + payloadLength)
    }

    /// Close (0x8) や Pong (0xA) などの制御フレーム（最大 125 バイト）を生成する。
    static func encodeControlFrame(opcode: UInt8, payload: Data = Data()) -> Data {
        var data = Data()
        data.append(0x80 | (opcode & 0x0F))
        data.append(UInt8(min(payload.count, 125)))
        data.append(payload.prefix(125))
        return data
    }

    /// サーバーからクライアントへ通知 JSON などを送るための非マスクテキストフレームを生成する。
    static func encodeTextFrame(_ text: String) -> Data {
        let payload = Data(text.utf8)
        var data = Data()
        data.append(0x81) // FIN + text frame
        if payload.count < 126 {
            data.append(UInt8(payload.count))
        } else if payload.count <= 65535 {
            data.append(126)
            data.append(UInt8((payload.count >> 8) & 0xFF))
            data.append(UInt8(payload.count & 0xFF))
        } else {
            data.append(127)
            let len = UInt64(payload.count)
            for shift in stride(from: 56, through: 0, by: -8) {
                data.append(UInt8((len >> shift) & 0xFF))
            }
        }
        data.append(payload)
        return data
    }
}
