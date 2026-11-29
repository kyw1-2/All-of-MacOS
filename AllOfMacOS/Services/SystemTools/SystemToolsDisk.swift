import AppKit

/// Volumes with their space (DaisyDisk / Stats style bars), eject, the
/// read-only `diskutil verifyVolume`, Time Machine status and local
/// snapshots through `tmutil`. Output parsers are pure and unit tested.
enum DiskTools {
    struct Volume: Equatable, Identifiable, Sendable {
        var id: String { url.path }
        let url: URL
        let name: String
        let total: Int64
        let available: Int64
        let isInternal: Bool
        let isEjectable: Bool

        var used: Int64 { max(0, total - available) }
        /// 0…1, for the storage bars.
        var usedFraction: Double { DiskTools.usedFraction(total: total, available: available) }
    }

    static func usedFraction(total: Int64, available: Int64) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(total - available) / Double(total)))
    }

    /// Browsable volumes the user sees in Finder's sidebar (no hidden
    /// system, VM or Preboot volumes), startup disk first.
    static func volumes() -> [Volume] {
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
