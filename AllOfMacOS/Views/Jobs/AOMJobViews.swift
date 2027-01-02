import AOMCore
import AppKit
import SwiftUI

// 9.3 (U1): what takes a while, seen. One row for all of it, in the window of the
// tool it belongs to, in the list the toolbar opens and in the menu bar panel.

extension AOMJob.Kind {
    /// The tool's own symbol and colour.
    var symbol: String {
        switch self {
        case .backup: "externaldrive.fill"
        case .server: "network"
        case .compare: "rectangle.split.2x1.fill"
        case .archive: "archivebox.fill"
        case .convert: "photo.fill.on.rectangle.fill"
        case .transfer: "doc.on.doc.fill"
        case .capture: "camera.fill"
        }
    }

    var tint: AOMTint {
        switch self {
        case .backup: .green
        case .server: .teal
        case .compare: .indigo
        case .archive: .amber
        case .convert: .purple
        case .transfer: .blue
        case .capture: .rose
        }
    }
}

/// A task in a list: the tool's tile, what it does, how far it is, its way out.
/// A click on it brings up its tool's window.
struct AOMJobRow: View {
    @ObservedObject var job: AOMJob

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x3) {
                if let open = job.onOpen {
                    Button(action: open) { heading }.buttonStyle(.plain).help("\(job.title). Click to show its window.")
                } else {
                    heading.help(job.title)
                }
                AOMJobButtons(job: job)
                if job.state.isEnded { AOMIconButton("xmark", label: "Remove from List") { job.dismiss() } }
            }
            if job.state.showsBar { AOMJobBar(progress: job.state.progress) }
            AOMJobMore(job: job)
        }
        .contextMenu { AOMJobMenu(job: job, isInList: true, close: { job.dismiss() }) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(job.title)
    }

    private var heading: some View {
        HStack(spacing: AOMSpace.x3) {
            AOMIconTile(job.kind.symbol, tint: job.kind.tint, size: AOMIcon.launcherTile)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(job.title).aomText(AOMFont.headline, AOMColor.text).lineLimit(1).truncationMode(.middle)
                AOMJobStatus(state: job.state)
            }
            Spacer(minLength: AOMSpace.x2)
        }
        .contentShape(Rectangle())
    }
}

/// Everything a task offers, in the order of its buttons.
struct AOMJobMenu: View {
    @ObservedObject var job: AOMJob
    let isInList: Bool
    /// Takes the row away, where it can go.
    var close: (() -> Void)?

    var body: some View {
        switch job.state.phase {
        case .waiting, .running, .asking: Button("Stop") { job.stop() }
        case .stopping: Button("Force Stop") { job.forceStop() }.disabled(!job.state.canForceStop)
        case .ended(let end):
            if job.onRetry != nil, end.hasTrouble { Button(AOMJobState.retryTitle(end)) { job.retry() } }
            if let show = job.onShow { Button(show.title, action: show.action) }
        }
        Divider()
        if isInList, let open = job.onOpen { Button("Show Window", action: open) }
        Button("Copy Details") { AOMPlainText.write(job.state.details(of: job.title)) }
        if let close, job.state.isEnded { Button("Remove from List", action: close) }
    }
}

/// The same task at the foot of its tool's window, which says what it is. It
/// shows nothing for the first second, and how it ended.
struct AOMJobFoot<Before: View>: View {
    @ObservedObject var job: AOMJob
    /// Under a window's content, with a line over it; else in a row of the
    /// tool's own.
    let isStatusLine: Bool
    /// One of several in its window: it says its name, and can go once it ended.
    let close: (() -> Void)?
    /// What is in its place for that first second.
    private let before: Before

    init(job: AOMJob, isStatusLine: Bool = true, close: (() -> Void)? = nil, @ViewBuilder before: () -> Before = { EmptyView() }) {
        self.job = job
        self.isStatusLine = isStatusLine
        self.close = close
        self.before = before()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if job.state.isShown || job.state.isEnded {
                if isStatusLine {
                    AOMDivider()
                    row.padding(.horizontal, AOMSpace.x4).padding(.vertical, AOMSpace.x2)
                } else {
                    row
                }
            } else {
                before
            }
        }
        .onAppear { job.watch() }
        .onDisappear { job.unwatch() }
        // The next task is another row, watched from its own start.
        .id(job.id)
    }

    private var row: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x3) {
                if close != nil {
                    VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        Text(job.title).aomText(AOMFont.callout, AOMColor.text).lineLimit(1).truncationMode(.middle).help(job.title)
                        status
                    }
                } else {
                    status
                }
                Spacer(minLength: AOMSpace.x2)
                AOMJobButtons(job: job)
                if let close, job.state.isEnded { AOMIconButton("xmark", label: "Remove from List", action: close) }
            }
            AOMJobMore(job: job)
        }
        .contentShape(Rectangle())
        .contextMenu { AOMJobMenu(job: job, isInList: false, close: close) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(job.title)
    }

    private var status: some View {
        HStack(spacing: AOMSpace.x3) {
            if job.state.showsBar { AOMJobBar(progress: job.state.progress).frame(width: AOMSize.jobBar) }
            AOMJobStatus(state: job.state)
        }
    }
}

