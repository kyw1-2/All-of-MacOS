import AOMCore
import AppKit
import SwiftUI
import Vision
import ImageIO
import UniformTypeIdentifiers

/// Uses the native macOS sharing picker with the rendered document.
struct AnnotationShareButton: NSViewRepresentable {
    /// Renders the document when Share is clicked; rendering it on every view
    /// update (3.3) cost a full render per change on large images.
    let render: () -> CGImage?
    let scale: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Share")!,
                              target: context.coordinator, action: #selector(Coordinator.share(_:)))
        button.isBordered = false
        button.toolTip = "Share"
        button.setAccessibilityLabel("Share")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.render = render
        context.coordinator.scale = scale
        // The capsule behind the button is drawn by SwiftUI (`AOMColor.track`),
        // so it follows the window's appearance; a layer colour resolved here
        // came out dark in a light window when the main window was dark.
    }

    final class Coordinator: NSObject {
        var render: (() -> CGImage?)?
        var scale: CGFloat = 2
        private var picker: NSSharingServicePicker?
        @objc func share(_ sender: NSButton) {
            guard let rendered = render?() else { NSSound.beep(); return }
            let image = NSImage(cgImage: rendered, size: NSSize(width: CGFloat(rendered.width) / scale,
                                                                height: CGFloat(rendered.height) / scale))
            let picker = NSSharingServicePicker(items: [image])
            self.picker = picker
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }
}

/// A compact colour row used inside the background settings.
struct ColorSwatchRow: View {
    @Binding var selection: AnnotationColor

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
            ForEach(AnnotationColor.allCases) { choice in
                Button { selection = choice } label: {
                    RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                        .fill(Color(nsColor: choice.nsColor))
                        .frame(height: 18)
                        .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                            .stroke(selection == choice ? Color.accentColor : AOMFill.page(.pressed),
                                    lineWidth: selection == choice ? 2 : 1))
                }
                .buttonStyle(.plain)
                .help(choice.displayName)
            }
        }
    }
}

/// Draws the object currently being dragged, before it is committed.
struct DraftOverlay: View {
    let object: AnnotationObject
    let fit: CGFloat
    let scale: CGFloat

