import AOMCore
import AppKit
import SwiftUI

// 8.16 (feature spec N08): spring-loaded destinations. Hold a dragged item
// over a closed pinboard or a folder for a quarter second and it opens, so
// the drop can land inside it (NSSpringLoadingDestination, Finder's
// spring-loaded folders, the HIG on drag and drop). Passing over without
// stopping does nothing; letting go anywhere else puts the view back.

/// The drag's state, pure for tests: which target is being held over, which
/// one opened, and whether the drag ended in a drop.
struct AOMSpringLoadState: Equatable {
    enum Effect: Equatable { case none, startDwell(String), cancelDwell, open(String), revert }

    private(set) var dwellingKey: String?
    private(set) var openKey: String?
    private(set) var opened = false
    private(set) var dropped = false

    /// The pointer reached a target.
    mutating func enter(_ key: String) -> Effect {
        guard !dropped, key != openKey, key != dwellingKey else { return .none }
        dwellingKey = key
        return .startDwell(key)
    }

    /// The pointer left a target. Only that target's dwell stops; an opened
    /// target stays open so the drop can land inside it.
    mutating func exit(_ key: String) -> Effect {
        guard dwellingKey == key else { return .none }
        dwellingKey = nil
        return .cancelDwell
    }

    mutating func dwellElapsed(_ key: String) -> Effect {
        guard dwellingKey == key, !dropped else { return .none }
        dwellingKey = nil
        openKey = key
        opened = true
        return .open(key)
    }

    mutating func drop() {
        dropped = true
        dwellingKey = nil
    }

    /// The drag ended: what was opened goes back unless something was dropped.
    mutating func release() -> Effect {
        let effect: Effect = opened && !dropped ? .revert : .none
        self = AOMSpringLoadState()
        return effect
    }
}

enum AOMSpringLoading {
    /// One hold time for every spring-loaded target (the spec asks for
    /// 0.2–0.3 s; Finder's default spring-loading delay is near the middle).
    static let dwell: TimeInterval = 0.25

    /// "Drop to add to Receipts".
    static func sentence(_ verb: String, _ target: String) -> String { "Drop to \(verb) \(target)" }
}

/// Runs the hold timer and watches for the end of the drag. Nothing runs
/// unless a drag is over a target.
@MainActor
final class AOMSpringLoader: ObservableObject {
    @Published private(set) var state = AOMSpringLoadState()
    private var dwellTask: Task<Void, Never>?
    private var releaseTimer: Timer?
    private var revertAction: (() -> Void)?

    func targeted(_ key: String, _ inside: Bool, sentence: String, open: @escaping () -> Void, revert: @escaping () -> Void) {
        if inside { enter(key, sentence: sentence, open: open, revert: revert) } else { exit(key) }
    }

    func enter(_ key: String, sentence: String, open: @escaping () -> Void, revert: @escaping () -> Void) {
        guard case .startDwell = state.enter(key) else { return }
        dwellTask?.cancel()
        dwellTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AOMSpringLoading.dwell * 1_000_000_000))
            guard let self, !Task.isCancelled, case .open = self.state.dwellElapsed(key) else { return }
            if self.revertAction == nil { self.revertAction = revert }
            open()
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: "Opened. \(sentence)", .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
            self.watchRelease()
        }
    }

    func exit(_ key: String) {
        if case .cancelDwell = state.exit(key) { dwellTask?.cancel(); dwellTask = nil }
    }

    func drop() {
        dwellTask?.cancel(); dwellTask = nil
        state.drop()
        // A drop before anything opened ends the session at once.
        if !state.opened { _ = state.release() }
    }

    private func watchRelease() {
        guard releaseTimer == nil else { return }
        releaseTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                // 9.3.1: the view went away while the item was still held (a
                // panel that closes as a drag leaves it). Nobody was left to
                // stop this, and it ran ten times a second until AOM quit.
                guard let self else { timer.invalidate(); return }
                guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
                timer.invalidate()
                self.releaseTimer = nil
                // The drop handler runs just after the button comes up.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    let effect = self.state.release()
                    if effect == .revert { self.revertAction?() }
                    self.revertAction = nil
                }
            }
        }
    }
}

/// The hold's feedback on a target: an outline that fills over the hold
/// (a still outline with Reduce Motion), and once open, the sentence that
/// says what a drop will do.
struct AOMSpringFeedback: ViewModifier {
    let dwelling: Bool
    let open: Bool
    let sentence: String
    var radius: CGFloat = AOMRadius.control
    var sentenceBelow = true

    func body(content: Content) -> some View {
        content
            .overlay {
                if dwelling { AOMSpringOutline(radius: radius).allowsHitTesting(false) }
            }
            .overlay(alignment: sentenceBelow ? .bottom : .top) {
                if open {
                    Label(sentence, systemImage: "arrow.down.circle.fill")
                        .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                        .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x1)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(AOMColor.accent, lineWidth: 1))
                        .fixedSize()
                        .offset(y: sentenceBelow ? AOMSpace.x8 : -AOMSpace.x8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct AOMSpringOutline: View {
    let radius: CGFloat
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if reduceMotion {
                shape.strokeBorder(AOMColor.accent, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            } else {
                shape.inset(by: 1).trim(from: 0, to: progress)
                    .stroke(AOMColor.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .onAppear { withAnimation(.linear(duration: AOMSpringLoading.dwell)) { progress = 1 } }
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    func aomSpringFeedback(dwelling: Bool, open: Bool, sentence: String, radius: CGFloat = AOMRadius.control,
                           sentenceBelow: Bool = true) -> some View {
        modifier(AOMSpringFeedback(dwelling: dwelling, open: open, sentence: sentence, radius: radius, sentenceBelow: sentenceBelow))
    }
}
