import AVFoundation
import MultipeerConnectivity
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Choosing the camera and naming the match before recording starts.
struct LiveSetupView: View {
    let onStart: (any VideoSource, String) -> Void
    let onCancel: () -> Void

    @State private var title = ""
    @State private var cameras = CaptureVideoSource.availableCameras()
    @State private var selection: SourceChoice?
    @State private var testFile: URL?
    @State private var showsFileImporter = false
    @State private var browser = CameraBrowser()
    @AppStorage("ipCameraURL") private var ipAddress = ""
    @AppStorage("ipCameraUser") private var ipUser = ""
    @State private var ipPassword = Keychain.read(Keychain.ipCameraPassword) ?? ""

    enum SourceChoice: Hashable {
        case camera(CaptureVideoSource.Camera)
        case peer(MCPeerID)
        case ipCamera
        case file
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Opponent or name", text: $title)
                        .font(Theme.Font.body)
                } header: {
                    Text("Match")
                }
                Section {
                    ForEach(cameras) { camera in
                        choiceRow(.camera(camera), title: Text(verbatim: camera.name),
                                  detail: camera.isExternal ? Text("USB-C camera") : Text("Built-in camera"),
                                  systemImage: camera.isExternal ? "web.camera" : "camera")
                    }
                    ForEach(browser.cameras, id: \.self) { peer in
                        choiceRow(.peer(peer), title: Text(verbatim: peer.displayName),
                                  detail: Text("Camera of a nearby device"),
                                  systemImage: "iphone.radiowaves.left.and.right")
                    }
                    choiceRow(.ipCamera, title: Text("IP camera"),
                              detail: Text(ipAddress.isEmpty ? String(localized: "On the same Wi-Fi, over RTSP") : ipAddress),
                              systemImage: "network")
                    choiceRow(.file, title: Text("Video file as camera"),
                              detail: Text(testFile?.lastPathComponent ?? String(localized: "For trying the live mode without a camera")),
                              systemImage: "film")
                } header: {
                    Text("Source")
                } footer: {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        if cameras.isEmpty {
                            Text("No camera found. Connect a USB-C camera or use a video file.")
                        }
                        Text("To use an iPhone as the camera, open Coachframe on it and choose Use as camera. Both devices need Wi-Fi and Bluetooth on; no network is needed.")
                    }
                }
                if selection == .ipCamera {
                    Section {
                        TextField(text: $ipAddress, prompt: Text(verbatim: "rtsp://192.168.1.20:554/stream1")) {
                            Text("Address")
                        }
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        TextField("User name", text: $ipUser)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $ipPassword)
                    } header: {
                        Text("IP camera")
                    } footer: {
                        Text("The address is in the camera's manual or app (RTSP stream). Set the camera to H.264 or H.265; its sound is not recorded yet.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Palette.chrome)
            .navigationTitle("Record a match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start", action: start).disabled(!canStart)
                }
            }
            .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [.movie]) { result in
                guard case .success(let url) = result else { return }
                // Copy it: the live source reads it for as long as recording lasts.
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let copy = FileManager.default.temporaryDirectory.appending(path: url.lastPathComponent)
                try? FileManager.default.removeItem(at: copy)
                if (try? FileManager.default.copyItem(at: url, to: copy)) != nil {
                    testFile = copy
                    selection = .file
                }
            }
            .onDisappear {
                // A chosen phone keeps the browser: the source needs it to connect.
                if case .peer = selection {} else { browser.stop() }
            }
            .onAppear {
                browser.start()
                if selection == nil, let first = cameras.first { selection = .camera(first) }
                #if DEBUG
                if let path = UserDefaults.standard.string(forKey: "seedVideo") {
                    testFile = URL(filePath: path)
                    if cameras.isEmpty { selection = .file }
                }
                #endif
            }
        }
    }

    private var canStart: Bool {
        switch selection {
        case .camera, .peer: true
        case .file: testFile != nil
        case .ipCamera: ipURL != nil
        case nil: false
        }
    }

    private var ipURL: URL? {
        let text = ipAddress.trimmingCharacters(in: .whitespaces)
        guard text.lowercased().hasPrefix("rtsp://"), let url = URL(string: text), url.host() != nil else { return nil }
        return url
    }

    private func choiceRow(_ choice: SourceChoice, title: Text, detail: Text, systemImage: String) -> some View {
        Button {
            selection = choice
            if choice == .file, testFile == nil { showsFileImporter = true }
        } label: {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: systemImage)
                    .frame(width: 28)
                    .foregroundStyle(Theme.Palette.textSecondary)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    title.font(Theme.Font.body).foregroundStyle(Theme.Palette.textPrimary)
                    detail.font(Theme.Font.caption).foregroundStyle(Theme.Palette.textSecondary)
                }
                Spacer()
                if selection == choice {
                    Image(systemName: "checkmark").foregroundStyle(Theme.Palette.accent)
                }
            }
            .frame(minHeight: Theme.Size.touch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func start() {
        let name = title.trimmingCharacters(in: .whitespaces)
        let matchTitle = name.isEmpty
            ? Date.now.formatted(date: .abbreviated, time: .shortened)
            : name
        switch selection {
        case .camera(let camera): onStart(CaptureVideoSource(camera: camera), matchTitle)
        case .peer(let peer): onStart(PeerVideoSource(browser: browser, peer: peer), matchTitle)
        case .file: if let testFile { onStart(FileVideoSource(url: testFile), matchTitle) }
        case .ipCamera:
            guard let ipURL else { return }
            Keychain.save(ipPassword, for: Keychain.ipCameraPassword)
            onStart(RTSPVideoSource(url: ipURL, user: ipUser.trimmingCharacters(in: .whitespaces), password: ipPassword),
                    matchTitle)
        case nil: break
        }
    }
}

