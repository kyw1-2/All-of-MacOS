import AppKit
import Darwin

/// An on-demand eject operation for the volume that was actually selected.
/// No force-unmount, privilege increase, process inspection or termination.
public enum EjectDiagnostics {
    struct Pin: Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let fsid: Data
        let mountSource: Data
        let uuid: String?
    }

    public struct Target: Identifiable, Equatable, Sendable {
        public var id: String { url.standardizedFileURL.path }
        public let url: URL
        public let name: String
        public let available: Int64
        public let capacity: Int64
        let pin: Pin
    }

    public enum Outcome: Equatable, Sendable {
        case ejected
        case changed
        case notConfirmed
        case refused(domain: String, code: Int, description: String)

        public var succeeded: Bool { self == .ejected }
        public var detail: String {
            switch self {
            case .ejected: "Ejected."
            case .changed: "The selected volume is gone or changed. Refresh and select it again."
            case .notConfirmed: "macOS returned success but the unmount could not be confirmed."
            case .refused(let domain, let code, let description): "macOS refused: \(description) (\(domain) \(code))."
            }
        }
    }

    /// statfs must describe this exact mount point, not its parent. This
    /// identity is only used in memory, never printed in the diagnosis.
    static func pin(_ url: URL) -> Pin? {
        let path = url.standardizedFileURL.path
        guard url.isFileURL, path != "/" else { return nil }
        var leaf = stat(), disk = statfs()
        guard lstat(path, &leaf) == 0, leaf.st_mode & S_IFMT == S_IFDIR,
              statfs(path, &disk) == 0 else { return nil }
        let mount = withUnsafeBytes(of: disk.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard URL(fileURLWithPath: mount).standardizedFileURL.path == path else { return nil }
        let fsid = withUnsafeBytes(of: disk.f_fsid) { Data($0) }
        let origin = withUnsafeBytes(of: disk.f_mntfromname) { Data($0.prefix { $0 != 0 }) }
        let uuid = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        return Pin(device: leaf.st_dev, inode: leaf.st_ino, fsid: fsid, mountSource: origin, uuid: uuid)
    }

    public static func targets() -> [Target] {
        DiskTools.volumes().filter(\.isEjectable).compactMap { volume in
            // The first enumeration only chooses candidate paths. Re-read
            // display values within the same pin, not from a prior mount.
            let url = URL(fileURLWithPath: volume.url.path)
            guard let before = pin(url),
                  let values = try? url.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey]),
                  values.volumeIsEjectable == true || values.volumeIsRemovable == true || values.volumeIsInternal == false,
                  let total = values.volumeTotalCapacity, total > 0, pin(url) == before else { return nil }
            let available = values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0)
            return Target(url: url, name: values.volumeLocalizedName ?? url.lastPathComponent, available: available, capacity: Int64(total), pin: before)
        }
    }

    /// Compare path components, not string prefixes (e.g. Drive and
    /// Drive 2). Only identified AOM job scope, not proof of an open handle.
    public static func includes(_ path: URL, in volume: URL) -> Bool {
        let root = volume.standardizedFileURL.pathComponents.map { Data($0.utf8) }
        let parts = path.standardizedFileURL.pathComponents.map { Data($0.utf8) }
        return path.isFileURL && volume.isFileURL && root.count > 1 && parts.starts(with: root)
    }

    enum Observation: Equatable {
        case present(Pin), absent, unknown
    }

    private static func observe(_ url: URL) -> Observation {
        guard let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) else { return .unknown }
        guard mounted.contains(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) else { return .absent }
        guard let pin = pin(url) else { return .unknown }
        return .present(pin)
    }

    public static func attempt(_ target: Target) -> Outcome {
        attempt(target, current: observe, eject: { try NSWorkspace.shared.unmountAndEjectDevice(at: $0) })
    }

    /// Test seam: explicit call only. Identity is checked before dispatch.
    /// Only a normal API success *and* observed unmount are called ejected.
    /// NSWorkspace accepts a path (not an atomic compare-and-eject token);
    /// a mount changed in that narrow interval is a platform limitation.
    static func attempt(_ target: Target, current: (URL) -> Observation, eject: (URL) throws -> Void) -> Outcome {
        guard current(target.url) == .present(target.pin) else { return .changed }
        do {
            try eject(target.url)
            return current(target.url) == .absent ? .ejected : .notConfirmed
        } catch {
            let error = error as NSError
            // This error belongs to the displayed tool only, not a log.
            return .refused(domain: error.domain, code: error.code, description: String(error.localizedDescription.prefix(240)))
        }
    }
}
