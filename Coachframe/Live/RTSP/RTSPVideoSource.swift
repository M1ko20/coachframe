import CoreMedia
import Foundation
import Network

/// An IP camera on the local network, over RTSP. Video arrives as RTP inside
/// the RTSP connection (TCP), is rebuilt into frames and handed on still
/// encoded: the segment writer records it without re-encoding, like the
/// phone camera. After a drop it connects again on its own.
nonisolated final class RTSPVideoSource: VideoSource, @unchecked Sendable {
    let displayName: String
    let hasAudio = false
    private let url: URL
    private let user: String
    private let password: String
    private let lock = NSLock()
    private var client: RTSPClient?
    private var stopped = false

    /// Wait before connecting again after a drop.
    static let retryDelay: Duration = .seconds(2)

    init(url: URL, user: String = "", password: String = "") {
        self.url = url
        // Credentials can be in the address too (rtsp://user:pass@host/…).
        self.user = user.isEmpty ? (url.user(percentEncoded: false) ?? "") : user
        self.password = password.isEmpty ? (url.password(percentEncoded: false) ?? "") : password
        displayName = url.host() ?? url.absoluteString
    }

    func start(_ handler: @escaping SampleHandler) async throws {
        // The first connection reports errors (wrong address, password); later ones retry quietly.
        let client = try await connect(handler)
        lock.withLock { self.client = client }
        Task { await keepConnected(handler, current: client) }
    }

    func stop() {
        let client: RTSPClient? = lock.withLock {
            stopped = true
            return self.client
        }
        client?.close()
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func connect(_ handler: @escaping SampleHandler) async throws -> RTSPClient {
        let client = RTSPClient(url: url, user: user, password: password)
        try await client.play(handler)
        return client
    }

    private func keepConnected(_ handler: @escaping SampleHandler, current: RTSPClient) async {
        var client = current
        while !isStopped {
            await client.waitUntilClosed()
            while !isStopped {
                try? await Task.sleep(for: Self.retryDelay)
                if isStopped { return }
                if let fresh = try? await connect(handler) {
                    let keep = lock.withLock { () -> Bool in
                        guard !stopped else { return false }
                        self.client = fresh
                        return true
                    }
                    if !keep { fresh.close(); return }
                    client = fresh
                    break
                }
            }
        }
    }
}

nonisolated enum RTSPError: LocalizedError, Equatable {
    case badAddress
    case unreachable(String)
    case wrongPassword
    case refused(Int)
    case noVideo
    case unsupportedCodec(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .badAddress:
            String(localized: "The camera address should look like rtsp://192.168.1.20:554/stream1.")
        case .unreachable(let host):
            String(localized: "Can't reach the camera at \(host). Check that the iPad is on the same Wi-Fi as the camera.")
        case .wrongPassword:
            String(localized: "The camera refused the user name or password.")
        case .refused(let status):
            String(localized: "The camera refused the stream (error \(status)). Check the address of the stream.")
        case .noVideo:
            String(localized: "The camera stream has no video.")
        case .unsupportedCodec(let name):
            String(localized: "The camera sends \(name) video. Set it to H.264 or H.265 in the camera's settings.")
        case .timedOut:
            String(localized: "The camera did not answer. Check the address and that the camera is on.")
        }
    }
}