/// "Copying 13 of 19 files · About 5 minutes left", or how it ended.
struct AOMJobStatus: View {
    let state: AOMJobState

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            if let symbol { Image(systemName: symbol.name).foregroundStyle(symbol.color).accessibilityHidden(true) }
            Text(state.text)
                .aomText(AOMFont.callout.monospacedDigit(), state.end?.hasTrouble == true ? AOMColor.warningText : AOMColor.textGuide)
                .lineLimit(state.question == nil && !state.isEnded ? 1 : 3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .help(state.hint)
    }

    private var symbol: (name: String, color: Color)? {
        if state.question != nil { return ("questionmark.circle.fill", AOMColor.accent) }
        guard let end = state.end else { return nil }
        if end.hasTrouble { return ("exclamationmark.triangle.fill", AOMColor.warningText) }
        return end.kind == .stopped ? ("stop.circle", AOMColor.textSecondary) : ("checkmark.circle.fill", AOMColor.successText)
    }
}

struct AOMJobBar: View {
    let progress: AOMJobProgress

    var body: some View {
        Group {
            if let fraction = progress.fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
        }
        .controlSize(.small)
        .labelsHidden()
        .accessibilityLabel(progress.text)
    }
}

/// Stop while it runs; what to do about it once it ended.
struct AOMJobButtons: View {
    @ObservedObject var job: AOMJob

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            switch job.state.phase {
            case .waiting, .running, .asking:
                Button("Stop") { job.stop() }
                    .accessibilityLabel("Stop \(job.title)")
            case .stopping where job.state.canForceStop:
                Button("Force Stop") { job.forceStop() }
                    .help("Goes on without waiting for this task")
            case .stopping:
                Button("Stopping…") {}.disabled(true)
            case .ended(let end):
                if job.onRetry != nil, end.hasTrouble {
                    Button(AOMJobState.retryTitle(end)) { job.retry() }
                }
                if let show = job.onShow { Button(show.title, action: show.action) }
            }
        }
        .controlSize(.small)
        .fixedSize()
    }
}

/// The rows of a window with several tasks, the newest first, at its foot.
struct AOMJobRows: View {
    let tasks: [AOMJob]
    let close: (AOMJob) -> Void

    var body: some View {
        if !tasks.isEmpty {
            AOMCap(height: AOMSize.jobRows) {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(tasks.reversed()) { task in AOMJobFoot(job: task, close: { close(task) }) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.aomQuiet)
            }
        }
    }
}

/// What a task needs to be told, or what didn't work and why.
struct AOMJobMore: View {
    @ObservedObject var job: AOMJob
    private static let shown = 4

