import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.16: Paste Runbooks (N06), Show Me Where (N02), spring-loaded
/// destinations (N08), reference cards (N03), the audio signal strip (N04),
/// smart guides (N11) and approach chrome (N12).
@MainActor
final class AOM816Tests: XCTestCase {
    // MARK: Paste Runbooks (N06)

    private func source(_ text: String?, kind: String = "Text", secret: Bool = false) -> PasteRunbookDraft.Source {
        .init(entryID: UUID(), text: text, kind: kind, isSecret: secret)
    }

    func testDraftLeavesSecretsOutAndLabelsSteps() {
        let draft = PasteRunbookDraft.make(from: [source("INV-2026-0042\nsecond line"), source("hunter2", secret: true),
                                                  source(nil, kind: "Image")], name: "Receipt intake")
        XCTAssertEqual(draft.steps.count, 2)
        XCTAssertEqual(draft.leftOutSecrets, 1)
        XCTAssertEqual(draft.steps[0].label, "INV-2026-0042")
        XCTAssertEqual(draft.steps[0].text, "INV-2026-0042\nsecond line")
        XCTAssertNil(draft.steps[0].entryID, "a text step keeps its text, not a history reference")
        XCTAssertNil(draft.steps[1].text)
        XCTAssertNotNil(draft.steps[1].entryID, "a picture step points at its history item")
        XCTAssertEqual(draft.steps[1].label, "Step 2 · Image")
        let withSecrets = PasteRunbookDraft.make(from: [source("hunter2", secret: true)], name: "x", includeSecrets: true)
        XCTAssertEqual(withSecrets.steps.count, 1)
        XCTAssertEqual(withSecrets.leftOutSecrets, 0)
    }

    func testDefaultLabelIsShortenedAndNamesAreFresh() {
        let long = String(repeating: "a", count: 80)
        let label = PasteRunbook.defaultLabel(text: long, kind: "Text", position: 0)
        XCTAssertEqual(label.count, PasteRunbook.labelLength)
        XCTAssertTrue(label.hasSuffix("…"))
        XCTAssertEqual(PasteRunbook.freshName(existing: []), "Runbook 1")
        XCTAssertEqual(PasteRunbook.freshName(existing: ["Runbook 2", "Other"]), "Runbook 3")
    }

    func testRunTitleCountsTheNextStep() {
        let id = UUID()
        let run = PasteRunbookRun(runbookID: UUID(), name: "Receipt intake", total: 5,
                                  labels: [id: "Invoice number"], hints: [id: ""])
        XCTAssertEqual(run.title(completed: 1, total: 5), "Receipt intake · 2 of 5")
        XCTAssertEqual(run.title(completed: 5, total: 5), "Receipt intake · Done")
        XCTAssertEqual(run.title(completed: 0, total: 6), "Receipt intake · 1 of 6", "a copy collected during the run is counted")
        XCTAssertEqual(run.label(for: id), "Invoice number")
        XCTAssertNil(run.hint(for: id), "an empty hint is not shown")
    }

    func testResolutionReusesTextAndReportsMissingPictures() {
        let existing = UUID()
        let text = PasteRunbook.Step(label: "A", text: "hello")
        XCTAssertEqual(PasteRunbookResolution.resolve(text, matchingText: { $0 == "hello" ? existing : nil }, exists: { _ in false }),
                       .existing(existing))
        XCTAssertEqual(PasteRunbookResolution.resolve(text, matchingText: { _ in nil }, exists: { _ in false }), .create("hello"))
        let picture = PasteRunbook.Step(label: "Logo", text: nil, entryID: existing)
        XCTAssertEqual(PasteRunbookResolution.resolve(picture, matchingText: { _ in nil }, exists: { $0 == existing }), .existing(existing))
        XCTAssertEqual(PasteRunbookResolution.resolve(picture, matchingText: { _ in nil }, exists: { _ in false }), .missing(label: "Logo"))
    }

    func testStoreSavesEditsAndDeletesOnlyTemplates() {
        let store = PasteRunbookStore(fileURL: nil)
        XCTAssertNil(store.save(PasteRunbookDraft(name: "  ", steps: [.init(label: "a", text: "a")], leftOutSecrets: 0)))
        XCTAssertNil(store.save(PasteRunbookDraft(name: "Empty", steps: [], leftOutSecrets: 0)))
        let saved = store.save(PasteRunbookDraft(name: "New hire", steps: [.init(label: " ", text: "x")], leftOutSecrets: 0))
        XCTAssertEqual(saved?.steps.first?.label, "Step 1", "a blank label gets a number")
        var edit = PasteRunbookDraft.editing(saved!)
        edit.name = "New hire v2"
        store.save(edit)
        XCTAssertEqual(store.runbooks.count, 1)
        XCTAssertEqual(store.runbooks.first?.name, "New hire v2")
        store.delete(saved!.id)
        XCTAssertTrue(store.runbooks.isEmpty)
    }

