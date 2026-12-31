import AOMCore
import AppKit

/// 9.4 (B2): ⌘X and ⌘V move files in Finder. AOM moves nothing itself: ⌘X
/// becomes Finder's own ⌘C, and the ⌘V that follows its own "Move Item Here"
/// (⌥⌘V), so a name that is taken is asked about and ⌘Z works as ever. (The
/// way of Command X; nothing is written to the files.)
@MainActor
final class FinderCut: AOMExtraService {
    static let returnOpensKey = "AOMFinderCut.returnOpens"
    private static let claim = "finderCut"

    /// What was cut: Finder's copy of it is still the newest thing copied.
    struct Cut: Equatable {
        var change: Int
        var items: Int

        /// The ⌘V that comes now moves them.
        func isStillThere(change now: Int, holdsFiles: Bool) -> Bool { now == change && holdsFiles }
    }

    enum Transfer: Equatable {
        case idle, waiting(UUID), ready(Cut)

        mutating func accept(_ cut: Cut, for request: UUID) -> Bool {
            guard self == .waiting(request) else { return false }
            self = .ready(cut)
            return true
        }
    }

    // Cancellation on the input thread must also win against a late copy.
    private let transfer = AOMLocked(Transfer.idle)
    private var looks: Timer?

    func start() { settingsChanged() }

    func settingsChanged() {
        let codes = (x: AOMLetterKeys.codeOrUsual("x"), c: AOMLetterKeys.codeOrUsual("c"), v: AOMLetterKeys.codeOrUsual("v"))
        let command = CGEventFlags.maskCommand.rawValue
        var chords = Set([codes.x, codes.c, codes.v].map { KeyTapChord(keyCode: $0, modifiers: command) })
        if UserDefaults.standard.bool(forKey: Self.returnOpensKey) { chords.insert(KeyTapChord(keyCode: 36, modifiers: 0)) }
        AOMFrontAppKeys.shared.set(Self.claim, AOMFrontAppKeys.Claim(
            chords: chords,
            wants: { $0.bundleIdentifier == FinderInFront.bundleID },
            judge: { [transfer] key in
                switch key.keyCode {
                // Esc, or another copy: what was cut stays where it is.
                case KeyTapPlan.escape, codes.c: transfer.value = .idle; return .theirs
                case codes.v: return transfer.withValue { state in
                    if case .ready = state { return .ask }
                    state = .idle
                    return .theirs
                }
                default: return .ask
                }
            },
            answer: { [weak self] key in
                guard let self, key.standing == .asked, key.kind == .down, !key.isRepeat else { return false }
                switch key.keyCode {
                case codes.x: return self.cutsFiles(copy: codes.c)
                case codes.v: return self.moves(paste: codes.v)
                case 36: return self.opens()
                default: return false
                }
            },
            // Another app in front changes nothing: the files are still cut.
            letGo: { [weak self] in
                if let self, self.looks != nil { self.forget() }
            }))
    }

    func stop() {
        AOMFrontAppKeys.shared.set(Self.claim, nil)
        forget()
    }

    private func forget() {
        looks?.invalidate()
        looks = nil
        transfer.value = .idle
    }

    /// Finder's process, unless a name or a search is being typed there.
    private func finderAtFiles() -> pid_t? {
        guard AOMScreenUse.shared.isInUse, let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == FinderInFront.bundleID else { return nil }
        return FinderInFront.isTyping(front.processIdentifier) ? nil : front.processIdentifier
    }

    private static func holdsFiles(_ board: NSPasteboard = .general) -> Bool { board.types?.contains(.fileURL) == true }

    private func cutsFiles(copy: UInt16) -> Bool {
        guard let finder = finderAtFiles() else { return false }
        forget()
        let before = NSPasteboard.general.changeCount
        guard AOMFrontAppKeys.send(copy, .maskCommand, to: finder) else { return false }
        let request = UUID()
        transfer.value = .waiting(request)
        // With nothing chosen Finder copies nothing, and nothing is cut.
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.looks === timer else { timer.invalidate(); return }
                guard self.transfer.value == .waiting(request), ProcessInfo.processInfo.systemUptime <= deadline,
                      AOMScreenUse.shared.isInUse, NSWorkspace.shared.frontmostApplication?.processIdentifier == finder else {
                    self.forget(); return
                }
                let board = NSPasteboard.general
                let change = board.changeCount
                if change != before {
                    timer.invalidate()
                    self.looks = nil
                    guard Self.holdsFiles(board) else { self.forget(); return }
                    let items = max(1, board.pasteboardItems?.count ?? 1)
                    guard board.changeCount == change else { self.forget(); return }
                    guard self.transfer.withValue({ $0.accept(Cut(change: change, items: items), for: request) }) else { return }
                    AOMExtraNotice.say(items == 1 ? "Ready to move" : "\(items) items to move", "⌘V moves", symbol: "scissors", key: "finderCut")
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        looks = timer
        return true
    }

    private func moves(paste: UInt16) -> Bool {
        let board = NSPasteboard.general
        guard case .ready(let cut) = transfer.value, cut.isStillThere(change: board.changeCount, holdsFiles: Self.holdsFiles(board)) else { forget(); return false }
        // Typing a name: ⌘V is about the text, and the files stay cut.
        guard let finder = finderAtFiles() else { return false }
        guard board.changeCount == cut.change, transfer.value == .ready(cut) else { forget(); return false }
        guard AOMFrontAppKeys.send(paste, [.maskCommand, .maskAlternate], to: finder) else { return false }
        forget()
        return true
    }

    private func opens() -> Bool {
        guard let finder = finderAtFiles() else { return false }
        return AOMFrontAppKeys.send(AOMLetterKeys.codeOrUsual("o"), .maskCommand, to: finder)
    }
}
