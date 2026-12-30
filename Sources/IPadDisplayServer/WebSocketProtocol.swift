import CryptoKit
import Foundation

/// Minimal RFC 6455 helpers for upgrading and decoding masked client text frames on /ws.
enum WebSocketProtocol {
    private static let magicGUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

    static func acceptKey(for clientKey: String) -> String {
        let combined = clientKey.trimmingCharacters(in: .whitespacesAndNewlines) + magicGUID
        let digest = Insecure.SHA1.hash(data: Data(combined.utf8))
        return Data(digest).base64EncodedString()
    }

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

    /// Parses one complete WebSocket frame if available in `buffer`.
    static func decodeFrame(from buffer: Data) -> DecodedFrame? {
        guard buffer.count >= 2 else { return nil }
        let bytes = [UInt8](buffer)

        let opcode = bytes[0] & 0x0F
        let isMasked = (bytes[1] & 0x80) != 0
        var payloadLength = Int(bytes[1] & 0x7F)
        var offset = 2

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

    static func encodeControlFrame(opcode: UInt8, payload: Data = Data()) -> Data {
        var data = Data()
        data.append(0x80 | (opcode & 0x0F))
        data.append(UInt8(min(payload.count, 125)))
        data.append(payload.prefix(125))
        return data
    }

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
