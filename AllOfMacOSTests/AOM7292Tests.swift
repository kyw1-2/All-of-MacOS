import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.29.2 (outside review of 7.29.1): Compare Files memory, archive paths
/// from the disk's top, hard links, one bad entry, the listing limit,
/// protected archives' permissions, a repeated name in /private/tmp.
@MainActor
final class AOM7292Tests: XCTestCase {
    /// Under "/private/…" on purpose: standardizing an existing path there
    /// drops "/private", which made a repeated entry look outside.
    private func temporaryFolder() throws -> URL {
        var base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        if !base.path.hasPrefix("/private/") { base = URL(fileURLWithPath: "/private/tmp", isDirectory: true) }
        let folder = base.appendingPathComponent("aom7292-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func shell(_ command: String, in folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.currentDirectoryURL = folder
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw XCTSkip("`\(command)` failed on this runner.") }
    }

    private func mode(_ url: URL) throws -> Int {
        try (FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    // MARK: Compare Files

    private func rebuilt(_ script: [TextDiff.Line]) -> (old: [String], new: [String]) {
        var old: [String] = [], new: [String] = []
        for line in script {
            switch line {
            case .same(let text): old.append(text); new.append(text)
            case .removed(let text): old.append(text)
            case .added(let text): new.append(text)
            }
        }
        return (old, new)
    }

    /// The same pairs on every run, so that one that fails is there again the next time.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// How many lines two texts share at most, in order.
    private func longestShared(_ a: [String], _ b: [String]) -> Int {
        var row = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var diagonal = 0
            for (index, y) in b.enumerated() {
                let above = row[index + 1]
                row[index + 1] = x == y ? diagonal + 1 : max(above, row[index])
                diagonal = above
            }
        }
        return row[b.count]
    }

    func testDiffScriptsRebuildBothSidesAndStayMinimal() {
        var generator = SeededGenerator(state: 7_292)
        for _ in 0..<500 {
            let old = (0..<Int.random(in: 0...30, using: &generator)).map { _ in String(Int.random(in: 0..<4, using: &generator)) }
            let new = (0..<Int.random(in: 0...30, using: &generator)).map { _ in String(Int.random(in: 0..<4, using: &generator)) }
            guard let script = TextDiff.diff(old, new) else { return XCTFail("no script for \(old) → \(new)") }
            let sides = rebuilt(script)
            XCTAssertEqual(sides.old, old)
            XCTAssertEqual(sides.new, new)
            XCTAssertEqual(script.count, old.count + new.count - longestShared(old, new), "minimal for \(old) → \(new)")
        }
        // Minimal: one changed line in the middle is one removal and one addition.
        let base = (0..<1_000).map { "line \($0)" }
        var edited = base
        edited[500] = "changed"
        let counts = TextDiff.counts(TextDiff.diff(base, edited)!)
        XCTAssertEqual(counts.added, 1)
        XCTAssertEqual(counts.removed, 1)
    }

    func testSharedStartAndEndCostNothing() {
        let base = (0..<200_000).map { "line \($0)" }
        var edited = base
        edited.insert("new", at: 100_000)
        // This thread's own time: a busy Mac makes the clock run on.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let counts = TextDiff.counts(TextDiff.diff(base, edited, tracePositions: 100)!)
        let seconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000_000
        XCTAssertEqual(counts.added, 1)
        XCTAssertEqual(counts.removed, 0)
        XCTAssertLessThan(seconds, 2)
    }

    // MARK: Archives

    func testEntryPathsUnderTheDisksTopKeepTheirFirstLetter() {
        XCTAssertEqual(AOMArchive.relativePath(of: URL(fileURLWithPath: "/Users"), under: URL(fileURLWithPath: "/")), "Users")
        XCTAssertEqual(AOMArchive.relativePath(of: URL(fileURLWithPath: "/a/b/c.txt"), under: URL(fileURLWithPath: "/a")), "b/c.txt")
        XCTAssertNil(AOMArchive.relativePath(of: URL(fileURLWithPath: "/ab/c"), under: URL(fileURLWithPath: "/a")))
    }

    func testHardLinksKeepTheirData() throws {
        let root = try temporaryFolder()
        try shell("mkdir -p hl && printf 'hello world' > hl/orig.txt && ln hl/orig.txt hl/link.txt && /usr/bin/tar -cf hl.tar hl && find hl | /usr/bin/cpio -o --format newc > hl.cpio 2>/dev/null", in: root)
        // tar: the data on the first name; cpio (newc): on the last.
        for name in ["hl.tar", "hl.cpio"] {
            let out = root.appendingPathComponent("out-" + name, isDirectory: true)
            let result = try AOMArchive.extract(root.appendingPathComponent(name), to: out)
            XCTAssertEqual(result.skipped, [], name)
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("hl/orig.txt"), encoding: .utf8), "hello world", name)
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("hl/link.txt"), encoding: .utf8), "hello world", name)
        }
        // A link whose file isn't unpacked is named, never written empty.
        let only = try AOMArchive.extract(root.appendingPathComponent("hl.tar"), to: root.appendingPathComponent("only", isDirectory: true), only: ["hl/link.txt"])
        XCTAssertEqual(only.written, [])
        XCTAssertEqual(only.skipped.count, 1)
    }

    func testOneEntryThatCantBeCreatedDoesntStopTheRest() throws {
        let root = try temporaryFolder()
        let long = String(repeating: "n", count: 300)
        try shell("mkdir -p lg && printf a > lg/a.txt && printf z > lg/z.txt && /usr/bin/tar -cf lg.tar -s '|lg/a.txt|lg/\(long).txt|' lg/a.txt lg/z.txt", in: root)
        let result = try AOMArchive.extract(root.appendingPathComponent("lg.tar"), to: root.appendingPathComponent("out", isDirectory: true))
        XCTAssertEqual(result.written.map(\.lastPathComponent), ["z.txt"])
        XCTAssertEqual(result.skipped.count, 1)
    }

    func testARepeatedNameUnderPrivateTmpGetsAFreshName() throws {
        let root = try temporaryFolder()
        try shell("mkdir -p lg && printf a > lg/a.txt && /usr/bin/tar -cf dup.tar lg/a.txt lg/a.txt", in: root)
        let result = try AOMArchive.extract(root.appendingPathComponent("dup.tar"), to: root.appendingPathComponent("out", isDirectory: true))
        XCTAssertEqual(result.written.map(\.lastPathComponent), ["a.txt", "a 2.txt"])
        XCTAssertEqual(result.skipped, [])
    }

    func testTheListingSaysWhenItStopped() throws {
        let root = try temporaryFolder()
        try shell("mkdir -p many && for i in 1 2 3 4 5; do printf x > many/$i; done && /usr/bin/tar -cf many.tar many", in: root)
        let archive = root.appendingPathComponent("many.tar")
        let cut = try AOMArchive.listing(archive, limit: 3)
        XCTAssertTrue(cut.truncated)
        XCTAssertEqual(cut.entries.count, 3)
        let whole = try AOMArchive.listing(archive, limit: 6)
        XCTAssertFalse(whole.truncated)
        XCTAssertEqual(whole.entries.count, 6)
        XCTAssertEqual(try AOMArchive.list(archive, limit: 3).count, 3)
    }

    func testProtectedArchivesAndTheirFilesAreTheOwnersAlone() throws {
        let root = try temporaryFolder()
        let secret = root.appendingPathComponent("secret.txt")
        try Data("s".utf8).write(to: secret)
        let locked = root.appendingPathComponent("locked.zip"), plain = root.appendingPathComponent("plain.zip")
        try AOMArchive.create([secret], format: .zip, passphrase: "pw", to: locked)
        try AOMArchive.create([secret], format: .zip, to: plain)
        XCTAssertEqual(try mode(locked), 0o600)
        XCTAssertNotEqual(try mode(plain) & 0o044, 0, "a plain archive keeps the umask's modes")
        let unlocked = try AOMArchive.extract(locked, to: root.appendingPathComponent("out-locked", isDirectory: true), passphrase: "pw")
        XCTAssertEqual(try mode(unlocked.written[0]), 0o600)
        XCTAssertEqual(try String(contentsOf: unlocked.written[0], encoding: .utf8), "s")
        let open = try AOMArchive.extract(plain, to: root.appendingPathComponent("out-plain", isDirectory: true))
        XCTAssertEqual(try mode(open.written[0]), 0o644)
    }
}
