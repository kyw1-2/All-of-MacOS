import AOMCore
import AppKit
import Combine
import Contacts
import EventKit

// AOM 7.2 (Oracle report 05 §3-B): the calendar and contacts in the
// launcher — "My Schedule" lists the next seven days and joins a meeting
// link, "Search Contacts" copies an address or starts a call. Access is
// asked only when one of those screens is opened and the Allow row is
// chosen; the root search shows events and people only once access was
// given, and never makes an empty section.

@MainActor
final class PaletteSchedule: ObservableObject {
    static let shared = PaletteSchedule()

    enum Access: Equatable { case notDetermined, denied, granted }

    struct Event: Identifiable, Hashable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let calendar: String
        let location: String?
        let meetingLink: URL?
        /// 7.12: shown as Free (Calendar's "Show As"): it doesn't block free-time search.
        var isFree = false
        /// What Calendar calls it, which every one of a repeating event shares.
        var calendarID: String? = nil
    }

    @Published private(set) var events: [Event]?
    @Published private(set) var lastError: String?
    /// 7.3 (7.2.1 audit B17): how many events the week holds when more than are listed.
    @Published private(set) var totalCount = 0
    /// When the list was read (the empty launcher reads it again after five minutes).
    private(set) var loadedAt: Date?
    /// Made when it is first asked (9.3.1): each opening of the launcher looks
    /// here, also on a Mac whose calendars AOM may not read.
    private lazy var store = EKEventStore()
    private var ticket = 0

    let accessChanged = PassthroughSubject<Access, Never>()
    private var accessWatch: AnyCancellable?
    private var lastAccess: Access?
    private var accessGeneration = 0
    private let permission: @MainActor () -> Access
    private let reader: (@MainActor (Date, Date) async -> [Event])?

    init(permission: @escaping @MainActor () -> Access = { PaletteSchedule.systemAccess() },
         reader: (@MainActor (Date, Date) async -> [Event])? = nil) {
        self.permission = permission
        self.reader = reader
        lastAccess = access
        let center = NotificationCenter.default
        accessWatch = center.publisher(for: NSApplication.didBecomeActiveNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification),
                   center.publisher(for: .EKEventStoreChanged))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self else { return }
                if note.name == .EKEventStoreChanged { self.loadedAt = nil }
                self.checkAccess()
            }
    }

    var access: Access { permission() }

    private static func systemAccess() -> Access {
        if PresetManager.isUIPreview { return .granted }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: return .notDetermined
        case .fullAccess, .authorized: return .granted
        default: return .denied
        }
    }

    /// A revoked week must not survive a quick revoke/grant cycle, even when
    /// a read that started with permission returns with permission again.
    @discardableResult
    func checkAccess() -> Access {
        let current = access
        guard current != lastAccess else { return current }
        lastAccess = current
        accessGeneration &+= 1
        ticket &+= 1
        loadedAt = nil
        totalCount = 0
        events = nil
        accessChanged.send(current)
        return current
    }

    func requestAccess() async -> Bool {
        defer { checkAccess() }
        guard !PresetManager.isUIPreview, access == .notDetermined else { return access == .granted }
        do { return try await store.requestFullAccessToEvents() } catch { lastError = error.localizedDescription; return false }
    }

    /// The most events My Schedule and the root search list.
    static let listLimit = 500

    /// My Schedule and the root search: the next `days` days, from the
    /// start of today. 7.5 (Codex D06): Meeting Alerts reads its own range
    /// with `events(from:to:)`, so its reads never replace this week.
    func load(days: Int = 7, now: Date = Date()) {
        if PresetManager.isUIPreview { events = Self.samples(now: now); return }
        // A read still under way from before access was taken is dropped too.
        guard checkAccess() == .granted else { return }
        ticket &+= 1
        let current = ticket
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? now.addingTimeInterval(Double(days) * 86_400)
        Task { [weak self] in
            guard let self, self.ticket == current,
                  let all = await self.events(from: start, to: end), self.ticket == current else { return }
            self.events = Array(all.prefix(Self.listLimit))
            self.totalCount = all.count
            self.loadedAt = Date()
        }
    }

    /// Every event overlapping the range, uncut (alerts, free-time search);
    /// nil without calendar access. Leaves the listed week as it is.
    func events(from start: Date, to end: Date) async -> [Event]? {
        if PresetManager.isUIPreview { return Self.samples(now: Date()).filter { $0.end > start && $0.start < end } }
        guard checkAccess() == .granted else { return nil }
        let generation = accessGeneration
        let result: [Event]
        if let reader { result = await reader(start, end) }
        else {
            let store = self.store
            result = await Task.detached(priority: .userInitiated) { Self.read(store, from: start, to: end) }.value
        }
        guard checkAccess() == .granted, generation == accessGeneration else { return nil }
        return result
    }

    /// 7.14 (Codex 7.13): Free Times reads only when events are, as its
    /// screen says — start, end, all-day and free/busy; never a title,
    /// place, note or link. nil: no access.
    func busyTimes(from start: Date, to end: Date) async -> [PaletteFreeSlots.Busy]? {
        if PresetManager.isUIPreview {
            return Self.samples(now: Date()).filter { $0.end > start && $0.start < end }
                .map { PaletteFreeSlots.Busy(start: $0.start, end: $0.end, isAllDay: $0.isAllDay, isFree: $0.isFree) }
        }
        guard checkAccess() == .granted else { return nil }
        let generation = accessGeneration
        let store = self.store
        let result = await Task.detached(priority: .userInitiated) {
            store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
                .filter { $0.status != .canceled }
                .map { PaletteFreeSlots.Busy(start: $0.startDate, end: $0.endDate, isAllDay: $0.isAllDay, isFree: $0.availability == .free) }
        }.value
        guard checkAccess() == .granted, generation == accessGeneration else { return nil }
        return result
    }

    /// Sorted by start, canceled events left out.
    nonisolated private static func read(_ store: EKEventStore, from start: Date, to end: Date) -> [Event] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                Event(id: occurrenceID(event.eventIdentifier, start: event.startDate), title: event.title ?? "Untitled",
                      start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                      calendar: event.calendar?.title ?? "", location: event.location.flatMap { $0.isEmpty ? nil : $0 },
                      meetingLink: meetingLink(in: [event.url?.absoluteString, event.location, event.notes]),
                      isFree: event.availability == .free, calendarID: event.eventIdentifier)
            }
    }

    /// Pure (9.3.1): the id of this one of a repeating event. With Calendar's
    /// own, Monday's and Wednesday's lecture were one row twice: choosing
    /// Wednesday's opened, joined or copied Monday's.
    nonisolated static func occurrenceID(_ identifier: String?, start: Date) -> String {
        "\(identifier ?? UUID().uuidString)|\(Int(start.timeIntervalSince1970))"
    }

    private nonisolated static let meetingHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com",
                                                   "facetime.apple.com", "whereby.com"]
    /// One for the app (9.2, re-review 06-25): one was made for each event read.
    private nonisolated static let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Pure: a Zoom, Meet, Teams, Webex or FaceTime link in the event's texts.
    ///
    /// 7.29 security review (S4): a web link, or the meeting apps' own
    /// schemes. An invitation's location and notes come from whoever sent
    /// it, and Join opens this link with one click from the full-screen
    /// alert. Only the host was checked, so `file://zoom.us/…` (a file
    /// link: its path is a local one, whatever the host says) or
    /// `ssh://zoom.us` passed for a meeting.
    nonisolated static func meetingLink(in texts: [String?]) -> URL? {
        let hosts = meetingHosts
        let schemes: Set<String> = ["https", "http", "zoommtg", "zoomus", "msteams"]
        // Most invitations name none of them: no need to look for links there.
        for text in texts.compactMap({ $0 }) where hosts.contains(where: { text.range(of: $0, options: .caseInsensitive) != nil }) {
            guard let detector = links else { return nil }
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, let scheme = url.scheme?.lowercased(), schemes.contains(scheme),
                      let host = url.host?.lowercased() else { continue }
                if hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }

    /// Pure: "Now", "in 25 min", "14:00–15:00", "All day".
    nonisolated static func timing(of event: Event, now: Date, calendar: Calendar = .current) -> String {
        if event.isAllDay { return "All day" }
        if event.start <= now, event.end > now { return "Now · until \(clock(event.end))" }
        let minutes = Int(event.start.timeIntervalSince(now) / 60)
        if minutes >= 0, minutes < 60, calendar.isDate(event.start, inSameDayAs: now) { return "in \(max(1, minutes)) min" }
        return "\(clock(event.start))–\(clock(event.end))"
    }

    nonisolated static func clock(_ date: Date) -> String {
        date.aomTime
    }

    /// Pure: "Today", "Tomorrow", "Monday 24 November".
    nonisolated static func dayTitle(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// Pure (9.3.1): the day an event is listed under. One that began on an
    /// earlier day and still goes on is today's; it stood under a day gone by.
    nonisolated static func listedDay(_ event: Event, now: Date, calendar: Calendar = .current) -> Date {
        event.end > now ? max(event.start, calendar.startOfDay(for: now)) : event.start
    }

    /// Pure (9.3.1): the events a search finds by title, those still to come
    /// first. The week starts at midnight, so a meeting that was over led the
    /// ones ahead of it, and ↩ joined it.
    nonisolated static func matching(_ query: String, in events: [Event], now: Date, limit: Int) -> [Event] {
        let found = events.filter { $0.title.aomHasWords(of: query) }
        return Array((found.filter { $0.end > now } + found.filter { $0.end <= now }).prefix(limit))
    }

    /// The Calendar app on the event's day (Calendar has no public link to one event).
    static func open(_ event: Event) {
        let seconds = Int(event.start.timeIntervalSinceReferenceDate)
        if let url = URL(string: "ical://ekevent/\(event.calendarID ?? event.id)?method=show&options=more"), NSWorkspace.shared.open(url) { return }
        if let url = URL(string: "x-apple-calevent://\(seconds)") { NSWorkspace.shared.open(url) }
    }

    nonisolated static func samples(now: Date) -> [Event] {
        let calendar = Calendar.current
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let start = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .minute, value: (day * 24 + hour) * 60 + minute, to: start) ?? now
        }
        return [
            Event(id: "s1", title: "Design review", start: now.addingTimeInterval(20 * 60), end: now.addingTimeInterval(80 * 60),
                  isAllDay: false, calendar: "Work", location: "Zoom", meetingLink: URL(string: "https://zoom.us/j/123")),
            Event(id: "s2", title: "Lunch with Minji", start: at(0, 12, 30), end: at(0, 13, 30), isAllDay: false,
                  calendar: "Home", location: "Seongsu", meetingLink: nil),
            Event(id: "s3", title: "Algorithms lecture", start: at(1, 10), end: at(1, 11, 30), isAllDay: false,
                  calendar: "School", location: "Room 301", meetingLink: nil),
            Event(id: "s4", title: "Mom's birthday", start: at(2, 0), end: at(3, 0), isAllDay: true,
                  calendar: "Family", location: nil, meetingLink: nil, isFree: true),
        ]
    }
}

