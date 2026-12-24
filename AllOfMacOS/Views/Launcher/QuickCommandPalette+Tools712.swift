import AOMCore
import AppKit
import SwiftUI

// AOM 7.12 (Codex "상용앱 30종 기능확장 명세서", top three): saved file
// searches (HoudahSpot), comparing two clipboard texts (Kaleidoscope) and
// copying free times (Fantastical). Each is a launcher screen built from the
// same rows, groups and headers as the rest (Oracle reports 03–05), so it
// looks and moves like the screens around it.

/// The free-time screen's state: the meeting length, the times picked and
/// the busy times read from the calendars.
@MainActor
final class PaletteAvailability: ObservableObject {
    static let shared = PaletteAvailability()

    @Published var minutes = 60
    @Published var chosen: [PaletteFreeSlots.Slot] = []
    @Published private(set) var busy: [PaletteFreeSlots.Busy]?
    private var loadGeneration = 0
    /// 7.13 (GPT F07): the last read failed (access taken away meanwhile) —
    /// not the same as a calendar with nothing on it.
    @Published private(set) var readFailed = false

    static let maxChosen = 3
    /// Working hours, in Settings' defaults (minutes from midnight).
    var hours: PaletteFreeSlots.Hours {
        let defaults = UserDefaults.standard
        // 7.13 (GPT F09): a value out of the day falls back inside it.
        let start = min(max(defaults.object(forKey: "AOMFreeTimesStart") as? Int ?? 540, 0), 1410)
        let end = min(max(defaults.object(forKey: "AOMFreeTimesEnd") as? Int ?? 1080, start + 30), 1440)
        return PaletteFreeSlots.Hours(start: start, end: end)
    }

    func reset() {
        loadGeneration &+= 1
        chosen = []
        minutes = 60
        busy = nil
        readFailed = false
    }

    /// Reads the next seven days of your calendars (titles are not kept).
    @discardableResult
    func load(now: Date = Date()) async -> Bool {
        loadGeneration &+= 1
        let generation = loadGeneration
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 8, to: start) ?? now.addingTimeInterval(8 * 86_400)
        let events = await PaletteSchedule.shared.busyTimes(from: start, to: end)
        guard generation == loadGeneration, !Task.isCancelled else { return false }
        readFailed = events == nil
        busy = events
        return events != nil
    }

    func toggle(_ slot: PaletteFreeSlots.Slot) -> Bool {
        if let index = chosen.firstIndex(of: slot) { chosen.remove(at: index); return true }
        guard chosen.count < Self.maxChosen else { return false }
        chosen.append(slot)
        return true
    }
}

extension QuickCommandPalette {
    // MARK: Saved searches (#1)

    /// Search Files' "Save This Search…" row, above the results.
    func saveSearchRow() -> PaletteItem? {
        let parsed = PaletteFileQuery.parse(trimmed)
        guard !parsed.isEmpty else { return nil }
        var row = screenRow("files.saveSearch", "Save This Search…", parsed.summary + " · found again each time you open it",
                            icon: "magnifyingglass.circle", group: "Saved Search",
                            primary: PaletteAction(title: "Save…", symbol: "square.and.arrow.down", effect: .push(.saveSearch(parsed.text))) {})
        row.placement = .fallback
        return row
    }

