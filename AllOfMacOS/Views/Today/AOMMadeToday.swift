import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// When AOM kept something today, and what kind: never what it was. The day's
/// ruler and the row over it look the thing itself up when they draw it.
struct AOMMadeDay: Equatable {
    private(set) var marks: [AOMMadeMark] = []

    /// Newest first in both stores; what is older than today is left out.
    init(clips: [ClipboardEntry], captures: [CaptureHistoryEntry], now: Date = Date()) {
        let morning = Calendar.current.startOfDay(for: now)
        marks = captures.filter { $0.capturedAt >= morning }.map { AOMMadeMark(id: $0.id, kind: .capture, date: $0.capturedAt) }
            + clips.filter { $0.lastCopiedAt >= morning && !$0.hasExpired(at: now) }.map { AOMMadeMark(id: $0.id, kind: .clip, date: $0.lastCopiedAt) }
    }
}

extension WorkspaceValueProjection where Value == AOMMadeDay {
    convenience init(clipboard: ClipboardStore, captures: CaptureHistory) {
        let taken = captures.objectWillChange.receive(on: DispatchQueue.main).map { _ in clipboard.visibleEntries() }
        self.init(initial: AOMMadeDay(clips: clipboard.visibleEntries(), captures: captures.entries),
                  publisher: clipboard.overviewChanges.merge(with: taken)) { AOMMadeDay(clips: $0, captures: captures.entries) }
    }
}

/// The last things made by a moment of the day, as themselves: a capture's
/// picture, a colour, the words. A press takes one back — a copy is copied
/// again, a capture opens.
struct AOMMadeRow: View {
    let marks: [AOMMadeMark]
    let now: Date
    /// The hour looked back at; nil at now.
    @Binding var look: Double?
    /// Goes up when the keys ask for the first one.
    let takesFirst: Int
    let hidePreviews: () -> Void
    let openPage: (AOMMainTab) -> Void
    let say: (String, AOMTone) -> Void
    @State private var width: CGFloat = 988
    @State private var copyGate = WorkspaceCopyGate()
    @Environment(\.aomPageActivity) private var pageActivity

    static let limit = 4

    /// The moment the row is about.
    static func moment(_ look: Double?, now: Date) -> Date {
        look.map { AOMDayRibbon.date($0, day: now).addingTimeInterval(30) } ?? now
    }

    private var columns: Int {
        min(Self.limit, max(3, Int((width + AOMSpace.x3) / (AOMSize.madeTile.width + AOMSpace.x3))))
    }

