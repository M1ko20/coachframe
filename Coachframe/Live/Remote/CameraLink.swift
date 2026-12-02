import AVFoundation
import MultipeerConnectivity
import Observation
import UIKit

/// A second Apple device (usually an iPhone in the stands) as the live camera.
/// Peer-to-peer over Wi-Fi/Bluetooth with Multipeer Connectivity: no network,
/// router or server needed. The phone encodes H.264; the iPad records the
/// stream as it arrives, without re-encoding.
enum CameraLink {
    /// Bonjour service; also listed in `NSBonjourServices` (project.yml).
    nonisolated static let serviceType = "cf-camera"

    /// This device on the link. Created once per app run.
    static let localPeer = MCPeerID(displayName: UIDevice.current.name)
}

// MARK: Phone side

/// Sends this device's camera to an iPad that asks for it. Every connection
/// is confirmed on the phone first.
@Observable
final class CameraBroadcaster: NSObject, MCSessionDelegate, MCNearbyServiceAdvertiserDelegate {
    enum State: Equatable {
        case starting
        case waiting
        case sending(to: String)
        case failed(String)
    }

    struct Invitation: Identifiable {
        let id = UUID()
        let peerName: String
        let respond: (Bool) -> Void
    }

    private(set) var state: State = .starting
    var invitation: Invitation?

    @ObservationIgnored let preview = AVSampleBufferDisplayLayer()
    @ObservationIgnored private let source: any VideoSource
    @ObservationIgnored private let session: MCSession
    @ObservationIgnored private let advertiser: MCNearbyServiceAdvertiser
    @ObservationIgnored private var encoder: H264Encoder?

    init(source: any VideoSource) {
        self.source = source
        session = MCSession(peer: CameraLink.localPeer, securityIdentity: nil, encryptionPreference: .required)
        advertiser = MCNearbyServiceAdvertiser(peer: CameraLink.localPeer, discoveryInfo: nil, serviceType: CameraLink.serviceType)
        preview.videoGravity = .resizeAspect
        super.init()
        session.delegate = self
        advertiser.delegate = self
    }

    func start() async {
        nonisolated(unsafe) let session = self.session
        let encoder = H264Encoder { packet in
            let peers = session.connectedPeers
            guard !peers.isEmpty else { return }
            try? session.send(packet.encoded(), toPeers: peers, with: .reliable)
        }
        self.encoder = encoder
        let sink = PreviewSink(layer: preview)
        do {
            try await source.start { buffer, kind in
                guard kind == .video else { return }
                sink.show(buffer)
                // Encoding costs battery; only while an iPad is listening.
                if !session.connectedPeers.isEmpty { encoder.encode(buffer) }
            }
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        advertiser.startAdvertisingPeer()
        UIApplication.shared.isIdleTimerDisabled = true
        state = .waiting
    }

    func stop() {
        advertiser.stopAdvertisingPeer()
        session.disconnect()
        source.stop()
        encoder?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func updateState() {
        if let peer = session.connectedPeers.first {
            state = .sending(to: peer.displayName)
        } else if case .sending = state {
            state = .waiting
        }
    }

    // MARK: Delegates (called on Multipeer's queues)

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        nonisolated(unsafe) let handler = invitationHandler
        let name = peerID.displayName
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "autoAccept") {
            Task { @MainActor in handler(true, session) }
            return
        }
        #endif
        Task { @MainActor in
            invitation = Invitation(peerName: name) { [weak self] accept in
                handler(accept, accept ? self?.session : nil)
                self?.invitation = nil
            }
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in state = .failed(message) }
    }

    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            if state == .connected { encoder?.requestKeyframe() }
            updateState()
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

// MARK: iPad side

/// Finds phones offering their camera nearby.
@Observable
final class CameraBrowser: NSObject, MCNearbyServiceBrowserDelegate {
    private(set) var cameras: [MCPeerID] = []
    @ObservationIgnored let browser = MCNearbyServiceBrowser(peer: CameraLink.localPeer, serviceType: CameraLink.serviceType)
    /// Called when a camera appears (also again after it was lost).
    @ObservationIgnored var onFound: ((MCPeerID) -> Void)?
    @ObservationIgnored private var isBrowsing = false