    func saveSearchItems(_ text: String) -> [PaletteItem] {
        let query = PaletteFileQuery.parse(text)
        let name = trimmed
        guard !name.isEmpty else {
            return [screenRow("savesearch.wait", "Type a name above", query.summary, icon: "keyboard", group: nil,
                              primary: PaletteAction(title: "Waiting", effect: .stay) {}, dimmed: true)]
        }
        let replaces = savedSearches.searches.contains { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
        return [screenRow("savesearch.save", replaces ? "Replace Saved Search “\(name)”" : "Save as “\(name)”",
                          query.summary, icon: "checkmark.circle.fill", group: nil,
                          primary: PaletteAction(title: "Save", symbol: "checkmark", effect: .stay) {
                              savedSearches.save(name, query: query)
                              pop()
                              screens.show("Saved — type “\(name)” in the launcher to search again")
                          })]
    }

    /// The root's rows for saved searches: ↩ runs the conditions again.
    func savedSearchRootItems() -> [PaletteItem] {
        savedSearches.searches.map { search in
            var item = PaletteItem(id: "files.saved.\(search.id.uuidString)", title: search.name,
                                   subtitle: "Saved search · \(search.query.summary)", icon: "magnifyingglass.circle", section: .commands,
                                   primary: PaletteAction(title: "Search", symbol: "magnifyingglass",
                                                          effect: .push(.tool(.files(search.query.text)))) {},
                                   secondaries: [
                                       PaletteAction(title: "Edit Conditions", symbol: "slider.horizontal.3",
                                                     effect: .push(.tool(.files(search.query.text)))) {},
                                       PaletteAction(title: "Delete Saved Search", symbol: "trash", effect: .stay, isDestructive: true) {
                                           savedSearches.delete(search.id)
                                           screens.show("Deleted “\(search.name)” — your files are untouched")
                                       },
                                   ])
            item.keywords = "saved search houdahspot spotlight 저장된 검색 \(search.query.text)"
            return item
        }
    }

    // MARK: Compare clipboard texts (#2)

    /// Only visible text can enter Compare or the Send To menu.
    func clipText(_ entry: ClipboardEntry) -> String? {
        guard !ClipboardSecretDisplay.conceals(entry) else { return nil }
        guard entry.kind == .text || entry.kind == .link else { return nil }
        return entry.text
    }

    func clipboardCompareItems(_ id: UUID) -> [PaletteItem] {
        let now = Date()
        // 9.3.1: items in a locked pinboard never show in the launcher (8.9),
        // here neither. The names of all of them were listed.
        let visible = clipboardStore.visibleEntries()
        guard let first = visible.first(where: { $0.id == id }),
              !first.hasExpired(at: now), clipText(first) != nil else {
            return [screenRow("clipcompare.gone", "That copy isn’t available", "Choose another visible text copy.",
                              icon: "exclamationmark.triangle", group: nil, primary: PaletteAction(title: "Back", effect: .stay) { pop() })]
        }
        let search = isSearching ? ClipboardSearchQuery(trimmed) : nil
        let boards = clipboardStore.boards
        let others = visible.lazy.filter { $0.id != id && !$0.hasExpired(at: now) && self.clipText($0) != nil }
            .filter { search?.matches($0, boards: boards, contentHidden: { ClipboardSecretDisplay.conceals($0) },
                                      isSecret: { ClipboardSecretDisplay.isSecret($0) }) ?? true }.prefix(200)
        return others.map { entry in
            // 7.13 (GPT F04): the older copy goes on the left once, here;
            // the route keeps that order so Swap Sides really swaps.
            let pair = first.lastCopiedAt <= entry.lastCopiedAt ? (id, entry.id) : (entry.id, id)
            return screenRow("clipcompare.\(entry.id.uuidString)", ClipboardSecretDisplay.title(entry),
                      [entry.sourceName, AOMRelativeTime.string(entry.lastCopiedAt)].compactMap { $0 }.aomMetaLine(),
                      icon: entry.kind.symbol, group: "Compare “\(ClipboardSecretDisplay.title(first).prefix(40))” with", section: .clipboard,
                      primary: PaletteAction(title: "Compare", symbol: "arrow.left.arrow.right.square", effect: .push(.clipboardDiff(pair.0, pair.1))) {})
        }
    }

    func clipboardDiffItems(_ a: UUID, _ b: UUID) -> [PaletteItem] {
        let job = PaletteDiffJob.shared
        let now = Date()
        let visible = clipboardStore.visibleEntries()
        guard let one = visible.first(where: { $0.id == a }),
              let two = visible.first(where: { $0.id == b }),
              !one.hasExpired(at: now), !two.hasExpired(at: now),
              let old = clipText(one), let new = clipText(two) else {
            job.clear()
            return [screenRow("clipdiff.gone", "One of the copies isn’t available", "Choose two visible text copies.",
                              icon: "exclamationmark.triangle", group: nil, primary: PaletteAction(title: "Back", effect: .stay) { pop() })]
        }
        let label = { (entry: ClipboardEntry) in
            [entry.sourceName, entry.lastCopiedAt.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.aomMetaLine()
        }
        let header = "− \(label(one))   + \(label(two))"
        let swap = PaletteAction(title: "Swap Sides", symbol: "arrow.left.arrow.right", effect: .stay) {
            guard navigation.current == .clipboardDiff(a, b) else { return }
            replaceScreen(with: .clipboardDiff(b, a))
        }
        guard let comparison = job.comparison(old, new, ready: { sourcesChanged() }) else {
            return [screenRow("clipdiff.working", "Comparing…", header, icon: "hourglass", group: nil,
                              primary: PaletteAction(title: "Waiting", effect: .stay) {}, dimmed: true)]
        }
        guard case .complete(let report) = comparison, let page = job.page else {
            return [screenRow("clipdiff.limit", "Too large for an exact comparison", "Copy smaller sections and compare them instead.",
                              icon: "text.magnifyingglass", group: header, primary: PaletteAction(title: "Back", effect: .stay) { pop() })]
        }
        guard !report.rows.isEmpty else {
            return [screenRow("clipdiff.same", "The two texts are the same", header, icon: "equal.circle", group: nil,
                              primary: PaletteAction(title: "Back", effect: .stay) { pop() })]
        }
        let total = report.rows.count
        let group = header + "   ·   " + report.tally
        func move(_ start: Int, forward: Bool) -> PaletteItem {
            let title = forward ? "Next Changes" : "Previous Changes"
            let symbol = forward ? "arrow.down.circle" : "arrow.up.circle"
            return screenRow("clipdiff.page.\(start)", title, "Go to change \(start + 1) of \(total)",
                             icon: symbol, group: group, section: .clipboard,
                             primary: PaletteAction(title: title, symbol: symbol, effect: .stay) {
                                 guard navigation.current == .clipboardDiff(a, b), job.move(to: start, from: page) else { return }
                                 selectedID = "clipdiff.\(start)"
                             }, secondaries: [swap])
        }
        // Don't allocate a launcher action and two mapped, marked strings
        // per line on the main actor for a document with thousands of edits.
        var items: [PaletteItem] = []
        if let previous = page.previous { items.append(move(previous, forward: false)) }
        for index in page.range {
            let row = report.rows[index]
            let title: String, subtitle: String, icon: String
            switch row.change {
            case .changed:
                title = "± " + row.preview
                subtitle = "was: " + (row.before ?? "")
                icon = "plusminus.circle"
            case .added:
                title = "+ " + row.preview
                subtitle = "only on the right (+)"
                icon = "plus.circle"
            case .removed:
                title = "− " + row.preview
                subtitle = "only on the left (−)"
                icon = "minus.circle"
            case .same: continue
            }
            let copyTitle = row.isLineBreak ? "Copy Line Break" : "Copy This Line"
            let copy = PaletteAction(title: copyTitle, symbol: "doc.on.doc", effect: .stay) {
                guard navigation.current == .clipboardDiff(a, b) else { return }
                guard let left = clipboardStore.entries.first(where: { $0.id == a }),
                      let right = clipboardStore.entries.first(where: { $0.id == b }) else {
                    screens.show("This comparison is no longer available.")
                    return
                }
                switch job.copy(at: index, on: page, left: left, right: right, now: Date(),
                                visibleText: clipText, write: { AOMPlainText.write($0) }) {
                case .copied: screens.show("Copied")
                case .failed: screens.show("Couldn’t copy. Try again.")
                case .changed: screens.show("The comparison changed. Choose the line again.")
                case .singleUse: screens.show("Use Clipboard to paste this single-use item in full.")
                }
            }
            items.append(screenRow("clipdiff.\(index)", title, subtitle, icon: icon, group: group, section: .clipboard,
                                   primary: copy, secondaries: [swap], accessory: "\(index + 1) of \(total)"))
        }
        if let next = page.next { items.append(move(next, forward: true)) }
        return items
    }

    // MARK: Free times (#3)

    func enterAvailability() {
        availability.reset()
        guard schedule.access == .granted else { return }
        Task { @MainActor in
            await availability.load()
            sourcesChanged()
        }
    }

    func availabilityItems() -> [PaletteItem] {
        switch schedule.access {
        case .notDetermined:
            return [screenRow("free.allow", "Allow Calendar Access…", "macOS asks once; AOM only reads when you're busy",
                              icon: "calendar.badge.checkmark", group: nil,
                              primary: PaletteAction(title: "Allow", effect: .stay) {
                                  Task { @MainActor in
                                      if await schedule.requestAccess() { await availability.load() } else { screens.show("Calendar access wasn't given") }
                                      sourcesChanged()
                                  }
                              })]
        case .denied:
            return [privacyRow("free.settings", "Calendars")]
        case .granted:
            break
        }
        // Typing 30, 45, 60 or 90 sets the meeting's length.
        if let typed = Int(trimmed), [15, 30, 45, 60, 90, 120].contains(typed), typed != availability.minutes {
            DispatchQueue.main.async { availability.minutes = typed; availability.chosen = []; query = ""; sourcesChanged() }
        }
        if availability.readFailed {
            return [screenRow("free.failed", "Couldn't read your calendars", "Nothing is copied until they can be read · ↩ tries again",
                              icon: "exclamationmark.triangle", group: nil,
                              primary: PaletteAction(title: "Try Again", effect: .stay) {
                                  Task { @MainActor in await availability.load(); sourcesChanged() }
                              })]
        }
        guard let busy = availability.busy else {
            return [screenRow("free.loading", "Reading your calendars…", "Only when you're busy — titles, people and places stay out",
                              icon: "hourglass", group: nil, primary: PaletteAction(title: "Waiting", effect: .stay) {}, dimmed: true)]
        }
        let now = Date()
        let slots = PaletteFreeSlots.slots(busy: busy, now: now, days: 7, minutes: availability.minutes, hours: availability.hours)
        let chosen = availability.chosen
        var rows: [PaletteItem] = []
        let korean = Locale.preferredLanguages.first?.hasPrefix("ko") ?? false
        if !chosen.isEmpty {
            let preview = PaletteFreeSlots.text(chosen, korean: korean)
            var copy = screenRow("free.copy", "Copy \(chosen.count == 1 ? "This Time" : "These \(chosen.count) Times")", preview,
                                 icon: "doc.on.doc.fill", group: "Ready to paste",
                                 primary: PaletteAction(title: "Copy", symbol: "doc.on.doc") {
                                     Task { @MainActor in
                                         // Checked again right before copying: a meeting booked meanwhile drops out.
                                         let loaded = await availability.load()
                                         // A failed or superseded read cannot confirm that times are still free.
                                         guard loaded, let fresh = availability.busy else {
                                             GestureHUD.shared.show(title: "Not Copied", detail: "AOM couldn't confirm those times are still free.")
                                             sourcesChanged()
                                             return
                                         }
                                         let free = PaletteFreeSlots.stillFree(chosen, busy: fresh, now: Date())
                                         guard !free.isEmpty else {
                                             GestureHUD.shared.show(title: "Not Copied", detail: "Those times aren't free any more.")
                                             return
                                         }
                                         let text = PaletteFreeSlots.text(free, korean: korean)
                                         copyToClipboard(text, announce: free.count < chosen.count ? "\(text) — \(chosen.count - free.count) no longer free" : text)
                                     }
                                 })
            copy.placement = .pinned
            rows.append(copy)
        }
        let hours = availability.hours
        let window = String(format: "%02d:%02d–%02d:%02d", hours.start / 60, hours.start % 60, hours.end / 60, hours.end % 60)
        guard !slots.isEmpty else {
            rows.append(screenRow("free.none", "No free \(availability.minutes)-minute time in the next 7 days", "Weekdays \(window) · type 30 for a shorter meeting",
                                  icon: "calendar.badge.exclamationmark", group: nil,
                                  primary: PaletteAction(title: "OK", effect: .stay) {}, dimmed: true))
            return rows
        }
        for slot in slots.prefix(60) {
            let picked = chosen.contains(slot)
            var row = screenRow("free.\(Int(slot.start.timeIntervalSince1970))",
                                "\(PaletteSchedule.clock(slot.start))–\(PaletteSchedule.clock(slot.end))",
                                picked ? "Picked · ↩ to take it out" : "\(availability.minutes) min · ↩ to pick (up to \(PaletteAvailability.maxChosen))",
                                icon: "clock", group: PaletteSchedule.dayTitle(slot.start, now: now),
                                primary: PaletteAction(title: picked ? "Take Out" : "Pick", symbol: picked ? "minus.circle" : "plus.circle", effect: .stay) {
                                    if !availability.toggle(slot) { screens.show("Up to \(PaletteAvailability.maxChosen) times — take one out first") }
                                    sourcesChanged()
                                })
            row.checked = picked
            rows.append(row)
        }
        return rows
    }
}
