import AOMCore
import Foundation

enum ClipboardSuggestionRanker {
    static let maximumSuggestions = 3
    static let threshold = 0.75
    /// The most that words shared with the window's title add.
    private static let maximumOverlap = 0.5

    /// How well an item class fits a destination kind (0…1).
    static func fit(_ item: ClipboardItemClass, _ kind: ClipboardDestinationKind, hint: String) -> Double {
        let hinted: [(keys: [String], cls: ClipboardItemClass)] = [
            (["email", "e-mail", "이메일"], .email), (["phone", "tel", "mobile", "전화", "휴대"], .phone),
            (["address", "street", "주소"], .address), (["url", "link", "website", "링크"], .link),
            (["name", "이름", "성명"], .personName), (["company", "organization", "회사"], .organizationName),
            (["tracking", "운송장", "송장"], .trackingNumber), (["amount", "price", "금액", "가격"], .money),
            (["date", "날짜", "birthday", "생년"], .date),
        ]
        if !hint.isEmpty, hinted.contains(where: { $0.cls == item && $0.keys.contains(where: hint.contains) }) { return 1 }
        switch (kind, item) {
        // Nothing fits a password field, and a secret fits nowhere (PA-02).
        case (.password, _), (_, .secret): return 0
        case (.code, .code), (.terminal, .code), (.terminal, .path): return 0.9
        case (.code, .path): return 0.6
        case (.cell, .money), (.cell, .date), (.cell, .phone), (.cell, .trackingNumber): return 0.7
        case (.search, .link), (.search, .trackingNumber), (.search, .personName), (.search, .organizationName): return 0.55
        case (.chat, .link), (.chat, .unclassified): return 0.45
        case (.text, .address), (.text, .email), (.text, .personName), (.text, .phone): return 0.35
        case (.canvas, .other): return 0.5
        default: return 0
        }
    }

    static func tokens(_ text: String) -> Set<String> {
        Set(String(text.prefix(2_000)).lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count >= 3 }.prefix(200).map(String.init))
    }

    /// Up to three entry IDs, best first; nothing older than 30 days unless
    /// the user pasted it into this app before.
    ///
    /// Fails closed (audit 2026-10-29): password fields and secure keyboard
    /// input get no suggestions at all, a secret is never suggested anywhere,
    /// and excluded apps neither receive suggestions nor contribute items or
    /// paste history to them.
    static func rank(_ entries: [ClipboardEntry], context: ClipboardDestinationContext,
                     events: [ClipboardPasteEvent], classes: (ClipboardEntry) -> ClipboardItemClass,
                     excludedBundleIDs: Set<String> = [], now: Date = Date()) -> [UUID] {
        guard !context.blocksSuggestions else { return [] }
        guard context.bundleID != nil || context.kind != .unknown else { return [] }
        func excluded(_ bundleID: String?) -> Bool {
            guard let bundleID, !excludedBundleIDs.isEmpty else { return false }
            return excludedBundleIDs.contains(bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        let destination = context.bundleID
        guard !excluded(destination) else { return [] }
        let here = events.filter { destination != nil && $0.destinationBundleID == destination && !excluded($0.sourceBundleID) }
        var pastedHere: [UUID: Double] = [:]
        var classShare: [ClipboardItemClass: Double] = [:]
        for event in here {
            let decay = exp(-now.timeIntervalSince(event.date) / (7 * 86_400))
            pastedHere[event.entryID, default: 0] += decay
            classShare[event.itemClass, default: 0] += 1
        }
        let classTotal = max(1, classShare.values.reduce(0, +))
        let titleTokens = tokens(context.windowTitle ?? "")
        var scored: [(UUID, Double)] = []
        for entry in entries.prefix(400) {
            // Copied before its app was excluded: still never offered.
            if excluded(entry.sourceBundleID) { continue }
            let cls = classes(entry)
            if cls == .secret { continue }
            let age = now.timeIntervalSince(entry.lastCopiedAt)
            let history = min(1.5, pastedHere[entry.id] ?? 0)
            if age > 30 * 86_400 && history == 0 { continue }
            var score = 1.2 * fit(cls, context.kind, hint: context.fieldHint)
            score += 0.9 * history
            score += 0.5 * (classShare[cls] ?? 0) / classTotal
            score += 0.35 * exp(-age / 3_600)
            if entry.sourceBundleID != nil, entry.sourceBundleID == destination { score -= 0.25 }
            // 9.3.1: last, and only for an item that the window's title can
            // still lift over the line. Two thousand characters of each of
            // four hundred items were cut into words at every ⇧⌘V.
            if !titleTokens.isEmpty, score + maximumOverlap >= threshold, let text = entry.text {
                let overlap = tokens(text).intersection(titleTokens).count
                score += min(maximumOverlap, Double(overlap) * 0.2)
            }
            if score >= threshold { scored.append((entry.id, score)) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(maximumSuggestions).map(\.0)
    }
}
