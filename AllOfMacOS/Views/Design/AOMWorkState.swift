import SwiftUI

// 9.16 (UI/UX spec 2 and 4): a switch says what was chosen, never whether it
// does anything now. What the feature is really doing stands beside it: one
// word with its own symbol, the reason, and the step that helps. It comes from
// the engine or the permission itself; what can't be read says so.

struct AOMWorkState: Equatable {
    enum Kind: String, CaseIterable {
        /// It acts on something now.
        case working
        /// It is ready and its moment hasn't come.
        case waiting
        /// There is nothing it may act on: no rule, no app.
        case noTarget
        /// macOS hasn't allowed it.
        case needsAccess
        case paused
        case off
        /// It can't work here, whatever is switched on.
        case unsupported
        case failed
        /// It couldn't be read.
        case unknown

        var title: String {
            switch self {
            case .working: return "Working"
            case .waiting: return "Waiting"
            case .noTarget: return "Nothing Chosen"
            case .needsAccess: return "Needs Access"
            case .paused: return "Paused"
            case .off: return "Off"
            case .unsupported: return "Not Used Here"
            case .failed: return "Failed"
            case .unknown: return "Not Known"
            }
        }

        var tone: AOMTone {
            switch self {
            case .working: return .success
            case .waiting, .off, .unsupported, .paused, .unknown: return .neutral
            case .noTarget: return .info
            case .needsAccess: return .warning
            case .failed: return .danger
            }
        }

        var symbol: String {
            switch self {
            case .working: return "checkmark.circle.fill"
            case .waiting: return "clock"
            case .noTarget: return "circle.dashed"
            case .needsAccess: return "lock.fill"
            case .paused: return "pause.circle.fill"
            case .off: return "circle"
            case .unsupported: return "minus.circle"
            case .failed: return "exclamationmark.triangle.fill"
            case .unknown: return "questionmark.circle"
            }
        }
    }

    let kind: Kind
    /// Why, and what would change it. Empty when the word says it all.
    var reason = ""

    init(_ kind: Kind, _ reason: String = "") {
        self.kind = kind
        self.reason = reason
    }

    var spoken: String { reason.isEmpty ? kind.title : "\(kind.title). \(reason)" }
}

/// The word and the reason on one line, the reason under it where there is no room.
struct AOMStateLine: View {
    let state: AOMWorkState

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: AOMSpace.x2) {
                pill
                if !state.reason.isEmpty { reason.fixedSize() }
            }
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                pill
                if !state.reason.isEmpty { reason.fixedSize(horizontal: false, vertical: true) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now: \(state.spoken)")
    }

    private var pill: some View { AOMStatusPill(state.kind.title, tone: state.kind.tone, symbol: state.kind.symbol) }
    private var reason: some View { Text(state.reason).aomText(AOMFont.callout, AOMColor.textGuide) }
}

/// The same as a row under a switch, with the step that helps at its end.
struct AOMStateRow<Action: View>: View {
    let state: AOMWorkState
    @ViewBuilder var action: Action

    init(_ state: AOMWorkState, @ViewBuilder action: () -> Action) {
        self.state = state
        self.action = action()
    }

    var body: some View {
        HStack(alignment: .center, spacing: AOMSpace.x3) {
            AOMStateLine(state: state).frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(.leading, AOMSpace.rowSymbolInset)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
    }
}

extension AOMStateRow where Action == EmptyView {
    init(_ state: AOMWorkState) { self.init(state) { EmptyView() } }
}
