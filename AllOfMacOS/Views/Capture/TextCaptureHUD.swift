import AOMCore
import AppKit
import SwiftUI

/// What the Capture Text result HUD shows.
struct TextCaptureHUDModel: Equatable {
    var title: String
    var subtitle: String
    var text: String
    var links: [URL]
    var barcodes: [String]
    var languageCode: String?
    var symbol: String
    /// A QR code can contain a bearer link or other private payload. Keep
    /// explicit actions working without drawing it in a passive preview.
    var hidesCodePreview = false
    /// What the passive preview draws when it differs from `text`: the
    /// recognized text without payloads that came only from a QR or barcode.
    /// Copy, Edit, Speak and Share still use `text`.
    var visibleText: String?

    static func characters(_ count: Int) -> String { count == 1 ? "1 character" : "\(count) characters" }

    var previewText: String { hidesCodePreview ? "Code preview hidden. Open Edit to view." : visibleText ?? text }

    /// A link's host shows when the preview shows it too; a link that came
    /// only from a code payload opens on a press without drawing its address.
    func linkLabel(_ url: URL) -> String {
        let name = url.host ?? url.absoluteString
        return previewShows(name) ? name : "Open detected link"
    }

    func linkHelp(_ url: URL) -> String {
        previewShows(url.absoluteString) ? url.absoluteString : "Open the link in your browser"
    }

    private func previewShows(_ part: String) -> Bool {
        guard !hidesCodePreview else { return false }
        guard let visibleText else { return true }
        return visibleText.localizedCaseInsensitiveContains(part)
    }
}

/// TextSniper confirms with a small emoji + label HUD that fades on its own.
/// AOM keeps that rhythm (non-activating, auto-dismissing, near the
/// selection) but also previews the text and offers Copy, Edit, Speak and
/// Share, plus Open for detected links. Hovering pauses the fade.
@MainActor
final class TextCaptureHUDController {
    static let shared = TextCaptureHUDController()

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var hovering = false
    private var duration: TimeInterval = 6
    private(set) var currentModel: TextCaptureHUDModel?

    private var recognitionTask: Task<Void, Never>?
    private var recognitionPanel: NSPanel?
    private var firstRecognition = true
    /// How many texts are being read now; the note is up for all of them.
    private var recognitions = 0

