import Darwin
import Foundation

/// A selected file's recorded download URLs, not verified provenance. This
/// helper never opens a URL, reads payload bytes, nor hydrates cloud content.
public enum DownloadSource {
    public struct Candidate: Equatable, Hashable, Sendable {
        public let address: URL
        public let withQuery: URL?
        public let cleaned: Bool
    }

    public struct Snapshot: Equatable, Sendable {
        public let file: URL
        public let candidates: [Candidate]
        private let version: AOMFileSlot.Stamp

        fileprivate init(file: URL, candidates: [Candidate], version: AOMFileSlot.Stamp) {
            self.file = file; self.candidates = candidates; self.version = version
        }

        /// Re-read only metadata. A changed xattr or path cannot authorize
        /// opening or copying an address shown before the change.
        public func stillMatches() -> Bool { (try? DownloadSource.read(file)) == self }
    }

    public enum Failure: LocalizedError {
        case unavailable, changed
        public var errorDescription: String? {
            switch self {
            case .unavailable: "This file could not be checked without reading remote or unavailable content."
            case .changed: "The file changed while its source was being checked. Choose it again."
            }
        }
    }

    private static func safe(_ text: String) -> Bool {
        !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) || $0.value == 0x5C || $0.value == 0x202E }
    }

    /// WhereFroms can also contain an email subject, sender, or arbitrary
    /// metadata. Do not interpret those as URLs, and never expose userinfo.
    public static func candidates(from values: [String]) -> [Candidate] {
        var seen = Set<Candidate>()
        return values.prefix(64).compactMap { raw in
            guard raw.utf8.count <= 8_192, safe(raw),
                  let decoded = raw.removingPercentEncoding, safe(decoded),
                  let components = URLComponents(string: raw),
                  ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
                  let host = components.host, !host.isEmpty, safe(host),
                  !host.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains)
            else { return nil }
            var clean = components
            clean.user = nil; clean.password = nil
            let hadQuery = clean.percentEncodedQuery != nil || clean.percentEncodedFragment != nil
            let full = hadQuery ? clean.url : nil
            clean.query = nil; clean.fragment = nil
            guard let address = clean.url, address.host != nil else { return nil }
            let result = Candidate(address: address, withQuery: full, cleaned: address.absoluteString != raw)
            return seen.insert(result).inserted ? result : nil
        }
    }

    public static func read(_ file: URL) throws -> Snapshot {
        let prior = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard prior >= 0, setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else { throw Failure.unavailable }
        defer { _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, prior) }
        var info = stat()
        guard file.isFileURL, lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & FolderRuleFileReader.datalessFlag == 0,
              let facts = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isAliasFileKey]),
              facts.volumeIsLocal == true, facts.isAliasFile != true,
              facts.isUbiquitousItem != true || facts.ubiquitousItemDownloadingStatus == .current
        else { throw Failure.unavailable }
        let version = AOMFileSlot.Stamp(info)
        guard AOMFileSlot.stamp(file.path) == version else { throw Failure.changed }
        let values = FolderRuleMetadata.attribute(FolderRuleMetadata.whereFromsAttribute, at: file.path)
            .map(FolderRuleMetadata.decodeWhereFroms) ?? []
        guard AOMFileSlot.stamp(file.path) == version else { throw Failure.changed }
        return Snapshot(file: file, candidates: candidates(from: values), version: version)
    }
}
