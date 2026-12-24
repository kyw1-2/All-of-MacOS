import AOMCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// An image waiting for a side ("Add Screenshot From File…").
struct AnnotationPlacementRequest: Identifiable {
    let id = UUID()
    let image: CGImage
    /// The image's own backing scale (from its DPI), used to match point sizes.
    let scale: CGFloat
}

/// Sheet asking where an added image goes. Arrow keys pick a side, Return
/// places it below (the default), L adds it as a free layer (3.3.3), Esc cancels.
struct AnnotationPlacementChooser: View {
    let thumbnail: CGImage
    let choose: (AnnotationCombinePlacement?) -> Void
    /// Adds the image as a movable layer instead of growing the canvas.
    var chooseLayer: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Text("Place Screenshot").font(AOMFont.headline)
            Text(chooseLayer == nil
                 ? "Choose which side of the current image the new screenshot goes on."
                 : "Choose which side of the current image the new screenshot goes on, or add it as a layer you can move, resize and rotate.")
                .font(AOMFont.caption).foregroundStyle(.aomGuide)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    button(.top, key: .upArrow)
                    Color.clear.frame(width: 1, height: 1)
                }
                GridRow {
                    button(.left, key: .leftArrow)
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
                        .frame(width: 96, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                    button(.right, key: .rightArrow)
                }
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    button(.bottom, key: .downArrow)
                    Color.clear.frame(width: 1, height: 1)
                }
            }
            HStack {
                if let chooseLayer {
                    Button { chooseLayer() } label: {
                        Label("Add as Layer", systemImage: "photo.on.rectangle")
                    }
                    .help("Add the image as a layer you can move, resize and rotate (L)")
                    // 9.2: a shortcut that is a letter alone is not heard while Korean is on.
                    .background(CaptureKeyEventHandler { event in
                        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]), AOMKeyLetter.of(event) == "l" else { return false }
                        chooseLayer()
                        return true
                    })
                }
                Spacer()
                Button("Cancel") { choose(nil) }.keyboardShortcut(.cancelAction)
                Button("Place Below") { choose(.bottom) }.keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
        }
        .padding(20)
        .frame(width: chooseLayer == nil ? 360 : 400)
    }

    private func button(_ placement: AnnotationCombinePlacement, key: KeyEquivalent) -> some View {
        Button { choose(placement) } label: {
            Image(systemName: placement.symbol)
                .font(.system(.title2, weight: .semibold))
                .frame(width: 44, height: 36)
        }
        .keyboardShortcut(key, modifiers: [])
        .help("\(placement.title) (arrow key)")
        .accessibilityLabel(placement.title)
    }
}

/// Drop-zone arrows over the canvas while an image is dragged onto it
/// (CleanShot "Place on the right / left / top / bottom").
struct AnnotationDropZoneOverlay: View {
    let active: AnnotationCombinePlacement

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                ForEach(AnnotationCombinePlacement.allCases) { placement in
                    arrow(placement, highlighted: placement == active)
                        .position(position(for: placement, in: size))
                }
                Text(active.title)
                    .aomText(.system(.body, weight: .semibold), .white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .position(x: size.width / 2, y: size.height / 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(active.title)
    }

    private func arrow(_ placement: AnnotationCombinePlacement, highlighted: Bool) -> some View {
        Image(systemName: placement.symbol)
            .aomText(.system(.title2, weight: .bold), highlighted ? Color.white : Color.accentColor)
            .frame(width: 40, height: 40)
            .background(highlighted ? Color.accentColor : Color(nsColor: .windowBackgroundColor).opacity(AOMDim.hover),
                        in: Circle())
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            .scaleEffect(highlighted ? 1.15 : 1)
            .animation(AOMMotion.resolve(.easeOut(duration: 0.12)), value: highlighted)
    }

    private func position(for placement: AnnotationCombinePlacement, in size: CGSize) -> CGPoint {
        switch placement {
        case .top: return CGPoint(x: size.width / 2, y: 28)
        case .bottom: return CGPoint(x: size.width / 2, y: size.height - 28)
        case .left: return CGPoint(x: 28, y: size.height / 2)
        case .right: return CGPoint(x: size.width - 28, y: size.height / 2)
        }
    }
}

/// Accepts image files or image data dropped on the canvas and reports the
/// side under the pointer while dragging. Holding ⌥ while dropping adds the
/// image as a free layer at the pointer instead (3.3.3), when `onDropLayer` is set.
struct AnnotationCanvasDropDelegate: DropDelegate {
    static let acceptedTypes: [UTType] = [.fileURL, .image]

