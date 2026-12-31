import AOMCore
import AVFoundation
import AppKit
import SwiftUI

/// 9.0: how you look and whether you're heard, before a meeting (Hand Mirror).
/// A small floating picture of the camera, mirrored as a mirror is, with the
/// microphone's level on request. Nothing is recorded or kept, and the camera
/// is off the moment the window closes.
@MainActor
final class AOMMirror: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = AOMMirror()

    enum Phase: Equatable { case asking, running, denied, noCamera }

    @Published private(set) var phase: Phase = .asking
    @Published private(set) var cameras: [AVCaptureDevice] = []
    @Published private(set) var cameraID: String?
    @Published private(set) var checksMicrophone = false
    /// The bar alone follows it (9.2: the window did, picture and all).
    let level = AOMMirrorLevel()
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "aom.mirror")
    private var audioOutput: AVCaptureAudioDataOutput?
    private var meter: Timer?
    private var panel: NSPanel?
    /// The window's size until AOM quits; the window itself goes when it closes.
    private var size = AOMSize.mirror
    private var list: CameraList?

    /// The cameras of this Mac, while the window is open, and word when one
    /// comes or goes.
    private final class CameraList: @unchecked Sendable {
        private let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                                             mediaType: .video, position: .unspecified)
        private var watch: NSKeyValueObservation?
        var devices: [AVCaptureDevice] { found.devices }

        func follow(_ changed: @escaping @Sendable () -> Void) {
            watch = found.observe(\.devices) { _, _ in changed() }
        }
    }

    /// Pure: a decibel reading as a bar, −50 dB empty and 0 dB full.
    nonisolated static func bar(_ decibels: Float) -> Double { min(1, max(0, (Double(decibels) + 50) / 50)) }

    /// Pure: the camera to look into: the one that was chosen while it is there,
    /// else the one macOS uses, else the first. 9.3.1: a chosen camera that had
    /// been unplugged since left the window black.
    nonisolated static func camera(chosen: String?, usual: String?, among ids: [String]) -> String? {
        [chosen, usual].compactMap { $0 }.first { ids.contains($0) } ?? ids.first
    }

    func toggle() { panel?.isVisible == true ? close() : show() }

    func show() {
        let window = panel ?? makePanel()
        panel = window
        if let screen = NSScreen.underPointer?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: screen.midX - window.frame.width / 2, y: screen.maxY - window.frame.height - AOMSpace.x3))
        }
        window.orderFrontRegardless()
        Task { await begin() }
    }

    func close() { panel?.close() }

    /// 9.3.1: a mirror is looked into now and then, so its window and views go
    /// with it; they stayed until AOM quit.
    func windowWillClose(_ notification: Notification) {
        end()
        guard let window = panel else { return }
        panel = nil
        size = window.contentRect(forFrameRect: window.frame).size
        DispatchQueue.main.async { window.contentView = nil }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.title = "Mirror"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentAspectRatio = AOMSize.mirror
        panel.minSize = NSSize(width: AOMSize.mirror.width * 0.7, height: AOMSize.mirror.height * 0.7)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: AOMMirrorView(mirror: self))
        return panel
    }

    /// When the window opens, and again when a camera comes or goes: "Connect
    /// one" was said, and connecting one did nothing (9.3.1).
    private func begin() async {
        let known = list
        let found = await Task.detached(priority: .userInitiated) { () -> CameraList in
            let made = known ?? CameraList()
            _ = made.devices
            return made
        }.value
        guard panel?.isVisible == true else { return }
        if list !== found {
            list = found
            found.follow { Task { @MainActor in await AOMMirror.shared.begin() } }
        }
        cameras = found.devices
        guard let id = Self.camera(chosen: cameraID, usual: AVCaptureDevice.default(for: .video)?.uniqueID,
                                   among: cameras.map(\.uniqueID)) else {
            // 9.6.2: its only switch is on the picture, which is gone.
            if checksMicrophone { stopMicrophone() }
            phase = .noCamera
            return
        }
        // The picture goes on when another camera came or the window was asked for again.
        if phase == .running, id == cameraID { return }
        phase = .asking
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            if checksMicrophone { stopMicrophone() }
            phase = .denied
            return
        }
        guard panel?.isVisible == true else { return }
        choose(id)
        phase = .running
    }

    /// Whether the mirror's camera is counted among AOM's own.
    nonisolated private static let counts = AOMLocked(false)

    func choose(_ id: String) {
        cameraID = id
        guard let device = cameras.first(where: { $0.uniqueID == id }) else { return }
        let session = session
        queue.async {
            session.beginConfiguration()
            for input in session.inputs where (input as? AVCaptureDeviceInput)?.device.hasMediaType(.video) == true { session.removeInput(input) }
            // The window is 400 points wide: no need of the camera's best.
            let preset: AVCaptureSession.Preset = device.supportsSessionPreset(.hd1280x720) ? .hd1280x720 : .high
            if session.canSetSessionPreset(preset) { session.sessionPreset = preset }
            if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) { session.addInput(input) }
            session.commitConfiguration()
            if !session.isRunning {
                AOMMirror.counts.withValue { counts in
                    if !counts { counts = true; AOMInUse.ownCameras.withValue { $0 += 1 } }
                }
                session.startRunning()
            }
        }
    }

    /// The microphone is asked for only when its button is pressed.
    func checkMicrophone() {
        guard !checksMicrophone else { stopMicrophone(); return }
        checksMicrophone = true
        Task {
            let isAllowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard isAllowed, let device = AVCaptureDevice.default(for: .audio) else {
                checksMicrophone = false
                GestureHUD.shared.show(title: "Mirror", detail: isAllowed ? "No microphone found" : "Allow Microphone in System Settings",
                                       icon: "mic.slash.fill", kind: isAllowed ? .failure : .permission)
                return
            }
            // Pressed again or closed while macOS asked. A second press used
            // to start a second timer that nothing could stop.
            guard checksMicrophone, audioOutput == nil, panel?.isVisible == true else { return }
            let output = AVCaptureAudioDataOutput()
            audioOutput = output
            let session = session
            queue.async {
                session.beginConfiguration()
                if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) { session.addInput(input) }
                if session.canAddOutput(output) { session.addOutput(output) }
                session.commitConfiguration()
            }
            let timer = Timer(timeInterval: 0.08, repeats: true) { _ in
                MainActor.assumeIsolated { AOMMirror.shared.readLevel() }
            }
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
            meter?.invalidate()
            meter = timer
        }
    }

    private func readLevel() {
        guard let channel = audioOutput?.connections.first?.audioChannels.first else { return }
        let next = Self.bar(channel.averagePowerLevel)
        // Fast up, slow down, as a meter falls.
        level.accept(max(next, level.value - 0.06))
    }

    private func stopMicrophone() {
        meter?.invalidate()
        meter = nil
        checksMicrophone = false
        level.accept(0)
        let output = audioOutput
        audioOutput = nil
        let session = session
        queue.async {
            session.beginConfiguration()
            for input in session.inputs where (input as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true { session.removeInput(input) }
            if let output { session.removeOutput(output) }
            session.commitConfiguration()
        }
    }

    private func end() {
        stopMicrophone()
        phase = .asking
        list = nil
        let session = session
        queue.async {
            if session.isRunning { session.stopRunning() }
            // Also for a camera that never started: it stayed counted as AOM's.
            AOMMirror.counts.withValue { counts in
                if counts { counts = false; AOMInUse.ownCameras.withValue { $0 = max(0, $0 - 1) } }
            }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.commitConfiguration()
        }
    }
}