/// The bench screen: live picture, one big clip button, quick markers and the
/// clips made so far. Recording never stops while a clip is open.
struct LiveView: View {
    let session: LiveSession
    let onClose: () -> Void

    @State private var openClip: Clip?
    @State private var makingClip = false
    /// A pending marker the coach tapped: its clip opens once it is ready.
    @State private var openWhenReady: UUID?
    @State private var confirmsFinish = false
    @State private var markerFlash: String?
    @State private var catalog = MarkerCatalog.shared
    @State private var editsMarkers = false
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass

    private var preview: some View {
        LivePreview(layer: session.preview)
            .overlay(alignment: .topLeading) { statusWarnings.padding(Theme.Space.m) }
    }

    var body: some View {
        @Bindable var session = session
        VStack(spacing: 0) {
            topBar
            if widthClass == .compact {
                // iPhone in portrait: picture on top, bench controls below.
                VStack(spacing: 0) {
                    preview.aspectRatio(16 / 9, contentMode: .fit)
                    Rectangle().fill(Theme.Palette.separator).frame(height: 1)
                    benchPanel(showsClips: true)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(Theme.Palette.chrome)
                }
            } else {
                HStack(spacing: 0) {
                    preview
                    Rectangle().fill(Theme.Palette.separator).frame(width: 1)
                    Group {
                        if heightClass == .compact {
                            // iPhone in landscape: the panel scrolls; clips open by themselves.
                            ScrollView(showsIndicators: false) { benchPanel(showsClips: false) }
                        } else {
                            benchPanel(showsClips: true)
                        }
                    }
                    .frame(width: 320)
                    .background(Theme.Palette.chrome)
                }
            }
        }
        .background(Theme.Palette.stage)
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .task {
            await session.start()
            #if DEBUG
            // `-autoMarkers <seconds>`: two markers a moment apart, left on the bench list.
            // Runs before `-autoClipAfter`, whose delay then counts from the second marker.
            let markersDelay = UserDefaults.standard.double(forKey: "autoMarkers")
            if markersDelay > 0 {
                try? await Task.sleep(for: .seconds(markersDelay))
                session.addMarker(.builtIn(.goalFor))
                try? await Task.sleep(for: .seconds(2))
                session.addMarker(.builtIn(.chance))
            }
            // `-autoClipAfter <seconds>`: make and open a clip automatically (simulator checks).
            let delay = UserDefaults.standard.double(forKey: "autoClipAfter")
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
                session.addMarker(.builtIn(.chance))
                if let clip = await session.makeClip() { openClip = clip }
            }
            #endif
        }
        .fullScreenCover(item: $openClip) { clip in
            AnalysisWorkspace(item: clip) { openClip = nil }
        }
        .sheet(isPresented: $editsMarkers) { MarkerTypesEditor() }
        .onChange(of: session.markerClips.count) {
            if let id = openWhenReady, let clip = session.markerClips[id] {
                openWhenReady = nil
                openClip = clip
            }
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: Theme.Space.m) {
            Button { confirmsFinish = true } label: {
                Text("Stop").font(Theme.Font.label)
            }
            .buttonStyle(PrimaryButtonStyle(tint: Theme.Palette.control, foreground: Theme.Palette.textPrimary))
            .disabled(session.state == .finishing)
            // Anchored to the button, so on iPad the popover points at it.
            .confirmationDialog("Stop recording?", isPresented: $confirmsFinish, titleVisibility: .visible) {
                Button("Stop and save", role: .destructive) { stop() }
                Button("Keep recording", role: .cancel) {}
            } message: {
                Text("The match and all clips are saved in the library.")
            }

            Text(session.match.title)
                .font(Theme.Font.label)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(1)

            Spacer()

            recordingIndicator
        }
        .padding(.horizontal, Theme.Space.m)
        .frame(height: Theme.Size.barHeight)
        .background(Theme.Palette.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Palette.separator).frame(height: 1) }
    }

    /// Closes the bench right away; the last fragment is written in the background.
    private func stop() {
        let session = session
        Task { await session.finish() }
        onClose()
    }

    @ViewBuilder
    private var recordingIndicator: some View {
        switch session.state {
        case .starting:
            ProgressView().controlSize(.small)
        case .recording:
            HStack(spacing: Theme.Space.s) {
                Circle().fill(Theme.Palette.recording).frame(width: 10, height: 10)
                Text(FrameMath.timecode(session.elapsed))
                    .font(Theme.Font.timecode)
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text(session.sourceName)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
        case .finishing:
            Text("Saving…").font(Theme.Font.caption).foregroundStyle(Theme.Palette.textSecondary)
        case .finished:
            EmptyView()
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Palette.recording)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var statusWarnings: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if session.isSourceStalled {
                warning("No picture from the camera. Recording continues when it is back.", systemImage: "video.slash")
            }
            if let level = session.batteryLevel, level < 0.2, !session.isCharging {
                warning("Battery \(Int(level * 100)) %. Connect a charger.", systemImage: "battery.25percent")
            }
            if session.thermalState == .serious || session.thermalState == .critical {
                warning("The iPad is hot. Keep it out of direct light.", systemImage: "thermometer.high")
            }
            if let free = session.freeSpaceBytes, free < 2_000_000_000 {
                warning("Storage almost full: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) left.",
                        systemImage: "internaldrive")
            }
        }
    }

    private func warning(_ text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(Theme.Font.label)
            .foregroundStyle(.black)
            .padding(.horizontal, Theme.Space.m)
            .padding(.vertical, Theme.Space.s)
            .background(Theme.Palette.warning, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
    }

    // MARK: Bench panel

    private func benchPanel(showsClips: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            clipButton
            lengthPicker
            HStack {
                Text("Markers")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                Spacer()
                Button("Edit") { editsMarkers = true }
                    .font(Theme.Font.caption)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Space.s), GridItem(.flexible(), spacing: Theme.Space.s)],
                      spacing: Theme.Space.s) {
                ForEach(catalog.visible) { type in
                    markerButton(type)
                }
            }
            if showsClips {
                Text("Clips and markers")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.top, Theme.Space.s)
                clipList
            }
        }
        .padding(Theme.Space.l)
        .disabled(session.state != .recording)
    }

    private var clipButton: some View {
        Button {
            guard !makingClip else { return }
            makingClip = true
            Task {
                if let clip = await session.makeClip() { openClip = clip }
                makingClip = false
            }
        } label: {
            HStack(spacing: Theme.Space.m) {
                if makingClip {
                    ProgressView().tint(Theme.Palette.onAccent)
                } else {
                    Image(systemName: "gobackward")
                        .font(.system(size: 24, weight: .semibold))
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Replay").font(.system(size: 22, weight: .bold))
                    Text("Last \(session.clipLength.rawValue) s").font(Theme.Font.label)
                }
                Spacer()
            }
            .padding(.horizontal, Theme.Space.l)
            .frame(maxWidth: .infinity, minHeight: 88)
            .foregroundStyle(Theme.Palette.onAccent)
            .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.return, modifiers: [])
        .accessibilityLabel(Text("Replay the last \(session.clipLength.rawValue) seconds"))
    }

    private var lengthPicker: some View {
        @Bindable var session = session
        return Picker("Clip length", selection: $session.clipLength) {
            ForEach(ClipLength.allCases, id: \.self) { length in
                Text("\(length.rawValue) s").tag(length)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
    }

    private func markerButton(_ type: MarkerType) -> some View {
        let flashed = markerFlash == type.id
        return Button {
            session.addMarker(type)
            markerFlash = type.id
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                if markerFlash == type.id { markerFlash = nil }
            }
        } label: {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: flashed ? "checkmark" : type.symbol)
                    .frame(width: 20)
                Text(verbatim: type.name)
                    .font(Theme.Font.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.m)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.benchTouch)
            .foregroundStyle(flashed ? Theme.Palette.onAccent : Theme.Palette.textPrimary)
            .background(flashed ? Theme.Palette.accent : Theme.Palette.control,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// Clips and markers of this match, newest first. A marker turns into a clip with a tap.
    private var clipList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if session.clips.isEmpty && session.markers.isEmpty {
                    Text("No clips or markers yet.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Palette.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(entries) { entry in
                    switch entry {
                    case .clip(let clip, let marker): clipRow(clip, marker: marker)
                    case .marker(let marker): pendingMarkerRow(marker)
                    }
                    Rectangle().fill(Theme.Palette.separator).frame(height: 1)
                }
            }
        }
    }

    /// One row per clip; a marker shows as its clip once that exists (a few seconds later).
    private var entries: [LiveEntry] {
        let pending = session.markers.filter { session.markerClips[$0.id] == nil }.map(LiveEntry.marker)
        let clips = session.clips.map { LiveEntry.clip($0, marker: session.marker(of: $0)) }
        return (clips + pending).sorted { $0.time > $1.time }
    }

    private func clipRow(_ clip: Clip, marker: Marker?) -> some View {
        let type = marker.flatMap { catalog.type(id: $0.kindRaw) }
        return Button { openClip = clip } label: {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: marker == nil ? "play.fill" : (type?.symbol ?? "flag"))
                    .font(.system(size: marker == nil ? 12 : 15))
                    .frame(width: 20)
                Text(clip.title).font(Theme.Font.body).lineLimit(1)
                Spacer()
                Text(FrameMath.timecode(clip.duration))
                    .font(Theme.Font.timecodeSmall)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .foregroundStyle(Theme.Palette.textPrimary)
            .frame(minHeight: Theme.Size.touch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { session.delete(clip) } label: {
                marker == nil ? Label("Delete", systemImage: "trash") : Label("Delete marker and clip", systemImage: "trash")
            }
        }
    }

    /// A marker whose clip is still being written (its end is a few seconds after the tap).
    private func pendingMarkerRow(_ marker: Marker) -> some View {
        let type = catalog.type(id: marker.kindRaw)
        return Button { openWhenReady = marker.id } label: {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: type?.symbol ?? "flag").font(.system(size: 15)).frame(width: 20)
                Text(verbatim: "\(type?.name ?? marker.name ?? "") \(FrameMath.timecode(marker.time))")
                    .font(Theme.Font.body).lineLimit(1)
                Spacer()
                ProgressView().controlSize(.small)
            }
            .foregroundStyle(Theme.Palette.textPrimary)
            .frame(minHeight: Theme.Size.touch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens the clip as soon as it is ready"))
    }
}

/// A row in the bench list.
private enum LiveEntry: Identifiable {
    /// A clip, with the marker it was made for.
    case clip(Clip, marker: Marker?)
    /// A marker whose clip is not ready yet.
    case marker(Marker)

    var id: UUID {
        switch self {
        case .clip(let clip, _): clip.id
        case .marker(let marker): marker.id
        }
    }

    /// Recording time it belongs to, for ordering.
    var time: Double {
        switch self {
        case .clip(let clip, let marker): marker?.time ?? clip.end
        case .marker(let marker): marker.time
        }
    }
}

/// Hosts the sample-buffer layer the live frames are drawn into.
struct LivePreview: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> LivePreviewView {
        let view = LivePreviewView()
        view.backgroundColor = .black
        view.layer.addSublayer(layer)
        view.hosted = layer
        return view
    }

    func updateUIView(_ view: LivePreviewView, context: Context) {}
}

final class LivePreviewView: UIView {
    var hosted: CALayer?

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hosted?.frame = bounds
        CATransaction.commit()
    }
}
