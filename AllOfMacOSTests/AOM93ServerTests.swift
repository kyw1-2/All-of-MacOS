import AppKit
import Darwin
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3 (U1): transfers, deletions and syncs with a server are tasks.
final class AOM93ServerTests: XCTestCase {
    private func folder(_ name: String = "") throws -> URL {
        var url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("aom93-\(UUID().uuidString)", isDirectory: true)
        let top = url
        if !name.isEmpty { url.appendPathComponent(name, isDirectory: true) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: top) }
        return url
    }

    /// Each file holds its own name.
    @discardableResult
    private func papers(_ names: [String], in folder: URL) throws -> [URL] {
        try names.map {
            let url = folder.appendingPathComponent($0)
            try Data($0.utf8).write(to: url)
            return url
        }
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func names(in folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    @MainActor
    private func wait(_ what: String = "", _ done: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        var isDone = await done()
        while !isDone, Date() < deadline {
            try await Task.sleep(nanoseconds: 5_000_000)
            isDone = await done()
        }
        XCTAssertTrue(isDone, what)
    }

    private func connection(_ name: String) -> RemoteConnection {
        RemoteConnection(name: name, kind: .webdav, address: "https://\(name.lowercased()).example.invalid")
    }

    /// A server in memory. What it holds waits there until it is let go.
    private actor Server: RemoteClient {
        private var files: [String: (data: Data, date: Date)] = [:]
        private var held = Set<String>()
        private var refusals: [String: [RemoteError]] = [:]
        private(set) var asked: [String] = []
        private(set) var moving = 0
        /// WebDAV and S3 date a file by when it was uploaded.
        private let uploaded = Date(timeIntervalSince1970: 1_700_000_000)

        init(_ texts: [String: String] = [:]) { files = texts.mapValues { (Data($0.utf8), uploaded) } }

        var texts: [String: String] { files.mapValues { String(decoding: $0.data, as: UTF8.self) } }
        func put(_ path: String, _ text: String, _ date: Date) { files[path] = (Data(text.utf8), date) }
        func hold(_ names: String...) { held.formUnion(names) }
        private var shortResponses = Set<String>()
        func truncate(_ path: String) { shortResponses.insert(path) }
        func letGo() { held = [] }
        /// One answer for each time it is asked for that name.
        func refuse(_ name: String, _ answers: RemoteError...) { refusals[name] = answers }
        func count(_ what: String) -> Int { asked.filter { $0 == what }.count }

        private func enter(_ what: String, _ path: String) async throws {
            let name = (path as NSString).lastPathComponent
            asked.append(what + " " + path)
            while held.contains(name) { try await Task.sleep(nanoseconds: 2_000_000) }
            guard let answer = refusals[name]?.first else { return }
            refusals[name]?.removeFirst()
            throw answer
        }

        func list(_ path: String) async throws -> [RemoteItem] {
            try await enter("list", path)
            let top = RemotePath.folder(path)
            var items: [String: RemoteItem] = [:]
            for (path, file) in files where path.hasPrefix(top) {
                let parts = path.dropFirst(top.count).split(separator: "/"), name = String(parts[0])
                items[name] = RemoteItem(path: top + name, name: name, isFolder: parts.count > 1,
                                         size: parts.count > 1 ? 0 : Int64(file.data.count), modified: file.date)
            }
            return Array(items.values)
        }

        func download(_ path: String, to local: URL, moved: @escaping @Sendable (Int64) -> Void) async throws {
            moving += 1
            defer { moving -= 1 }
            guard let file = files[path] else { throw RemoteError.notFound }
            let half = file.data.prefix(file.data.count / 2)
            try half.write(to: local)
            moved(Int64(half.count))
            try await enter("download", path)
            if shortResponses.contains(path) { return }
            try file.data.write(to: local)
            try FileManager.default.setAttributes([.modificationDate: file.date], ofItemAtPath: local.path)
            moved(Int64(file.data.count))
        }

        func upload(_ local: URL, to path: String, moved: @escaping @Sendable (Int64) -> Void) async throws {
            moving += 1
            defer { moving -= 1 }
            let data = try Data(contentsOf: local)
            moved(Int64(data.count / 2))
            try await enter("upload", path)
            files[path] = (data, uploaded)
            moved(Int64(data.count))
        }

        func delete(_ path: String) async throws {
            try await enter("delete", path)
            files = files.filter { $0.key != path && !$0.key.hasPrefix(path + "/") }
        }

        func makeFolder(_ path: String) async throws { try await enter("folder", path) }
    }

    // MARK: Uploads

    @MainActor func testAnUploadAsksAboutTakenNames() async throws {
        let server = Server(["/docs/a.txt": "old", "/docs/Report.PDF": "old"]), nas = connection("NAS")
        let model = RemoteFilesModel([nas]) { _ in server }
        let place = RemoteFilesModel.Location(connection: nas, folder: "/docs")
        let files = try papers(["a.txt", "b.txt"], in: folder())

        func upload(_ files: [URL], _ answer: String?) async throws -> AOMJobEnd? {
            model.upload(files, to: place)
            let job = try XCTUnwrap(model.tasks.last)
            if let answer {
                try await wait { job.state.question != nil }
                job.answer(answer)
            }
            try await wait { job.state.isEnded }
            return job.state.end
        }

        model.upload(files, to: place)
        let job = try XCTUnwrap(model.tasks.last)
        XCTAssertEqual(job.title, "Upload 2 Files to NAS")
        try await wait { job.state.question != nil }
        XCTAssertEqual(job.state.question?.text, "“a.txt” is already in docs.")
        XCTAssertEqual(job.state.question?.detail, "Replace overwrites it. The server has no Trash.")
        XCTAssertEqual(job.state.question?.choices.map(\.title), ["Replace", "Keep Both", "Skip"])
        var there = await server.texts
        XCTAssertNil(there["/docs/b.txt"], "nothing goes over before the answer")
        job.answer("keepBoth")
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end, AOMJobEnd(.done, "2 files uploaded"))
        there = await server.texts
        XCTAssertEqual(there, ["/docs/a.txt": "old", "/docs/a 2.txt": "a.txt", "/docs/b.txt": "b.txt", "/docs/Report.PDF": "old"])

        var end = try await upload(files, "skip")
        XCTAssertEqual(end, AOMJobEnd(.done, "2 files skipped"))
        end = try await upload([files[0]], "replace")
        XCTAssertEqual(end, AOMJobEnd(.done, "1 file uploaded"))
        there = await server.texts
        XCTAssertEqual(there["/docs/a.txt"], "a.txt")

        // Many servers take the two spellings for one file.
        end = try await upload(papers(["report.pdf"], in: folder()), "replace")
        XCTAssertEqual(end?.kind, .done)
        there = await server.texts
        XCTAssertEqual(there["/docs/Report.PDF"], "report.pdf")
        XCTAssertNil(there["/docs/report.pdf"])

        // A name nobody has asks nothing.
        end = try await upload(papers(["new.txt"], in: folder()), nil)
        XCTAssertEqual(end, AOMJobEnd(.done, "1 file uploaded"))
    }

    func testRepeatedUploadNamesInLargeFolder() {
        let items = (1...10_000).map { i -> RemoteItem in
            let name = i == 1 ? "report.txt" : i < 101 ? "report \(i).txt" : "other \(i)"
            return RemoteItem(path: "/docs/" + name, name: name, isFolder: false, size: 1, modified: nil)
        }
        let files = (0..<100).map { URL(fileURLWithPath: "/input/\($0)/report.txt", isDirectory: false) }
        func key(_ name: String) -> String {
            name.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        }
        let before = { () -> [RemoteTransfer.Target] in
            let there = Dictionary(grouping: items) { key($0.name) }
            var names = Set(there.keys)
            return files.map { file in
                let url = URL(fileURLWithPath: "/" + file.lastPathComponent, isDirectory: false)
                let free = AOMPathPolicy.uniqueURL(url) { names.contains(key($0.lastPathComponent)) }
                names.insert(key(free.lastPathComponent))
                return .path(RemotePath.join("/docs", free.lastPathComponent))
            }
        }
        let after = { RemoteTransfer.targets(files, in: "/docs", among: items, choice: .keepBoth) }
        XCTAssertEqual(after().last, .path("/docs/report 200.txt"))
        Speed99.compare("services916-folder-10000", before: before, after: after)
    }

    func testWhereEachFileOfAnUploadGoes() {
        func item(_ name: String, isFolder: Bool = false) -> RemoteItem { RemoteItem(path: "/docs/" + name, name: name, isFolder: isFolder, size: 1, modified: nil) }
        let items = [item("a.txt"), item("Photos", isFolder: true)]
        let files = ["/x/a.txt", "/y/a.txt", "/x/b.txt", "/x/Photos"].map { URL(fileURLWithPath: $0, isDirectory: false) }
        XCTAssertEqual(RemoteTransfer.taken(files, among: items), ["a.txt", "a.txt", "Photos"])
        XCTAssertEqual(RemoteTransfer.targets(files, in: "/docs", among: items, choice: .replace),
                       [.path("/docs/a.txt"), .path("/docs/a 2.txt"), .path("/docs/b.txt"), .impossible("A folder on the server has this name.")],
                       "two files of one name are both kept, and no folder is replaced")
        XCTAssertEqual(RemoteTransfer.targets(files, in: "/docs", among: items, choice: .skip), [.skipped, .skipped, .path("/docs/b.txt"), .skipped])
        XCTAssertEqual(RemoteTransfer.targets(files, in: "/docs", among: items, choice: .keepBoth),
                       [.path("/docs/a 2.txt"), .path("/docs/a 3.txt"), .path("/docs/b.txt"), .path("/docs/Photos 2")])
        XCTAssertEqual(RemoteTransfer.targets(files, in: "/", among: [], choice: nil),
                       [.path("/a.txt"), .path("/a 2.txt"), .path("/b.txt"), .path("/Photos")])
    }

    @MainActor func testWhatFailsStopsNothingElseAndIsTriedAgain() async throws {
        let server = Server(), nas = connection("NAS"), model = RemoteFilesModel([nas]) { _ in server }
        let place = RemoteFilesModel.Location(connection: nas, folder: "/")
        await server.refuse("b.txt", .http(403, ""))
        model.upload(try papers(["a.txt", "b.txt", "c.txt"], in: folder()), to: place)
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.summary, "2 of 3 files uploaded")
        XCTAssertEqual(job.state.end?.failures.map(\.item), ["b.txt"])
        var asked = await server.count("upload /b.txt")
        XCTAssertEqual(asked, 1, "what the server doesn't allow isn't tried three times")

        job.retry()
        XCTAssertEqual(model.tasks.count, 1, "the new row is where the old one was")
        let again = try XCTUnwrap(model.tasks.first)
        XCTAssertEqual(again.title, "Upload b.txt to NAS")
        try await wait { again.state.isEnded }
        XCTAssertEqual(again.state.end, AOMJobEnd(.done, "1 file uploaded"))
        asked = await server.count("upload /a.txt")
        XCTAssertEqual(asked, 1)

        // A bad moment passes.
        await server.refuse("d.txt", .http(503, ""))
        model.upload(try papers(["d.txt"], in: folder()), to: place)
        let brief = try XCTUnwrap(model.tasks.last)
        try await wait { brief.state.isEnded }
        XCTAssertEqual(brief.state.end, AOMJobEnd(.done, "1 file uploaded"))
    }

    @MainActor func testAServerThatLetsNothingInIsAskedOnce() async throws {
        let server = Server(), nas = connection("NAS"), model = RemoteFilesModel([nas]) { _ in server }
        await server.refuse("a.txt", .http(507, ""))
        model.upload(try papers(["a.txt", "b.txt", "c.txt"], in: folder()), to: .init(connection: nas, folder: "/"))
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.kind, .failed)
        XCTAssertEqual(job.state.end?.summary, "Nothing was uploaded")
        XCTAssertEqual(job.state.end?.failures.map(\.item), ["a.txt", "b.txt", "c.txt"])
        XCTAssertEqual(Set(job.state.end?.failures.map(\.reason) ?? []).count, 1)
        let asked = await server.count("upload /b.txt")
        XCTAssertEqual(asked, 0)
    }

    @MainActor func testStopKeepsWhatIsThere() async throws {
        let server = Server(), nas = connection("NAS"), model = RemoteFilesModel([nas]) { _ in server }
        await server.hold("b.txt")
        model.upload(try papers(["a.txt", "b.txt", "c.txt"], in: folder()), to: .init(connection: nas, folder: "/"))
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { await server.asked.contains("upload /b.txt") }
        XCTAssertEqual(job.line.isStopped, false)
        job.stop()
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end, AOMJobEnd(.stopped, "Stopped after 1 file"))
        let there = await server.texts.keys.sorted(), asked = await server.asked
        XCTAssertEqual(there, ["/a.txt"])
        XCTAssertFalse(asked.contains("upload /c.txt"))
        XCTAssertEqual(model.tasks.count, 1, "its row says so until it is closed")
        model.close(job)
        XCTAssertTrue(model.tasks.isEmpty)
    }

    @MainActor func testThreeTasksWorkAtATime() async throws {
        let server = Server(), nas = connection("NAS"), model = RemoteFilesModel([nas]) { _ in server }
        let names = (1...5).map { "\($0).txt" }, files = try papers(names, in: folder())
        for name in names { await server.hold(name) }
        for file in files { model.upload([file], to: .init(connection: nas, folder: "/")) }
        XCTAssertEqual(model.tasks.count, 5)
        try await wait { model.tasks.filter { $0.state.phase == .waiting }.count == 2 }
        try await wait { await server.moving == 3 }
        // One that waits can be stopped, and a stopped one makes room.
        let waiting = try XCTUnwrap(model.tasks.last { $0.state.phase == .waiting })
        waiting.stop()
        try await wait { waiting.state.isEnded }
        XCTAssertEqual(waiting.state.end, AOMJobEnd(.stopped, "Stopped before anything was uploaded"))
        let working = try XCTUnwrap(model.tasks.first { $0.state.phase == .running })
        working.stop()
        try await wait { !model.tasks.contains { $0.state.phase == .waiting } }
        await server.letGo()
        try await wait { model.tasks.allSatisfy(\.state.isEnded) }
        let there = await server.texts
        XCTAssertEqual(there.count, 3)
    }

    @MainActor func testATaskKeepsItsServerWhateverTheWindowShows() async throws {
        let nas = connection("NAS"), web = connection("Web"), servers = [nas.id: Server(), web.id: Server(["/index.html": "hi"])]
        let model = RemoteFilesModel([nas, web]) { servers[$0.id]! }
        model.open(nas.id)
        try await wait { model.listedLocation != nil }
        await servers[nas.id]?.hold("a.txt")
        model.upload(try papers(["a.txt"], in: folder()), to: try XCTUnwrap(model.location))
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { await servers[nas.id]?.moving == 1 }
        model.open(web.id)
        try await wait { model.items.map(\.name) == ["index.html"] }
        XCTAssertFalse(job.state.isEnded)
        await servers[nas.id]?.letGo()
        try await wait { job.state.isEnded }
        let there = await servers[nas.id]?.texts, other = await servers[web.id]?.texts
        XCTAssertEqual(there, ["/a.txt": "a.txt"])
        XCTAssertEqual(other, ["/index.html": "hi"])
        XCTAssertEqual(model.items.map(\.name), ["index.html"], "the list stays the other server's")
    }

    @MainActor func testARemovedConnectionEndsItsTasks() async throws {
        let server = Server(), nas = connection("NAS"), model = RemoteFilesModel([nas]) { _ in server }
        let place = RemoteFilesModel.Location(connection: nas, folder: "/")
        await server.refuse("a.txt", .http(403, ""))
        model.upload(try papers(["a.txt"], in: folder()), to: place)
        let failed = try XCTUnwrap(model.tasks.first)
        try await wait { failed.state.isEnded }
        await server.hold("b.txt")
        model.upload(try papers(["b.txt"], in: folder()), to: place)
        let job = try XCTUnwrap(model.tasks.last)
        try await wait { await server.moving == 1 }
        model.adopt([])
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.kind, .stopped)
        // And none starts with it again.
        failed.retry()
        let again = try XCTUnwrap(model.tasks.first)
        try await wait { again.state.isEnded }
        XCTAssertEqual(again.state.end, AOMJobEnd(.failed, "This connection was removed or changed. Choose it again and start over."))
        let there = await server.texts
        XCTAssertEqual(there, [:])
    }

    // MARK: Downloads and deletions

    @MainActor func testDownloadCannotReplaceAnEditMadeWhileWaitingForTheServer() async throws {
        let server = Server(["/Report.pdf": "server"]), nas = connection("NAS")
        let model = RemoteFilesModel([nas]) { _ in server }
        let root = try folder(), target = root.appendingPathComponent("Report.pdf")
        try Data("old".utf8).write(to: target)
        model.open(nas.id)
        try await wait { !model.items.isEmpty }
        await server.hold("Report.pdf")
        model.download(try XCTUnwrap(model.pin(model.items[0])), to: target, replaces: true)
        let job = try XCTUnwrap(model.tasks.last)
        try await wait { await server.asked.contains("download /Report.pdf") }
        try Data("edited".utf8).write(to: target, options: .atomic)
        await server.letGo()
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.kind, .failed)
        XCTAssertEqual(text(target), "edited")
        XCTAssertEqual(try names(in: root), ["Report.pdf"])
    }

    @MainActor func testDirectDownloadCannotReplaceAFileWithAShortResponse() async throws {
        let server = Server(["/note": "complete"]), nas = connection("NAS")
        let model = RemoteFilesModel([nas]) { _ in server }
        let target = try papers(["note"], in: folder())[0]
        model.open(nas.id)
        try await wait { !model.items.isEmpty }
        await server.truncate("/note")
        model.download(try XCTUnwrap(model.pin(model.items[0])), to: target, replaces: true)
        let job = try XCTUnwrap(model.tasks.last)
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.kind, .failed)
        XCTAssertEqual(text(target), "note")
    }

    @MainActor func testADownloadKeepsTheOldFileUntilTheNewOneIsWhole() async throws {
        let server = Server(["/Report.pdf": "the new report"]), nas = connection("NAS"), model = RemoteFilesModel([nas]) { _ in server }
        let root = try folder(), target = root.appendingPathComponent("Report.pdf")
        try Data("old".utf8).write(to: target)
        model.open(nas.id)
        try await wait { !model.items.isEmpty }
        let pinned = try XCTUnwrap(model.pin(model.items[0]))

        await server.hold("Report.pdf")
        model.download(pinned, to: target, replaces: true)
        let stopped = try XCTUnwrap(model.tasks.last)
        XCTAssertEqual(stopped.title, "Download Report.pdf")
        try await wait { await server.asked.contains("download /Report.pdf") }
        XCTAssertEqual(text(target), "old")
        stopped.stop()
        try await wait { stopped.state.isEnded }
        XCTAssertEqual(stopped.state.end, AOMJobEnd(.stopped, "Stopped before it was downloaded"))
        XCTAssertEqual(text(target), "old")
        XCTAssertEqual(try names(in: root), ["Report.pdf"], "and no part of the new one is left")

        await server.letGo()
        model.download(pinned, to: target, replaces: true)
        let job = try XCTUnwrap(model.tasks.last)
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end, AOMJobEnd(.done, "\(AOMJobUnit.bytes.count(14)) downloaded"))
        XCTAssertEqual(job.onShow?.title, "Show in Finder")
        XCTAssertEqual(text(target), "the new report")

        // The person chose a free name; a file that came there since stays.
        try Data("mine".utf8).write(to: target)
        model.download(pinned, to: target, replaces: false)
        let second = try XCTUnwrap(model.tasks.last)
        try await wait { second.state.isEnded }
        XCTAssertEqual(text(target), "mine")
        XCTAssertEqual(text(root.appendingPathComponent("Report 2.pdf")), "the new report")

        // A folder is never replaced by a file.
        let taken = root.appendingPathComponent("Taken", isDirectory: true)
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        model.download(pinned, to: root.appendingPathComponent("Taken"), replaces: true)
        let refused = try XCTUnwrap(model.tasks.last)
        try await wait { refused.state.isEnded }
        XCTAssertEqual(refused.state.end?.kind, .failed)
        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: taken.path, isDirectory: &isFolder) && isFolder.boolValue)
    }

    @MainActor func testDeleteChecksTheServerAgainAfterConfirmation() async throws {
        let server = Server(["/note": "old"]), nas = connection("NAS")
        let model = RemoteFilesModel([nas]) { _ in server }
        model.open(nas.id)
        try await wait { !model.items.isEmpty }
        let pinned = try XCTUnwrap(model.pin(model.items[0]))
        await server.put("/note", "new", Date(timeIntervalSince1970: 1_700_000_001))
        XCTAssertTrue(model.delete(pinned))
        let job = try XCTUnwrap(model.tasks.last)
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.kind, .failed)
        let remaining = await server.texts
        XCTAssertEqual(remaining, ["/note": "new"])
    }

    @MainActor func testAFolderIsStillItAfterItsDateChanges() {
        let old = RemoteItem(path: "/a", name: "a", isFolder: true, size: 0, modified: Date(timeIntervalSince1970: 1))
        var now = old
        now.modified = Date(timeIntervalSince1970: 2)
        XCTAssertTrue(RemoteFilesModel.isStill(old, now))
        var file = old
        file.isFolder = false
        XCTAssertFalse(RemoteFilesModel.isStill(old, file))
        now.isFolder = false
        XCTAssertFalse(RemoteFilesModel.isStill(file, now))
    }

    @MainActor func testADeletionIsATaskOfThePlaceItWasAskedFor() async throws {
        let server = Server(["/Photos/1.jpg": "1", "/Photos/2.jpg": "2", "/a.txt": "a"]), nas = connection("NAS")
        let model = RemoteFilesModel([nas]) { _ in server }
        model.open(nas.id)
        try await wait { model.items.map(\.name) == ["Photos", "a.txt"] }
        let photos = try XCTUnwrap(model.pin(model.items[0])), paper = try XCTUnwrap(model.pin(model.items[1]))
        XCTAssertTrue(model.delete(photos))
        let job = try XCTUnwrap(model.tasks.first)
        XCTAssertEqual(job.title, "Delete Photos from NAS")
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end, AOMJobEnd(.done, "Deleted from the server"))
        XCTAssertNil(job.onRetry)
        try await wait { model.items.map(\.name) == ["a.txt"] }

        model.path = "/Photos"
        XCTAssertFalse(model.delete(paper), "the row isn't on screen any more")
        XCTAssertEqual(model.error, RemoteFilesModel.movedMessage)
        XCTAssertEqual(model.tasks.count, 1)
        let there = await server.texts
        XCTAssertEqual(there, ["/a.txt": "a"])
    }

    // MARK: Links

    @MainActor func testAFileIsSharedWithItsLink() async throws {
        let server = Server()
        var nas = connection("NAS")
        nas.publicBaseURL = "https://cdn.example.com/files"
        // 9.3.1: never the clipboard of the person at this Mac.
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = RemoteFilesModel([nas], board: board) { _ in server }
        model.open(nas.id)
        // One that can't be made smaller goes as it is.
        let file = try folder().appendingPathComponent("dot.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
        model.compressAndShare([file])
        let job = try XCTUnwrap(model.tasks.first)
        XCTAssertEqual(job.title, "Compress and Share dot.png")
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end, AOMJobEnd(.done, "1 file shared, link copied"))
        XCTAssertEqual(job.onShow?.title, "Copy Link")
        let shared = await server.texts.keys.first, path = try XCTUnwrap(shared)
        XCTAssertEqual(board.string(forType: .string), "https://cdn.example.com/files" + path)
        XCTAssertTrue(path.hasSuffix("-dot.png"), path)

        // Without a way to a link nothing is compressed or sent.
        nas.publicBaseURL = nil
        model.adopt([nas])
        model.compressAndShare([file])
        let refused = try XCTUnwrap(model.tasks.last)
        try await wait { refused.state.isEnded }
        XCTAssertEqual(refused.state.end, AOMJobEnd(.failed, "Set a valid HTTPS public base URL or enable S3 signed links for this connection."))
        let there = await server.texts
        XCTAssertEqual(there.count, 1)
    }

    // MARK: Syncs

    @MainActor
    private func pair(_ server: Server, _ nas: RemoteConnection, _ local: URL, _ direction: FileSyncPlanner.Direction = .twoWay,
                      _ policy: FileSyncPlanner.ConflictPolicy = .newer) -> RemoteFilesModel {
        let model = RemoteFilesModel([nas]) { _ in server }
        model.selected = nas.id
        model.path = "/projects"
        model.localFolder = local
        model.direction = direction
        model.policy = policy
        return model
    }

    @MainActor
    private func previewed(_ model: RemoteFilesModel) async throws -> FileSyncPlanner.Plan {
        model.preview()
        try await wait("a preview") { model.review != nil }
        return try XCTUnwrap(model.review?.plan)
    }

    @MainActor func testAStoppedSyncKnowsWhatItSent() async throws {
        let server = Server(["/projects/c.txt": "c.txt"]), nas = connection("NAS"), local = try folder("Projects")
        try papers(["a.txt", "b.txt"], in: local)
        let model = pair(server, nas, local)
        var plan = try await previewed(model)
        XCTAssertEqual([plan.uploads, plan.downloads, plan.deletions], [2, 1, 0])
        XCTAssertTrue(model.tasks.isEmpty, "the window shows what came of it")

        await server.hold("b.txt")
        model.runSync()
        XCTAssertNil(model.review, "a plan is carried out once")
        let job = try XCTUnwrap(model.tasks.first)
        XCTAssertEqual(job.title, "Sync Projects with NAS")
        XCTAssertNotNil(model.syncing)
        XCTAssertFalse(model.canPreview, "its own folders are being synced")
        try await wait { await server.asked.contains("upload /projects/b.txt") }
        job.stop()
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.kind, .stopped)
        XCTAssertNil(model.syncing)
        await server.letGo()

        // The server dates a.txt by its upload; it is the same file all the same.
        let sent = await server.texts["/projects/a.txt"] != nil
        plan = try await previewed(model)
        XCTAssertEqual(plan.conflicts, [])
        XCTAssertEqual(plan.deletions, 0)
        XCTAssertFalse(plan.operations.contains(.download("a.txt")), "what was sent doesn't come back")
        XCTAssertEqual(plan.operations.contains(.upload("a.txt")), !sent)
        XCTAssertTrue(plan.operations.contains(.upload("b.txt")))
    }

    @MainActor func testASyncGoesOnWhileTheWindowShowsAnotherFolder() async throws {
        let server = Server(["/other/x.txt": "x"]), nas = connection("NAS"), local = try folder("Projects")
        try papers(["a.txt", "b.txt"], in: local)
        let model = pair(server, nas, local, .upload)
        _ = try await previewed(model)
        await server.hold("b.txt")
        model.runSync()
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { await server.moving == 1 }
        model.path = "/other"
        model.refresh()
        try await wait { model.items.map(\.name) == ["x.txt"] }
        XCTAssertTrue(model.canPreview, "other folders can be compared")
        XCTAssertFalse(job.state.isEnded)
        await server.letGo()
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end, AOMJobEnd(.done, "2 files synced"))
        XCTAssertNil(model.review, "what the two folders are now isn't about the one on screen")
        XCTAssertEqual(model.items.map(\.name), ["x.txt"])

        // Back there, both sides are the same.
        model.path = "/projects"
        let plan = try await previewed(model)
        XCTAssertEqual(plan.operations, [])
        XCTAssertEqual(plan.unchanged, 2)
    }

    @MainActor func testNewSiblingDuringFirstUploadSurvivesTheNextUpload() async throws {
        try await checkNewSibling(existingFiles: 0)
    }

    @MainActor func testNewSiblingInALargeFolderAlsoSurvivesTheNextUpload() async throws {
        try await checkNewSibling(existingFiles: 201)
    }

    @MainActor private func checkNewSibling(existingFiles: Int) async throws {
        let server = Server(), local = try folder("Projects")
        try papers(["a.txt", "b.txt"], in: local)
        let model = pair(server, connection("NAS"), local, .upload)
        let plan = try await previewed(model)
        XCTAssertEqual(plan.uploads, 2)
        // The first upload sees a full folder without adding work to the plan.
        for i in 0..<existingFiles {
            await server.put("/projects/old-\(i).txt", "kept", Date())
        }
        await server.hold("a.txt", "b.txt")
        model.runSync()
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { await server.moving == 1 }
        // Publish the other name after the first folder check, in either order.
        let aFirst = await server.asked.contains("upload /projects/a.txt")
        let other = aFirst ? "b.txt" : "a.txt"
        let path = "/projects/" + other
        await server.put(path, "other", Date())
        await server.letGo()
        try await wait { job.state.isEnded }
        let bytes = await server.texts[path]
        let attempts = await server.count("upload " + path)
        XCTAssertEqual(bytes, "other")
        XCTAssertEqual(attempts, 0)
        XCTAssertEqual(job.state.end?.failures.map(\.item), [other])
    }

    @MainActor func testRetryDoesNotOverwriteASameSizeFileAddedDuringBackoff() async throws {
        let server = Server(), local = try folder("Projects")
        try papers(["a.txt"], in: local)
        let model = pair(server, connection("NAS"), local, .upload)
        _ = try await previewed(model)
        await server.refuse("a.txt", .http(503, ""))
        model.runSync()
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { await server.asked.contains("upload /projects/a.txt") }
        await server.put("/projects/a.txt", "other", Date())
        try await wait { job.state.isEnded }
        let bytes = await server.texts["/projects/a.txt"]
        let attempts = await server.count("upload /projects/a.txt")
        XCTAssertEqual(bytes, "other")
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(job.state.end?.failures.map(\.item), ["a.txt"])
    }

    @MainActor func testSyncKeepsLocalFilesIfRemoteReturnsOrChangesAfterComparison() async throws {
        let server = Server(["/edit.txt": "first"])
        let local = try folder("Local")
        let files = try papers(["back.txt", "edit.txt"], in: local)
        let context = RemoteSync.Context(connection: connection("NAS"), remoteFolder: "/", localFolder: local,
                                         direction: .download, policy: .remote)
        let line = AOMJobLine()
        let review = try await RemoteSync.compare(context, client: server, line: line)
        await server.put("/back.txt", "restored", Date())
        await server.put("/edit.txt", "later", Date())
        let result = await RemoteSync.run([.deleteLocal("back.txt"), .download("edit.txt")], of: review, client: server, line: line)
        XCTAssertTrue(result.outcome.done.isEmpty)
        XCTAssertEqual(result.outcome.failures.map { $0.item.path }.sorted(), ["back.txt", "edit.txt"])
        for file in files { XCTAssertEqual(text(file), file.lastPathComponent) }
    }

    @MainActor func testShortSuccessfulWebDAVDownloadPreservesLocalEdit() async throws {
        let server = Server(["/edit.txt": "complete"])
        let local = try folder("Local")
        let original = try papers(["edit.txt"], in: local)[0]
        let context = RemoteSync.Context(connection: connection("NAS"), remoteFolder: "/", localFolder: local,
                                         direction: .download, policy: .remote)
        let line = AOMJobLine()
        let review = try await RemoteSync.compare(context, client: server, line: line)
        await server.truncate("/edit.txt")
        let run = await RemoteSync.run([.download("edit.txt")], of: review, client: server, line: line)
        XCTAssertEqual(run.outcome.failures.map { $0.item.path }, ["edit.txt"])
        XCTAssertEqual(text(original), "edit.txt")
    }

    @MainActor func testChangedDownloadDoesNotReplaceTheReviewedCopyOrStopTheNextFile() async throws {
        let server = Server(["/가📄.txt": "complete", "/second.txt": "still here"])
        let local = try folder("Local")
        let original = try papers(["가📄.txt"], in: local)[0]
        let connection = RemoteConnection(name: "Storage", kind: .s3, address: "https://example.invalid")
        let context = RemoteSync.Context(connection: connection, remoteFolder: "/", localFolder: local,
                                         direction: .download, policy: .remote)
        let line = AOMJobLine()
        let review = try await RemoteSync.compare(context, client: server, line: line)
        await server.put("/가📄.txt", "x", Date())
        let run = await RemoteSync.run([.download("가📄.txt"), .download("second.txt")], of: review, client: server, line: line)
        XCTAssertEqual(text(original), "가📄.txt")
        XCTAssertEqual(run.outcome.done, [.download("second.txt")])
        XCTAssertEqual(run.outcome.failures.map { $0.item.path }, ["가📄.txt"])
        XCTAssertEqual(text(local.appendingPathComponent("second.txt")), "still here")
        XCTAssertEqual(try names(in: local), ["가📄.txt", "second.txt"].sorted())
    }

    @MainActor func testASyncTriesOnlyWhatFailedAgain() async throws {
        let server = Server(), nas = connection("NAS"), local = try folder("Projects")
        try papers(["a.txt", "b.txt"], in: local)
        let model = pair(server, nas, local)
        _ = try await previewed(model)
        await server.refuse("b.txt", .http(403, ""))
        model.runSync()
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.summary, "1 of 2 files synced")
        XCTAssertEqual(job.state.end?.failures.map(\.item), ["b.txt"])
        XCTAssertEqual(model.review?.plan.operations, [.upload("b.txt")], "both sides were compared again")

        // Something new in the folder isn't what was asked for.
        try papers(["c.txt"], in: local)
        job.retry()
        let again = try XCTUnwrap(model.tasks.first)
        try await wait { again.state.isEnded }
        XCTAssertEqual(again.state.end, AOMJobEnd(.done, "1 file synced"))
        let there = await server.texts, asked = await server.count("upload /projects/a.txt")
        XCTAssertEqual(there, ["/projects/a.txt": "a.txt", "/projects/b.txt": "b.txt"])
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(model.review?.plan.operations, [.upload("c.txt")])
    }

    @MainActor func testARetriedSyncLeavesWhatChangedSince() async throws {
        let server = Server(), nas = connection("NAS"), local = try folder("Projects")
        try papers(["a.txt", "b.txt"], in: local)
        let model = pair(server, nas, local, .twoWay, .skip)
        _ = try await previewed(model)
        await server.refuse("a.txt", .http(403, ""))
        await server.refuse("b.txt", .http(403, ""))
        model.runSync()
        let job = try XCTUnwrap(model.tasks.first)
        try await wait { job.state.isEnded }
        XCTAssertEqual(job.state.end?.summary, "Nothing was synced")
        // Somebody else put another b.txt there, and a.txt is gone here.
        await server.put("/projects/b.txt", "another one", Date(timeIntervalSince1970: 1_600_000_000))
        try FileManager.default.removeItem(at: local.appendingPathComponent("a.txt"))
        job.retry()
        let again = try XCTUnwrap(model.tasks.first)
        try await wait { again.state.isEnded }
        XCTAssertEqual(again.state.end?.failures.map(\.item), ["b.txt"])
        XCTAssertEqual(again.state.end?.failures.map(\.reason), ["It changed since the preview. Compare again."])
        XCTAssertEqual(text(local.appendingPathComponent("b.txt")), "b.txt")
        // By hand they were made the same.
        await server.put("/projects/b.txt", "b.txt", try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: local.appendingPathComponent("b.txt").path)[.modificationDate] as? Date))
        again.retry()
        let last = try XCTUnwrap(model.tasks.first)
        try await wait { last.state.isEnded }
        XCTAssertEqual(last.state.end, AOMJobEnd(.done, "Both sides are the same by now"))
    }

    @MainActor func testAComparisonGoesWithItsFolders() async throws {
        let server = Server(["/projects/a.txt": "a"]), nas = connection("NAS"), local = try folder("Projects")
        let model = pair(server, nas, local)
        await server.hold("projects")
        model.preview()
        XCTAssertTrue(model.isComparing)
        XCTAssertFalse(model.canPreview)
        let job = try XCTUnwrap(model.tasks.first)
        XCTAssertEqual(job.title, "Compare Projects with NAS")
        try await wait { await server.asked.contains("list /projects") }
        model.direction = .download
        XCTAssertTrue(model.tasks.isEmpty, "nobody waits for it any more")
        XCTAssertTrue(job.state.isEnded)
        XCTAssertFalse(model.isComparing)

        // With its window too, while it has only begun.
        model.preview()
        XCTAssertEqual(model.tasks.count, 1)
        model.windowClosed()
        XCTAssertTrue(model.tasks.isEmpty)
        await server.letGo()

        // One that failed says why in its row, and Preview takes its place.
        await server.refuse("projects", .http(403, ""))
        model.preview()
        let failed = try XCTUnwrap(model.tasks.first)
        try await wait { failed.state.isEnded }
        XCTAssertEqual(failed.state.end?.kind, .failed)
        XCTAssertNil(model.review)
        XCTAssertTrue(model.canPreview)
        let plan = try await previewed(model)
        XCTAssertEqual(plan.downloads, 1)
        XCTAssertTrue(model.tasks.isEmpty)
    }

    // MARK: How far it is

    @MainActor func testTheRowSaysHowFarAFileIs() async throws {
        let line = AOMJobLine()
        var told: [AOMJobProgress] = []
        line.connect { told.append($0) }
        func last() async throws -> AOMJobProgress? {
            try await Task.sleep(nanoseconds: 150_000_000)
            return told.last
        }
        let one = RemoteMeter("Uploading", [2_000_000], line)
        one.next("Clip.mov", 2_000_000)
        var now = try await last()
        XCTAssertEqual(now?.text, "Uploading \(AOMJobUnit.bytes.count(2_000_000))…", "nobody told yet how much of it is over")
        XCTAssertNil(now?.fraction)
        one.moved(500_000)
        now = try await last()
        XCTAssertEqual(now?.text, "Uploading \(AOMJobUnit.bytes.count(500_000)) of \(AOMJobUnit.bytes.count(2_000_000))")
        XCTAssertEqual(now?.fraction, 0.25)

        let several = RemoteMeter("Syncing", [1_000_000, 1_000_000], line)
        several.next("a.mov", 1_000_000)
        several.moved(1_000_000)
        several.next("b.mov", 1_000_000)
        several.moved(500_000)
        now = try await last()
        XCTAssertEqual(now?.text, "Syncing 2 of 2 files")
        XCTAssertEqual(try XCTUnwrap(now?.fraction), 0.75, accuracy: 0.02)
        XCTAssertEqual(now?.detail, "b.mov")
    }

    func testWhichFailuresPassAndWhichEndTheRest() {
        let gone = URLError(.cannotConnectToHost)
        XCTAssertTrue(RemoteError.mayPass(gone) && RemoteError.isOutOfReach(gone))
        XCTAssertTrue(RemoteError.mayPass(RemoteError.http(503, "")) && !RemoteError.isOutOfReach(RemoteError.http(503, "")))
        for error in [RemoteError.http(401, ""), .http(507, ""), .unsafeRedirect] { XCTAssertTrue(!RemoteError.mayPass(error) && RemoteError.isOutOfReach(error)) }
        for error in [RemoteError.http(403, ""), .notFound, .invalidPath] { XCTAssertTrue(!RemoteError.mayPass(error) && !RemoteError.isOutOfReach(error)) }
        func said(_ words: String) -> RemoteError { .sftp(SFTPClient.explain(words, destination: "me@h")) }
        XCTAssertFalse(RemoteError.mayPass(said("me@h: Permission denied (publickey).\nConnection closed")))
        XCTAssertTrue(RemoteError.isOutOfReach(said("me@h: Permission denied (publickey).\nConnection closed")))
        XCTAssertFalse(RemoteError.isOutOfReach(said("remote open \"/a\": Permission denied")), "it is about one file")
        XCTAssertTrue(RemoteError.isOutOfReach(said("ssh: connect to host h port 22: Connection refused\nConnection closed")))
    }

    // MARK: Over the wire

    /// macOS's own sftp and its server, without a network between them.
    func testSFTPFolderCreationCannotReportARegularFileAsADirectory() async throws {
        let program = "/usr/libexec/sftp-server"
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: program))
        var client = SFTPClient(destination: "local", port: 0)
        client.program = program
        let root = try folder("Server")
        let file = try papers(["report.txt"], in: root)[0]
        let path = root.appendingPathComponent("자료 📁").path
        try await client.makeFolder(path)
        try await client.makeFolder(path)
        do { try await client.makeFolder(file.path); XCTFail("Regular file accepted as a directory") }
        catch { XCTAssertTrue(error is RemoteError) }
        XCTAssertEqual(text(file), "report.txt")
        XCTAssertEqual(try names(in: root), ["report.txt", "자료 📁"].sorted())
    }

    func testSFTPNamesAFileWhenAllOfItIsThere() async throws {
        let program = "/usr/libexec/sftp-server"
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: program))
        var client = SFTPClient(destination: "local", port: 0)
        client.program = program
        let server = try folder("Server"), here = try folder("Here")
        let file = try papers(["Report.pdf"], in: here)[0], date = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)

        try await client.upload(file, to: server.path + "/New/Report.pdf") { _ in }
        let there = server.appendingPathComponent("New/Report.pdf")
        XCTAssertEqual(text(there), "Report.pdf")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: there.path)[.modificationDate] as? Date, date)
        try Data("changed".utf8).write(to: file)
        try await client.upload(file, to: there.path) { _ in }
        XCTAssertEqual(text(there), "changed", "in the place of the old one")
        XCTAssertEqual(try names(in: there.deletingLastPathComponent()), ["Report.pdf"], "no part of it is left")

        let copy = here.appendingPathComponent("Copy.pdf")
        try await client.download(there.path, to: copy) { _ in }
        XCTAssertEqual(text(copy), "changed")
        do {
            try await client.download(server.path + "/none.pdf", to: copy) { _ in }
            XCTFail("There is no such file.")
        } catch { XCTAssertFalse(RemoteError.isOutOfReach(error), "\(error)") }

        // A server that says nothing: a Stop doesn't wait for it.
        let silent = here.appendingPathComponent("silent")
        try Data("#!/bin/sh\nexec sleep 30\n".utf8).write(to: silent)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: silent.path)
        client.program = silent.path
        let (slow, began) = (client, Date())
        let task = Task { try await slow.download(there.path, to: copy) { _ in } }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        do { try await task.value; XCTFail("It was stopped.") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
    }

    /// The meter of a request has no say in where it goes.
    func testWebDAVTellsHowFarItIsAndFollowsNobody() async throws {
        let size = 6_000_000, big = try folder().appendingPathComponent("big.bin")
        try Data(count: size).write(to: big)
        let other = try WebServer { _ in ("200 OK", [:], Data("secret".utf8)) }
        defer { other.stop() }
        let server = try WebServer { request in
            switch request.path {
            case "/away.bin": ("302 Found", ["Location": "http://127.0.0.1:\(other.port)/away.bin"], Data())
            case "/moved.bin": ("307 Temporary Redirect", ["Location": "http://127.0.0.1:\(other.port)/moved.bin"], Data())
            default: request.method == "PUT" ? ("201 Created", [:], Data())
                : ("200 OK", ["Last-Modified": "Wed, 21 Oct 2015 07:28:00 GMT"], Data(count: size))
            }
        }
        defer { server.stop() }
        let client = WebDAVClient(base: try RemoteHTTPPolicy.endpoint("http://127.0.0.1:\(server.port)/"), user: "me", password: "test-only")
        let told = AOMLocked<[Int64]>([])
        let meter: @Sendable (Int64) -> Void = { bytes in told.withValue { $0.append(bytes) } }

        try await client.upload(big, to: "/big.bin", moved: meter)
        XCTAssertEqual(server.requests.last?.body, size)
        XCTAssertGreaterThan(told.value.count, 1, "told while it goes over")
        XCTAssertEqual(told.value.last, Int64(size))
        XCTAssertEqual(told.value, told.value.sorted())

        told.withValue { $0 = [] }
        let copy = big.deletingLastPathComponent().appendingPathComponent("copy.bin")
        try await client.download("/big.bin", to: copy, moved: meter)
        XCTAssertEqual(RemoteTransfer.size(copy), Int64(size))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date, Date(timeIntervalSince1970: 1_445_412_480))
        XCTAssertGreaterThan(told.value.count, 1)
        XCTAssertLessThanOrEqual(try XCTUnwrap(told.value.max()), Int64(size))

        for path in ["/away.bin", "/moved.bin"] {
            do {
                if path == "/away.bin" { try await client.download(path, to: copy, moved: meter) } else { try await client.upload(big, to: path, moved: meter) }
                XCTFail("Another server isn't followed.")
            } catch { XCTAssertTrue(RemoteError.isOutOfReach(error), "\(error)") }
        }
        XCTAssertEqual(other.requests.count, 0, "nor told the password")
    }

    @MainActor func testAStoppedTransferLetsGoOfTheLine() async throws {
        // It takes the first bytes of a file, and gives the first of one.
        let server = try WebServer(isStuck: true) { request in
            request.method == "PROPFIND" ? ("404 Not Found", [:], Data()) : ("200 OK", [:], Data(count: 4_000_000))
        }
        defer { server.stop() }
        let nas = connection("NAS"), base = try RemoteHTTPPolicy.endpoint("http://127.0.0.1:\(server.port)/")
        let model = RemoteFilesModel([nas]) { _ in WebDAVClient(base: base, user: "", password: "") }
        let root = try folder(), big = root.appendingPathComponent("big.bin"), target = root.appendingPathComponent("copy.bin")
        try Data(count: 40_000_000).write(to: big)
        model.upload([big], to: .init(connection: nas, folder: "/"))
        model.download(.init(item: RemoteItem(path: "/a.bin", name: "a.bin", isFolder: false, size: 4_000_000, modified: nil),
                             location: .init(connection: nas, folder: "/")), to: target, replaces: false)
        try await wait { Set(server.requests.map(\.method)).isSuperset(of: ["PUT", "GET"]) }
        let began = Date()
        model.tasks.forEach { $0.stop() }
        try await wait { model.tasks.allSatisfy(\.state.isEnded) }
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
        XCTAssertEqual(model.tasks.map(\.state.end?.kind), [.stopped, .stopped])
        XCTAssertEqual(try names(in: root), ["big.bin"])
    }
}

