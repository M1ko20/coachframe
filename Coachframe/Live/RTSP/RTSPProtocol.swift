import CryptoKit
import Foundation

// The parts of RTSP/RTP an IP camera needs, without networking: message
// parsing, SDP, login, RTP packets, turning RTP payloads back into whole
// video frames, and the camera clock. Pure; covered by unit tests.

nonisolated enum VideoCodec: Sendable, Equatable {
    case h264, h265
}

// MARK: RTSP messages

nonisolated struct RTSPResponse: Sendable, Equatable {
    var status: Int
    var headers: [String: String]
    var body: Data

    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// A response at the start of `buffer`, and how many bytes it took; nil until it is complete.
    static func parse(_ buffer: Data) -> (RTSPResponse, Int)? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        let statusLine = lines.removeFirst().split(separator: " ")
        guard statusLine.count >= 2, statusLine[0].hasPrefix("RTSP/"), let status = Int(statusLine[1]) else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let response = RTSPResponse(status: status, headers: headers, body: Data())
        let length = Int(response.header("Content-Length") ?? "") ?? 0
        let bodyStart = end.upperBound
        guard buffer.endIndex - bodyStart >= length else { return nil }
        var complete = response
        complete.body = Data(buffer[bodyStart..<bodyStart + length])
        return (complete, bodyStart + length - buffer.startIndex)
    }
}

/// An RTP or RTCP packet sent inside the RTSP connection: `$`, channel, 2-byte length.
nonisolated struct InterleavedFrame: Sendable {
    var channel: UInt8
    var payload: Data

    static func parse(_ buffer: Data) -> (InterleavedFrame, Int)? {
        guard buffer.count >= 4, buffer[buffer.startIndex] == 0x24 else { return nil }
        let start = buffer.startIndex
        let length = Int(buffer[start + 2]) << 8 | Int(buffer[start + 3])
        guard buffer.count >= 4 + length else { return nil }
        return (InterleavedFrame(channel: buffer[start + 1], payload: Data(buffer[start + 4..<start + 4 + length])), 4 + length)
    }
}

// MARK: SDP

nonisolated struct SDPVideoTrack: Sendable, Equatable {
    var codec: VideoCodec
    var payloadType: Int
    var clockRate: Int
    /// The track's control URL, resolved against the stream's base URL.
    var controlURL: String
    /// SPS/PPS (H.264) or VPS/SPS/PPS (H.265) from the description, if it has them.
    var parameterSets: [Data]
}

nonisolated enum SDP {
    enum Failure: Error, Equatable {
        case noVideo
        case unsupportedCodec(String)
    }

    /// The first H.264 or H.265 video track of a session description.
    static func videoTrack(in text: String, baseURL: String) throws -> SDPVideoTrack {
        var sessionControl: String?
        var media: [[String]] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("m=") {
                media.append([line])
            } else if media.isEmpty {
                if line.hasPrefix("a=control:") { sessionControl = String(line.dropFirst("a=control:".count)) }
            } else {
                media[media.count - 1].append(line)
            }
        }
        var base = baseURL
        if let sessionControl, sessionControl != "*" { base = resolve(sessionControl, against: baseURL) }

        var unsupported: String?
        for section in media where section[0].hasPrefix("m=video") {
            let formats = section[0].split(separator: " ").dropFirst(3).compactMap { Int($0) }
            var codecName: String?
            var clockRate = 90_000
            var payloadType = formats.first ?? 96
            var fmtp: [String: String] = [:]
            var control: String?
            for line in section.dropFirst() {
                if line.hasPrefix("a=rtpmap:") {
                    // a=rtpmap:96 H264/90000
                    let parts = line.dropFirst("a=rtpmap:".count).split(separator: " ", maxSplits: 1)
                    guard parts.count == 2, let type = Int(parts[0]) else { continue }
                    let encoding = parts[1].split(separator: "/")
                    let name = String(encoding[0]).uppercased()
                    if codecName == nil || ["H264", "H265", "HEVC"].contains(name) {
                        codecName = name
                        payloadType = type
                        if encoding.count > 1, let rate = Int(encoding[1]) { clockRate = rate }
                    }
                } else if line.hasPrefix("a=fmtp:") {
                    let rest = line.dropFirst("a=fmtp:".count)
                    guard let space = rest.firstIndex(of: " ") else { continue }
                    for pair in rest[rest.index(after: space)...].split(separator: ";") {
                        let kv = pair.split(separator: "=", maxSplits: 1)
                        if kv.count == 2 {
                            fmtp[kv[0].trimmingCharacters(in: .whitespaces).lowercased()] = kv[1].trimmingCharacters(in: .whitespaces)
                        }
                    }
                } else if line.hasPrefix("a=control:") {
                    control = String(line.dropFirst("a=control:".count))
                }
            }
            let codec: VideoCodec
            var sets: [Data] = []
            switch codecName {
            case "H264":
                codec = .h264
                sets = (fmtp["sprop-parameter-sets"] ?? "").split(separator: ",").compactMap { Data(base64Encoded: String($0)) }
            case "H265", "HEVC":
                codec = .h265
                sets = ["sprop-vps", "sprop-sps", "sprop-pps"].compactMap { fmtp[$0].flatMap { Data(base64Encoded: $0) } }
            default:
                unsupported = codecName ?? "?"
                continue
            }
            let url = control.map { $0 == "*" ? base : resolve($0, against: base) } ?? base
            return SDPVideoTrack(codec: codec, payloadType: payloadType, clockRate: clockRate,
                                 controlURL: url, parameterSets: sets)
        }
        if let unsupported { throw Failure.unsupportedCodec(unsupported) }
        throw Failure.noVideo
    }

    /// An absolute control URL, or one relative to `base`.
    static func resolve(_ control: String, against base: String) -> String {
        if control.lowercased().hasPrefix("rtsp://") || control.lowercased().hasPrefix("rtsps://") { return control }
        return base.hasSuffix("/") ? base + control : base + "/" + control
    }
}

