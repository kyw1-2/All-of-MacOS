import Foundation

/// 9.4: the documents, folders and apps that were closed last, for opening
/// them again. Pure; kept while AOM runs and never written down.
public struct ClosedThings: Equatable, Sendable {
    public struct App: Equatable, Sendable {
        public let bundleID: String
        public let name: String
        public let url: URL
        public init(bundleID: String, name: String, url: URL) { self.bundleID = bundleID; self.name = name; self.url = url }
    }

    public struct Thing: Equatable, Identifiable, Sendable {
        public let id: UUID
        public let app: App
        /// What was open in it: one for a window that closed, any number for an app that quit.
        public var documents: [URL]
        /// The app itself is gone, not only a window of it.
        public let isApp: Bool
        public let closedAt: Date

        public var title: String { isApp ? app.name : documents.first.map { FileManager.default.displayName(atPath: $0.path) } ?? app.name }
        public var detail: String {
            guard isApp else { return app.name }
            switch documents.count {
            case 0: return "App"
            case 1: return FileManager.default.displayName(atPath: documents[0].path)
            default: return "\(documents.count) windows"
            }
        }
    }

    public static let limit = 20
    /// An app closes its windows as it quits: those go with it.
    public static let together: TimeInterval = 3

    /// The last one first.
    public private(set) var things: [Thing] = []
    public init() {}

    public mutating func closed(_ document: URL, in app: App, at time: Date) {
        opened(document)
        add(Thing(id: UUID(), app: app, documents: [document], isApp: false, closedAt: time))
    }

    public mutating func quit(_ app: App, at time: Date) {
        launched(app.bundleID)
        let its = things.filter { !$0.isApp && $0.app.bundleID == app.bundleID && time.timeIntervalSince($0.closedAt) <= Self.together }
        things.removeAll { thing in its.contains { $0.id == thing.id } }
        // In the order they closed, the front one first: opened last, it ends up in front again.
        add(Thing(id: UUID(), app: app, documents: its.flatMap(\.documents), isApp: true, closedAt: time))
    }

    /// It runs again: there is nothing to open any more.
    public mutating func launched(_ bundleID: String) { things.removeAll { $0.isApp && $0.app.bundleID == bundleID } }

    public mutating func opened(_ document: URL) { things.removeAll { !$0.isApp && $0.documents.first?.path == document.path } }

    public mutating func take(_ id: UUID? = nil) -> Thing? {
        guard let index = id == nil ? things.indices.first : things.firstIndex(where: { $0.id == id }) else { return nil }
        return things.remove(at: index)
    }

    public mutating func clear() { things = [] }

    private mutating func add(_ thing: Thing) { things = Array(([thing] + things).prefix(Self.limit)) }
}
