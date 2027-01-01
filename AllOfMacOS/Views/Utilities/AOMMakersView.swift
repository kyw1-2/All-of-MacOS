import AOMCore
import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// 9.0: what the launcher makes — a QR code and a password.
@MainActor
enum AOMMakers {
    /// One for every code: making it takes longer than the code does.
    private nonisolated static let context = CIContext()

    /// The code, black on white with its quiet zone, at `side` pixels or a
    /// little more (whole modules, so it stays sharp).
    nonisolated static func qr(_ text: String, side: CGFloat) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage, code.extent.width > 0 else { return nil }
        let quiet: CGFloat = 4
        let modules = code.extent.width + quiet * 2
        let scale = max(1, (side / modules).rounded(.up))
        let framed = code.transformed(by: CGAffineTransform(translationX: quiet, y: quiet))
            .composited(over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: modules, height: modules)))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let image = context.createCGImage(framed, from: framed.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    static func copyQR(_ text: String) {
        guard let image = qr(text, side: 1_024) else {
            GestureHUD.shared.show(title: "No QR Code", detail: "This text is too long for one", icon: "qrcode")
            return
        }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.writeObjects([image]) else {
            GestureHUD.shared.show(title: "QR Code Not Copied", detail: "macOS didn’t take it. Try again.", icon: "exclamationmark.triangle")
            return
        }
        GestureHUD.shared.show(title: "QR Code Copied", detail: String(text.prefix(40)), icon: "qrcode")
    }

    static func openQR(_ text: String) {
        AOMToolWindows.shared.show("qr." + text, title: "QR Code", size: NSSize(width: 360, height: 440),
                                   minSize: NSSize(width: 320, height: 400), autosave: "AOMQRCode") { AOMQRCodeView(text: text) }
    }

    /// Copies a new password marked as concealed, so clipboard histories, AOM's
    /// own included, leave it out. It is never shown or logged.
    static func copyPassword(length: Int, symbols: Bool) {
        let item = NSPasteboardItem()
        item.setString(AOMPasswordMaker.make(length: length, symbols: symbols), forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.writeObjects([item]) else {
            GestureHUD.shared.show(title: "Password Not Copied", detail: "macOS didn’t take it. Try again.", icon: "exclamationmark.triangle")
            return
        }
        GestureHUD.shared.show(title: "Password Copied", detail: "\(length) characters, not kept in history", icon: "key.fill")
    }
}

struct AOMQRCodeView: View {
    let text: String
    /// Made once, not at each redraw (9.2).
    @State private var code: NSImage?
    @State private var isTooLong = false

    var body: some View {
        VStack(spacing: AOMSpace.x4) {
            ZStack {
                if let code {
                    Image(nsImage: code).resizable().interpolation(.none).scaledToFit()
                        .accessibilityLabel("QR code for \(text)")
                } else if isTooLong {
                    Text("This text is too long for a QR code").aomText(AOMFont.body, AOMColor.textGuide)
                }
            }
            .frame(width: AOMSize.qrCode, height: AOMSize.qrCode)
            .padding(AOMSpace.x3)
            // Always on white, so a phone reads it in Dark too.
            // The shadow is the plate's: on both, the code drew a second edge.
            .background { RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous).fill(.white).aomCardShadow() }
            Text(text).aomText(AOMFont.body, AOMColor.textGuide).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            HStack(spacing: AOMSpace.x2) {
                Button("Save as Image…", action: save).disabled(code == nil)
                Button("Copy Image") { AOMMakers.copyQR(text) }.aomPrimaryButton().keyboardShortcut("c", modifiers: .command).disabled(code == nil)
            }
            .controlSize(.large)
        }
        .padding(AOMSpace.x5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AOMColor.canvas)
        .aomButtonDefaults()
        .task(id: text) {
            let text = text
            let made = await Task.detached(priority: .userInitiated) { AOMMakers.qr(text, side: AOMSize.qrCode * 2) }.value
            code = made
            isTooLong = made == nil
        }
    }

    private func save() {
        let panel = AOMFilePicker.save(name: "QR Code.png", types: [.png])
        AOMOverlayActivation.begin(panel) { response in
            guard response == .OK, let url = panel.url,
                  let tiff = AOMMakers.qr(text, side: 1_024)?.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            do { try png.write(to: url, options: .atomic) } catch {
                GestureHUD.shared.show(title: "Couldn't Save the QR Code", detail: error.localizedDescription, icon: "exclamationmark.triangle.fill")
            }
        }
    }
}