// MARK: Login

nonisolated struct RTSPAuthentication: Sendable, Equatable {
    enum Scheme: Sendable, Equatable {
        case basic
        case digest(realm: String, nonce: String, qop: String?, opaque: String?)
    }

    var scheme: Scheme
    var user: String
    var password: String
    /// Digest request counter (with qop).
    private(set) var count = 0

    /// From a 401's `WWW-Authenticate`. Digest is preferred when the camera offers both.
    init?(challenges: [String], user: String, password: String) {
        self.user = user
        self.password = password
        if let digest = challenges.first(where: { $0.lowercased().hasPrefix("digest") }) {
            let fields = Self.fields(String(digest.dropFirst("digest".count)))
            guard let realm = fields["realm"], let nonce = fields["nonce"] else { return nil }
            let qop = fields["qop"]?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0 == "auth" }
            scheme = .digest(realm: realm, nonce: nonce, qop: qop, opaque: fields["opaque"])
        } else if challenges.contains(where: { $0.lowercased().hasPrefix("basic") }) {
            scheme = .basic
        } else {
            return nil
        }
    }

    /// The `Authorization` header for a request.
    mutating func header(method: String, uri: String, cnonce: String = UUID().uuidString.replacingOccurrences(of: "-", with: "")) -> String {
        switch scheme {
        case .basic:
            return "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
        case .digest(let realm, let nonce, let qop, let opaque):
            let ha1 = Self.md5("\(user):\(realm):\(password)")
            let ha2 = Self.md5("\(method):\(uri)")
            var header = "Digest username=\"\(user)\", realm=\"\(realm)\", nonce=\"\(nonce)\", uri=\"\(uri)\""
            if let qop {
                count += 1
                let nc = String(format: "%08x", count)
                let response = Self.md5("\(ha1):\(nonce):\(nc):\(cnonce):\(qop):\(ha2)")
                header += ", qop=\(qop), nc=\(nc), cnonce=\"\(cnonce)\", response=\"\(response)\""
            } else {
                header += ", response=\"\(Self.md5("\(ha1):\(nonce):\(ha2)"))\""
            }
            if let opaque { header += ", opaque=\"\(opaque)\"" }
            return header
        }
    }

    static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// `key="value", key=value` pairs; quoted values may contain commas.
    static func fields(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var rest = Substring(text)
        while !rest.isEmpty {
            rest = rest.drop { $0 == " " || $0 == "," }
            guard let equals = rest.firstIndex(of: "=") else { break }
            let key = rest[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            rest = rest[rest.index(after: equals)...]
            if rest.first == "\"" {
                rest = rest.dropFirst()
                let close = rest.firstIndex(of: "\"") ?? rest.endIndex
                result[key] = String(rest[..<close])
                rest = close < rest.endIndex ? rest[rest.index(after: close)...] : ""
            } else {
                let comma = rest.firstIndex(of: ",") ?? rest.endIndex
                result[key] = rest[..<comma].trimmingCharacters(in: .whitespaces)
                rest = rest[comma...]
            }
        }
        return result
    }
}