    var body: some View {
        if let question = job.state.question {
            HStack(spacing: AOMSpace.x2) {
                if !question.detail.isEmpty {
                    Text(question.detail).aomText(AOMFont.caption, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let review = question.conflictReview {
                    Button("Compare…") { FileConflictReviewWindow.show(job, question: question, review: review) }.fixedSize()
                }
                ForEach(question.choices) { choice in
                    Button(choice.title, role: question.conflictReview != nil && choice.id == FilesConflictChoice.replace.rawValue ? .destructive : nil) {
                        job.answer(choice.id, for: question)
                    }.fixedSize()
                }
            }
            .controlSize(.small)
        } else if let failures = job.state.end?.failures, !failures.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                ForEach(failures.prefix(Self.shown)) { failure in
                    Text("\(failure.item): \(failure.reason)")
                        .aomText(AOMFont.caption, AOMColor.text).lineLimit(2).truncationMode(.middle)
                        .help("\(failure.item): \(failure.reason)")
                }
                if failures.count > Self.shown {
                    Button("Copy All \(failures.count.formatted())") { AOMPlainText.write(job.state.details(of: job.title)) }
                        .controlSize(.small)
                        .help("Copies every one of them with its reason")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }
}

/// The list: under the toolbar's button, or in a window of its own.
struct AOMJobList: View {
    @ObservedObject var jobs = AOMJobs.shared

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Text("Tasks").aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x4)
                if jobs.glance.troubled > 0 {
                    Button("Dismiss Failed") { jobs.dismissFailed() }.controlSize(.small)
                        .help("Takes them off this list, with their Try Again")
                }
                if jobs.glance.finished > 0 {
                    Button("Clear Finished") { jobs.seen() }.controlSize(.small)
                        .help("Takes those that ended well off this list")
                }
            }
            if jobs.listed.isEmpty {
                AOMEmptyState("No Tasks", systemImage: "checklist", message: "Backups, transfers and conversions that take a while are here.")
            } else {
                ViewThatFits(in: .vertical) {
                    rows
                    ScrollView { rows }.scrollIndicators(.aomQuiet)
                }
            }
        }
        .padding(AOMSpace.x4)
        // What ended well was seen now.
        .onDisappear { jobs.seen() }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("jobs.list", ["tasks": jobs.listed.count])
#endif
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(jobs.listed) { job in
                if job.id != jobs.listed.first?.id { AOMDivider() }
                AOMJobRow(job: job).padding(.vertical, AOMSpace.x3)
            }
        }
    }

    /// A window of its own, for the View menu and the launcher.
    @MainActor static func open() {
        AOMToolWindows.shared.show("jobs", title: "Tasks", size: NSSize(width: 460, height: 380),
                                   minSize: NSSize(width: AOMSize.jobList, height: 240), autosave: "AOMTasksWindow") {
            AOMJobList().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

/// The toolbar's button. It is there while the list has something: a ring that
/// fills, or a sign that says what came of it.
struct AOMJobsButton: View {
    @ObservedObject private var jobs = AOMJobs.shared
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            Label { Text("Tasks") } icon: { mark }.labelStyle(.iconOnly)
        }
        .help("Tasks: \(jobs.glance.text)")
        .accessibilityLabel("Tasks")
        .accessibilityValue(jobs.glance.text)
        .aomPopover(isPresented: $isOpen, arrowEdge: .bottom) {
            AOMJobList().frame(width: AOMSize.jobList).frame(maxHeight: AOMSize.jobListHeight)
        }
    }

    @ViewBuilder private var mark: some View {
        let glance = jobs.glance
        if glance.asking > 0 {
            Image(systemName: "questionmark.circle.fill")
        } else if glance.running > 0 {
            AOMRing(fraction: glance.fraction ?? 0, tint: .blue, lineWidth: AOMSize.jobRingLine)
                .frame(width: AOMIcon.row, height: AOMIcon.row)
        } else {
            Image(systemName: glance.troubled > 0 ? "exclamationmark.triangle" : "checkmark.circle")
        }
    }
}

/// The same list in the menu bar panel, each task on a tile.
struct AOMPanelJobs: View {
    @ObservedObject private var jobs = AOMJobs.shared
    let resized: () -> Void

    var body: some View {
        if !jobs.listed.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                ForEach(jobs.listed) { job in
                    AOMJobRow(job: job).padding(AOMSpace.x2 + AOMSpace.x0_5).aomPanelTile()
                }
            }
            .onAppear(perform: resize)
            .onChange(of: jobs.listed.map(\.id)) { _, _ in resize() }
            .onChange(of: [jobs.glance.asking, jobs.glance.troubled, jobs.glance.finished]) { _, _ in resize() }
            .onDisappear {
                resize()
                jobs.seen()
            }
        }
    }

    private func resize() { resized() }
}

/// View › Show Tasks.
struct AOMJobsMenuItem: View {
    @ObservedObject private var jobs = AOMJobs.shared

    var body: some View {
        Button("Show Tasks") { AOMJobList.open() }.disabled(jobs.listed.isEmpty)
    }
}

/// Says that a task ended when no window of its tool shows it.
@MainActor
enum AOMJobNews {
    static func start() {
        AOMJobs.shared.onEnd = { job in
            guard !job.isWatched, let end = job.state.end, end.kind != .stopped else { return }
            GestureHUD.shared.show(title: job.title, detail: end.summary,
                                   icon: end.hasTrouble ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
        }
    }
}

#if DEBUG || AOM_INTERNAL_PREVIEWS
/// Every state of a row on one sheet (`--aom-preview-jobs`).
struct AOMJobGallery: View {
    private let jobs = AOMJobs.sample()

    var body: some View {
        HStack(alignment: .top, spacing: AOMSpace.x4) {
            AOMJobList(jobs: jobs).frame(width: AOMSize.jobList)
                .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous))
            VStack(spacing: AOMSpace.x3) {
                ForEach(jobs.listed) { job in
                    AOMJobFoot(job: job, close: job.kind == .transfer ? {} : nil)
                        .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                }
            }
            .frame(width: 560)
        }
        .padding(AOMSpace.x4)
        .background(AOMColor.canvas)
        .aomButtonDefaults()
    }
}
#endif
