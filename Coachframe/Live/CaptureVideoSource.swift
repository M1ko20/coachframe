import AVFoundation

/// The iPad's own camera or a USB-C camera (iPadOS 17+ external cameras).
nonisolated final class CaptureVideoSource: NSObject, VideoSource, @unchecked Sendable,
    AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {

    struct Camera: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let isExternal: Bool
        var isBack = false
    }

    /// Cameras that can be used, external ones first.
    static func availableCameras() -> [Camera] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices
            .map { Camera(id: $0.uniqueID, name: $0.localizedName, isExternal: $0.deviceType == .external, isBack: $0.position == .back) }
            .sorted { $0.isExternal && !$1.isExternal }
    }

    let displayName: String
    private let cameraID: String
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "cz.mikolas.coachframe.capture", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var handler: SampleHandler?
    private(set) var hasAudio = false

    private let includeAudio: Bool

    init(camera: Camera, includeAudio: Bool = true) {
        cameraID = camera.id
        displayName = camera.name
        self.includeAudio = includeAudio
    }

    func start(_ handler: @escaping SampleHandler) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw VideoSourceError.cameraAccessDenied }
        let wantsAudio = includeAudio ? await AVCaptureDevice.requestAccess(for: .audio) : false
        let cameraID = self.cameraID
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    guard let device = AVCaptureDevice(uniqueID: cameraID) else { throw VideoSourceError.noCamera }
                    try self.configure(device: device, audio: wantsAudio)
                    self.handler = handler
                    self.session.startRunning()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async {
            self.session.stopRunning()
            self.handler = nil
        }
    }

    private func configure(device: AVCaptureDevice, audio: Bool) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        // Keep recording in Split View, Slide Over and Stage Manager.
        if session.isMultitaskingCameraAccessSupported { session.isMultitaskingCameraAccessEnabled = true }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw VideoSourceError.noCamera }
        session.addInput(input)

        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        if let connection = videoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(0) {
            // Landscape: the camera is on a tripod beside the rink, the picture is wide.
            connection.videoRotationAngle = 0
        }

        if audio, let mic = AVCaptureDevice.default(for: .audio), let micInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micInput) {
            session.addInput(micInput)
            audioOutput.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(audioOutput) {
                session.addOutput(audioOutput)
                hasAudio = true
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Capture timestamps are already on the host clock.
        handler?(sampleBuffer, output === videoOutput ? .video : .audio)
    }
}
