import Darwin
import Foundation

public enum ExcelCSVCopy {
    public static let maximumBytes = 200_000_000
    public enum Encoding: String, Sendable {
        case utf8, cp949, utf16LE, utf16BE
    }

    public enum Conversion: Equatable, Sendable {
        case alreadyCompatible
        case converted(Data, Encoding)
    }

    public enum Outcome: Equatable, Sendable {
        case alreadyCompatible
        case created(URL, Encoding)
    }

    public enum Failure: LocalizedError, Equatable {
        case unknownEncoding, tooLarge, onlineOnly, unreadable, changed, cannotWrite, cancelled
        public var errorDescription: String? {
            switch self {
            case .unknownEncoding: return "The text encoding is uncertain, so no copy was made."
            case .tooLarge: return "Choose a CSV file no larger than 200 MB."
            case .onlineOnly: return "Download this file before making an Excel copy."
            case .unreadable: return "Choose a readable CSV file on this Mac."
            case .changed: return "The original changed while it was being read."
            case .cannotWrite: return "The copy could not be saved here; choose another folder."
            case .cancelled: return "The copy was cancelled."
            }
        }
    }

    static let blockBytes = 256 * 1024
    private static let bom = Data([0xef, 0xbb, 0xbf])
    private static let korean = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))

    /// The byte API is for data already in memory. Files use the same decoder
    /// with positional reads, without ever accumulating the output in memory.
    public static func convert(_ data: Data) throws -> Conversion {
        let input = Input(size: data.count) { offset, count in
            let first = data.startIndex + offset
            return data.subdata(in: first..<(first + count))
        }
        guard let plan = try input.identify() else { return .alreadyCompatible }
        var result = bom
        try input.walk(plan) { result.append($0) }
        return .converted(result, plan.encoding)
    }

    private struct Plan {
        let encoding: Encoding
        let skip: Int
    }

    private struct Input {
        let size: Int
        let read: (Int, Int) throws -> Data

        // Decide before creating anything. A long ASCII prefix is no evidence
        // for UTF-8: the first Korean field can be in the very last block.
        func identify() throws -> Plan? {
            guard size <= maximumBytes else { throw Failure.tooLarge }
            guard size > 0 else { throw Failure.unknownEncoding }
            let sample = try read(0, min(size, blockBytes))
            let plan: Plan
            if sample.starts(with: bom) {
                try walk(Plan(encoding: .utf8, skip: bom.count)) { _ in }
                return nil
            } else if sample.starts(with: [0xff, 0xfe]) {
                plan = Plan(encoding: .utf16LE, skip: 2)
            } else if sample.starts(with: [0xfe, 0xff]) {
                plan = Plan(encoding: .utf16BE, skip: 2)
            } else if sample.contains(0) {
                plan = Plan(encoding: try Self.unmarkedUTF16(sample), skip: 0)
            } else {
                let utf8 = Plan(encoding: .utf8, skip: 0)
                do {
                    try walk(utf8) { _ in }
                    return utf8
                } catch Failure.unknownEncoding {
                    plan = Plan(encoding: .cp949, skip: 0)
                }
            }
            try walk(plan) { _ in }
            return plan
        }

        // Without a mark require repeated, consistently aligned ASCII units
        // including CSV punctuation. A single NUL is not enough evidence.
        static func unmarkedUTF16(_ sample: Data) throws -> Encoding {
            var little = 0, big = 0, littleSep = 0, bigSep = 0
            func separator(_ b: UInt8) -> Bool { b == 44 || b == 9 || b == 59 || b == 10 || b == 13 }
            for index in stride(from: 0, to: sample.count - 1, by: 2) {
                let a = sample[index], b = sample[index + 1]
                if b == 0, (9...126).contains(a) { little += 1; if separator(a) { littleSep += 1 } }
                if a == 0, (9...126).contains(b) { big += 1; if separator(b) { bigSep += 1 } }
            }
            if little >= 2, littleSep > 0, bigSep == 0, little > big * 3 { return .utf16LE }
            if big >= 2, bigSep > 0, littleSep == 0, big > little * 3 { return .utf16BE }
            throw Failure.unknownEncoding
        }

        func walk(_ plan: Plan, emit: (Data) throws -> Void) throws {
            var offset = plan.skip, sawHangul = false
            while offset < size {
                try checkCancellation()
                try autoreleasepool {
                    var bytes = try read(offset, min(blockBytes, size - offset))
                    if offset + bytes.count < size {
                        // Re-read the incomplete character in the next block.
                        bytes.removeLast(Self.tail(bytes, encoding: plan.encoding))
                    }
                    guard !bytes.isEmpty else { throw Failure.unknownEncoding }
                    let data: Data
                    if plan.encoding == .utf8 {
                        guard String(data: bytes, encoding: .utf8) != nil else { throw Failure.unknownEncoding }
                        data = bytes
                    } else {
                        let codec: String.Encoding = plan.encoding == .cp949 ? korean :
                            (plan.encoding == .utf16LE ? .utf16LittleEndian : .utf16BigEndian)
                        guard let text = String(data: bytes, encoding: codec),
                              text.data(using: codec, allowLossyConversion: false) == bytes else { throw Failure.unknownEncoding }
                        if plan.encoding == .cp949, !sawHangul {
                            sawHangul = text.unicodeScalars.contains { (0xac00...0xd7a3).contains($0.value) }
                        }
                        data = Data(text.utf8)
                    }
                    guard !data.contains(0) else { throw Failure.unknownEncoding }
                    try emit(data)
                    offset += bytes.count
                }
            }
            guard plan.encoding != .cp949 || sawHangul else { throw Failure.unknownEncoding }
        }

        static func tail(_ bytes: Data, encoding: Encoding) -> Int {
            switch encoding {
            case .utf8:
                for n in 1...3 {
                    let byte = bytes[bytes.count - n]
                    if byte < 0x80 { return 0 }
                    if byte >= 0xc0 {
                        let length = byte < 0xe0 ? 2 : byte < 0xf0 ? 3 : 4
                        return n < length ? n : 0
                    }
                }
                return 0
            case .utf16LE, .utf16BE:
                let high = bytes[bytes.count - (encoding == .utf16LE ? 1 : 2)]
                return (0xd8...0xdb).contains(high) ? 2 : 0
            case .cp949:
                // Some trails are ASCII letters, so scan from a known boundary.
                var i = 0
                while i < bytes.count { i += bytes[i] < 0x80 ? 1 : 2 }
                return i - bytes.count
            }
        }
    }

    private static func checkCancellation() throws {
        if Task.isCancelled { throw Failure.cancelled }
    }

    static func checkSource(size: Int64, ubiquitous: Bool, status: URLUbiquitousItemDownloadingStatus?, flags: UInt32) throws {
        guard !FolderRuleFileReader.isCloudOnly(ubiquitous: ubiquitous, status: status, flags: flags) else { throw Failure.onlineOnly }
        guard size >= 0 else { throw Failure.unreadable }
        guard size <= maximumBytes else { throw Failure.tooLarge }
    }

    /// Destination defaults to the original's folder. Retry cannotWrite with another folder.
    public static func makeCopy(of source: URL, in folder: URL? = nil) async throws -> Outcome {
        try checkCancellation()
        guard source.isFileURL, source.pathExtension.lowercased() == "csv" else { throw Failure.unreadable }
        var before = stat()
        guard lstat(source.path, &before) == 0, before.st_mode & S_IFMT == S_IFREG else { throw Failure.unreadable }
        let facts = try? URL(fileURLWithPath: source.path).resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .volumeIsLocalKey, .isAliasFileKey
        ])
        try checkSource(size: before.st_size, ubiquitous: facts?.isUbiquitousItem == true,
                        status: facts?.ubiquitousItemDownloadingStatus, flags: before.st_flags)
        guard facts?.volumeIsLocal == true, facts?.isAliasFile != true else { throw Failure.unreadable }
        let fd = open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.unreadable }
        defer { close(fd) }
        func verify() throws {
            var now = stat(), path = stat()
            guard fstat(fd, &now) == 0, lstat(source.path, &path) == 0,
                  now.st_dev == before.st_dev, now.st_ino == before.st_ino,
                  path.st_dev == now.st_dev, path.st_ino == now.st_ino, now.st_size == before.st_size,
                  now.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
                  now.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec else { throw Failure.changed }
            try checkSource(size: now.st_size, ubiquitous: false, status: nil, flags: now.st_flags)
        }
        try verify()
        let input = Input(size: Int(before.st_size)) { offset, length in
            var bytes = Data(count: length)
            try bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                var done = 0
                while done < length {
                    let n = pread(fd, buffer.baseAddress!.advanced(by: done), length - done, off_t(offset + done))
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { throw n == 0 ? Failure.changed : Failure.unreadable }
                    done += n
                }
            }
            return bytes
        }
        let identified = try input.identify()
        try verify()
        guard let plan = identified else { return .alreadyCompatible }
        let directory = folder ?? source.deletingLastPathComponent()
        guard directory.isFileURL, (try? directory.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true else {
            throw Failure.cannotWrite
        }
        let staged = AOMFileSlot(source).staged().lastPathComponent
        let temporary = directory.appendingPathComponent(staged)
        let output = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard output >= 0 else { throw Failure.cannotWrite }
        var published = false
        defer {
            if !published, owns(output, temporary) { unlink(temporary.path) }
            close(output)
        }
        try writeBytes(bom, to: output)
        try input.walk(plan) { try writeBytes($0, to: output) }
        guard fsync(output) == 0 else { throw Failure.cannotWrite }
        try verify()
        let stem = source.deletingPathExtension().lastPathComponent + "-Excel"
        for index in 1...10_000 {
            try checkCancellation()
            let suffix = index == 1 ? "" : " \(index)"
            let url = directory.appendingPathComponent(stem + suffix + ".csv")
            guard owns(output, temporary) else { throw Failure.cannotWrite }
            do {
                try AOMFileSlot.nameNew(temporary.path, url.path)
                published = true
                return .created(url, plan.encoding)
            } catch let error as POSIXError where error.code == .EEXIST { continue }
            catch { throw Failure.cannotWrite }
        }
        throw Failure.cannotWrite
    }

    private static func owns(_ fd: Int32, _ url: URL) -> Bool {
        var file = stat(), path = stat()
        return fstat(fd, &file) == 0 && lstat(url.path, &path) == 0 && file.st_dev == path.st_dev && file.st_ino == path.st_ino
    }

    private static func writeBytes(_ bytes: Data, to fd: Int32) throws {
        try bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var done = 0
            while done < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress!.advanced(by: done), buffer.count - done)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw Failure.cannotWrite }
                done += n
            }
        }
    }
}