    /// Never flash a window for fast selections. A slow read gets its own
    /// click-through panel, not a key window or a copy of the captured text.
    func beginRecognition() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        // 9.3.1: a second one took the first one's place without stopping it,
        // and "Recognizing Text" could come up after both were done and stay.
        recognitions += 1
        guard recognitions == 1 else { return }
        recognitionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self, NSApp != nil, !ScreenLock.isLocked else { return }
            let first = self.firstRecognition
            let view = HStack(spacing: AOMSpace.x3) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text("Recognizing Text").font(AOMFont.body.weight(.medium))
                    if first {
                        Text("The first scan can take longer.").font(AOMFont.callout).foregroundStyle(.aomGuide)
                    }
                }
            }
            .padding(AOMSpace.x3)
            .aomFloatingGlass()
            .fixedSize()
            let host = NSHostingView(rootView: view)
            let size = host.fittingSize
            let panel = AOMHUDWindow.passivePanel(size: size, level: .statusBar)
            panel.contentView = host
            panel.setFrameOrigin(Self.origin(for: size, anchor: nil))
            self.recognitionPanel = panel
            AOMHUDWindow.present(panel)
        }
    }

    func endRecognition() {
        firstRecognition = false
        recognitions = max(0, recognitions - 1)
        guard recognitions == 0 else { return }
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionPanel?.orderOut(nil)
        recognitionPanel = nil
    }

    /// Builds the panel and lays out a sample result once, off screen, so the
    /// first real result appears without SwiftUI's cold-start cost.
    func prewarm() {
        guard NSApp != nil, panel == nil else { return }
        let panel = makePanel()
        self.panel = panel
        let sample = TextCaptureHUDModel(title: "Text Copied", subtitle: "0 characters", text: "Sample", links: [],
                                         barcodes: [], languageCode: nil, symbol: "checkmark.circle.fill")
        let hosting = NSHostingView(rootView: TextCaptureHUDView(
            model: sample, speech: TextCaptureSpeech.shared, onCopy: {}, onEdit: {}, onSpeak: {},
            onOpen: { _ in }, onClose: {}, onHover: { _ in }))
        _ = hosting.fittingSize
        panel.contentView = hosting
        panel.contentView = nil
    }

    func show(_ model: TextCaptureHUDModel, anchor: CGRect?, duration: TimeInterval) {
        guard NSApp != nil else { return }
        currentModel = model
        // Long results stay long enough to read (about one line a second on
        // top of 4 s, at most 20 s); the setting is the floor.
        self.duration = max(duration, Self.readingTime(for: model.previewText))
        // VoiceOver hears the result too: the HUD never takes focus.
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(model.title). \(model.subtitle)",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
        let panel = panel ?? makePanel()
        self.panel = panel

        let view = TextCaptureHUDView(
            model: model,
            speech: TextCaptureSpeech.shared,
            onCopy: { [weak self] in self?.copy(model.text) },
            onEdit: { [weak self] in
                self?.dismiss()
                TextCaptureEditorWindowController.shared.open(text: model.text, languageCode: model.languageCode)
            },
            onSpeak: { TextCaptureSpeech.shared.toggle(model.text, languageCode: model.languageCode) },
            onOpen: { [weak self] url in
                NSWorkspace.shared.open(url)
                self?.dismissUnlessReading()
            },
            onClose: { [weak self] in
                TextCaptureSpeech.shared.stop()
                self?.dismiss()
            },
            onHover: { [weak self] inside in self?.setHovering(inside) })
        // 7.25: no window shadow (its Dark Mode outline framed the card).
        // This HUD takes clicks, so it gets no drawn-shadow margin either:
        // shadow pixels would catch clicks meant for the app behind.
        let hosting = NSHostingView(rootView: view)
        let frame = NSRect(origin: .zero, size: NSSize(width: 380, height: max(96, hosting.fittingSize.height)))
        hosting.frame = frame

        // The view draws the shared floating material itself (glass on
        // macOS 26+), like the Quick Access card and the recording bar.
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.setContentSize(frame.size)
        panel.setFrameOrigin(Self.origin(for: frame.size, anchor: anchor))

        shown += 1
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        scheduleDismiss()
    }

    static func readingTime(for text: String) -> TimeInterval {
        let lines = text.split(whereSeparator: \.isNewline).count
        return min(20, 4 + Double(min(lines, 8)) * 1.0 + Double(text.count) / 120)
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        hovering = false
        guard let panel, panel.isVisible else { return }
        let fading = shown
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // 9.2: not when another result has come meanwhile, in the same panel.
            MainActor.assumeIsolated {
                guard let self, self.shown == fading else { return }
                panel.orderOut(nil)
                // 9.3.1: and its view with the text go; both stayed until the
                // next result. The panel is kept, as `prewarm` leaves it.
                panel.contentView = nil
                self.currentModel = nil
            }
        })
    }

    /// 9.3.1: its Stop is the only one there is. A long text was read on to its
    /// end after the window had gone.
    private func dismissUnlessReading() {
        if !TextCaptureSpeech.shared.isSpeaking { dismiss() }
    }

    /// How many results were shown.
    private var shown = 0

    private func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(text, forType: .string) {
            GestureHUD.shared.show(title: "Copied", detail: TextCaptureHUDModel.characters(text.count))
        } else {
            GestureHUD.shared.show(title: "Could Not Copy", detail: "The clipboard did not accept the text.")
        }
        dismissUnlessReading()
    }

    private func setHovering(_ inside: Bool) {
        hovering = inside
        if inside { dismissTask?.cancel() } else { scheduleDismiss() }
    }

    private func scheduleDismiss() {
        dismissTask?.cancel()
        let delay = duration
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            while !Task.isCancelled, TextCaptureSpeech.shared.isSpeaking { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            guard !Task.isCancelled, let self, !self.hovering else { return }
            self.dismiss()
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 120),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        AOMHUDWindow.configure(panel)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        return panel
    }

    /// Below the captured region (CG global coordinates, top-left origin),
    /// or above it when there is no room; otherwise bottom-centre of the
    /// screen under the pointer.
    static func origin(for size: NSSize, anchor: CGRect?, screens: [NSScreen] = NSScreen.screens,
                       mouse: NSPoint = NSEvent.mouseLocation) -> NSPoint {
        let primaryHeight = screens.first?.frame.height ?? 0
        if let anchor, anchor.width > 0, anchor.height > 0 {
            let cocoa = NSRect(x: anchor.minX, y: primaryHeight - anchor.maxY, width: anchor.width, height: anchor.height)
            let center = NSPoint(x: cocoa.midX, y: cocoa.midY)
            if let screen = screens.first(where: { $0.frame.contains(center) }) ?? screens.first {
                let visible = screen.visibleFrame
                var x = cocoa.midX - size.width / 2
                var y = cocoa.minY - size.height - 12
                if y < visible.minY + 8 { y = cocoa.maxY + 12 }
                if y + size.height > visible.maxY - 8 { y = visible.minY + 80 }
                x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
                y = min(max(y, visible.minY + 8), visible.maxY - size.height - 8)
                return NSPoint(x: x, y: y)
            }
        }
        let screen = screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 80)
    }
}

