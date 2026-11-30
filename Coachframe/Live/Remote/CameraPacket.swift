import Foundation

/// One encoded video frame sent from a phone camera to the iPad.
///
/// Layout (big-endian):
/// `0xCF` · version `1` · presentation time in ns (Int64) · flags (bit 0 = keyframe)
/// · on keyframes: parameter-set count (UInt8), then each as length (UInt16) + bytes
/// · the frame's NAL units in AVCC form (4-byte lengths), to the end.
nonisolated struct CameraPacket: Equatable, Sendable {
    /// Sender's host clock, nanoseconds.
    var time: Int64
    var isKeyframe: Bool
    /// H.264 SPS and PPS; only on keyframes, so a receiver can join at any keyframe.
    var parameterSets: [Data]
    var payload: Data

    static let magic: UInt8 = 0xCF
    static let version: UInt8 = 1

    func encoded() -> Data {
        var data = Data(capacity: payload.count + 64)
        data.append(Self.magic)
        data.append(Self.version)
        withUnsafeBytes(of: time.bigEndian) { data.append(contentsOf: $0) }
        data.append(isKeyframe ? 1 : 0)
        if isKeyframe {
            data.append(UInt8(min(parameterSets.count, 255)))
            for set in parameterSets.prefix(255) {
                withUnsafeBytes(of: UInt16(min(set.count, Int(UInt16.max))).bigEndian) { data.append(contentsOf: $0) }
                data.append(set.prefix(Int(UInt16.max)))
            }
        }
        data.append(payload)
        return data
    }

    init(time: Int64, isKeyframe: Bool, parameterSets: [Data] = [], payload: Data) {
        self.time = time
        self.isKeyframe = isKeyframe
        self.parameterSets = isKeyframe ? parameterSets : []
        self.payload = payload
    }

    /// Nil for anything that is not a well-formed packet.
    init?(_ data: Data) {
        var reader = Reader(data: data)
        guard reader.byte() == Self.magic, reader.byte() == Self.version,
              let time = reader.int64(), let flags = reader.byte() else { return nil }
        self.time = time
        isKeyframe = flags & 1 == 1
        parameterSets = []
        if isKeyframe {
            guard let count = reader.byte() else { return nil }
            for _ in 0..<count {
                guard let length = reader.uint16(), let set = reader.bytes(Int(length)) else { return nil }
                parameterSets.append(set)
            }
        }
        payload = reader.rest()
    }

    private struct Reader {
        let data: Data
        var offset: Int

        init(data: Data) {
            self.data = data
            offset = data.startIndex
        }

        mutating func bytes(_ count: Int) -> Data? {
            guard count >= 0, offset + count <= data.endIndex else { return nil }
            defer { offset += count }
            return data.subdata(in: offset..<offset + count)
        }

        mutating func byte() -> UInt8? { bytes(1)?.first }

        mutating func uint16() -> UInt16? {
            bytes(2).map { $0.reduce(0) { $0 << 8 | UInt16($1) } }
        }

        mutating func int64() -> Int64? {
            bytes(8).map { Int64(bitPattern: $0.reduce(0) { $0 << 8 | UInt64($1) }) }
        }

        mutating func rest() -> Data {
            defer { offset = data.endIndex }
            return data.subdata(in: offset..<data.endIndex)
        }
    }
}
