import CoreMedia
import Foundation
import Testing
@testable import Coachframe

struct RTSPMessageTests {
    @Test func parsesResponseWithBodyOnlyWhenComplete() {
        let text = "RTSP/1.0 200 OK\r\nCSeq: 2\r\nContent-Base: rtsp://cam/live/\r\nContent-Length: 5\r\n\r\nv=0\r\n"
        let data = Data(text.utf8)
        #expect(RTSPResponse.parse(data.dropLast(2)) == nil)
        let (response, used) = RTSPResponse.parse(data + Data([0x24, 0, 0, 0]))!
        #expect(response.status == 200)
        #expect(response.header("cseq") == "2")
        #expect(String(decoding: response.body, as: UTF8.self) == "v=0\r\n")
        #expect(used == data.count)
    }

    @Test func parsesInterleavedFrame() {
        let data = Data([0x24, 0, 0, 3, 9, 8, 7, 0x24])
        let (frame, used) = InterleavedFrame.parse(data)!
        #expect(frame.channel == 0)
        #expect(frame.payload == Data([9, 8, 7]))
        #expect(used == 7)
        #expect(InterleavedFrame.parse(Data([0x24, 0, 0, 5, 1])) == nil)
    }
}

struct SDPTests {
    @Test func findsH264TrackWithParameterSetsAndRelativeControl() throws {
        let sdp = """
        v=0
        o=- 0 0 IN IP4 127.0.0.1
        s=Camera
        a=control:*
        m=audio 0 RTP/AVP 97
        a=rtpmap:97 MPEG4-GENERIC/44100/1
        a=control:trackID=0
        m=video 0 RTP/AVP 96
        a=rtpmap:96 H264/90000
        a=fmtp:96 packetization-mode=1; profile-level-id=42C01F; sprop-parameter-sets=Z0LAH9kAUAW7ARAAAAMAEAAAAwPI8YMkgA==,aMuMsg==
        a=control:trackID=1
        """
        let track = try SDP.videoTrack(in: sdp, baseURL: "rtsp://cam:554/live")
        #expect(track.codec == .h264)
        #expect(track.payloadType == 96)
        #expect(track.clockRate == 90_000)
        #expect(track.controlURL == "rtsp://cam:554/live/trackID=1")
        #expect(track.parameterSets.count == 2)
        #expect(track.parameterSets[0].first.map { $0 & 0x1F } == 7)
    }

    @Test func findsH265TrackAndAbsoluteControl() throws {
        let sdp = """
        m=video 0 RTP/AVP 98
        a=rtpmap:98 H265/90000
        a=fmtp:98 sprop-vps=QAEMAf//; sprop-sps=QgEBAWAAAAMAAAMAAAMAAAMAlqADwIAQ5Y2uSTJrgEAAAAMAQAAABkI=; sprop-pps=RAHAcvCUNNkg
        a=control:rtsp://cam/stream1/track2
        """
        let track = try SDP.videoTrack(in: sdp, baseURL: "rtsp://cam/stream1")
        #expect(track.codec == .h265)
        #expect(track.controlURL == "rtsp://cam/stream1/track2")
        #expect(track.parameterSets.count == 3)
    }

    @Test func reportsUnsupportedVideo() {
        let sdp = "m=video 0 RTP/AVP 26\na=rtpmap:26 JPEG/90000\n"
        #expect(throws: SDP.Failure.unsupportedCodec("JPEG")) { try SDP.videoTrack(in: sdp, baseURL: "rtsp://cam") }
        #expect(throws: SDP.Failure.noVideo) { try SDP.videoTrack(in: "m=audio 0 RTP/AVP 0\n", baseURL: "rtsp://cam") }
    }
}

