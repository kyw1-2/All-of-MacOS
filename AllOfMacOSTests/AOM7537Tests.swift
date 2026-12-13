import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.53.7 (the 7.53.6 full review's P1 items): a switch is "on" only when the
/// tool works, Replace checks both ends again before the Trash, a capture's
/// file must be the one saved, a recipe claims no step result it can't prove,
/// a volume drag stays on its output and Convert Media tracks files by ID.
@MainActor
final class AOM7537Tests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aom7537-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: false, encoding: .utf8)
    }

    // MARK: A01 / A02 — on means working

    func testClipboardHistoryOffIsItsOwnState() {
        XCTAssertEqual(ClipboardSavingStatus.resolve(engineOn: true, enabled: false, paused: false, resumesSoon: false,
                                                     loading: false, storage: .ok), .historyOff)
        XCTAssertEqual(ClipboardSavingStatus.resolve(engineOn: false, enabled: false, paused: false, resumesSoon: false,
                                                     loading: false, storage: .ok), .pausedWithAOM)
        XCTAssertNotEqual(ClipboardSavingStatus.resolve(engineOn: true, enabled: true, paused: false, resumesSoon: false,
                                                        loading: false, storage: .ok), .historyOff)
    }

    func testSnapTileSaysWhenNothingCanSnap() {
        XCTAssertEqual(AOMPanelTileState.snap(engineOn: true, trusted: true, on: true, areas: 0, listening: true), "No area enabled")
        XCTAssertEqual(AOMPanelTileState.snap(engineOn: true, trusted: true, on: true, areas: 2, listening: false), "Not listening")
        XCTAssertEqual(AOMPanelTileState.snap(engineOn: true, trusted: true, on: true, areas: 2, listening: true), "On")
        XCTAssertEqual(AOMPanelTileState.snap(engineOn: true, trusted: true, on: false, areas: 0, listening: false), "Off")
        let home = try? String(contentsOf: AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Views/HomeDashboardView.swift"),
                               encoding: .utf8)
        XCTAssertTrue(home?.contains("appState.snapIsWorking || titleBarSnapOn") == true, "the Workspace count reads readiness")
    }

    // MARK: A19–A21 — Replace

    func testASourceReplacedAfterItWasChosenIsNotTransferred() throws {
        let from = root.appendingPathComponent("from"), to = root.appendingPathComponent("to")
        let source = from.appendingPathComponent("a.txt")
        try write("chosen", source)
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        let job = try XCTUnwrap(FilesTransferQueue.batch([source], to: to, move: true, choice: nil, reviewed: [:]).first)
        XCTAssertNotNil(job.sourceIdentity)
        // Another file takes the name before the queue reaches it.
        try FileManager.default.removeItem(at: source)
        try write("someone else's", source)
        let state = FilesTransferQueue.perform(job)
        guard case .failed(let reason) = state else { return XCTFail("expected a failure, got \(state)") }
        XCTAssertTrue(reason.contains("changed"), reason)
        XCTAssertFalse(FileManager.default.fileExists(atPath: to.appendingPathComponent("a.txt").path))
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "someone else's")
    }

    func testRetryTakesTheSourceAsItIsNow() throws {
        var job = FilesTransferJob(source: root.appendingPathComponent("x"), folder: root, move: false, sourceFolders: [],
                                   sourceIdentity: "old")
        job.state = .failed("The source changed")
        XCTAssertTrue(job.retry(choice: nil, reviewedDestination: nil, sourceIdentity: "new"))
        XCTAssertEqual(job.sourceIdentity, "new")
    }

    func testAMoveThatCantGoBackSaysWhereItIs() throws {
        let staging = root.appendingPathComponent(".aom-replacing-1234-a.txt")
        let source = root.appendingPathComponent("a.txt")
        try write("moved", staging)
        try write("took its place", source)
        let left = FilesTransferQueue.unstage(staging, move: true, source: source)
        XCTAssertEqual(left, staging, "nothing is overwritten to put it back")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "took its place")
        XCTAssertTrue(FilesTransferQueue.leftoverNote(left).contains(staging.lastPathComponent))
        XCTAssertEqual(FilesTransferQueue.leftoverNote(nil), "")

        let copy = root.appendingPathComponent(".aom-replacing-5678-b.txt")
        try write("copy", copy)
        XCTAssertNil(FilesTransferQueue.unstage(copy, move: false, source: source))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    func testReplaceChecksTheDestinationAgainAfterPreparing() throws {
        let source = try String(contentsOf: AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Services/Files/FilesDualPane.swift"),
                                encoding: .utf8)
        let staged = try XCTUnwrap(source.range(of: "let staging = stagingURL(for: destination)"))
        let recheck = try XCTUnwrap(source.range(of: "guard FileTools.anyIdentity(destination) == job.reviewedDestination else {"))
        let trash = try XCTUnwrap(source.range(of: "try trash(destination)"))
        XCTAssertLessThan(staged.lowerBound, recheck.lowerBound)
        XCTAssertLessThan(recheck.lowerBound, trash.lowerBound, "the reviewed item is checked again right before the Trash")
    }

    // MARK: A22 / A23 — a capture's saved file

    func testASavedCopyMustBeTheFileThatWasSaved() {
        let file = URL(fileURLWithPath: "/Users/me/Desktop/shot.png")
        let same = CaptureHistoryEntry.FileFacts(identity: "1:42", isRegularFile: true, size: 2_048)
        func state(_ facts: CaptureHistoryEntry.FileFacts?, recorded: String? = "1:42", mounted: Bool = true) -> CaptureHistoryEntry.SavedCopy {
            CaptureHistoryEntry.savedCopy(file, recorded: recorded, facts: { _ in facts }, volumeMounted: { _ in mounted })
        }
        XCTAssertEqual(state(same), .external)
        XCTAssertEqual(state(nil), .missing)
        XCTAssertEqual(state(.init(identity: "1:99", isRegularFile: true, size: 2_048)), .unverified, "another file at the path")
        XCTAssertEqual(state(.init(identity: "1:42", isRegularFile: true, size: 0)), .unverified, "an empty file")
        XCTAssertEqual(state(.init(identity: "1:42", isRegularFile: false, size: 96)), .unverified, "a folder")
        XCTAssertEqual(state(same, recorded: nil), .external, "older records are trusted as they are")
        XCTAssertEqual(CaptureHistoryEntry.savedCopy(URL(fileURLWithPath: "/Volumes/Backup/shot.png"), recorded: "1:42",
                                                     facts: { _ in nil }, volumeMounted: { _ in false }), .unverified,
                       "a disk that isn't connected is not proof the file is gone, nor that it's there")
        XCTAssertEqual(CaptureHistoryEntry.savedCopy(nil, recorded: nil, facts: { _ in same }), .unsaved)
    }

    func testSavingRecordsTheFileAndAReplacementIsNoticed() throws {
        let file = root.appendingPathComponent("shot.png")
        try write("png", file)
        let image = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let entry = CaptureHistoryEntry(image: image, kind: .area, capturedAt: Date(), windowTitle: nil, fileURL: file)
        XCTAssertNotNil(entry.fileIdentity)
        XCTAssertEqual(entry.currentSavedCopy, .external)
        try FileManager.default.removeItem(at: file)
        try write("another png", file)
        XCTAssertEqual(entry.currentSavedCopy, .unverified)
        try FileManager.default.removeItem(at: file)
        CaptureHistoryEntry.copyGeneration &+= 1
        XCTAssertEqual(entry.savedCopy, .missing, "a new generation reads the disk again")
    }

    // MARK: A25 / A26 — the recipe

    func testRecipeShowsEveryContainersStepsAndNoUnprovenResult() {
        var loop = TriggerAction(actionType: .repeatLoop)
        loop.parameters.repeatCount = 3
        loop.parameters.children = [TriggerAction(actionType: .maximizeWindow)]
        var cycle = TriggerAction(actionType: .cycleActions)
        cycle.parameters.children = [TriggerAction(actionType: .snapWindowLeft), TriggerAction(actionType: .snapWindowRight)]
        var toggle = TriggerAction(actionType: .toggleOnOff)
        toggle.parameters.children = [TriggerAction(actionType: .maximizeWindow)]
        toggle.parameters.elseChildren = [TriggerAction(actionType: .snapWindowLeft)]
        let steps = ModernGesturesWorkspace.recipeSteps([loop, cycle, toggle], runState: .failed(Date()))
        XCTAssertTrue(steps.allSatisfy(\.isBranchContainer))
        XCTAssertEqual(steps[0].thenChildren.count, 1)
        XCTAssertEqual(steps[0].thenTitle, "REPEAT 3×")
        XCTAssertEqual(steps[1].thenChildren.count, 2)
        XCTAssertEqual(steps[2].elseChildren.count, 1)
        XCTAssertEqual(steps[2].elseTitle, "TURNING OFF")
        func all(_ list: [AOMRecipeStepViewModel]) -> [AOMRecipeStepViewModel] {
            list.flatMap { [$0] + all($0.thenChildren) + all($0.elseChildren) }
        }
        XCTAssertEqual(all(steps).count, 9)
        XCTAssertTrue(all(steps).allSatisfy { $0.runStatus == .idle }, "a whole-run failure isn't pinned on every step")
        XCTAssertEqual(ModernGesturesWorkspace.recipeRunSummary(.failed(Date())), "Last run stopped with an error")
        XCTAssertNil(ModernGesturesWorkspace.recipeRunSummary(.idle))
    }

    // MARK: A31 — a volume drag stays on its output

    func testVolumeDragIsPinnedToItsOutput() {
        XCTAssertEqual(AOMMenuBarPanelModel.volumeDrag(pinned: nil, current: "BuiltIn"), .write(pin: "BuiltIn"))
        XCTAssertEqual(AOMMenuBarPanelModel.volumeDrag(pinned: "BuiltIn", current: "BuiltIn"), .write(pin: "BuiltIn"))
        XCTAssertEqual(AOMMenuBarPanelModel.volumeDrag(pinned: "BuiltIn", current: "AirPods"), .stop)
        XCTAssertEqual(AOMMenuBarPanelModel.volumeDrag(pinned: nil, current: nil), .stop)
    }

    // MARK: A37 / A38 — Convert Media

    func testConvertWritesResultsByFileAndRetriesFailuresOnPurpose() async throws {
        let model = MediaConvertModel()
        let a = root.appendingPathComponent("a.png"), b = root.appendingPathComponent("b.png")
        model.add([a, b])
        XCTAssertFalse(model.presets.isEmpty)
        let gate = AsyncStream<Void>.makeStream()
        model.convert = { source, _, _ in
            if source == a { for await _ in gate.stream { break } }
            if source == b { throw CocoaError(.fileReadCorruptFile) }
            return source.deletingPathExtension().appendingPathExtension("out.png")
        }
        model.start()
        XCTAssertTrue(model.running)
        model.clear()
        XCTAssertEqual(model.jobs.count, 2, "the list can't be cleared under a running conversion")
        // The list is reordered while a.png converts; its result still goes to a.png.
        model.jobs.reverse()
        gate.continuation.yield()
        try await waitUntil { !model.running }
        let byName = Dictionary(uniqueKeysWithValues: model.jobs.map { ($0.source.lastPathComponent, $0) })
        XCTAssertEqual(byName["a.png"]?.output?.lastPathComponent, "a.out.png")
        XCTAssertEqual(byName["b.png"]?.failed, true)
        XCTAssertNil(byName["b.png"]?.output)

        XCTAssertEqual(MediaConvertModel.runIDs(model.jobs, retryFailed: false), [], "Convert doesn't quietly retry")
        XCTAssertEqual(MediaConvertModel.runIDs(model.jobs, retryFailed: true), [byName["b.png"]!.id])
        model.convert = { source, _, _ in source.deletingPathExtension().appendingPathExtension("out.png") }
        model.start(retryFailed: true)
        try await waitUntil { !model.running }
        XCTAssertEqual(model.failedCount, 0)
        XCTAssertTrue(model.jobs.allSatisfy { $0.output != nil })
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition())
    }
}