    var body: some View {
        let rect = object.rect.scaled(by: fit)
        let color = Color(nsColor: object.style.resolvedColor)
        Group {
            switch object.kind {
            case .rectangle:
                RoundedRectangle(cornerRadius: object.resolvedCornerRadius * fit, style: .circular).path(in: rect)
                    .stroke(color, lineWidth: object.style.thickness * fit)
            case .filledRectangle:
                RoundedRectangle(cornerRadius: object.resolvedCornerRadius * fit, style: .circular).path(in: rect).fill(color)
            case .ellipse:
                Ellipse().path(in: rect).stroke(color, lineWidth: object.style.thickness * fit)
            case .line:
                Path { path in
                    let (start, end) = object.lineEndpoints
                    path.move(to: start.scaled(by: fit))
                    path.addLine(to: end.scaled(by: fit))
                }.stroke(color, lineWidth: object.style.thickness * fit)
            case .arrow:
                // From where the drag started to where it is, like the export.
                Path { path in
                    let (start, end) = object.lineEndpoints
                    path.move(to: start.scaled(by: fit))
                    path.addLine(to: end.scaled(by: fit))
                }.stroke(color, style: StrokeStyle(lineWidth: object.style.thickness * fit, lineCap: .round))
            case .blur:
                Rectangle().path(in: rect).fill(Color.gray.opacity(0.25))
                    .overlay(Rectangle().path(in: rect).stroke(Color.white.opacity(0.5), lineWidth: 1))
            case .redact:
                // Preview matches the opaque export: no semi-transparent "privacy" mask.
                Rectangle().path(in: rect).fill(Color.black)
            case .secureBlur:
                // Opaque placeholder while dragging; the secure pixels render on release.
                Rectangle().path(in: rect).fill(Color(white: 0.45))
                    .overlay(Image(systemName: "lock.fill").foregroundStyle(.white.opacity(0.8))
                        .position(x: rect.midX, y: rect.midY))
            case .pixelate:
                Rectangle().path(in: rect).fill(Color.black.opacity(0.35))
                    .overlay(Rectangle().path(in: rect).stroke(Color.white.opacity(0.6), lineWidth: 1))
            case .spotlight:
                if object.style.spotlightShape == .ellipse {
                    Ellipse().path(in: rect).stroke(Color.white, lineWidth: 1)
                } else {
                    Rectangle().path(in: rect).stroke(Color.white, lineWidth: 1)
                }
            case .draw, .drawHighlight:
                Path { path in
                    let points = object.points.map { $0.scaled(by: fit) }
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for point in points.dropFirst() { path.addLine(to: point) }
                }
                .stroke(color.opacity(object.kind == .drawHighlight ? 0.4 : 1),
                        style: StrokeStyle(lineWidth: object.style.thickness * fit, lineCap: .round, lineJoin: .round))
            default:
                Rectangle().path(in: rect).stroke(color, lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The eight resize handles on a selected object.
/// 7.61 (Oracle function review E029): the annotation editor's handles are
/// the selection overlay's eight, in the same order, with the editor's resize.
typealias ResizeHandle = SelectionHandle

extension SelectionHandle {
    /// The corner, or the middle of the side, across from this handle: what
    /// stays where it is.
    func across(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX - xDirection * rect.width / 2, y: rect.midY - yDirection * rect.height / 2)
    }

    /// Returns `rect` resized by moving this handle to `point`.
    func resize(_ rect: CGRect, to point: CGPoint) -> CGRect {
        var minX = rect.minX, minY = rect.minY, maxX = rect.maxX, maxY = rect.maxY
        switch self {
        case .topLeft: minX = point.x; minY = point.y
        case .top: minY = point.y
        case .topRight: maxX = point.x; minY = point.y
        case .right: maxX = point.x
        case .bottomRight: maxX = point.x; maxY = point.y
        case .bottom: maxY = point.y
        case .bottomLeft: minX = point.x; maxY = point.y
        case .left: minX = point.x
        }
        // Never let a drag invert the rect; a zero-width object cannot be
        // selected again, so a minimum is enforced instead.
        return CGRect(x: min(minX, maxX), y: min(minY, maxY),
                      width: max(4, abs(maxX - minX)), height: max(4, abs(maxY - minY)))
    }
}

extension CGRect {
    func scaled(by factor: CGFloat) -> CGRect {
        CGRect(x: minX * factor, y: minY * factor, width: width * factor, height: height * factor)
    }
}

extension CGPoint {
    func scaled(by factor: CGFloat) -> CGPoint {
        CGPoint(x: x * factor, y: y * factor)
    }
}

extension CGSize {
    func scaled(by factor: CGFloat) -> CGSize {
        CGSize(width: width * factor, height: height * factor)
    }
}

/// Dedicated pixel-dimension dialog, separate from crop selection. Mirrors the
/// source NIB's *functional* controls with an independently implemented UI.
struct AnnotationResizeDialog: View {
    @Environment(\.dismiss) private var dismiss
    private let originalWidth: Int
    private let originalHeight: Int
    private let onResize: (Int, Int, Bool) -> Void

    @State var width: Int
    @State var height: Int
    @State var keepAspect = true
    @State var flattenAnnotations = false
    @State private var usePercent = false

    init(pixelWidth: Int, pixelHeight: Int,
         onResize: @escaping (Int, Int, Bool) -> Void) {
        self.originalWidth = pixelWidth
        self.originalHeight = pixelHeight
        self.onResize = onResize
        _width = State(initialValue: pixelWidth)
        _height = State(initialValue: pixelHeight)
    }

    // TextField accepts arbitrary signed integers. Clamp intermediate Double
    // conversions to avoid traps on excessively large entered percentages.
    private func safePixels(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        let maxConvertible = Double(Int.max / 4)
        return Int(min(maxConvertible, max(-maxConvertible, value.rounded())))
    }

    private var widthEntry: Binding<Int> {
        Binding(
            get: {
                usePercent ? safePixels(Double(width) / Double(max(1, originalWidth)) * 100) : width
            },
            set: { entered in
                width = safePixels(usePercent
                    ? Double(entered) * Double(originalWidth) / 100
                    : Double(entered))
                if keepAspect {
                    height = safePixels(Double(width) * Double(originalHeight) /
                                        Double(max(1, originalWidth)))
                }
            }
        )
    }

    private var heightEntry: Binding<Int> {
        Binding(
            get: {
                usePercent ? safePixels(Double(height) / Double(max(1, originalHeight)) * 100) : height
            },
            set: { entered in
                height = safePixels(usePercent
                    ? Double(entered) * Double(originalHeight) / 100
                    : Double(entered))
                if keepAspect {
                    width = safePixels(Double(height) * Double(originalWidth) /
                                       Double(max(1, originalHeight)))
                }
            }
        )
    }

    private var dimensionsValid: Bool {
        width > 0 && height > 0 && width <= 16384 && height <= 16384 &&
            Int64(width) * Int64(height) <= 100_000_000
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Resize Image").font(AOMFont.headline)
            Text("Original size: \(originalWidth) × \(originalHeight) pixels")
                .font(AOMFont.caption).foregroundStyle(.aomGuide)

            HStack(spacing: 12) {
                TextField("Width", value: widthEntry, format: .number)
                    .accessibilityLabel("Resize width")
                Button { keepAspect.toggle() } label: {
                    Image(systemName: keepAspect ? "link" : "link.slash")
                        .foregroundStyle(keepAspect ? Color.accentColor : Color.secondary)
                        .frame(width: 24, height: 24)
                }.buttonStyle(.plain)
                    .help(keepAspect ? "Unlock aspect ratio" : "Lock aspect ratio")
                    .accessibilityLabel("Preserve aspect ratio")
                    .accessibilityValue(keepAspect ? "On" : "Off")
                TextField("Height", value: heightEntry, format: .number)
                    .accessibilityLabel("Resize height")
                AOMPopUp("Units", selection: $usePercent, fills: true) {
                    Text("Pixels (px)").tag(false)
                    Text("Percent (%)").tag(true)
                }
                .labelsHidden().frame(width: 100)
            }
            .textFieldStyle(.roundedBorder)

            Toggle("Preserve aspect ratio", isOn: $keepAspect)
                .onChange(of: keepAspect) { _, enabled in
                    if enabled {
                        height = safePixels(Double(width) * Double(originalHeight) /
                                            Double(max(1, originalWidth)))
                    }
                }

            Toggle("Flatten Annotations", isOn: $flattenAnnotations)
            AOMFootnote("Annotations become part of the picture", detail: "This action will flatten all annotations, making them uneditable.")
                .font(AOMFont.caption).foregroundStyle(.aomGuide)

            if !dimensionsValid {
                AOMFootnote("1–16,384 px per side, 100 MP at most", detail: "Dimensions must be 1–16,384 pixels and at most 100 million pixels total.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.dangerText)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Resize") { onResize(width, height, flattenAnnotations) }
                    .keyboardShortcut(.defaultAction).aomPrimaryButton()
                    .disabled(!dimensionsValid)
            }
        }
        .padding(22)
        .frame(width: 510)
    }
}

/// Normalized Vision bounding-box conversion, independent from view dimensions.
/// Vision uses bottom-left origin; annotation objects use top-left points.
enum AnnotationSmartTextMatcher {
    static func annotationRect(from box: CGRect, pixelSize: CGSize, scale: CGFloat) -> CGRect {
        guard scale.isFinite, scale > 0 else { return .zero }
        let pointWidth = pixelSize.width / scale
        let pointHeight = pixelSize.height / scale
        return CGRect(x: box.minX * pointWidth,
                      y: (1 - box.maxY) * pointHeight,
                      width: box.width * pointWidth,
                      height: box.height * pointHeight)
    }
}

/// An OCR/face privacy pass must observe one immutable rendered revision.
/// A removed cover, moved shape or reordered layer can reveal pixels that the
/// recognizer never saw. Ordinary blur and pixelation are not secure covers.
struct AnnotationPrivacyScan {
    let document: AnnotationDocument
    let scale: CGFloat

    init(_ document: AnnotationDocument, scale: CGFloat) {
        self.document = document
        self.scale = scale
    }

    var readableLayers: [AnnotationObject] { Self.readable(document) }

    private static func readable(_ document: AnnotationDocument) -> [AnnotationObject] {
        document.objects.filter { !$0.kind.isRedaction || $0.kind.isSecureRedaction }
    }

    /// Every layer that was looked at is still there as it was, in its order.
    /// An arrow or a cover drawn meanwhile shows nothing new and stops nothing;
    /// a picture or words put on it weren't read.
    func isCurrent(_ current: AnnotationDocument, scale: CGFloat) -> Bool {
        guard self.scale == scale, document.croppedImage === current.croppedImage else { return false }
        let seen = readableLayers, ids = Set(seen.map(\.id)), now = Self.readable(current)
        return now.filter { ids.contains($0.id) } == seen
            && !now.contains { !ids.contains($0.id) && ($0.kind == .image || $0.kind == .text) }
    }

    func render() async -> CGImage? {
        let layers = readableLayers
        let snapshot = document, scale = scale
        return await Task.detached(priority: .userInitiated) {
            snapshot.renderFlat(objects: layers, scale: scale)
        }.value
    }
}

/// Comparable snapshot of everything the user can change in the editor.
struct AnnotationSavedState: Equatable {
    let objects: [AnnotationObject]
    let cropRect: CGRect?
    let background: AnnotationBackground
    let baseImage: CGImage

    init(_ document: AnnotationDocument) {
        objects = document.objects
        cropRect = document.cropRect
        background = document.background
        baseImage = document.baseImage
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.objects == rhs.objects && lhs.cropRect == rhs.cropRect
            && lhs.background == rhs.background && lhs.baseImage === rhs.baseImage
    }
}

/// 9.3.1: which states of a document were written, and where.
struct AnnotationSaves {
    /// The last one a picture was written from; at first the one opened.
    private(set) var picture: AnnotationSavedState
    /// That picture; nil while it is the one that was opened.
    private var pictureURL: URL?
    /// The one the project's file holds; nil without a project.
    private var project: AnnotationSavedState?

    init(opened: AnnotationSavedState, isProject: Bool = false) {
        picture = opened
        project = isProject ? opened : nil
    }

    mutating func wrotePicture(_ state: AnnotationSavedState, to file: URL?) {
        picture = state
        pictureURL = file
    }

    mutating func wroteProject(_ state: AnnotationSavedState) { project = state }

    /// Closing would lose something of `state`: what no picture shows, or, once
    /// there is a project, the layers it doesn't have, in a picture or not.
    func loses(_ state: AnnotationSavedState) -> Bool { state != project ?? picture }

    /// The file that shows `state`. `opened`: the one the editor began with.
    func file(showing state: AnnotationSavedState, opened: URL?) -> URL? { state == picture ? pictureURL ?? opened : nil }
}

/// The editor bar's own size the shared scale has no token for.
enum AnnotationBarMetrics {
    /// One tool in the segmented tool group: 34 pt keeps the 28 pt hit area
    /// and fits all fifteen tools beside the output actions at 1120 pt.
    static let toolWidth: CGFloat = 34
}
