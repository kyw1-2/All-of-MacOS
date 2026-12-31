import AOMCore
import AppKit
import SwiftUI

/// 9.4 (Scan with iPhone): macOS itself offers the iPhones and iPads nearby
/// in a menu; what they photograph comes into this window and the captures.
struct PhoneScanView: View {
    static let window = "phone-scan"

    @ObservedObject var model: PhoneScanModel

    var body: some View {
        AOMToolScaffold(focus: model.pages.isEmpty ? nil : model.pages.count == 1 ? "1 page" : "\(model.pages.count) pages",
                        help: "Your iPhone or iPad opens its camera when you choose it. It has to use the same Apple Account as this Mac, with Wi-Fi and Bluetooth on for both. The pages go into your captures.",
                        helpTopic: "Scan with iPhone", showsStatus: false) {
            if model.pages.isEmpty {
                PhoneScanButton(title: "Choose iPhone or iPad…") { model.take($0) }.fixedSize()
            } else {
                PhoneScanButton(title: "Add Pages…") { model.take($0, adding: true) }.fixedSize()
                PhoneScanButton(title: "New Scan…") { model.take($0) }.fixedSize()
                    .help("Starts over here. The pages you have stay in your captures.")
            }
            Spacer(minLength: AOMSpace.x2)
            if model.pages.indices.contains(model.selected) {
                let page = model.selected
                Button(model.pages.count == 1 ? "Copy Table" : "Table of Page \(page + 1)…") { AOMFileToolsLauncher.copyTable(model.pages[page]) }
                    .monospacedDigit()
                    .help(model.pages.count == 1 ? "Opens the page’s table as cells" : "Opens the table of page \(page + 1) as cells. Press another page to choose it.")
                Button("Receipt Rows…") { AOMFileToolsLauncher.receiptRows(model.pages) }
                    .help("Each page is one receipt: date, merchant, amount and currency for a spreadsheet")
                Button(model.isReading ? "Reading…" : model.pages.count == 1 ? "Copy Text" : "Copy All Text") { model.copyText() }
                    .aomPrimaryButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isReading)
            }
        } content: {
            if let problem = model.problem {
                AOMNotice(.warning, "Nothing Arrived", detail: problem) { Button("Dismiss") { model.forgetProblem() } }
            }
            if model.pages.isEmpty {
                AOMEmptyState("Nothing Scanned Yet", systemImage: "iphone.gen3",
                              message: "Choose your iPhone or iPad above, then take the photo or scan on it. Same Apple Account, Wi-Fi and Bluetooth on for both.")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: AOMSpace.x3) {
                        ForEach(model.pages.indices, id: \.self) { index in
                            let isSelected = index == model.selected && model.pages.count > 1
                            Button { model.select(index) } label: {
                                VStack(spacing: AOMSpace.x1) {
                                    Image(decorative: model.pages[index], scale: 2)
                                        .resizable().aspectRatio(contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                                        .overlay { RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 1) }
                                    if model.pages.count > 1 {
                                        Text("\(index + 1)").aomText(AOMFont.callout.weight(isSelected ? .semibold : .regular).monospacedDigit(), isSelected ? AOMColor.text : AOMColor.textGuide)
                                    }
                                }
                                .padding(AOMSpace.x2)
                                .background(isSelected ? AOMColor.sunken : .clear, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Page \(index + 1)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.aomQuiet)
            }
        }
        .frame(minWidth: 640, minHeight: 320)
    }
}

/// The button whose menu macOS fills with the devices nearby. It takes the
/// answer itself, as the one that has the keys in this window.
struct PhoneScanButton: NSViewRepresentable {
    let title: String
    let take: @MainActor (NSPasteboard) -> Bool

    func makeNSView(context: Context) -> Face { Face(title: title, take: take) }

    func updateNSView(_ button: Face, context: Context) {
        button.take = take
        if button.title != title { button.title = title }
    }

    final class Face: NSButton, NSServicesMenuRequestor {
        var take: @MainActor (NSPasteboard) -> Bool

        init(title: String, take: @escaping @MainActor (NSPasteboard) -> Bool) {
            self.take = take
            super.init(frame: .zero)
            self.title = title
            bezelStyle = .push
            controlSize = .large
            // The shape of the buttons beside it.
            if #available(macOS 26, *) { borderShape = .capsule }
            target = self
            action = #selector(open)
            setAccessibilityHelp("Opens a menu with the devices nearby")
        }

        required init?(coder: NSCoder) { nil }
        override var acceptsFirstResponder: Bool { true }

        /// macOS asks who can use a picture, and fills the menu if there is one.
        override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
            if let returnType, NSImage.imageTypes.contains(returnType.rawValue) { return self }
            return super.validRequestor(forSendType: sendType, returnType: returnType)
        }

        func readSelection(from pasteboard: NSPasteboard) -> Bool { take(pasteboard) }

        func devices() -> NSMenu {
            let menu = NSMenu(title: title)
            let device = NSMenuItem(title: "Import from iPhone or iPad", action: nil, keyEquivalent: "")
            device.identifier = NSMenuItem.importFromDeviceIdentifier
            menu.addItem(device)
            menu.addItem(.separator())
            let note = NSMenuItem(title: "Not listed? Same Apple Account, Wi-Fi and Bluetooth on", action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
            return menu
        }

        @objc private func open() {
            window?.makeFirstResponder(self)
            let place = convert(NSPoint(x: bounds.minX, y: isFlipped ? bounds.maxY + 4 : bounds.minY - 4), to: nil)
            // As a context menu of this view: AppKit fills in what the view can take.
            guard let window, let event = NSEvent.mouseEvent(with: .leftMouseDown, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            NSMenu.popUpContextMenu(devices(), with: event, for: self)
        }
    }
}

extension AOMFileToolsLauncher {
    /// `pages`: only the pictures of the previews.
    static func scanWithPhone(pages: [CGImage] = []) {
        AOMToolWindows.shared.show(PhoneScanView.window, title: "Scan with iPhone", size: NSSize(width: 720, height: 460),
                                   minSize: NSSize(width: 640, height: 320), autosave: "AOMPhoneScanWindow") {
            PhoneScanView(model: PhoneScanModel(pages: pages))
        }
    }
}