struct TextCaptureHUDView: View {
    let model: TextCaptureHUDModel
    @ObservedObject var speech: TextCaptureSpeech
    let onCopy: () -> Void
    let onEdit: () -> Void
    let onSpeak: () -> Void
    let onOpen: (URL) -> Void
    let onClose: () -> Void
    let onHover: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x3 - AOMSpace.x0_5) {
                Image(systemName: model.symbol)
                    .font(AOMFont.pageStatus)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(AOMColor.success)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.title).font(AOMFont.headline).foregroundStyle(AOMColor.text)
                    Text(model.subtitle).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                }
                Spacer(minLength: AOMSpace.x1)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(AOMFont.section.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Close")
                .accessibilityLabel("Close")
            }

            Text(model.previewText)
                .aomText(AOMFont.callout, AOMColor.text)
                .lineLimit(8)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(AOMSpace.x2)
                .background(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(AOMColor.sunken))
                // The label names it; the value is the text itself (a label
                // alone replaced the text for VoiceOver).
                .accessibilityLabel("Recognized text")
                .accessibilityValue(model.previewText)

            if !model.links.isEmpty || !model.barcodes.isEmpty {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5 + 1) {
                    ForEach(model.links.prefix(3), id: \.self) { url in
                        Button { onOpen(url) } label: {
                            Label(model.linkLabel(url), systemImage: "link")
                                .font(AOMFont.caption).lineLimit(1)
                        }
                        .buttonStyle(.link)
                        .help(model.linkHelp(url))
                    }
                    // Count codes without rendering their payload, even on hover.
                    let more = max(0, model.links.count - 3) + model.barcodes.count
                    if more > 0 {
                        Text("\(more) more in the copied text")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                }
            }

            AOMGlassRow(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                hudButton("Copy", "doc.on.doc", action: onCopy)
                hudButton("Edit", "square.and.pencil", action: onEdit)
                hudButton(speech.isSpeaking ? "Stop" : "Speak",
                          speech.isSpeaking ? "stop.fill" : "speaker.wave.2", action: onSpeak)
                ShareLink(item: model.text) {
                    Label("Share", systemImage: "square.and.arrow.up").font(AOMFont.caption)
                }
                .controlSize(.small)
                .aomGlassButton()
                Spacer()
            }
        }
        .padding(AOMSpace.x3)
        .frame(width: AOMFeatureSize.textHUDWidth)
        .aomFloatingSurface(.hud, radius: AOMRadius.panel)
        .onHover(perform: onHover)
    }

    /// Buttons on the HUD's glass use the glass style (c.4).
    private func hudButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(AOMFont.caption)
        }
        .controlSize(.small)
        .aomGlassButton()
        .accessibilityLabel(title)
    }
}

/// Edit the recognised text before copying (the HUD's "Edit").
@MainActor
final class TextCaptureEditorWindowController: NSObject, NSWindowDelegate {
    static let shared = TextCaptureEditorWindowController()
    /// 9.6.2: one for each text. A second Edit took the place of the first,
    /// with what was corrected in it.
    private var windows: [NSWindow] = []

    func open(text: String, languageCode: String?) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        let model = TextCaptureEditorModel(text: text, languageCode: languageCode)
        let view = TextCaptureEditorView(model: model, speech: TextCaptureSpeech.shared,
                                         onCopy: { [weak window] value in
                                             let board = NSPasteboard.general
                                             board.clearContents()
                                             guard board.setString(value, forType: .string) else {
                                                 GestureHUD.shared.show(title: "Could Not Copy", detail: "The clipboard did not accept the text.")
                                                 return
                                             }
                                             GestureHUD.shared.show(title: "Copied", detail: TextCaptureHUDModel.characters(value.count))
                                             window?.close()
                                         },
                                         onCancel: { [weak window] in window?.close() })
        window.title = "Recognized Text"
        window.applyCaptureVisibilityPreference()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: view)
        window.setContentSize(NSSize(width: 520, height: 360))
        window.center()
        if let last = windows.last(where: \.isVisible) {
            window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + AOMSpace.x6, y: last.frame.maxY - AOMSpace.x6))
        }
        windows.append(window)
        AOMOverlayActivation.present(window)
    }

    func windowWillClose(_ notification: Notification) {
        TextCaptureSpeech.shared.stop()
        // 9.3.1: the window, its editor and the text stayed until the next Edit.
        windows.removeAll { $0 === notification.object as? NSWindow }
    }
}

@MainActor
final class TextCaptureEditorModel: ObservableObject {
    @Published var text: String
    let languageCode: String?
    init(text: String, languageCode: String?) {
        self.text = text
        self.languageCode = languageCode
    }
}

struct TextCaptureEditorView: View {
    @ObservedObject var model: TextCaptureEditorModel
    @ObservedObject var speech: TextCaptureSpeech
    let onCopy: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: AOMSpace.x3 - AOMSpace.x0_5) {
            TextEditor(text: $model.text)
                .font(AOMFont.body)
                // 7.54: in a rounded well, not on the editor's square page.
                .aomTextWell(minHeight: AOMFeatureSize.textEditorMin.height)
                .frame(minWidth: AOMFeatureSize.textEditorMin.width)
                .accessibilityLabel("Recognized text")
            HStack {
                Text(TextCaptureHUDModel.characters(model.text.count)).font(AOMFont.caption).monospacedDigit().foregroundStyle(AOMColor.textGuide)
                Spacer()
                Button(speech.isSpeaking ? "Stop" : "Speak") {
                    speech.toggle(model.text, languageCode: model.languageCode)
                }
                ShareLink(item: model.text) { Label("Share", systemImage: "square.and.arrow.up") }
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Copy") { onCopy(model.text) }.keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            .aomButtonDefaults()
        }
        .padding(AOMSpace.x4)
    }
}
