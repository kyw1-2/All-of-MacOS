import Darwin
import Foundation

/// One editor's authority to update one Studio project. A missing file is
/// new; an existing project that couldn't be loaded is never an empty draft.
public struct AOMStudioProjectFile {
    public enum Problem: LocalizedError, Equatable {
        case unreadable, invalid, incompatible, differentRecording, tooLarge, changed, sourceChanged

        public var errorDescription: String? {
            switch self {
            case .unreadable: return "The saved project couldn’t be read."
            case .invalid: return "The project contains incomplete or invalid edits."
            case .incompatible: return "This version of AOM can’t read the project format."
            case .differentRecording: return "The saved project belongs to a different recording."
            case .tooLarge: return "The project exceeds the \(AOMStudioProject.maximumBytes / 1_000_000) MB limit."
            case .changed: return "The project changed outside this editor."
            case .sourceChanged: return "The original recording changed or is unavailable. Reopen it to resume editing."
            }
        }
    }

    public private(set) var problem: Problem?
    public private(set) var destination: URL
    public var isCopy: Bool { destination != AOMStudioProject.url(for: source) }
    public var sourceBytes: Int? { sourceRevision.map { Int($0.bytes) } }

    private let source: URL
    private let duration: Double
    private var sourceRevision: Revision?
    private var expected: Revision?

    private init(source: URL, duration: Double) {
        self.source = source
        self.duration = duration
        destination = AOMStudioProject.url(for: source)
    }

    public static func open(for source: URL, duration: Double) -> (file: Self, project: AOMStudioProject?) {
        var file = Self(source: source, duration: duration)
        file.sourceRevision = try? Revision.at(source)
        guard let bytes = file.sourceBytes else {
            file.problem = .sourceChanged
            return (file, nil)
        }
        do {
            let fd = Darwin.open(file.destination.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else {
                if errno == ENOENT { return (file, nil) }
                throw Problem.unreadable
            }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            let revision = try Revision.of(fd)
            guard revision.bytes <= AOMStudioProject.maximumBytes else { throw Problem.tooLarge }
            guard let data = try handle.read(upToCount: AOMStudioProject.maximumBytes + 1),
                  !data.isEmpty else { throw Problem.invalid }
            guard data.count == revision.bytes, try Revision.of(fd) == revision else { throw Problem.changed }
            let project: AOMStudioProject
            do {
                project = try JSONDecoder().decode(AOMStudioProject.self, from: data)
            } catch {
                // A newer format may not contain our required fields at all.
                if let header = try? JSONDecoder().decode(Header.self, from: data), header.version != 1 {
                    throw Problem.incompatible
                }
                throw Problem.invalid
            }
            try project.validate(for: source, bytes: bytes, duration: duration)
            file.expected = revision
            return (file, project)
        } catch {
            file.problem = error as? Problem ?? .unreadable
            return (file, nil)
        }
    }

    /// Export can bypass autosave (unchanged draft or protected sidecar).
    /// Always recheck the movie itself before handing it back to AVFoundation.
    public mutating func checkRecording() throws {
        guard problem != .sourceChanged, let sourceRevision,
              (try? Revision.at(source)) == sourceRevision else {
            problem = .sourceChanged
            throw Problem.sourceChanged
        }
    }

    /// A copy always needs a new name. Only a successful commit adopts the
    /// new destination; subsequent autosaves never switch back to the original.
    public mutating func save(_ project: AOMStudioProject, as copy: URL? = nil) throws {
        if copy == nil, let problem { throw problem }
        guard let bytes = sourceBytes else { throw Problem.sourceChanged }
        try project.validate(for: source, bytes: bytes, duration: duration)
        let data = try JSONEncoder().encode(project)
        guard data.count <= AOMStudioProject.maximumBytes else { throw Problem.tooLarge }

        let target = copy ?? destination
        guard target.isFileURL else { throw CocoaError(.fileWriteInvalidFileName) }
        // Save a Copy must never adopt the protected path, even if the old
        // file was moved away while the save panel was open.
        if copy != nil, target.standardizedFileURL == AOMStudioProject.url(for: source).standardizedFileURL {
            throw CocoaError(.fileWriteFileExists)
        }
        let staged = target.deletingLastPathComponent().appendingPathComponent(".aom-project-\(UUID().uuidString)")
        let fd = Darwin.open(staged.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: staged) } }
        try handle.write(contentsOf: data)
        let revision = try Revision.of(fd)
        try handle.close()

        try checkRecording()
        if copy == nil, let expected {
            guard (try? Revision.at(target)) == expected else {
                problem = .changed
                throw Problem.changed
            }
            guard rename(staged.path, target.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else if renamex_np(staged.path, target.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            if code == EEXIST {
                if copy != nil { throw CocoaError(.fileWriteFileExists) }
                problem = .changed
                throw Problem.changed
            }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        committed = true
        destination = target
        expected = revision
        problem = nil
    }

    private struct Header: Decodable { let version: Int }

    /// Compare metadata, not a second copy of a potentially 40 MB project.
    private struct Revision: Equatable {
        let device: dev_t
        let inode: ino_t
        let bytes: off_t
        let seconds: time_t
        let nanoseconds: Int

        static func at(_ url: URL) throws -> Self {
            var value = stat()
            guard url.isFileURL, lstat(url.path, &value) == 0 else { throw Problem.unreadable }
            return try Self(value)
        }

        static func of(_ fd: Int32) throws -> Self {
            var value = stat()
            guard fstat(fd, &value) == 0 else { throw Problem.unreadable }
            return try Self(value)
        }

        init(_ value: stat) throws {
            guard value.st_mode & S_IFMT == S_IFREG, value.st_size >= 0 else { throw Problem.unreadable }
            device = value.st_dev
            inode = value.st_ino
            bytes = value.st_size
            seconds = value.st_mtimespec.tv_sec
            nanoseconds = value.st_mtimespec.tv_nsec
        }
    }
}