@MainActor
final class AOMMirrorLevel: ObservableObject {
    @Published private(set) var value = 0.0

    func accept(_ next: Double) {
        let step = (min(1, max(0, next)) * 100).rounded() / 100
        if step != value { value = step }
    }
}

/// How loud you are, as a bar.
private struct AOMMirrorMeter: View {
    @ObservedObject var level: AOMMirrorLevel

    var body: some View {
        Capsule().fill(.white.opacity(0.25))
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(level.value > 0.9 ? AOMTint.red.tile : AOMTint.green.tile).frame(width: $0.size.width * level.value) }
            }
            .frame(width: AOMSpace.x12 * 2, height: AOMSpace.x2)
            .accessibilityLabel("Microphone level")
            .accessibilityValue("\(Int(level.value * 100)) percent")
    }
}

struct AOMMirrorView: View {
    @ObservedObject var mirror: AOMMirror
    @State private var hovering = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            switch mirror.phase {
            case .running: AOMCameraLayer(session: mirror.session)
            case .asking: message("video.fill", "Waiting for the camera", nil)
            case .denied: message("video.slash.fill", "AOM can't use the camera", "Allow it in System Settings, Privacy & Security, Camera",
                                  pane: RecordingStep.camera.privacyPane)
            case .noCamera: message("video.slash.fill", "No camera found", "Connect one, or use your iPhone as a camera")
            }
            // VoiceOver has no pointer to bring them out with.
            if mirror.phase == .running { controls.opacity(hovering || mirror.checksMicrophone || voiceOver ? 1 : 0) }
        }
        .ignoresSafeArea()
        .onHover { hovering = $0 }
        .aomAnimation(.hover, value: hovering)
    }

    private var controls: some View {
        HStack(spacing: AOMSpace.x3) {
            if mirror.cameras.count > 1 {
                Menu {
                    ForEach(mirror.cameras, id: \.uniqueID) { camera in
                        Toggle(camera.localizedName, isOn: Binding(get: { mirror.cameraID == camera.uniqueID },
                                                                   set: { _ in mirror.choose(camera.uniqueID) }))
                    }
                } label: { Label("Camera", systemImage: "video.fill") }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize()
            }
            Button { mirror.checkMicrophone() } label: {
                Label(mirror.checksMicrophone ? "Mic On" : "Check Mic", systemImage: mirror.checksMicrophone ? "mic.fill" : "mic")
            }
            .buttonStyle(LauncherChipPressStyle())
            if mirror.checksMicrophone { AOMMirrorMeter(level: mirror.level) }
        }
        .font(AOMFont.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, AOMSpace.x4)
        .frame(height: AOMSpace.x10)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
        .padding(.bottom, AOMSpace.x3)
    }

    private func message(_ symbol: String, _ title: String, _ detail: String?, pane: String? = nil) -> some View {
        VStack(spacing: AOMSpace.x2) {
            Image(systemName: symbol).font(AOMFont.hero)
            Text(title).font(AOMFont.section)
            if let detail { Text(detail).font(AOMFont.callout).foregroundStyle(.white.opacity(0.72)) }
            if let pane = pane.flatMap(URL.init(string:)) {
                Button("Open System Settings") { NSWorkspace.shared.open(pane) }.aomPrimaryButton().padding(.top, AOMSpace.x2)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(AOMSpace.x5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The camera's picture, flipped left to right as a mirror shows it.
private struct AOMCameraLayer: NSViewRepresentable {
    let session: AVCaptureSession

    final class Host: NSView {
        let preview: AVCaptureVideoPreviewLayer

        init(session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: .zero)
            preview.videoGravity = .resizeAspectFill
            wantsLayer = true
            layer?.addSublayer(preview)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            preview.frame = bounds
            if let connection = preview.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }
    }

    func makeNSView(context: Context) -> Host { Host(session: session) }
    func updateNSView(_ view: Host, context: Context) { view.needsLayout = true }
}