@MainActor
final class PaletteContacts: ObservableObject {
    static let shared = PaletteContacts()

    struct Person: Identifiable, Hashable {
        let id: String
        let name: String
        let organization: String?
        let emails: [String]
        let phones: [String]
        /// What a search compares, made once: 5,000 people's names were
        /// lowercased again for each letter typed (9.2, re-review 06-16).
        fileprivate let key: Key

        fileprivate struct Key: Hashable {
            let name: String
            let words: [String]
            let organization: String?
            let emails: [String]
            let phones: [String]
        }

        init(id: String, name: String, organization: String?, emails: [String], phones: [String]) {
            self.id = id
            self.name = name
            self.organization = organization
            self.emails = emails
            self.phones = phones
            let lowered = name.lowercased()
            key = Key(name: lowered, words: lowered.split(separator: " ").map(String.init), organization: organization?.lowercased(),
                      emails: emails.map { $0.lowercased() }, phones: phones.map { $0.filter(\.isNumber) })
        }
    }

    @Published private(set) var people: [Person]?
    /// 7.3 (7.2.1 audit B18): reading Contacts failed (and why), instead of an empty list.
    @Published private(set) var lastError: String?
    /// The address book holds more than the 5,000 read.
    @Published private(set) var truncated = false
    /// Made when it is first asked, as the calendar's.
    private lazy var store = CNContactStore()
    private var loading = false
    /// The address book changed while it was being read.
    private var changedMeanwhile = false
    /// A read that ends after `reset()` belongs to a launcher that is gone.
    private var session = 0
    private var changes: NSObjectProtocol?