    var body: some View {
        let shown = AOMDayRuler.made(marks, by: Self.moment(look, now: now), limit: columns)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text(look.map { "Made by \(AOMDayRibbon.clock($0))" } ?? "Made Today").aomText(AOMFont.section, AOMColor.text)
                    .contentTransition(.numericText())
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if look != nil { Button("Back to Now") { look = nil } }
            }
            .contentShape(Rectangle())
            // 9.24: both pages stand in the sidebar, and Customize Today has the previews.
            .contextMenu {
                Button("Open Capture") { openPage(.capture) }
                Button("Open Clipboard") { openPage(.clipboard) }
                Divider()
                Button("Hide Previews", action: hidePreviews)
            }
            .controlSize(.small)
            .frame(minHeight: AOMIcon.hitArea)
            .padding(.horizontal, AOMSpace.x1)
            if shown.isEmpty {
                Text(marks.isEmpty ? "What you capture and copy stands here from when you make it." : "Nothing by then.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    // As high as the tiles, so looking back moves nothing.
                    .frame(maxWidth: .infinity, minHeight: marks.isEmpty ? nil : AOMSize.madeTile.height, alignment: .leading)
                    .padding(.horizontal, AOMSpace.x1)
            } else {
                HStack(alignment: .top, spacing: AOMSpace.x3) {
                    ForEach(shown) { tile($0).frame(minWidth: 0, maxWidth: .infinity) }
                    // A row that isn't full keeps its tiles' width.
                    ForEach(shown.count..<max(shown.count, columns), id: \.self) { _ in Color.clear.frame(minWidth: 0, maxWidth: .infinity).frame(height: 1) }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { if abs($0 - width) > 0.5 { width = $0 } }
        .onChange(of: takesFirst) { if let first = shown.first { take(first) } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.made", ["marks": marks.count, "shown": shown.count])
#endif
    }

    private func capture(_ mark: AOMMadeMark) -> CaptureHistoryEntry? { CaptureHistory.shared.entries.first { $0.id == mark.id } }
    private func clip(_ mark: AOMMadeMark) -> ClipboardEntry? { ClipboardStore.shared.visibleEntries().first { $0.id == mark.id } }

    private func take(_ mark: AOMMadeMark) {
        switch mark.kind {
        case .capture:
            guard !PresetManager.isUIPreview, pageActivity.isActive, let entry = capture(mark) else { return }
            CaptureItemActions.edit(entry)
        case .clip:
            if let entry = clip(mark) { copy(entry) }
        }
    }

    @ViewBuilder private func tile(_ mark: AOMMadeMark) -> some View {
        let time = AOMDayRibbon.clock(AOMDayRibbon.hour(mark.date, day: now))
        switch mark.kind {
        case .capture:
            if let entry = capture(mark) {
                AOMMadeTile(time: time, detail: entry.displayName, help: "Edit \(entry.displayName)") { take(mark) } face: {
                    CaptureThumbnailView(entry: entry, interpolation: .high, contentMode: .fill)
                }
                .onDrag { CaptureItemActions.dragProvider(entry) }
                .contextMenu {
                    Button("Edit") { CaptureItemActions.edit(entry) }
                    Button("Copy") { CaptureItemActions.copy(entry) }
                }
            }
        case .clip:
            if let entry = clip(mark) {
                AOMMadeTile(time: time, detail: entry.sourceName ?? entry.kind.displayName,
                            help: "Copy again: \(ClipboardVeil.name(entry))") { take(mark) } face: { AOMClipFace(entry: entry) }
            }
        }
    }

    private func copy(_ entry: ClipboardEntry) {
        let store = ClipboardStore.shared, intent = ClipboardLibraryIntent(entry)
        guard !PresetManager.isUIPreview, let current = copyGate.begin(on: pageActivity) else { return }
        Task {
            do {
                let title = try await intent.write(to: store) {
                    guard current() else { return nil }
                    return store.visibleEntries().first { $0.id == intent.id }
                }
                if current() { say("Copied “\(title)”", .success) }
            } catch is CancellationError {
                if !Task.isCancelled, current() { say("This copy changed or expired.", .warning) }
            } catch {
                if current() { say("Couldn't copy: \(error.localizedDescription)", .danger) }
            }
        }
    }
}

/// One of them: the thing itself, then its time and where it came from.
private struct AOMMadeTile<Face: View>: View {
    let time: String
    let detail: String
    let help: String
    let action: () -> Void
    @ViewBuilder let face: Face
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Color.clear
                    .frame(height: AOMSize.madeTile.height)
                    .overlay { face }
                    .background(AOMColor.pane(scheme, active: false))
                    .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
                HStack(spacing: AOMSpace.x1) {
                    Text(time).aomText(AOMFont.metric, AOMColor.text).fixedSize()
                    Text(detail).aomText(AOMFont.callout, AOMColor.textGuide)
                }
                .lineLimit(1)
                .padding(.horizontal, AOMSpace.x1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMPressStyle())
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(time), \(help)")
        .accessibilityAddTraits(.isButton)
    }
}

/// A copied item drawn as what it is (9.4): a colour fills the space, a
/// picture is the picture, words are the words, code keeps its columns, a link
/// is its page's name over its site.
struct AOMClipFace: View {
    let entry: ClipboardEntry
    var lines = 5
    @ObservedObject private var preferences = ClipboardPreferences.shared

    var body: some View {
        if ClipboardVeil.hides(entry) { ClipboardVeilFace(entry: entry).background(AOMColor.sunken) } else { face }
    }

    @ViewBuilder private var face: some View {
        switch entry.kind {
        case .color: color
        case .image: AOMClipPicture(entry: entry)
        case .link: named(entry.title, AOMClipWords.site(entry.text) ?? "Link", symbol: "link")
        case .file: file
        case .text: words
        }
    }

    private var words: some View {
        let text = AOMClipWords.opening(entry.previewText)
        return Text(text)
            .aomText(AOMClipWords.looksLikeCode(text) ? AOMFont.mono : AOMFont.callout, AOMColor.text)
            .lineLimit(lines)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(AOMSpace.x3)
    }

    @ViewBuilder private var color: some View {
        let ink = entry.text.flatMap { ClipboardColorEditor.color($0) } ?? .black
        ZStack(alignment: .bottomLeading) {
            Color(nsColor: ink)
            Text(entry.text ?? entry.title)
                .font(AOMFont.metric)
                .foregroundStyle(AOMClipWords.prefersWhite(on: ink) ? Color.white : Color.black)
                .lineLimit(1)
                .padding(AOMSpace.x3)
        }
    }

    private var file: some View {
        let url = entry.fileURLs.first
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            if let url { Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data)).resizable().frame(width: AOMSpace.x8, height: AOMSpace.x8) }
            Spacer(minLength: 0)
            Text(url?.lastPathComponent ?? entry.title).aomText(AOMFont.callout.weight(.medium), AOMColor.text).lineLimit(2).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(AOMSpace.x3)
    }

    private func named(_ title: String, _ detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Image(systemName: symbol).aomText(AOMFont.headline, AOMColor.textGuide)
            Spacer(minLength: 0)
            Text(title).aomText(AOMFont.callout.weight(.medium), AOMColor.text).lineLimit(2).truncationMode(.middle)
            Text(detail).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(AOMSpace.x3)
    }
}

/// A copied picture, decoded off the main thread and only as large as needed.
struct AOMClipPicture: View {
    let entry: ClipboardEntry
    var pixels = 480
    var contentMode: ContentMode = .fill
    @State private var decoded: (revision: UUID, image: CGImage)?
    @Environment(\.aomPageActivity) private var pageActivity

    var body: some View {
        Group {
            if let image = decoded?.revision == entry.contentVersion ? decoded?.image : nil {
                Image(decorative: image, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: "photo").aomText(AOMFont.title, AOMColor.textSecondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .aomVisibleTask(id: entry.contentVersion) {
            guard decoded?.revision != entry.contentVersion else { return }
            let snapshot = entry
            guard let made = await ClipboardThumbnailCache.shared.preview(of: snapshot, maximumPixels: pixels),
                  !Task.isCancelled, pageActivity.isActive, let image = made.image else { return }
            decoded = (snapshot.contentVersion, image)
        }
    }
}