    func testRunbookCodableRoundTrip() throws {
        let runbook = PasteRunbook(name: "R", note: "n", steps: [.init(label: "a", text: "1", hint: "Tab")],
                                   created: Date(timeIntervalSinceReferenceDate: 1_000))
        let data = try JSONEncoder().encode([runbook])
        XCTAssertEqual(try JSONDecoder().decode([PasteRunbook].self, from: data), [runbook])
        XCTAssertEqual(runbook.summary, "R · 1 step")
    }

    // MARK: Show Me Where (N02)

    func testCoachCatalogIsConsistent() {
        XCTAssertTrue(AOMCoachCatalog.isConsistent)
        XCTAssertGreaterThanOrEqual(AOMCoachCatalog.spots.count, 20)
        XCTAssertTrue(AOMCoachCatalog.courses.allSatisfy { (2...6).contains($0.steps.count) })
    }

    func testCoachRingIsSixPointsOutside() {
        let ring = AOMCoachLayout.ring(around: CGRect(x: 100, y: 100, width: 40, height: 20))
        XCTAssertEqual(ring, CGRect(x: 94, y: 94, width: 52, height: 32))
        XCTAssertEqual(AOMCoachLayout.ringWidth, 3)
    }

    func testCoachNoteStaysInsideTheWindow() {
        let window = CGSize(width: 800, height: 600)
        let size = CGSize(width: 300, height: 160)
        // Room below: under the ring.
        let below = AOMCoachLayout.note(size: size, ring: CGRect(x: 10, y: 50, width: 40, height: 30), in: window)
        XCTAssertEqual(below.y, 90)
        XCTAssertEqual(below.x, AOMCoachLayout.margin, "clamped to the left margin")
        // No room below: above it.
        let above = AOMCoachLayout.note(size: size, ring: CGRect(x: 700, y: 500, width: 60, height: 40), in: window)
        XCTAssertEqual(above.y, 500 - 10 - 160)
        XCTAssertEqual(above.x, 800 - 300 - AOMCoachLayout.margin)
        // Not on screen: centred.
        XCTAssertEqual(AOMCoachLayout.note(size: size, ring: nil, in: window), CGPoint(x: 250, y: 220))
    }

    func testCoachAnnouncement() {
        XCTAssertEqual(AOMCoachLayout.announcement(step: 2, of: 4, title: "Open Shelf", available: true),
                       "Coach, step 2 of 4, target Open Shelf")
        XCTAssertEqual(AOMCoachLayout.announcement(step: 1, of: 1, title: "Pause AOM", available: false),
                       "Coach, target Pause AOM, unavailable right now")
    }

    // MARK: Spring-loaded destinations (N08)

    func testSpringDwellIsInTheSpecifiedRange() {
        XCTAssertTrue((0.2...0.3).contains(AOMSpringLoading.dwell))
        XCTAssertEqual(AOMSpringLoading.sentence("add to", "Receipts"), "Drop to add to Receipts")
    }

    func testPassingOverDoesNothing() {
        var state = AOMSpringLoadState()
        XCTAssertEqual(state.enter("a"), .startDwell("a"))
        XCTAssertEqual(state.exit("a"), .cancelDwell)
        XCTAssertEqual(state.dwellElapsed("a"), .none, "a dwell that was cancelled never opens")
        XCTAssertEqual(state.release(), .none)
    }

    func testOpenedTargetRevertsUnlessDropped() {
        var state = AOMSpringLoadState()
        _ = state.enter("a")
        XCTAssertEqual(state.dwellElapsed("a"), .open("a"))
        XCTAssertEqual(state.exit("a"), .none, "an open target stays open while the drag moves inside it")
        XCTAssertEqual(state.release(), .revert)

        var dropped = AOMSpringLoadState()
        _ = dropped.enter("a")
        _ = dropped.dwellElapsed("a")
        dropped.drop()
        XCTAssertEqual(dropped.release(), .none)
    }

    func testOnlyTheLeftTargetStopsDwelling() {
        var state = AOMSpringLoadState()
        _ = state.enter("a")
        XCTAssertEqual(state.enter("b"), .startDwell("b"))
        XCTAssertEqual(state.exit("a"), .none, "a late exit from the previous row keeps the new dwell")
        XCTAssertEqual(state.dwellElapsed("b"), .open("b"))
    }
}
