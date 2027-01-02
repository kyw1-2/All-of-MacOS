import AOMCore
import AppKit
import Combine
import SwiftUI

/// An explicit, one-at-a-time review. Nothing is written or retained in
/// Capture History. The selected pixels live only in this window/session.
@MainActor
final class OCRReviewWindow: NSObject, NSWindowDelegate {
    static let shared = OCRReviewWindow()

    struct Ticket: Equatable {
        let id = UUID()
        let clipboardRevision: Int
    }

    private var ticket: Ticket?
    private var window: NSWindow?
    private var screen: AnyCancellable?
    private var recording: AnyCancellable?
    private var permissionWatch: Task<Void, Never>?

    func begin() -> Ticket? {
        close()
        guard AOMScreenUse.shared.isInUse, !ScreenLock.isLocked, ScreenCaptureService.hasPermission,
              !ScreenRecordingService.shared.isRecording else { return nil }
        let request = Ticket(clipboardRevision: TextCaptureController.shared.pasteboard.changeCount)
        ticket = request
        // Kept from selection through OCR and the review. A lock then unlock
        // cannot re-authorize the pixels from an earlier session.
        screen = AOMScreenUse.shared.$isInUse.removeDuplicates().sink { [weak self] active in
            if !active { self?.close() }
        }
        recording = ScreenRecordingService.shared.$isRecording.removeDuplicates().sink { [weak self] active in
            if active { self?.close() }
        }
        // Include selection and recognition, not just the eventual window.
        permissionWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.ticket == request else { return }
                if !self.permits(request) { self.close(request); return }
            }
        }
        return request
    }

    func permits(_ request: Ticket) -> Bool {
        ticket == request && AOMScreenUse.shared.isInUse && !ScreenLock.isLocked &&
            !ScreenRecordingService.shared.isRecording && ScreenCaptureService.hasPermission
    }

    func show(_ request: Ticket, image: CGImage, result: TextRecognitionResult) -> Bool {
        guard permits(request) else { close(request); return false }
        let model = OCRReviewModel(ticket: request, image: image, result: result, owner: self)
        let host = NSHostingController(rootView: OCRReviewView(model: model))
        let window = NSWindow(contentViewController: host)
        window.title = "Review Text Before Copying"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.isReleasedWhenClosed = false
        // An additional best-effort platform exclusion; modern third-party
        // screen sharing may ignore this, so the review starts concealed.
        window.sharingType = .none
        window.setContentSize(NSSize(width: 820, height: 550))
        window.minSize = NSSize(width: 580, height: 410)
        window.center()
        window.delegate = self
        self.window = window
        AOMOverlayActivation.present(window)
        return true
    }

    func close(_ request: Ticket) { if ticket == request { close() } }
    private func close() {
        ticket = nil
        screen?.cancel(); screen = nil
        recording?.cancel(); recording = nil
        permissionWatch?.cancel(); permissionWatch = nil
        let old = window; window = nil
        old?.delegate = nil
        old?.close()
        old?.contentViewController = nil
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        let old = window; window = nil
        close()
        DispatchQueue.main.async { old?.contentViewController = nil }
    }
}

@MainActor
private final class OCRReviewModel: ObservableObject {
    let ticket: OCRReviewWindow.Ticket
    let image: CGImage
    let lines: [OCRReviewPolicy.Line]
    let alternative: String?
    let usedLiveText: Bool
    @Published var text: String
    @Published var confirmed: Int?
    @Published var message: String?
    weak var owner: OCRReviewWindow?

    init(ticket: OCRReviewWindow.Ticket, image: CGImage, result: TextRecognitionResult, owner: OCRReviewWindow) {
        self.ticket = ticket; self.image = image; self.lines = OCRReviewPolicy.lines(result)
        self.alternative = OCRReviewPolicy.alternative(result); self.text = result.text
        self.usedLiveText = result.usedLiveText; self.owner = owner
    }

    func cancel() { owner?.close(ticket) }

    func copy(confirm: Bool = false) {
        let board = TextCaptureController.shared.pasteboard
        switch OCRReviewPolicy.copyDecision(text: text, allowed: owner?.permits(ticket) == true,
                   original: ticket.clipboardRevision, current: board.changeCount, confirmed: confirm ? confirmed : nil) {
        case .unavailable: cancel()
        case .blank: message = "Nothing to copy. Your clipboard is unchanged."
        case .confirmRevision(let current):
            confirmed = current
            message = "You copied something else since beginning this review. Replace that clipboard item?"
        case .copy:
            // This is an exact user-edited value, not an additive paste. The
            // old fast OCR path and its preferences are untouched.
            board.clearContents()
            guard board.setString(text, forType: .string) else { message = "Couldn't copy the reviewed text."; return }
            GestureHUD.shared.show(title: "Reviewed Text Copied", detail: TextCaptureHUDModel.characters(text.count))
            cancel()
        }
    }
}

