import AppKit

/// Volumes with their space (DaisyDisk / Stats style bars), eject, the
/// read-only `diskutil verifyVolume`, Time Machine status and local
/// snapshots through `tmutil`. Output parsers are pure and unit tested.
public enum DiskTools {
    public struct Volume: Equatable, Identifiable, Sendable {
        public var id: String { url.path }
        public let url: URL
        public let name: String
        public let total: Int64
        public let available: Int64
        public let isInternal: Bool
        public let isEjectable: Bool
    }

    /// Browsable volumes the user sees in Finder's sidebar (no hidden
    /// system, VM or Preboot volumes), startup disk first.
    public static func volumes() -> [Volume] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeAvailableCapacityKey, .volumeIsInternalKey, .volumeIsEjectableKey,
                                      .volumeIsRemovableKey, .volumeIsBrowsableKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url -> Volume? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.volumeIsBrowsable != false,
                  let total = values.volumeTotalCapacity, total > 0 else { return nil }
            let available = values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0)
            return Volume(url: url, name: values.volumeLocalizedName ?? url.lastPathComponent, total: Int64(total), available: available,
                          isInternal: values.volumeIsInternal ?? false,
                          isEjectable: url.path != "/" && (values.volumeIsEjectable == true || values.volumeIsRemovable == true || values.volumeIsInternal == false))
        }.sorted { lhs, rhs in
            if (lhs.url.path == "/") != (rhs.url.path == "/") { return lhs.url.path == "/" }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: Time Machine

    /// Asks macOS to purge up to 20 GB of Time Machine local snapshots now,
    /// at the highest urgency.
}