// MARK: RTP

nonisolated struct RTPPacket: Sendable, Equatable {
    var marker: Bool
    var payloadType: Int
    var sequence: UInt16
    var timestamp: UInt32
    var payload: Data

    init(marker: Bool, payloadType: Int, sequence: UInt16, timestamp: UInt32, payload: Data) {
        self.marker = marker
        self.payloadType = payloadType
        self.sequence = sequence
        self.timestamp = timestamp
        self.payload = payload
    }

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 12, bytes[0] >> 6 == 2 else { return nil }
        let hasPadding = bytes[0] & 0x20 != 0
        let hasExtension = bytes[0] & 0x10 != 0
        let csrcCount = Int(bytes[0] & 0x0F)
        marker = bytes[1] & 0x80 != 0
        payloadType = Int(bytes[1] & 0x7F)
        sequence = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
        timestamp = UInt32(bytes[4]) << 24 | UInt32(bytes[5]) << 16 | UInt32(bytes[6]) << 8 | UInt32(bytes[7])
        var start = 12 + 4 * csrcCount
        if hasExtension {
            guard bytes.count >= start + 4 else { return nil }
            start += 4 + 4 * (Int(bytes[start + 2]) << 8 | Int(bytes[start + 3]))
        }
        var end = bytes.count
        if hasPadding, let last = bytes.last { end -= Int(last) }
        guard start <= end else { return nil }
        payload = Data(bytes[start..<end])
    }
}

/// One video frame: its NAL units (without start codes), RTP time and whether it is a keyframe.
nonisolated struct AccessUnit: Sendable, Equatable {
    var timestamp: UInt32
    var nalUnits: [Data]
    var isKeyframe: Bool
}