/// The Focus page's timers: a length to start and the ones that run.
struct AOMTimersSection: View {
    @ObservedObject private var center = AOMTimers.shared
    @State private var label = ""

    private var timers: [AOMQuickTimer] { PresetManager.isUIPreview ? AOMTimers.previewTimers : center.timers }

    var body: some View {
        AOMSection("Timers", detail: timers.isEmpty ? nil : "\(timers.count) running",
                   help: "Type “timer 10 tea” in the launcher from anywhere. A timer keeps its time through sleep and rings after AOM restarts.") {
            // 9.16: a length alone didn't say whether a press chose it or began it.
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text("A press starts one at once. It only rings: no app is hidden, and a focus session goes on beside it.")
                    .aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x2) { starts; Spacer(minLength: 0); name }
                    VStack(alignment: .leading, spacing: AOMSpace.x2) { HStack(spacing: AOMSpace.x2) { starts }; name }
                }
            }
            .padding(AOMSpace.x3)
            ForEach(timers) { timer in AOMTimerRow(timer: timer) }
        }
    }

    private var starts: some View {
        ForEach([3, 5, 10, 15, 30, 60], id: \.self) { minutes in
            Button { start(minutes) } label: { Label("\(minutes) min", systemImage: "play.fill") }
                .controlSize(.large)
                .help("Starts a \(minutes) minute timer now")
                .accessibilityLabel("Start a \(minutes) minute timer")
        }
        .fixedSize()
    }

    private var name: some View {
        TextField("Name for the next one", text: $label).textFieldStyle(.roundedBorder).frame(width: AOMSpace.x12 * 3.5)
            .accessibilityLabel("Name for the next timer")
    }

    private func start(_ minutes: Int) {
        if center.start(seconds: minutes * 60, label: label.trimmingCharacters(in: .whitespaces)) != nil { label = "" }
    }
}

struct AOMTimerRow: View {
    let timer: AOMQuickTimer
    @State private var isVisible = false

    var body: some View {
        Group {
            if isVisible, !timer.isPaused {
                TimelineView(.periodic(from: .now, by: 1)) { row($0.date) }
            } else {
                row(Date())
            }
        }
        .aomOnPageVisibilityChange { isVisible = $0 }
        .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.x3) }
    }

    private func row(_ now: Date) -> some View {
        HStack(spacing: AOMSpace.x3) {
            AOMRing(fraction: timer.progress(at: now), tint: .amber, lineWidth: 4).frame(width: AOMSpace.x7, height: AOMSpace.x7)
            VStack(alignment: .leading, spacing: 0) {
                Text(timer.title).aomText(AOMFont.headline, AOMColor.text).lineLimit(1)
                Text(timer.isPaused ? "Paused" : timer.end.map { "Rings at " + $0.aomTime } ?? "")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
            }
            Spacer(minLength: 0)
            Text(AOMIslandModel.clock(Int(timer.remaining(at: now).rounded(.up)))).aomText(AOMFont.metricLarge, AOMColor.text)
            Button("+1 min") { AOMTimers.shared.add(60, to: timer.id) }
            AOMIconButton(timer.isPaused ? "play.fill" : "pause.fill", label: timer.isPaused ? "Resume" : "Pause") { AOMTimers.shared.toggle(timer.id) }
            AOMIconButton("xmark", label: "Cancel \(timer.title)") { AOMTimers.shared.cancel(timer.id) }
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(minHeight: AOMSize.boardRow)
    }
}

extension AOMTimers {
    /// UI previews show two fixed timers, never the person's.
    static let previewTimers: [AOMQuickTimer] = {
        var paused = AOMQuickTimer(label: "Laundry", length: 2_700, now: Date())
        paused.pause(at: Date().addingTimeInterval(900))
        return [AOMQuickTimer(label: "Tea", length: 300, now: Date().addingTimeInterval(-110)), paused]
    }()
}
