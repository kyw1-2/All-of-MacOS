import AOMCore
import AppKit
import SwiftUI

/// 9.8 (Remind Me): the lists that set, move and finish the reminder of one
/// file, the same on the shelf, on Today and in the launcher.
@MainActor
enum FileReminders {
    private static var store: FileReturnStore { .shared }

    /// For a file: when to come back to it. One press sets it.
    static func choices(for url: URL, now: Date = Date()) -> [AOMBarAction] {
        let kept = store.existing(for: url)
        var list = times(now: now) { date in Task { tell(await store.remind(url, at: date)) } }
        list.append(.choice("Pick a Time…", symbol: "calendar") { pick(kept.map(ReminderTimeView.Subject.kept) ?? .file(url)) })
        if let kept {
            list.append(.choice("Cancel Reminder (\(FileReturnPlan.words(kept.due, now: now)))", id: "cancel", symbol: "bell.slash", startsGroup: true) { store.finish(kept.id) })
        }
        return list
    }

    /// For one that is kept: on its row on Today, and in the launcher.
    static func actions(for item: FileReturn, now: Date = Date()) -> [AOMBarAction] {
        [.choice("Done", symbol: "checkmark") { store.finish(item.id) },
         .choice("Show in Finder", symbol: "folder") { show(item.id) }]
            + times(now: now, startsGroup: true) { move(item.id, to: $0) }
            + [.choice("Pick a Time…", symbol: "calendar") { pick(.kept(item)) },
               .choice("Choose the File Again…", symbol: "doc.badge.gearshape", startsGroup: true, help: "When it was moved to another disk or replaced") { relink(item) }]
    }

    private static func times(now: Date, startsGroup: Bool = false, _ set: @escaping @MainActor (Date) -> Void) -> [AOMBarAction] {
        // Counted from the press, not from when the menu opened.
        [.choice("In 30 Minutes", symbol: "clock", startsGroup: startsGroup) { set(FileReturnPlan.soon(Date())) },
         .choice(FileReturnPlan.words(FileReturnPlan.tomorrow(now), now: now), id: "tomorrow", symbol: "sunrise") { set(FileReturnPlan.tomorrow(Date())) }]
    }

    static func move(_ id: UUID, to date: Date) { Task { tell(await store.move(id, to: date)) } }

    /// Where the file is now. It stays on the list until Done is pressed.
    static func show(_ id: UUID) {
        Task {
            guard let name = store.items.first(where: { $0.id == id })?.name else { return }
            switch await store.find(id) {
            case .here(let url): FilesFileActions.reveal([url])
            case .missing(let reason):
                GestureHUD.shared.show(title: "Couldn’t Find “\(name)”", detail: reason, icon: "questionmark.folder", kind: .failure)
            }
        }
    }

    static func relink(_ item: FileReturn) {
        guard let url = AOMFileToolsLauncher.pick("Choose “\(item.name)” where it is now.", contentTypes: [])?.first else { return }
        Task {
            if await store.relink(item.id, to: url) {
                GestureHUD.shared.show(title: "File Chosen", detail: url.lastPathComponent, icon: "bell")
            } else {
                GestureHUD.shared.show(title: "Couldn’t Use That File", detail: "AOM needs one file on this Mac.", kind: .failure)
            }
        }
    }

    /// What was kept, and whether macOS will tell it.
    static func tell(_ kept: FileReturnStore.Kept, now: Date = Date()) {
        let words = words(for: kept, now: now)
        GestureHUD.shared.show(title: words.title, detail: words.detail, icon: words.failed ? nil : "bell", kind: words.failed ? .failure : nil)
    }

    nonisolated static func words(for kept: FileReturnStore.Kept, now: Date) -> (title: String, detail: String, failed: Bool) {
        switch kept {
        case .notifies(let date): ("Reminder Set", FileReturnPlan.words(date, now: now), false)
        case .todayOnly(let date): ("Kept in Today", "\(FileReturnPlan.words(date, now: now)). Notifications are off for AOM, so only Today shows it.", false)
        case .failed(let reason): ("Reminder Not Set", reason, true)
        }
    }

    static func pick(_ subject: ReminderTimeView.Subject) {
        // One window; another file asked for takes its place.
        AOMToolWindows.shared.close(ReminderTimeView.window)
        AOMToolWindows.shared.show(ReminderTimeView.window, title: "Remind Me", size: NSSize(width: 340, height: 320),
                                   minSize: NSSize(width: 340, height: 320), autosave: "AOMReminderTimeWindow") {
            ReminderTimeView(subject: subject) { AOMToolWindows.shared.close(ReminderTimeView.window) }
        }
    }
}

/// A day and a time for one file.
struct ReminderTimeView: View {
    static let window = "reminder-time"

    enum Subject {
        case file(URL)
        case kept(FileReturn)

        var name: String {
            switch self {
            case .file(let url): url.lastPathComponent
            case .kept(let item): item.name
            }
        }
    }

    let subject: Subject
    let close: @MainActor () -> Void
    @State private var date: Date

    init(subject: Subject, close: @escaping @MainActor () -> Void) {
        self.subject = subject
        self.close = close
        let next = FileReturnPlan.tomorrow(Date())
        if case .kept(let item) = subject, item.due > Date() { _date = State(initialValue: item.due) } else { _date = State(initialValue: next) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text(subject.name).aomText(AOMFont.headline, AOMColor.text)
                .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true).help(subject.name)
            DatePicker("Day", selection: $date, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
                .frame(maxWidth: .infinity)
            HStack {
                Text("Time").aomText(AOMFont.body, AOMColor.text)
                Spacer()
                DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute).datePickerStyle(.field).labelsHidden()
                    .environment(\.locale, .aomClock)
            }
            Spacer(minLength: 0)
            HStack(spacing: AOMSpace.x2) {
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Remind Me") { set() }
                    .aomPrimaryButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(date <= Date())
                    .help(date <= Date() ? "That time has passed" : FileReturnPlan.words(date, now: Date()))
            }
            .controlSize(.large)
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: 340, minHeight: 320)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("reminder.time", ["name": subject.name.count])
#endif
    }

    private func set() {
        let subject = subject, date = date
        close()
        switch subject {
        case .file(let url): Task { FileReminders.tell(await FileReturnStore.shared.remind(url, at: date)) }
        case .kept(let item): FileReminders.move(item.id, to: date)
        }
    }
}