    let canvasSize: CGSize
    @Binding var placement: AnnotationCombinePlacement?
    let onDrop: (CGImage, CGFloat?, AnnotationCombinePlacement) -> Void
    /// Image, its backing scale, and the drop location in the canvas view.
    var onDropLayer: ((CGImage, CGFloat?, CGPoint) -> Void)? = nil
    /// 9.3.1: what was dropped is no picture, or can't be read: any file is
    /// taken, and one that wasn't just did nothing.
    var onUnreadable: (() -> Void)? = nil

    private var dropsAsLayer: Bool { onDropLayer != nil && NSEvent.modifierFlags.contains(.option) }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: Self.acceptedTypes)
    }

    func dropEntered(info: DropInfo) {
        placement = dropsAsLayer ? nil : AnnotationCombinePlacement.zone(for: info.location, in: canvasSize)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        placement = dropsAsLayer ? nil : AnnotationCombinePlacement.zone(for: info.location, in: canvasSize)
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { placement = nil }

    func performDrop(info: DropInfo) -> Bool {
        let side = AnnotationCombinePlacement.zone(for: info.location, in: canvasSize)
        let location = info.location
        let layer = dropsAsLayer ? onDropLayer : nil
        placement = nil
        let handler = onDrop, unreadable = onUnreadable
        func deliver(_ image: CGImage, _ scale: CGFloat?) {
            if let layer { layer(image, scale, location) } else { handler(image, scale, side) }
        }
        if let provider = info.itemProviders(for: [.fileURL]).first {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                let file = url.flatMap(AnnotationImageFile.read)
                DispatchQueue.main.async {
                    if let file { deliver(file.image, file.scale) } else { unreadable?() }
                }
            }
            return true
        }
        if let provider = info.itemProviders(for: [.image]).first {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data, data.count <= 300_000_000, let image = NSImage(data: data),
                      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    DispatchQueue.main.async { unreadable?() }
                    return
                }
                let imageScale = image.size.width > 0 ? CGFloat(cgImage.width) / image.size.width : nil
                DispatchQueue.main.async { deliver(cgImage, imageScale) }
            }
            return true
        }
        return false
    }
}

/// A picture file as the editor takes it, within its limits and unpacked, so
/// that the first drawing doesn't have to. For any thread.
struct AnnotationImageFile: @unchecked Sendable {
    let image: CGImage
    /// By the file's DPI, so a Retina PNG opens at its on-screen size.
    let scale: CGFloat

    static func read(_ url: URL) -> AnnotationImageFile? {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? Int.max) <= 200_000_000,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 32768, height <= 32768,
              Int64(width) * Int64(height) <= 100_000_000,
              let image = upright(source, properties: properties, side: max(width, height)) else { return nil }
        let dpi = (properties[kCGImagePropertyDPIWidth] as? Double) ?? 72
        return AnnotationImageFile(image: image, scale: CGFloat(max(1, min(4, (dpi / 72).rounded()))))
    }

    /// The first picture of a file with its pixels, the right way up. 9.3.1: a
    /// photo from a phone lies on its side in its file and says which way to
    /// turn it; that was left out, and it opened lying down. `side`: the
    /// longer one of the picture.
    static func upright(_ source: CGImageSource, properties: [CFString: Any], side: Int) -> CGImage? {
        guard let turned = properties[kCGImagePropertyOrientation] as? Int, (2...8).contains(turned) else {
            return CaptureHistoryEntry.unpacked(source)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }
}
