import Foundation

/// Sony Multi-Device Remote (MDR) Protocol framing, escaping, and checksum engine.
///
/// Packets transmitted across the RFCOMM Bluetooth link adhere to Sony's Table 1 / Table 2 framing standard:
/// ```text
/// +------------+---------------------------------------+----------+
/// | START (62) | Escaped Payload Data + Escaped CRC(1) | END (60) |
/// +------------+---------------------------------------+----------+
/// ```
/// Special control bytes (`0x3c`, `0x3d`, `0x3e`) within the inner packet body are escaped using `0x3d`:
/// - `0x3c` (`'<'`, decimal 60) -> `0x3d 0x2c` (decimal 44)
/// - `0x3d` (`'='`, decimal 61) -> `0x3d 0x2d` (decimal 45)
/// - `0x3e` (`'>'`, decimal 62) -> `0x3d 0x2e` (decimal 46)
public struct SonyPacketFraming {
    public static let startByte: UInt8  = 0x3e // 62 ('>')
    public static let endByte: UInt8    = 0x3c // 60 ('<')
    public static let escapeByte: UInt8 = 0x3d // 61 ('=')

    public static let escape60: UInt8   = 0x2c // 44 (escaped 60 / 0x3c)
    public static let escape61: UInt8   = 0x2d // 45 (escaped 61 / 0x3d)
    public static let escape62: UInt8   = 0x2e // 46 (escaped 62 / 0x3e)

    /// Upper bound on an escaped single frame body to prevent unbounded heap growth on malformed streams.
    public static let maxFrameBodyBytes: Int = 8192
    /// Upper bound on retained trailing stream bytes across reads.
    public static let maxStreamBufferBytes: Int = 16384

    /// Computes the Sony MDR checksum (8-bit arithmetic sum modulo 256).
    /// - Parameter data: Raw unescaped packet bytes (`dataType` through end of `payload`).
    /// - Returns: Single-byte checksum accumulator.
    public static func checksum(_ data: [UInt8]) -> UInt8 {
        var acc: UInt8 = 0
        for byte in data {
            acc = acc &+ byte
        }
        return acc
    }

    /// Escapes control characters within raw packet bytes before network transmission.
    /// - Parameter src: Unescaped byte array.
    /// - Returns: Escaped byte array ready for framing.
    public static func escape(_ src: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(src.count + 4)
        for byte in src {
            switch byte {
            case endByte:
                out.append(escapeByte)
                out.append(escape60)
            case escapeByte:
                out.append(escapeByte)
                out.append(escape61)
            case startByte:
                out.append(escapeByte)
                out.append(escape62)
            default:
                out.append(byte)
            }
        }
        return out
    }

    /// Strictly reverses byte escaping on a received packet body.
    /// - Parameter src: Escaped byte sequence extracted between start and end delimiters.
    /// - Returns: Original unescaped bytes, or `nil` if a malformed or truncated escape sequence is encountered.
    public static func tryUnescape(_ src: [UInt8]) -> [UInt8]? {
        var ret = [UInt8]()
        ret.reserveCapacity(src.count)
        var index = 0
        while index < src.count {
            let byte = src[index]
            if byte == escapeByte {
                guard index + 1 < src.count else {
                    return nil
                }
                index += 1
                switch src[index] {
                case escape60:
                    ret.append(endByte)
                case escape61:
                    ret.append(escapeByte)
                case escape62:
                    ret.append(startByte)
                default:
                    return nil
                }
            } else {
                ret.append(byte)
            }
            index += 1
        }
        return ret
    }

    /// Reverses byte escaping on a received packet body.
    /// Returns an empty array if the escape stream is malformed.
    public static func unescape(_ src: [UInt8]) -> [UInt8] {
        return tryUnescape(src) ?? []
    }

    /// Packages a command payload into a fully framed, escaped, and checksummed wire packet.
    /// - Parameters:
    ///   - payload: Raw command bytes (e.g. `[0x68, 0x02, ...]`).
    ///   - dataType: Protocol data type identifier (default `12` / `0x0c` for Table 1 command).
    ///   - seq: Sequence number (`0` or `1`).
    /// - Returns: Wire-ready packet bytes beginning with `0x3e` and ending with `0x3c`.
    public static func package(payload: [UInt8], dataType: UInt8 = SonyDataType.dataMDR.rawValue, seq: UInt8) -> [UInt8] {
        var toEscape = [UInt8]()
        toEscape.reserveCapacity(payload.count + 7)
        toEscape.append(dataType)
        toEscape.append(seq)

        let size = UInt32(payload.count)
        toEscape.append(UInt8((size >> 24) & 0xff))
        toEscape.append(UInt8((size >> 16) & 0xff))
        toEscape.append(UInt8((size >> 8) & 0xff))
        toEscape.append(UInt8(size & 0xff))
        toEscape.append(contentsOf: payload)

        let crc = checksum(toEscape)
        toEscape.append(crc)

        let escaped = escape(toEscape)

        var packet = [UInt8]()
        packet.reserveCapacity(escaped.count + 2)
        packet.append(startByte)
        packet.append(contentsOf: escaped)
        packet.append(endByte)
        return packet
    }

