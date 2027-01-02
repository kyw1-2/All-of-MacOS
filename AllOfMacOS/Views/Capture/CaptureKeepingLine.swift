import AOMCore
import SwiftUI

/// 9.16.0: what AOM does with a capture that has no file, in the words of the
/// settings that decide it (Capture Settings, History Size and Keep For).
struct CaptureKeeping: Equatable {
    /// Pictures without a file, and how many of them are kept by hand.
    let unsaved: Int
    /// 0: no limit in days.
    let days: Int
    let capacity: Int
    /// Where Save puts them, or nil where Capture Settings asks each time.
    let folder: String?

    @MainActor init(unsaved: Int, history: CaptureHistory? = nil) {
        self.init(unsaved: unsaved, days: (history ?? .shared).retentionDays, capacity: max(0, CaptureSettings.historyCapacity),
                  folder: CaptureSettings.asksForNameAfterCapture ? nil
                    : FileManager.default.displayName(atPath: CaptureSettings.saveDirectory.path))
    }

    init(unsaved: Int, days: Int, capacity: Int, folder: String?) {
        self.unsaved = unsaved
        self.days = days
        self.capacity = capacity
        self.folder = folder
    }

    var title: String { unsaved == 1 ? "1 capture has no file" : "\(unsaved.formatted()) captures have no file" }

    /// Both limits count, and neither touches one that is kept.
    var rule: String {
        guard capacity > 0 else { return "History is off, so only the ones you keep stay." }
        let newest = "the newest \(capacity.formatted())"
        guard days > 0 else { return "AOM keeps \(newest) until you remove them. One you keep always stays." }
        let span = days == 1 ? "1 day" : "\(days.formatted()) days"
        return "AOM keeps \(newest) for \(span). One you keep always stays."
    }

    /// Of the chosen ones: what Save will do, and where.
    func target(chosen: Int, unsaved: Int) -> (title: String, detail: String) {
        guard chosen > 0 else { return ("Choose the captures to save", "Click each one, or press ⌘A for all of them.") }
        let chosenWords = chosen == 1 ? "1 capture chosen" : "\(chosen.formatted()) captures chosen"
        guard unsaved > 0 else {
            return (chosenWords, chosen == 1 ? "It has its file already." : "Each of them has its file already.")
        }
        let have = unsaved == chosen ? "" : unsaved == 1 ? "1 of them has no file. " : "\(unsaved.formatted()) of them have no file. "
        let place = folder.map { "Saves to \($0)." } ?? "Asks for the folder first."
        return (chosenWords, have + place + (chosen == 1 ? " It stays here too." : " They stay here too."))
    }
}

/// Over the captures: how many have no file and what becomes of them; once some
/// are being chosen, where they go and the buttons that do it.
struct CaptureKeepingLine: View {
    let keeping: CaptureKeeping
    /// Nil while nothing is being chosen.
    let chosen: CaptureSelectionSnapshot?
    let isPicking: Bool
    var isSaving = false
    let select: () -> Void
    let save: () -> Void
    let remove: () -> Void
    let end: () -> Void

    private var words: (title: String, detail: String) {
        isPicking ? keeping.target(chosen: chosen?.count ?? 0, unsaved: chosen?.unsaved ?? 0) : (keeping.title, keeping.rule)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x3) { text; Spacer(minLength: AOMSpace.x2); buttons }
            VStack(alignment: .leading, spacing: AOMSpace.x2) { text; buttons }
        }
        .frame(minHeight: AOMSize.rowSingle)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isPicking ? "Chosen captures" : "Captures without a file")
    }

    @ViewBuilder private var text: some View {
        let words = words
        if isPicking {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(words.title).aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                Text(words.detail).aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: AOMSpace.x1) {
                Text(words.title).aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                AOMInfoButton(words.detail, topic: "How long unsaved captures stay")
            }
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: AOMSpace.x2) {
            if isPicking {
                let unsaved = chosen?.unsaved ?? 0
                Button(isSaving ? "Saving…" : unsaved > 1 ? "Save \(unsaved.formatted())" : "Save") { save() }
                    .disabled(unsaved == 0 || isSaving)
                    .help("Write a file for each chosen capture that has none")
                Button("Remove…", role: .destructive) { remove() }
                    .disabled((chosen?.count ?? 0) == 0)
                    .help("Take the chosen captures out of the history. It asks first, and files stay.")
                Button("Done") { end() }
                    .help("Stop choosing (Esc)")
            } else {
                Button("Select Unsaved") { select() }
                    .help("Show only the captures without a file, with all of them chosen")
            }
        }
        .buttonStyle(AOMSoftButtonStyle())
        .controlSize(.regular)
        .fixedSize()
    }
}
