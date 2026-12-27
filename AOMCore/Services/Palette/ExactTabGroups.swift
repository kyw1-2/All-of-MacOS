import Foundation

/// 9.8 (Tabs with the Same Address): one tab of a normal window.
public struct OpenTab: Identifiable, Equatable, Sendable {
    public var browserID: String
    public var browser: String
    /// Which run of the browser: ids mean nothing after a restart.
    public var session: String
    public var windowID: String
    public var tabID: String
    /// Positions from 1, to say where it is; never used to find it.
    public var window: Int
    public var index: Int
    public var title: String
    public var url: String

    public var id: String { "\(browserID)|\(session)|\(windowID)|\(tabID)" }

    public init(browserID: String, browser: String, session: String, windowID: String, tabID: String,
                window: Int, index: Int, title: String, url: String) {
        self.browserID = browserID
        self.browser = browser
        self.session = session
        self.windowID = windowID
        self.tabID = tabID
        self.window = window
        self.index = index
        self.title = title
        self.url = url
    }
}

public struct ExactTabGroup: Identifiable, Equatable, Sendable {
    /// The address, byte for byte. Never shown whole.
    public var id: String
    public var tabs: [OpenTab]
    public var title: String { tabs.first?.title ?? host }
    /// "example.org/guide": without query and fragment.
    public var host: String

    public init(id: String, tabs: [OpenTab], host: String) {
        self.id = id
        self.tabs = tabs
        self.host = host
    }
}

public enum ExactTabGroups {
    /// String equality folds canonically equivalent Unicode, so compare bytes instead.
    public static func groups(_ tabs: [OpenTab]) -> [ExactTabGroup] {
        var seen = Set<String>()
        var order: [Data] = []
        var buckets: [Data: [OpenTab]] = [:]
        for tab in tabs {
            guard !tab.tabID.isEmpty, !tab.windowID.isEmpty, !tab.session.isEmpty,
                  QuoteFormatter.isAddress(tab.url),
                  seen.insert("\(tab.browserID)|\(tab.session)|\(tab.tabID)").inserted else { continue }
            let key = Data(tab.url.utf8)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(tab)
        }
        return order.compactMap { key in
            guard let members = buckets[key], members.count > 1, let first = members.first else { return nil }
            let base = first.url.prefix { $0 != "?" && $0 != "#" }
            let host = String(base.dropFirst(first.url.lowercased().hasPrefix("https:") ? 8 : 7))
            return ExactTabGroup(id: first.url, tabs: members, host: host)
        }
    }
}