struct RTSPAuthenticationTests {
    @Test func digestMatchesRFC2617Example() {
        // RFC 2617 §3.5, with RTSP's method and URI in place of HTTP's.
        var auth = RTSPAuthentication(
            challenges: [#"Digest realm="testrealm@host.com", qop="auth,auth-int", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41""#],
            user: "Mufasa", password: "Circle Of Life")!
        let header = auth.header(method: "GET", uri: "/dir/index.html", cnonce: "0a4f113b")
        #expect(header.contains(#"response="6629fae49393a05397450978507c4ef1""#))
        #expect(header.contains("nc=00000001"))
        #expect(header.contains(#"opaque="5ccc069c403ebaf9f0171e9517f40e41""#))
    }

    @Test func digestWithoutQopAndBasic() {
        var digest = RTSPAuthentication(challenges: [#"Digest realm="IP Camera", nonce="abc""#], user: "admin", password: "1234")!
        let expected = RTSPAuthentication.md5(RTSPAuthentication.md5("admin:IP Camera:1234") + ":abc:"
                                              + RTSPAuthentication.md5("DESCRIBE:rtsp://cam/live"))
        #expect(digest.header(method: "DESCRIBE", uri: "rtsp://cam/live").contains("response=\"\(expected)\""))
        var basic = RTSPAuthentication(challenges: [#"Basic realm="cam""#], user: "admin", password: "1234")!
        #expect(basic.header(method: "DESCRIBE", uri: "x") == "Basic YWRtaW46MTIzNA==")
    }
}

struct RTPDepacketizerTests {
    private static let sps = Data([0x67, 0x42, 0xC0, 0x1F])
    private static let pps = Data([0x68, 0xCB, 0x8C])

    private static func packet(_ seq: UInt16, ts: UInt32, marker: Bool, _ payload: [UInt8]) -> RTPPacket {
        RTPPacket(marker: marker, payloadType: 96, sequence: seq, timestamp: ts, payload: Data(payload))
    }

    @Test func parsesRTPHeaderWithCSRCAndPadding() {
        var bytes: [UInt8] = [0xA1, 0xE0, 0x01, 0x02, 0, 0, 0x03, 0xE8, 1, 2, 3, 4] // P=1, CC=1, M=1, PT=96
        bytes += [9, 9, 9, 9] // CSRC
        bytes += [0x65, 0xAA, 0, 2] // payload + 2 padding bytes
        let packet = RTPPacket(Data(bytes))!
        #expect(packet.marker)
        #expect(packet.payloadType == 96)
        #expect(packet.sequence == 0x0102)
        #expect(packet.timestamp == 1000)
        #expect(packet.payload == Data([0x65, 0xAA]))
    }

    @Test func rebuildsKeyframeFromStapAndFragments() {
        var depacketizer = VideoDepacketizer(codec: .h264)
        // STAP-A with SPS and PPS.
        var stap: [UInt8] = [24, 0, UInt8(Self.sps.count)] + Self.sps
        stap += [0, UInt8(Self.pps.count)] + Self.pps
        #expect(depacketizer.push(Self.packet(1, ts: 3000, marker: false, stap)).isEmpty)
        // IDR (type 5, NRI 3) in three FU-A fragments.
        #expect(depacketizer.push(Self.packet(2, ts: 3000, marker: false, [0x7C, 0x85, 1, 2])).isEmpty)
        #expect(depacketizer.push(Self.packet(3, ts: 3000, marker: false, [0x7C, 0x05, 3])).isEmpty)
        let units = depacketizer.push(Self.packet(4, ts: 3000, marker: true, [0x7C, 0x45, 4]))
        #expect(units.count == 1)
        #expect(units[0].isKeyframe)
        #expect(units[0].nalUnits == [Data([0x65, 1, 2, 3, 4])])
        #expect(depacketizer.orderedParameterSets == [Self.sps, Self.pps])

        // Next frame, single NAL, ended by a new timestamp instead of a marker.
        #expect(depacketizer.push(Self.packet(5, ts: 6000, marker: false, [0x41, 7])).isEmpty)
        let next = depacketizer.push(Self.packet(6, ts: 9000, marker: false, [0x41, 8]))
        #expect(next == [AccessUnit(timestamp: 6000, nalUnits: [Data([0x41, 7])], isKeyframe: false)])
    }

    @Test func lostPacketDropsFramesUntilNextKeyframe() {
        var depacketizer = VideoDepacketizer(codec: .h264, parameterSets: [Self.sps, Self.pps])
        #expect(depacketizer.push(Self.packet(10, ts: 0, marker: true, [0x65, 1])).count == 1)
        // Packet 11 lost: the fragment can't be whole.
        #expect(depacketizer.push(Self.packet(12, ts: 3000, marker: true, [0x7C, 0x41, 9])).isEmpty)
        // A P-frame is not enough to recover.
        #expect(depacketizer.push(Self.packet(13, ts: 6000, marker: true, [0x41, 2])).isEmpty)
        let recovered = depacketizer.push(Self.packet(14, ts: 9000, marker: true, [0x65, 3]))
        #expect(recovered.first?.isKeyframe == true)
    }

    @Test func rebuildsH265Fragments() {
        let vps = Data([0x40, 0x01, 1]), sps = Data([0x42, 0x01, 2]), pps = Data([0x44, 0x01, 3])
        var depacketizer = VideoDepacketizer(codec: .h265, parameterSets: [vps, sps, pps])
        // IDR_W_RADL (type 19) as an FU (type 49): payload header 0x62 0x01, FU header S|19, E|19.
        #expect(depacketizer.push(Self.packet(1, ts: 0, marker: false, [0x62, 0x01, 0x80 | UInt8(19), 0xAA])).isEmpty)
        let units = depacketizer.push(Self.packet(2, ts: 0, marker: true, [0x62, 0x01, 0x40 | UInt8(19), 0xBB]))
        #expect(units.count == 1)
        #expect(units[0].isKeyframe)
        #expect(units[0].nalUnits == [Data([UInt8(19) << 1, 0x01, 0xAA, 0xBB])])
        #expect(depacketizer.orderedParameterSets == [vps, sps, pps])
    }

    @Test func builtSampleIsLengthPrefixedAndMarksDeltaFrames() throws {
        // A real 320×240 baseline SPS/PPS (from x264) so the format description is valid.
        let sps = Data(base64Encoded: "Z0LADdkBQfsBEAAAAwAQAAADA8DxQqSA")!
        let pps = Data(base64Encoded: "aMuDyyA=")!
        let format = try #require(VideoSampleBuilder.format(codec: .h264, parameterSets: [sps, pps]))
        #expect(CMVideoFormatDescriptionGetDimensions(format).width == 320)
        let unit = AccessUnit(timestamp: 0, nalUnits: [Data([0x41, 1, 2])], isKeyframe: false)
        let sample = try #require(VideoSampleBuilder.sample(unit, format: format, time: CMTime(value: 5, timescale: 1)))
        #expect(sample.totalSampleSize == 7)
        #expect(sample.sampleAttachments.first?[.notSync] as? Bool == true)
    }
}

struct RTPClockTests {
    @Test func unwrapsTimestamps() {
        var fresh = RTPClock(clockRate: 90_000)
        _ = fresh.seconds(UInt32.max - 44_999)
        #expect(abs(fresh.seconds(45_000) - 1.0) < 1e-9) // across the wrap
    }

    @Test func followsArrivalsSlowlyAndStaysIncreasing() {
        var clock = RTPClock(clockRate: 90_000)
        #expect(clock.hostTime(cameraTime: 0, arrival: 100) == 100)
        // The camera clock runs 1 % slow: frames arrive later and later.
        var last = 100.0
        for frame in 1...3000 {
            let camera = Double(frame) / 30
            let host = clock.hostTime(cameraTime: camera, arrival: 100 + camera * 1.01)
            #expect(host > last)
            last = host
        }
        // After 100 s (1 s of drift) the times are within the allowance, not a second behind.
        #expect(abs((100 + 100 * 1.01) - last) <= RTPClock.latencyAllowance + 0.01)
    }
}