/// A web server at this Mac's own loopback address, for one test.
private final class WebServer: @unchecked Sendable {
    struct Request: Sendable {
        var method = "", path = ""
        /// How many bytes came with it.
        var body = 0
    }
    typealias Answer = (status: String, headers: [String: String], body: Data)

    let port: UInt16
    private let door: Int32
    private let isStuck: Bool
    private let answer: @Sendable (Request) -> Answer
    private let state = AOMLocked<(requests: [Request], isOpen: Bool)>(([], true))

    var requests: [Request] { state.value.requests }

    /// `isStuck`: it stops in the middle of each file.
    init(isStuck: Bool = false, _ answer: @escaping @Sendable (Request) -> Answer) throws {
        self.isStuck = isStuck
        self.answer = answer
        let door = socket(AF_INET, SOCK_STREAM, 0)
        self.door = door
        // It takes a file as a line would bring it, a piece at a time: all of
        // it at once would leave nothing to tell on the way.
        var room: Int32 = 128 * 1024
        setsockopt(door, SOL_SOCKET, SO_RCVBUF, &room, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isReady = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(door, $0, length) == 0 && listen(door, 16) == 0 && getsockname(door, $0, &length) == 0
            }
        }
        guard isReady else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            while state.value.isOpen {
                let line = accept(door, nil, nil)
                guard line >= 0 else { return }
                var on: Int32 = 1
                // Refused when the other side is gone already; an answer would end the tests.
                guard setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                    close(line)
                    continue
                }
                Thread.detachNewThread { [self] in serve(line) }
            }
        }
    }

    func stop() {
        state.withValue { $0.isOpen = false }
        shutdown(door, SHUT_RDWR)
        close(door)
    }

    /// One request, and the line is closed.
    private func serve(_ line: Int32) {
        defer { close(line) }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let end = Data("\r\n\r\n".utf8)
        while data.range(of: end) == nil {
            let count = read(line, &buffer, buffer.count)
            guard count > 0 else { return }
            data.append(contentsOf: buffer[..<count])
        }
        guard let head = data.range(of: end) else { return }
        let lines = String(decoding: data[..<head.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3 else { return }
        let length = lines.first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
        var request = Request(method: String(first[0]), path: String(first[1]), body: data.count - head.upperBound)
        if isStuck, request.method == "PUT" { state.withValue { $0.requests.append(request) }; return wait() }
        while request.body < length {
            let count = read(line, &buffer, buffer.count)
            guard count > 0 else { return }
            request.body += count
            usleep(2_000)
        }
        state.withValue { $0.requests.append(request) }
        let (status, headers, body) = answer(request)
        var text = "HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        for (name, value) in headers { text += "\(name): \(value)\r\n" }
        let isCut = isStuck && request.method == "GET"
        send(Data((text + "\r\n").utf8) + (isCut ? body.prefix(body.count / 2) : body), to: line)
        if isCut { wait() }
    }

    private func wait() {
        while state.value.isOpen { usleep(20_000) }
    }

    private func send(_ data: Data, to line: Int32) {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(line, bytes.baseAddress! + sent, bytes.count - sent)
                guard count > 0 else { return }
                sent += count
            }
        }
    }
}
