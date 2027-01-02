import AOMCore
import Foundation

extension ClipboardStore {
    struct Settings: Codable, Equatable {
        var enabled = true
        var pasteDirectly = true
        var plainText = false
        var retentionDays = 30
        var ignoredApps: [String] = AOMPrivacyDefaults.passwordManagerBundleIDs
        var maxEntries = 1_000
        var maxBytes = 200 * 1_024 * 1_024
        /// 3.3.3 options. Optional, so settings saved by older versions still
        /// decode (a missing key must never reset the whole struct).
        var searchAllLists: Bool?
        var singlePinboard: Bool?
        /// 8.0.2 (Ghidra, Pure Paste 0002300 row 86 checks the frontmost
        /// bundle ID against a list before converting): apps that always get
        /// plain text. Optional so older settings decode.
        var plainTextApps: [String]?
        var plainTextAppList: [String] {
            get { plainTextApps ?? [] }
            set { plainTextApps = newValue.isEmpty ? nil : newValue }
        }

        /// Per-app rules apply only to actual direct delivery, not to the
        /// native clipboard a copy-only action leaves for an unknown app.
        func pastesPlainText(into bundleID: String?, forDirectPaste: Bool = true, explicitPlainText: Bool? = nil) -> Bool {
            // An archived automation's explicit false still overrides the
            // global default, but not the user's named "always plain" rule.
            if forDirectPaste,
               let id = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty,
               plainTextAppList.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == id }) {
                return true
            }
            return explicitPlainText ?? plainText
        }

        /// Paste: a search from a pinboard looks through every list, not only
        /// the pinboard on screen. Typed `board:` filters still narrow it.
        var searchesAllLists: Bool {
            get { searchAllLists ?? true }
            set { searchAllLists = newValue }
        }
        /// Paste: an item belongs to one pinboard; pinning it elsewhere moves
        /// it. Off keeps AOM's behaviour, where an item can sit on several.
        var onePinboardPerItem: Bool {
            get { singlePinboard ?? false }
            set { singlePinboard = newValue }
        }

        /// The excluded-app list as the privacy gate compares it: trimmed and
        /// case-insensitive (audit PA-01).
        var excludedBundleIDs: Set<String> {
            Set(ignoredApps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        }

        /// One test for capture, suggestions, the paste log and MCP.
        func excludes(_ bundleID: String?) -> Bool {
            guard let id = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty else { return false }
            // 7.3.2 (agy NEW-02): compared in place; the filter loop called this per
            // entry and built the whole Set each time.
            return ignoredApps.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == id }
        }

        var bounded: Settings {
            var result = self
            // Zero means "Indefinitely" in the settings picker.
            result.retentionDays = min(365, max(0, retentionDays))
            result.maxEntries = min(10_000, max(1, maxEntries))
            result.maxBytes = min(1_024 * 1_024 * 1_024, max(1_024, maxBytes))
            result.ignoredApps = Array(Set(ignoredApps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })).sorted()
            return result
        }
    }

    enum StoreError: LocalizedError {
        case emptySelection, noText, fileMissing, cannotWrite, newerCopy, tooLarge, storageUnavailable, invalidArchive
        var errorDescription: String? {
            switch self {
            case .noText: return TextCaptureController.nothingFound
            case .fileMissing: return "A copied file was moved or deleted. The clipboard was left unchanged."
            case .emptySelection: return "The selected clipboard items are no longer available."
            case .cannotWrite: return "The clipboard could not be updated. Try again."
            case .newerCopy: return "Not copied: something newer is on the clipboard."
            case .tooLarge: return "This clipboard item exceeds the 20 MB limit."
            case .storageUnavailable: return "Clipboard history could not be saved. Check its storage folder."
            case .invalidArchive: return "Clipboard history could not be read. The original file was preserved."
            }
        }
    }

    /// Why persistence is (or is not) currently available.
    enum StorageStatus: Equatable {
        case ok
        /// The archive could not be read for a reason that may clear by itself,
        /// such as a locked login Keychain. Reading is retried automatically;
        /// nothing is written until a read succeeds, so the existing archive is
        /// never overwritten while it is merely unreachable.
        case transientFailure
        /// The archive exists but cannot be decoded. Writing stays blocked so
        /// the unreadable bytes are preserved until the user explicitly
        /// recovers, which archives them under a new name first.
        case unreadableArchive
    }

    /// App choices are inferred from recorded clipboard provenance; they are
    /// never a catalog of installed or hardcoded applications.
    struct AppSource: Identifiable, Equatable {
        let id: String
        let filterValue: String
        let name: String
        let bundleID: String?
        let count: Int
        let lastUsed: Date

        static func collect(from entries: [ClipboardEntry]) -> [AppSource] {
            var indexed: [String: AppSource] = [:]
            for entry in entries {
                let bundleID = entry.sourceBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
                let bundle = bundleID?.isEmpty == false ? bundleID : nil
                let rawName = entry.sourceName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = rawName?.isEmpty == false ? rawName : nil
                guard let source = bundle ?? name else { continue }
                let key = bundle.map { "bundle:" + $0 } ?? ("name:" + source)
                if let old = indexed[key] {
                    indexed[key] = AppSource(id: key, filterValue: source,
                        name: name ?? old.name, bundleID: bundle,
                        count: old.count + 1,
                        lastUsed: max(old.lastUsed, entry.lastCopiedAt))
                } else {
                    indexed[key] = AppSource(id: key, filterValue: source,
                        name: name ?? bundle ?? source, bundleID: bundle,
                        count: 1, lastUsed: entry.lastCopiedAt)
                }
            }
            return indexed.values.sorted {
                if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }
}