    /// Convenience helper to package a Sony MDR host ACK frame for a received sequence number.
    public static func packageAck(forReceivedSeq seq: UInt8) -> [UInt8] {
        package(payload: [], dataType: SonyDataType.ack.rawValue, seq: 1 - (seq & 1))
    }

    /// Represents a decoded and validated wire packet message.
    public struct FramedMessage: Equatable {
        public let dataType: UInt8
        public let seqNumber: UInt8
        public let payload: [UInt8]

        public init(dataType: UInt8, seqNumber: UInt8, payload: [UInt8]) {
            self.dataType = dataType
            self.seqNumber = seqNumber
            self.payload = payload
        }
    }

    /// Scans an incoming byte stream buffer for complete frames, validates their escaping, length,
    /// and checksum, and extracts inner command payloads along with `dataType` and `seqNumber`.
    /// - Parameter buffer: Stateful incoming Bluetooth stream buffer. Consumed bytes are trimmed cleanly.
    /// - Returns: Array of verified framed messages extracted from the buffer.
    public static func extractFramedMessages(from buffer: inout [UInt8]) -> [FramedMessage] {
        var messages: [FramedMessage] = []
        var cursor = 0
        var retainFrom = buffer.count

        while cursor < buffer.count {
            guard let startIdx = buffer[cursor...].firstIndex(of: startByte) else {
                retainFrom = buffer.count
                break
            }

            let bodyStart = startIdx + 1
            guard bodyStart < buffer.count else {
                retainFrom = startIdx
                break
            }

            guard let endIdx = buffer[bodyStart...].firstIndex(of: endByte) else {
                // If a newer start marker exists inside an unclosed tail, resync to it immediately.
                if let nestedStart = buffer[bodyStart...].lastIndex(of: startByte) {
                    if buffer.count - nestedStart > maxFrameBodyBytes {
                        retainFrom = buffer.count
                    } else {
                        retainFrom = nestedStart
                    }
                    break
                }
                // Drop corrupt unclosed frames exceeding `maxFrameBodyBytes` to prevent memory exhaustion.
                if buffer.count - startIdx > maxFrameBodyBytes {
                    retainFrom = buffer.count
                } else {
                    retainFrom = startIdx
                }
                break
            }

            // A valid framed body never contains raw `0x3e`; if present before `endIdx`,
            // the outer frame was truncated/corrupted, so resync to the latest `startByte`.
            if let nestedStart = buffer[bodyStart..<endIdx].lastIndex(of: startByte) {
                cursor = nestedStart
                retainFrom = nestedStart
                continue
            }

            if endIdx - bodyStart <= maxFrameBodyBytes {
                let body = Array(buffer[bodyStart..<endIdx])
                if let unescaped = tryUnescape(body),
                   unescaped.count >= 7,
                   let crcExpected = unescaped.last {
                    let content = Array(unescaped.dropLast())
                    if checksum(content) == crcExpected {
                        let dataType = content[0]
                        let seqNumber = content[1]
                        let declaredSize = (UInt64(content[2]) << 24) |
                                           (UInt64(content[3]) << 16) |
                                           (UInt64(content[4]) << 8) |
                                            UInt64(content[5])
                        let actualPayloadLength = UInt64(content.count - 6)

                        if declaredSize == actualPayloadLength {
                            let payload = Array(content[6..<content.count])
                            messages.append(
                                FramedMessage(dataType: dataType, seqNumber: seqNumber, payload: payload)
                            )
                        }
                    }
                }
            }

            cursor = endIdx + 1
            retainFrom = cursor
        }

        if retainFrom >= buffer.count {
            buffer.removeAll()
        } else if retainFrom > 0 {
            buffer = Array(buffer[retainFrom...])
        }

        return messages
    }

    /// Scans an incoming byte stream buffer for complete frames and extracts inner command payloads.
    public static func extractPayloads(from buffer: inout [UInt8]) -> [[UInt8]] {
        extractFramedMessages(from: &buffer).map { $0.payload }
    }
}
