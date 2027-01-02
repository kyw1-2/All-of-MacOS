import Darwin
import Foundation

/// 7.29 security review (docs/security-review-7.29.md, S1): the download
/// mark (`com.apple.quarantine`) a browser, Mail or AirDrop puts on a file,
/// carried from an archive to what AOM unpacks from it.
///
/// Gatekeeper checks a file only while it has this mark. Archive Utility and
/// `ditto -x -k` (Folder Rules' Extract) pass it on; AOM's own extractors
/// (the ZIP sheet since 7.5, the Archives window since 7.29) wrote plain new
/// files, so an installer package or a disk image inside a downloaded archive
/// opened with no check at all. AOM is not sandboxed and has no
/// `LSFileQuarantineEnabled`, so macOS adds nothing by itself.
public enum AOMQuarantine {
    public static let attribute = "com.apple.quarantine"

    /// The mark `source` passes on to what is unpacked from it, nil when it
    /// has none (a local file).
    public static func mark(of source: URL) -> Data? {
        AOMFileAttribute.read(attribute, at: source.path, limit: 4_096).map(inherited)
    }

    /// Same record from the archive descriptor we actually read: a
    /// symlink or path replacement must not change the source's provenance.
    static func mark(ofDescriptor fd: Int32) -> Data? {
        let size = fgetxattr(fd, attribute, nil, 0, 0, 0)
        guard size > 0, size <= 4_096 else { return nil }
        var bytes = Data(count: size)
        let length = bytes.withUnsafeMutableBytes { fgetxattr(fd, attribute, $0.baseAddress, size, 0, 0) }
        guard length > 0, length <= size else { return nil }
        return inherited(Data(bytes.prefix(length)))
    }

    /// Apply to the file still held open, before its name is published.
    @discardableResult
    static func apply(_ mark: Data?, toDescriptor fd: Int32) -> Bool {
        guard let mark, !mark.isEmpty else { return true }
        return mark.withUnsafeBytes { fsetxattr(fd, attribute, $0.baseAddress, $0.count, 0, 0) == 0 }
    }

    /// Pure: the record for what came out of a marked archive: the same
    /// "flags;time;agent;id" text with the user-approved flag (0x0040)
    /// cleared, so having approved the archive never approves a program
    /// inside it. A record in another shape is passed on as it is.
    public static func inherited(_ mark: Data) -> Data {
        let text = String(decoding: mark, as: UTF8.self)
        guard let end = text.firstIndex(of: ";"), let flags = UInt32(text[..<end], radix: 16) else { return mark }
        let hex = String(flags & ~UInt32(0x0040), radix: 16)
        let width = text.distance(from: text.startIndex, to: end)
        return Data((String(repeating: "0", count: max(0, width - hex.count)) + hex + String(text[end...])).utf8)
    }

    /// Puts `mark` on a file or folder that came out of the marked archive.
    /// Nothing to do without a mark. False when the volume keeps no extended
    /// attributes; the file stays, as before.
    @discardableResult
    public static func apply(_ mark: Data?, to url: URL) -> Bool {
        guard let mark, !mark.isEmpty else { return true }
        return AOMFileAttribute.write(attribute, mark, at: url.path)
    }
}