    var access: PaletteSchedule.Access {
        if PresetManager.isUIPreview { return .granted }
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .notDetermined: return .notDetermined
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        @unknown default: return .granted
        }
    }

    func requestAccess() async -> Bool {
        guard !PresetManager.isUIPreview, access == .notDetermined else { return access == .granted }
        return (try? await store.requestAccess(for: .contacts)) ?? false
    }

    /// Everyone once per launcher session (names, companies, addresses,
    /// numbers), and again when the address book changes; searching filters
    /// this list.
    func load() {
        if PresetManager.isUIPreview { people = Self.samples; return }
        guard access == .granted, !loading else { return }
        loading = true
        if changes == nil {
            changes = NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            }
        }
        let store = self.store, session = self.session
        Task.detached(priority: .userInitiated) {
            let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                                           CNContactOrganizationNameKey as CNKeyDescriptor,
                                           CNContactEmailAddressesKey as CNKeyDescriptor,
                                           CNContactPhoneNumbersKey as CNKeyDescriptor]
            var found: [Person] = []
            var failure: String?
            var more = false
            let request = CNContactFetchRequest(keysToFetch: keys)
            request.sortOrder = .userDefault
            do { try store.enumerateContacts(with: request) { contact, stop in
                let name = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
                let organization = contact.organizationName.isEmpty ? nil : contact.organizationName
                guard !name.isEmpty || organization != nil else { return }
                found.append(Person(id: contact.identifier, name: name.isEmpty ? organization ?? "" : name, organization: name.isEmpty ? nil : organization,
                                    emails: contact.emailAddresses.map { $0.value as String },
                                    phones: contact.phoneNumbers.map { $0.value.stringValue }))
                if found.count >= 5_000 { more = true; stop.pointee = true }
            } } catch { failure = error.localizedDescription }
            let result = found, problem = failure, truncated = more
            await MainActor.run { [weak self] in
                guard let self, self.session == session else { return }
                self.loading = false
                self.people = result
                self.lastError = problem
                self.truncated = truncated
                if self.changedMeanwhile { self.changedMeanwhile = false; self.load() }
            }
        }
    }

    private func changed() {
        if loading { changedMeanwhile = true } else if people != nil { load() }
    }

    /// Lets everyone go: with the launcher's screen, and before Try Again.
    func reset() {
        session &+= 1
        loading = false
        changedMeanwhile = false
        people = nil
        lastError = nil
    }

    /// Pure: name prefix, a word of the name, the company, then an address or number.
    nonisolated static func matching(_ query: String, in people: [Person], limit: Int) -> [Person] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return Array(people.prefix(limit)) }
        let digits = needle.filter(\.isNumber)
        func rank(_ person: Person) -> Int? {
            let key = person.key
            if key.name.hasPrefix(needle) { return 0 }
            if key.words.contains(where: { $0.hasPrefix(needle) }) { return 1 }
            if key.name.contains(needle) || key.organization?.contains(needle) == true { return 2 }
            if key.emails.contains(where: { $0.contains(needle) }) { return 3 }
            if digits.count >= 3, key.phones.contains(where: { $0.contains(digits) }) { return 3 }
            return nil
        }
        return people.compactMap { person in rank(person).map { (person, $0) } }
            .sorted { ($0.1, $0.0.name) < ($1.1, $1.0.name) }
            .prefix(limit).map(\.0)
    }

    static func open(_ person: Person) {
        if let url = URL(string: "addressbook://\(person.id)") { NSWorkspace.shared.open(url) }
    }

    nonisolated static let samples: [Person] = [
        Person(id: "p1", name: "Minji Park", organization: "Studio Orbit", emails: ["minji@example.com"], phones: ["+82 10-1234-5678"]),
        Person(id: "p2", name: "Daniel Kim", organization: nil, emails: ["daniel.kim@example.com"], phones: []),
        Person(id: "p3", name: "Seoyeon Lee", organization: "Korea University", emails: [], phones: ["+82 2-3290-1114"]),
    ]
}
