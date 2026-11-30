import SwiftUI

/// This device as the camera for an iPad on the bench: full-screen picture,
/// connection status and nothing else to touch by mistake.
struct CameraModeView: View {
    let onClose: () -> Void

    @State private var broadcaster: CameraBroadcaster?
    @State private var battery: Float?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let broadcaster {
                LivePreview(layer: broadcaster.preview).ignoresSafeArea()
            }
            VStack {
                HStack(spacing: Theme.Space.m) {
                    Button("End") { close() }
                        .buttonStyle(PrimaryButtonStyle(tint: Theme.Palette.control, foreground: Theme.Palette.textPrimary))
                    Spacer()
                    status
                    if let battery {
                        Text(verbatim: "\(Int(battery * 100)) %")
                            .font(Theme.Font.timecodeSmall)
                            .foregroundStyle(battery < 0.2 ? Theme.Palette.warning : Theme.Palette.textSecondary)
                    }
                }
                .padding(Theme.Space.l)
                Spacer()
                if case .waiting = broadcaster?.state {
                    Text("On the iPad choose Record a match and pick this device. Hold the phone sideways.")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .multilineTextAlignment(.center)
                        .padding(Theme.Space.l)
                        .background(Theme.Palette.chrome.opacity(0.85),
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                        .padding(Theme.Space.l)
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .alert(Text("Connect to \(invitingName)?"),
               isPresented: Binding(get: { broadcaster?.invitation != nil },
                                    // Answered only by the buttons: SwiftUI may clear the binding before
                                    // running "Allow", which would decline the connection first.
                                    set: { _ in })) {
            Button("Decline", role: .cancel) { broadcaster?.invitation?.respond(false) }
            Button("Allow") { broadcaster?.invitation?.respond(true) }
        } message: {
            Text("The iPad will record what this camera sees.")
        }
        .task {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let broadcaster = CameraBroadcaster(source: Self.makeSource())
            self.broadcaster = broadcaster
            await broadcaster.start()
            while !Task.isCancelled {
                let level = UIDevice.current.batteryLevel
                battery = level >= 0 ? level : nil
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var invitingName: String { broadcaster?.invitation?.peerName ?? "" }

    @ViewBuilder
    private var status: some View {
        switch broadcaster?.state ?? .starting {
        case .starting:
            ProgressView().tint(.white)
        case .waiting:
            Label("Waiting for an iPad", systemImage: "antenna.radiowaves.left.and.right")
                .font(Theme.Font.label)
                .foregroundStyle(Theme.Palette.textSecondary)
        case .sending(let name):
            HStack(spacing: Theme.Space.s) {
                Circle().fill(Theme.Palette.recording).frame(width: 10, height: 10)
                Text("Sending to \(name)")
                    .font(Theme.Font.label)
                    .foregroundStyle(Theme.Palette.textPrimary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(Theme.Font.label)
                .foregroundStyle(Theme.Palette.warning)
                .lineLimit(2)
        }
    }

    private func close() {
        broadcaster?.stop()
        UIDevice.current.isBatteryMonitoringEnabled = false
        onClose()
    }

    private static func makeSource() -> any VideoSource {
        #if DEBUG
        // Simulator: a video file stands in for the camera.
        if let path = UserDefaults.standard.string(forKey: "seedVideo"),
           CaptureVideoSource.availableCameras().isEmpty {
            return FileVideoSource(url: URL(filePath: path))
        }
        #endif
        let cameras = CaptureVideoSource.availableCameras()
        let camera = cameras.first { $0.isBack && !$0.isExternal } ?? cameras.first
        guard let camera else { return MissingCameraSource() }
        return CaptureVideoSource(camera: camera, includeAudio: false)
    }
}

/// Reports "no camera" through the normal error path.
private nonisolated final class MissingCameraSource: VideoSource, @unchecked Sendable {
    let displayName = ""
    let hasAudio = false
    func start(_ handler: @escaping SampleHandler) async throws { throw VideoSourceError.noCamera }
    func stop() {}
}