/// Rebuilds frames from RTP payloads (RFC 6184 for H.264, RFC 7798 for H.265):
/// single NAL units, aggregation packets and fragments. Parameter sets are kept
/// aside for the format description. A lost packet drops the frame and
/// everything up to the next keyframe, so a damaged picture is never recorded.
nonisolated struct VideoDepacketizer: Sendable {
    let codec: VideoCodec
    /// The latest SPS/PPS (and VPS for H.265), by NAL type.
    private(set) var parameterSets: [Int: Data] = [:]

    private var timestamp: UInt32?
    private var nals: [Data] = []
    private var fragment: Data?
    private var lastSequence: UInt16?
    private var damaged = false
    private var waitingForKeyframe = true

    init(codec: VideoCodec, parameterSets: [Data] = []) {
        self.codec = codec
        for set in parameterSets { addParameterSet(set) }
    }

    /// Parameter sets in the order the format description wants them.
    var orderedParameterSets: [Data]? {
        let types = codec == .h264 ? [7, 8] : [32, 33, 34]
        let sets = types.compactMap { parameterSets[$0] }
        return sets.count == types.count ? sets : nil
    }

    /// Feeds one packet; returns the frames it completed (usually zero or one).
    mutating func push(_ packet: RTPPacket) -> [AccessUnit] {
        var finished: [AccessUnit] = []
        if let lastSequence, packet.sequence != lastSequence &+ 1 {
            damaged = true // lost or reordered packet
            fragment = nil
        }
        lastSequence = packet.sequence
        if let timestamp, timestamp != packet.timestamp, !nals.isEmpty || fragment != nil {
            // The previous frame never got its marker bit.
            if let unit = flush() { finished.append(unit) }
        }
        timestamp = packet.timestamp
        unpack(packet.payload)
        if packet.marker, let unit = flush() { finished.append(unit) }
        return finished
    }

    private mutating func unpack(_ payload: Data) {
        let bytes = [UInt8](payload)
        switch codec {
        case .h264:
            guard let first = bytes.first else { return }
            switch Int(first & 0x1F) {
            case 1...23:
                add(payload)
            case 24: // STAP-A: [header][size16][nal][size16][nal]…
                var i = 1
                while i + 2 <= bytes.count {
                    let size = Int(bytes[i]) << 8 | Int(bytes[i + 1])
                    i += 2
                    guard size > 0, i + size <= bytes.count else { break }
                    add(Data(bytes[i..<i + size]))
                    i += size
                }
            case 28: // FU-A: [indicator][header][fragment]
                guard bytes.count > 2 else { return }
                let header = bytes[1]
                if header & 0x80 != 0 {
                    fragment = Data([(first & 0xE0) | (header & 0x1F)]) + Data(bytes[2...])
                } else if fragment != nil {
                    fragment?.append(contentsOf: bytes[2...])
                }
                if header & 0x40 != 0, let whole = fragment {
                    add(whole)
                    fragment = nil
                }
            default:
                break
            }
        case .h265:
            guard bytes.count >= 2 else { return }
            switch Int((bytes[0] >> 1) & 0x3F) {
            case 0...47:
                add(payload)
            case 48: // aggregation packet: [header 2][size16][nal]…
                var i = 2
                while i + 2 <= bytes.count {
                    let size = Int(bytes[i]) << 8 | Int(bytes[i + 1])
                    i += 2
                    guard size > 0, i + size <= bytes.count else { break }
                    add(Data(bytes[i..<i + size]))
                    i += size
                }
            case 49: // fragmentation unit: [header 2][FU header][fragment]
                guard bytes.count > 3 else { return }
                let fu = bytes[2]
                if fu & 0x80 != 0 {
                    let type = fu & 0x3F
                    fragment = Data([(bytes[0] & 0x81) | (type << 1), bytes[1]]) + Data(bytes[3...])
                } else if fragment != nil {
                    fragment?.append(contentsOf: bytes[3...])
                }
                if fu & 0x40 != 0, let whole = fragment {
                    add(whole)
                    fragment = nil
                }
            default:
                break
            }
        }
    }

    private func type(of nal: Data) -> Int {
        guard let first = nal.first else { return -1 }
        return codec == .h264 ? Int(first & 0x1F) : Int((first >> 1) & 0x3F)
    }

    private mutating func addParameterSet(_ nal: Data) {
        let type = type(of: nal)
        if (codec == .h264 && (type == 7 || type == 8)) || (codec == .h265 && (32...34).contains(type)) {
            parameterSets[type] = nal
        }
    }

    private mutating func add(_ nal: Data) {
        guard !nal.isEmpty else { return }
        let type = type(of: nal)
        switch codec {
        case .h264 where type == 7 || type == 8, .h265 where (32...34).contains(type):
            addParameterSet(nal) // travels in the format description
        case .h264 where type == 9, .h265 where type == 35:
            break // access unit delimiter
        default:
            nals.append(nal)
        }
    }

    private mutating func flush() -> AccessUnit? {
        defer {
            nals = []
            fragment = nil
            damaged = false
        }
        // A loss spoils the frames that follow too (they refer to it), even when nothing of this one arrived.
        if damaged {
            waitingForKeyframe = true
            return nil
        }
        guard let timestamp, !nals.isEmpty else { return nil }
        let keyframe = nals.contains { nal in
            let type = type(of: nal)
            return codec == .h264 ? type == 5 : (16...21).contains(type)
        }
        if waitingForKeyframe {
            guard keyframe, orderedParameterSets != nil else { return nil }
            waitingForKeyframe = false
        }
        return AccessUnit(timestamp: timestamp, nalUnits: nals, isKeyframe: keyframe)
    }
}

// MARK: Clock

/// Camera RTP time → host time. Anchored at the first frame, then pulled gently
/// (at most 2 ms per frame, so times keep increasing) towards the arrival times,
/// so a camera clock that runs a little fast or slow doesn't drift over a match.
nonisolated struct RTPClock: Sendable {
    let clockRate: Double
    private var last: UInt32?
    private var ticks: Int64 = 0
    private var offset: Double?

    /// Arrival may lag the ideal time by this much (network, camera buffering) before it is corrected.
    static let latencyAllowance = 0.25
    static let maxStep = 0.002

    init(clockRate: Int) { self.clockRate = Double(clockRate) }

    /// Camera time in seconds since the first packet, across 32-bit wrap-around.
    mutating func seconds(_ timestamp: UInt32) -> Double {
        if let last { ticks += Int64(Int32(bitPattern: timestamp &- last)) }
        last = timestamp
        return Double(ticks) / clockRate
    }

    /// Host time (seconds) for a frame with camera time `cameraTime` that arrived at `arrival`.
    mutating func hostTime(cameraTime: Double, arrival: Double) -> Double {
        guard var offset else {
            offset = arrival - cameraTime
            return arrival
        }
        let drift = arrival - (cameraTime + offset)
        if abs(drift) > 5 {
            offset = arrival - cameraTime // the camera restarted its clock
        } else if drift > Self.latencyAllowance {
            offset += min(drift - Self.latencyAllowance, Self.maxStep)
        } else if drift < 0 {
            offset += max(drift, -Self.maxStep)
        }
        self.offset = offset
        return cameraTime + offset
    }
}
