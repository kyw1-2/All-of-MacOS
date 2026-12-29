import AOMCore
import AppKit
import SwiftUI

/// 9.4 (U17; Spectacle): what a selected area can become without the editor.
/// The four stand at the end of the selection's bar, ↩ at the one that Return
/// does, which is the choice in Capture Options.
enum CaptureFinish: String, CaseIterable, Identifiable {
    case copy, save, annotate, pin
    var id: String { rawValue }

    var title: String {
        switch self {
        case .copy: "Copy"
        case .save: "Save"
        case .annotate: "Annotate"
        case .pin: "Pin to Screen"
        }
    }

    var symbol: String { verb.symbol }
    private var verb: AOMVerb {
        switch self {
        case .copy: .copy
        case .save: .save
        case .annotate: .annotate
        case .pin: .pinToScreen
        }
    }

    /// With ⌘, as in a list of captures.
    var key: String {
        switch self {
        case .copy: "c"
        case .save: "s"
        case .annotate: "e"
        case .pin: "p"
        }
    }

    static func forKey(_ letter: String) -> CaptureFinish? { allCases.first { $0.key == letter } }

    /// nil for a pin, which no setting has.
    var action: AfterCaptureAction? {
        switch self {
        case .copy: .copyToClipboard
        case .save: .saveToDisk
        case .annotate: .openAnnotate
        case .pin: nil
        }
    }

    /// The one Return does, if it is one of the four.
    static func usual(_ action: AfterCaptureAction) -> CaptureFinish? { allCases.first { $0.action == action } }

    /// What Return does, in a sentence.
    static func words(_ action: AfterCaptureAction) -> String {
        switch action {
        case .showOverlay: "↩ shows it in Quick Access"
        case .copyToClipboard: "↩ copies it"
        case .saveToDisk: "↩ saves it"
        case .openAnnotate: "↩ opens it to annotate"
        case .doNothing: "↩ keeps it in the history"
        }
    }
}

/// An arrow, a box or a cover drawn on the selection itself (9.4, U17;
/// Flameshot). In points of all displays, so a mark stays on what it marks
/// while the selection is moved.
struct CaptureMark: Identifiable, Equatable {
    enum Kind: Int, CaseIterable, Identifiable {
        case arrow = 1, box, cover
        var id: Int { rawValue }
        /// 1, 2 and 3: A and R choose what to capture.
        static func forKey(_ letter: String) -> Kind? { Int(letter).flatMap(Kind.init(rawValue:)) }

        var title: String {
            switch self {
            case .arrow: "Arrow"
            case .box: "Box"
            case .cover: "Black Out"
            }
        }
        var symbol: String {
            switch self {
            case .arrow: "arrow.up.right"
            case .box: "rectangle"
            case .cover: "rectangle.fill"
            }
        }
        var annotation: AnnotationKind {
            switch self {
            case .arrow: .arrow
            case .box: .rectangle
            // Nothing of what is under it is left in the picture.
            case .cover: .redact
            }
        }
    }

    var id = UUID()
    let kind: Kind
    let start: CGPoint
    var end: CGPoint

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// A click that slipped is no mark.
    var isDrawn: Bool { kind == .arrow ? hypot(end.x - start.x, end.y - start.y) >= 6 : rect.width >= 4 && rect.height >= 4 }

    /// The editor's own object, on a capture of `area`.
    func object(on area: CGRect) -> AnnotationObject {
        let move = { (point: CGPoint) in CGPoint(x: point.x - area.minX, y: point.y - area.minY) }
        return AnnotationObject(id: id, kind: kind.annotation, rect: rect.offsetBy(dx: -area.minX, dy: -area.minY),
                                points: kind == .arrow ? [move(start), move(end)] : [])
    }

    /// The capture with its marks in it. nil if it can't be drawn: a cover that
    /// is missing must not go unsaid.
    static func drawn(_ marks: [CaptureMark], on capture: CaptureResult) async -> CaptureResult? {
        var document = AnnotationDocument(baseImage: capture.image)
        document.objects = marks.map { $0.object(on: capture.globalRect) }
        let ready = document, scale = capture.scale
        guard let image = await Task.detached(priority: .userInitiated, operation: { ready.render(scale: scale) }).value else { return nil }
        return CaptureResult(image: image, globalRect: capture.globalRect, scale: capture.scale, kind: capture.kind,
                             windowTitle: capture.windowTitle, capturedAt: capture.capturedAt)
    }
}

/// The marks as they are drawn on the selection.
struct CaptureMarksView: View {
    let marks: [CaptureMark]
    /// From points of all displays to this one's.
    let origin: CGPoint
    /// Nothing outside the selection is captured, nor drawn.
    let clip: CGRect

    var body: some View {
        Canvas { context, _ in
            context.clip(to: Path(clip))
            for mark in marks {
                let rect = mark.rect.offsetBy(dx: -origin.x, dy: -origin.y)
                switch mark.kind {
                case .cover: context.fill(Path(rect), with: .color(.black))
                case .box: context.stroke(Path(rect), with: .color(Color(nsColor: AnnotationStyle().resolvedColor)), lineWidth: AnnotationStyle().thickness)
                case .arrow:
                    let from = CGPoint(x: mark.start.x - origin.x, y: mark.start.y - origin.y), to = CGPoint(x: mark.end.x - origin.x, y: mark.end.y - origin.y)
                    context.stroke(Self.arrow(from, to), with: .color(Color(nsColor: AnnotationStyle().resolvedColor)),
                                   style: StrokeStyle(lineWidth: AnnotationStyle().thickness, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func arrow(_ from: CGPoint, _ to: CGPoint) -> Path {
        let angle = atan2(to.y - from.y, to.x - from.x), head = min(16, hypot(to.x - from.x, to.y - from.y) * 0.4)
        return Path { path in
            path.move(to: from)
            path.addLine(to: to)
            for side in [-1.0, 1] {
                path.move(to: to)
                path.addLine(to: CGPoint(x: to.x - head * cos(angle + side * .pi / 6), y: to.y - head * sin(angle + side * .pi / 6)))
            }
        }
    }
}