private struct OCRReviewView: View {
    @ObservedObject var model: OCRReviewModel
    @State private var revealed = false
    @State private var selected: Int?
    @State private var showAlternative = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Review Text Before Copying").font(.headline)
                Spacer()
                if revealed { Button("Hide Review") { revealed = false; selected = nil; showAlternative = false } }
            }
            if !revealed {
                VStack(spacing: 14) {
                    Image(systemName: "eye.slash").font(.largeTitle).foregroundStyle(AOMColor.textGuide)
                    Text("The selected image and recognized text are hidden.")
                    Text("Other screen-sharing apps may still capture this window. Only reveal it when it is safe to do so.")
                        .foregroundStyle(AOMColor.textGuide).multilineTextAlignment(.center)
                    Button("Reveal Review") { revealed = true }.keyboardShortcut(.defaultAction)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    imageReview.frame(minWidth: 200)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Edit the text that will be copied").font(.headline)
                        TextEditor(text: $model.text).font(.body)
                            .border(Color.secondary.opacity(0.25))
                            .accessibilityLabel("Recognized editable text")
                        if model.usedLiveText { Text("Live Text output: line confidence is unavailable. The boxes below are independent Vision detections, not an exact mapping to this transcript.").font(.caption).foregroundStyle(AOMColor.textGuide) }
                        else { Text("Check number-containing lines and lower recognition scores. Scores are not guarantees of correctness.").font(.caption).foregroundStyle(AOMColor.textGuide) }
                        if !model.lines.isEmpty {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 4) {
                                    ForEach(model.lines) { line in
                                        Button {
                                            selected = selected == line.id ? nil : line.id
                                        } label: {
                                            HStack {
                                                Text(line.text).lineLimit(2)
                                                Spacer(minLength: 2)
                                                if line.lowConfidence { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("Check recognition") }
                                                if line.checkNumbers { Image(systemName: "number").foregroundStyle(AOMColor.textGuide).accessibilityLabel("Check numbers") }
                                                if line.score == nil { Text("Unknown score").font(.caption).foregroundStyle(AOMColor.textGuide) }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(4)
                                            .background(selected == line.id ? Color.accentColor.opacity(0.15) : .clear)
                                        }.buttonStyle(.plain)
                                        .help("Select to locate the original recognized line")
                                    }
                                }
                            }.frame(maxHeight: 130)
                        }
                        if let alternate = model.alternative {
                            DisclosureGroup("Another recognizer differed — compare only", isExpanded: $showAlternative) {
                                ScrollView { Text(alternate).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 90)
                            }
                        }
                    }.padding(.leading, 8).frame(minWidth: 270)
                }
            }
            if revealed, let message = model.message { Text(message).foregroundStyle(AOMColor.textGuide) }
            HStack {
                Button("Cancel") { model.cancel() }.keyboardShortcut(.cancelAction)
                Spacer()
                if revealed {
                    if model.confirmed != nil {
                        Button("Replace New Clipboard") { model.copy(confirm: true) }
                    } else {
                        Button("Copy Reviewed Text") { model.copy() }.keyboardShortcut(.defaultAction)
                    }
                }
            }
        }.padding(16)
    }

    private var imageReview: some View {
        GeometryReader { geometry in
            let size = CGSize(width: model.image.width, height: model.image.height)
            let scale = min(geometry.size.width / max(1, size.width), geometry.size.height / max(1, size.height))
            let drawn = CGSize(width: size.width * scale, height: size.height * scale)
            ZStack(alignment: .topLeading) {
                Image(decorative: model.image, scale: 1).resizable().interpolation(.high).frame(width: drawn.width, height: drawn.height)
                if let line = model.lines.first(where: { $0.id == selected }) {
                    let bounds = line.box.intersection(CGRect(origin: .zero, size: size))
                    if !bounds.isNull, !bounds.isEmpty {
                        Rectangle().stroke(Color.orange, lineWidth: 2)
                            .frame(width: bounds.width * scale, height: bounds.height * scale)
                            .offset(x: bounds.minX * scale, y: bounds.minY * scale)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Selected screen image")
        }
    }
}