/// One RTSP session: DESCRIBE → SETUP (RTP interleaved over TCP) → PLAY, then
/// frames until the connection ends. Callbacks run on the client's queue.
nonisolated final class RTSPClient: @unchecked Sendable {
    private let url: URL
    private let user: String
    private let password: String
    private let queue = DispatchQueue(label: "cz.mikolas.coachframe.rtsp", qos: .userInitiated)
    private let connection: NWConnection

    // Only touched on `queue`.
    private var buffer = Data()
    private var sequence = 0
    private var pending: [Int: CheckedContinuation<RTSPResponse, Error>] = [:]
    private var session: String?
    private var auth: RTSPAuthentication?
    private var track: SDPVideoTrack?
    private var depacketizer: VideoDepacketizer?
    private var clock: RTPClock?
    private var format: CMVideoFormatDescription?
    private var formatSets: [Data] = []
    private var lastPTS: CMTime?
    private var handler: SampleHandler?
    private var keepAlive: DispatchSourceTimer?
    private var closedWaiters: [CheckedContinuation<Void, Never>] = []
    private var isClosed = false

    /// Request timeout.
    static let timeout: Double = 10

    init(url: URL, user: String, password: String) {
        self.url = url
        self.user = user
        self.password = password
        let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? 554)) ?? 554
        connection = NWConnection(host: NWEndpoint.Host(url.host() ?? ""), port: port, using: .tcp)
    }

    /// The address without credentials, as RTSP requests use it.
    private var requestURL: String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.user = nil
        components?.password = nil
        return components?.string ?? url.absoluteString
    }

    func play(_ handler: @escaping SampleHandler) async throws {
        guard url.scheme?.lowercased() == "rtsp", let host = url.host(), !host.isEmpty else { throw RTSPError.badAddress }
        try await open(host: host)

        let describe = try await request("DESCRIBE", url: requestURL, headers: ["Accept": "application/sdp"])
        guard describe.status == 200 else { throw describe.status == 401 ? RTSPError.wrongPassword : RTSPError.refused(describe.status) }
        let base = describe.header("Content-Base") ?? describe.header("Content-Location") ?? requestURL
        let track: SDPVideoTrack
        do {
            track = try SDP.videoTrack(in: String(decoding: describe.body, as: UTF8.self), baseURL: base)
        } catch SDP.Failure.unsupportedCodec(let name) {
            throw RTSPError.unsupportedCodec(name)
        } catch {
            throw RTSPError.noVideo
        }

        let setup = try await request("SETUP", url: track.controlURL,
                                      headers: ["Transport": "RTP/AVP/TCP;unicast;interleaved=0-1"])
        guard setup.status == 200, let sessionHeader = setup.header("Session") else { throw RTSPError.refused(setup.status) }
        let sessionParts = sessionHeader.split(separator: ";")
        let timeout = sessionParts.dropFirst().first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("timeout=") }
            .flatMap { Double($0.split(separator: "=").last ?? "") } ?? 60

        queue.sync {
            self.session = String(sessionParts[0])
            self.track = track
            self.depacketizer = VideoDepacketizer(codec: track.codec, parameterSets: track.parameterSets)
            self.clock = RTPClock(clockRate: track.clockRate)
            self.handler = handler
        }
        let play = try await request("PLAY", url: base, headers: ["Range": "npt=0.000-"])
        guard play.status == 200 else { throw RTSPError.refused(play.status) }
        startKeepAlive(every: max(5, timeout / 2))
    }

    func close() {
        queue.async { self.shutDown() }
    }

    func waitUntilClosed() async {
        await withCheckedContinuation { continuation in
            queue.async {
                if self.isClosed { continuation.resume() } else { self.closedWaiters.append(continuation) }
            }
        }
    }

    // MARK: Connection

    private func open(host: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce(continuation)
            let finish: @Sendable (Error?) -> Void = { once.resume($0) }
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    finish(nil)
                    self?.receive()
                case .failed, .cancelled:
                    finish(RTSPError.unreachable(host))
                    self?.shutDown()
                case .waiting:
                    // Also while the local network permission is being asked: the timeout decides.
                    break
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + Self.timeout) { finish(RTSPError.timedOut) }
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                buffer.append(data)
                drain()
            }
            if isComplete || error != nil {
                shutDown()
            } else {
                receive()
            }
        }
    }

    /// Takes whole messages and frames off the front of the buffer.
    private func drain() {
        while !buffer.isEmpty {
            if buffer.first == 0x24 {
                guard let (frame, used) = InterleavedFrame.parse(buffer) else { return }
                buffer.removeFirst(used)
                if frame.channel == 0 { handleRTP(frame.payload) }
            } else {
                guard let (response, used) = RTSPResponse.parse(buffer) else {
                    // Not the start of a response: skip to the next frame or response.
                    if buffer.count > 4, !buffer.starts(with: Data("RTSP".utf8)) {
                        if let next = buffer.dropFirst().firstIndex(where: { $0 == 0x24 || $0 == 0x52 }) {
                            buffer.removeFirst(next - buffer.startIndex)
                            continue
                        }
                        buffer.removeAll()
                    }
                    return
                }
                buffer.removeFirst(used)
                let cseq = Int(response.header("CSeq") ?? "") ?? -1
                pending.removeValue(forKey: cseq)?.resume(returning: response)
            }
        }
    }

    private func shutDown() {
        guard !isClosed else { return }
        isClosed = true
        keepAlive?.cancel()
        if session != nil {
            // Polite goodbye; the camera frees the stream sooner.
            sendRaw("TEARDOWN", url: requestURL, headers: [:], cseq: nextSequence())
        }
        connection.cancel()
        for (_, continuation) in pending { continuation.resume(throwing: RTSPError.timedOut) }
        pending = [:]
        handler = nil
        closedWaiters.forEach { $0.resume() }
        closedWaiters = []
    }

    // MARK: Requests

    private func nextSequence() -> Int {
        sequence += 1
        return sequence
    }

    /// Sends a request and waits for its answer; logs in again once on 401.
    private func request(_ method: String, url: String, headers: [String: String]) async throws -> RTSPResponse {
        var response = try await send(method, url: url, headers: headers)
        if response.status == 401, !user.isEmpty {
            let challenges = response.headers.filter { $0.key.caseInsensitiveCompare("WWW-Authenticate") == .orderedSame }
                .map(\.value)
            guard let login = RTSPAuthentication(challenges: challenges, user: user, password: password) else {
                throw RTSPError.wrongPassword
            }
            queue.sync { auth = login }
            response = try await send(method, url: url, headers: headers)
            if response.status == 401 { throw RTSPError.wrongPassword }
        } else if response.status == 401 {
            throw RTSPError.wrongPassword
        }
        return response
    }

    private func send(_ method: String, url: String, headers: [String: String]) async throws -> RTSPResponse {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard !self.isClosed else { return continuation.resume(throwing: RTSPError.timedOut) }
                let cseq = self.nextSequence()
                self.pending[cseq] = continuation
                self.sendRaw(method, url: url, headers: headers, cseq: cseq)
                self.queue.asyncAfter(deadline: .now() + Self.timeout) {
                    self.pending.removeValue(forKey: cseq)?.resume(throwing: RTSPError.timedOut)
                }
            }
        }
    }

    /// On `queue`.
    private func sendRaw(_ method: String, url: String, headers: [String: String], cseq: Int) {
        var lines = ["\(method) \(url) RTSP/1.0", "CSeq: \(cseq)", "User-Agent: Coachframe"]
        if let session { lines.append("Session: \(session)") }
        if var auth {
            lines.append("Authorization: " + auth.header(method: method, uri: url))
            self.auth = auth
        }
        for (name, value) in headers { lines.append("\(name): \(value)") }
        let message = lines.joined(separator: "\r\n") + "\r\n\r\n"
        connection.send(content: Data(message.utf8), completion: .contentProcessed { _ in })
    }

    private func startKeepAlive(every interval: Double) {
        queue.async {
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + interval, repeating: interval)
            timer.setEventHandler { [weak self] in
                guard let self, !self.isClosed else { return }
                // The answer is not awaited: it only keeps the session open.
                self.sendRaw("OPTIONS", url: self.requestURL, headers: [:], cseq: self.nextSequence())
            }
            timer.resume()
            self.keepAlive = timer
        }
    }

    // MARK: Video

    /// On `queue`.
    private func handleRTP(_ data: Data) {
        guard let packet = RTPPacket(data), let track, packet.payloadType == track.payloadType,
              var depacketizer, var clock else { return }
        let units = depacketizer.push(packet)
        self.depacketizer = depacketizer
        for unit in units {
            guard let sets = depacketizer.orderedParameterSets else { continue }
            if format == nil || sets != formatSets {
                format = VideoSampleBuilder.format(codec: track.codec, parameterSets: sets)
                formatSets = sets
            }
            guard let format else { continue }
            let cameraTime = clock.seconds(unit.timestamp)
            let host = clock.hostTime(cameraTime: cameraTime, arrival: hostNow().seconds)
            var time = CMTime(seconds: host, preferredTimescale: 90_000)
            // Times must keep increasing for the writer.
            if let lastPTS, time <= lastPTS { time = CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 90_000)) }
            lastPTS = time
            if let sample = VideoSampleBuilder.sample(unit, format: format, time: time) { handler?(sample, .video) }
        }
        self.clock = clock
    }
}

