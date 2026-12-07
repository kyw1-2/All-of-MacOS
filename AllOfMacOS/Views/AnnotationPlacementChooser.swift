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
                .font(AOMFont.caption).foregroundStyle(.secondary)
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
                    .keyboardShortcut("l", modifiers: [])
                    .help("Add the image as a layer you can move, resize and rotate")
                }
                Spacer()
                Button("Cancel") { choose(nil) }.keyboardShortcut(.cancelAction)
                Button("Place Below") { choose(.bottom) }.keyboardShortcut(.defaultAction).buttonStyle(AOMPrimaryButtonStyle())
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
                RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                ForEach(AnnotationCombinePlacement.allCases) { placement in
                    arrow(placement, highlighted: placement == active)
                        .position(position(for: placement, in: size))
                }
                Text(active.title)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(.white)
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
            .font(.system(.title2, weight: .bold))
            .foregroundStyle(highlighted ? Color.white : Color.accentColor)
            .frame(width: 40, height: 40)
            .background(highlighted ? Color.accentColor : Color(nsColor: .windowBackgroundColor).opacity(0.9),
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
        let handler = onDrop
        func deliver(_ image: CGImage, _ scale: CGFloat?) {
            if let layer { layer(image, scale, location) } else { handler(image, scale, side) }
        }
        if let provider = info.itemProviders(for: [.fileURL]).first {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, let entry = AnnotationEditorControllerBridge.entry(at: url) else { return }
                DispatchQueue.main.async { deliver(entry.image, entry.scale) }
            }
            return true
        }
        if let provider = info.itemProviders(for: [.image]).first {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data, data.count <= 300_000_000, let image = NSImage(data: data),
                      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                let imageScale = image.size.width > 0 ? CGFloat(cgImage.width) / image.size.width : nil
                DispatchQueue.main.async { deliver(cgImage, imageScale) }
            }
            return true
        }
        return false
    }
}

/// Off-main image loading for drops (the controller's helper is main-actor free).
enum AnnotationEditorControllerBridge {
    static func entry(at url: URL) -> (image: CGImage, scale: CGFloat)? {
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? Double) ?? 72
        return (image, CGFloat(max(1, min(4, (dpi / 72).rounded()))))
    }
}