    override init() {
        super.init()
        browser.delegate = self
    }

    func start() {
        guard !isBrowsing else { return }
        isBrowsing = true
        browser.startBrowsingForPeers()
    }

    func stop() {
        guard isBrowsing else { return }
        isBrowsing = false
        browser.stopBrowsingForPeers()
        cameras = []
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        nonisolated(unsafe) let peer = peerID
        Task { @MainActor in
            if !cameras.contains(peer) { cameras.append(peer) }
            onFound?(peer)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        nonisolated(unsafe) let peer = peerID
        Task { @MainActor in cameras.removeAll { $0 == peer } }
    }
}

/// The phone's camera as a live source. Delivers compressed H.264 samples on
/// the iPad's host clock; `SegmentWriter` records them without re-encoding.
nonisolated final class PeerVideoSource: NSObject, VideoSource, MCSessionDelegate, @unchecked Sendable {
    enum Failure: LocalizedError {
        case notAccepted

        var errorDescription: String? {
            String(localized: "The phone did not accept the connection. Confirm it on the phone and try again.")
        }
    }

    let displayName: String
    let hasAudio = false

    private let peer: MCPeerID
    private let session: MCSession
    private let browser: CameraBrowser
    private let queue = DispatchQueue(label: "cz.mikolas.coachframe.peer", qos: .userInitiated)
    private let lock = NSLock()
    private var handler: SampleHandler?
    private var depacketizer = H264Depacketizer()
    private var connecting: CheckedContinuation<Void, Error>?
    private var stopped = false

    /// How long the person at the phone has to confirm.
    static let connectTimeout: TimeInterval = 45

    @MainActor
    init(browser: CameraBrowser, peer: MCPeerID) {
        self.browser = browser
        self.peer = peer
        displayName = peer.displayName
        session = MCSession(peer: CameraLink.localPeer, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
    }

    func start(_ handler: @escaping SampleHandler) async throws {
        lock.withLock { self.handler = handler }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.withLock { connecting = continuation }
            Task { @MainActor in
                browser.start()
                // After a drop (phone locked, out of range) connect again as soon as it reappears.
                browser.onFound = { [weak self] found in self?.reconnect(found) }
                invite(peer)
            }
            Task {
                try? await Task.sleep(for: .seconds(Self.connectTimeout))
                self.finishConnecting(with: Failure.notAccepted)
            }
        }
    }

    func stop() {
        lock.withLock {
            stopped = true
            handler = nil
        }
        session.disconnect()
        // Stopped before the phone answered: don't keep the live screen waiting.
        finishConnecting(with: CancellationError())
        Task { @MainActor in
            browser.onFound = nil
            browser.stop()
        }
    }

    @MainActor
    private func invite(_ peer: MCPeerID) {
        browser.browser.invitePeer(peer, to: session, withContext: nil, timeout: Self.connectTimeout)
    }

    @MainActor
    private func reconnect(_ found: MCPeerID) {
        let idle = lock.withLock { !stopped && connecting == nil }
        guard idle, found.displayName == displayName, session.connectedPeers.isEmpty else { return }
        invite(found)
    }

    private func finishConnecting(with error: Error?) {
        let continuation: CheckedContinuation<Void, Error>? = lock.withLock {
            defer { connecting = nil }
            return connecting
        }
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }

    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        switch state {
        case .connected:
            finishConnecting(with: nil)
        case .notConnected:
            queue.async { self.depacketizer.resync() }
        default:
            break
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        queue.async { [self] in
            guard let packet = CameraPacket(data),
                  let sample = depacketizer.sample(from: packet, now: hostNow()),
                  let handler = lock.withLock({ self.handler }) else { return }
            handler(sample, .video)
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