/// Compressed sample buffers from rebuilt frames (length-prefixed NAL units).
nonisolated enum VideoSampleBuilder {
    static func format(codec: VideoCodec, parameterSets: [Data]) -> CMVideoFormatDescription? {
        var format: CMVideoFormatDescription?
        let pointers = parameterSets.map { set -> UnsafePointer<UInt8> in
            let copy = UnsafeMutablePointer<UInt8>.allocate(capacity: set.count)
            set.copyBytes(to: copy, count: set.count)
            return UnsafePointer(copy)
        }
        defer { pointers.forEach { UnsafeMutablePointer(mutating: $0).deallocate() } }
        let sizes = parameterSets.map(\.count)
        let status: OSStatus = switch codec {
        case .h264:
            CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
                parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
        case .h265:
            CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
                parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
        }
        return status == noErr ? format : nil
    }

    static func sample(_ unit: AccessUnit, format: CMVideoFormatDescription, time: CMTime) -> CMSampleBuffer? {
        var payload = Data()
        for nal in unit.nalUnits {
            var length = UInt32(nal.count).bigEndian
            payload.append(Data(bytes: &length, count: 4))
            payload.append(nal)
        }
        let length = payload.count
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: length,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block,
              payload.withUnsafeBytes({
                  CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                                                dataLength: length)
              }) == noErr else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var size = length
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        // The writer cuts fragments at keyframes, so it must know which frames are not.
        if !unit.isKeyframe, var attachments = sample.sampleAttachments.first {
            attachments[.notSync] = true
        }
        return sample
    }
}

/// Resumes a continuation the first time only (connected, failed or timed out, whichever is first).
nonisolated final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }

    func resume(_ error: Error?) {
        let continuation: CheckedContinuation<Void, Error>? = lock.withLock {
            defer { self.continuation = nil }
            return self.continuation
        }
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }
}
