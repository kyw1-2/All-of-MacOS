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
                                  steps: [id: [.init(label: "Invoice number", text: "42")]])
        XCTAssertEqual(run.title(completed: 1, total: 5), "Receipt intake · 2 of 5")
        XCTAssertEqual(run.title(completed: 5, total: 5), "Receipt intake · Done")
        XCTAssertEqual(run.title(completed: 0, total: 6), "Receipt intake · 1 of 6", "a copy collected during the run is counted")
        XCTAssertEqual(run.label(for: id), "Invoice number")
        XCTAssertNil(run.hint(for: id), "an empty hint is not shown")
    }

    /// Re-review 04-31: two steps that paste the same text are two steps, each with its own label.
    func testStepsWithTheSameTextKeepTheirLabels() {
        let id = UUID()
        let run = PasteRunbookRun(runbookID: UUID(), name: "Sign up", total: 2, steps: [id: [
            .init(label: "Email", text: "me@example.org", hint: "Tab after it"), .init(label: "Email again", text: "me@example.org")
        ]])
        XCTAssertEqual(run.label(for: id, left: 2), "Email")
        XCTAssertEqual(run.hint(for: id, left: 2), "Tab after it")
        XCTAssertEqual(run.label(for: id, left: 1), "Email again")
        XCTAssertNil(run.hint(for: id, left: 1))
        XCTAssertEqual(run.label(for: id, left: 3), "Email", "a copy collected during the run")
        XCTAssertNil(run.label(for: UUID()))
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

    /// 9.2 (re-review 04-4): runbooks that couldn't be read at launch were
    /// replaced by the next one saved.
    func testRunbooksThatCouldNotBeReadAreNotReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM816-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("runbooks-v1.encrypted")
        let plain = try JSONEncoder().encode([PasteRunbook(name: "Kept", note: "", steps: [.init(label: "a", text: "1")])])
        try plain.write(to: file)
        let draft = PasteRunbookDraft(name: "New", steps: [.init(label: "b", text: "2")], leftOutSecrets: 0)

        var locked = true
        let store = PasteRunbookStore(fileURL: file) { data in
            if locked { throw ClipboardArchiveEncryption.Failure.keychain(errSecInteractionNotAllowed) }
            return data
        }
        XCTAssertTrue(store.runbooks.isEmpty)
        XCTAssertNil(store.save(draft), "the keychain is locked: refused, not written over")
        XCTAssertEqual(try Data(contentsOf: file), plain)
        XCTAssertNotNil(store.lastError)
        locked = false
        XCTAssertNotNil(store.save(draft))
        XCTAssertEqual(store.runbooks.map(\.name), ["Kept", "New"], "read again, then changed")

        // Damaged for good: moved aside, so saving works again.
        try Data("not a box".utf8).write(to: file)
        let damaged = PasteRunbookStore(fileURL: file)
        XCTAssertNotNil(damaged.save(draft))
        XCTAssertEqual(damaged.runbooks.map(\.name), ["New"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("unreadable") }.count, 1)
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

    // MARK: Reference cards (N03)

    func testColorParsingAndFormats() {
        let blue = PinnedColor.parse("#1E90FF")
        XCTAssertEqual(blue?.hex, "#1E90FF")
        XCTAssertEqual(blue?.rgb, "rgb(30, 144, 255)")
        XCTAssertEqual(blue?.hsb, "hsb(210°, 88%, 100%)")
        XCTAssertEqual(PinnedColor.parse("#abc")?.hex, "#AABBCC")
        XCTAssertEqual(PinnedColor.parse("rgb(255, 0, 0)")?.hex, "#FF0000")
        XCTAssertEqual(PinnedColor.parse("a1b2c3")?.hex, "#A1B2C3")
        XCTAssertNil(PinnedColor.parse("abc"), "three letters without # are a word")
        XCTAssertNil(PinnedColor.parse("123456"), "six digits without # are a number")
        XCTAssertNil(PinnedColor.parse("facade"), "a word made of hex letters is a word")
        XCTAssertNil(PinnedColor.parse("rgb(300, 0, 0)"))
    }

    func testCardKinds() {
        XCTAssertEqual(PinnedContent.classify("https://example.com/a"), .link(URL(string: "https://example.com/a")!))
        XCTAssertEqual(PinnedContent.classify("see https://example.com"), .text("see https://example.com"))
        XCTAssertEqual(PinnedContent.classify("let x = 1", looksLikeCode: true), .code("let x = 1"))
        XCTAssertEqual(PinnedContent.classify("#fff"), .color(PinnedColor(red: 1, green: 1, blue: 1)))
        XCTAssertNil(PinnedContent.classify("   \n"))
        XCTAssertEqual(PinnedContent.color(PinnedColor(red: 1, green: 0, blue: 0)).copyText, "#FF0000")
    }

    func testMoreThanSixCardsFold() {
        XCTAssertFalse(ReferenceCardController.shouldCollapse(count: 6))
        XCTAssertTrue(ReferenceCardController.shouldCollapse(count: 7))
    }

    // MARK: Approach chrome (N12)

    func testApproachChromeLevels() {
        let size = CGSize(width: 300, height: 200)
        XCTAssertEqual(AOMApproachChrome.level(pointer: CGPoint(x: 10, y: 10), size: size, idle: false, focused: false, locked: true), .hidden)
        XCTAssertEqual(AOMApproachChrome.level(pointer: nil, size: size, idle: false, focused: true, locked: false), .full,
                       "keyboard and VoiceOver focus show everything")
        XCTAssertEqual(AOMApproachChrome.level(pointer: nil, size: size, idle: false, focused: false, locked: false), .hidden)
        XCTAssertEqual(AOMApproachChrome.level(pointer: CGPoint(x: 150, y: 20), size: size, idle: false, focused: false, locked: false), .full)
        XCTAssertEqual(AOMApproachChrome.level(pointer: CGPoint(x: 150, y: 100), size: size, idle: false, focused: false, locked: false), .near)
        XCTAssertEqual(AOMApproachChrome.level(pointer: CGPoint(x: 150, y: 20), size: size, idle: true, focused: false, locked: false), .minimal)
        XCTAssertEqual(AOMApproachChrome.reach, 40)
        XCTAssertEqual(AOMApproachChrome.idleDelay, 2)
        XCTAssertGreaterThan(AOMApproachChrome.opacity(.minimal), 0, "resting chrome stays faintly visible")
    }

    // MARK: Signal strip (N04)

    private func signal(_ mode: AudioMixPresentation.EffectMode, inspect: Bool = true, eq: String? = "Flat") -> AudioSignalStrip.Input {
        .init(appName: "Music", mode: mode, canInspect: inspect, volumePercent: 80, muted: false, overdrivePercent: 100,
              magicBoost: false, balanceLabel: "C", balanceCentered: true, equalizer: eq, outputEffect: nil, outputName: "Speakers")
    }

    func testSignalStripStates() {
        let applied = AudioSignalStrip.blocks(signal(.applied))
        XCTAssertEqual(applied.map(\.kind), AudioSignalStrip.Kind.allCases)
        XCTAssertEqual(applied.first { $0.kind == .equalizer }?.state, .applied)
        XCTAssertEqual(applied.first { $0.kind == .balance }?.state, .off, "a centred balance is neutral")
        XCTAssertEqual(applied.first { $0.kind == .boost }?.state, .off)
        XCTAssertEqual(applied.first { $0.kind == .outputEffect }?.value, "None")
        XCTAssertNil(AudioSignalStrip.note(signal(.applied)))

        let saved = AudioSignalStrip.blocks(signal(.saved))
        XCTAssertEqual(saved.first { $0.kind == .equalizer }?.state, .saved)
        XCTAssertEqual(AudioSignalStrip.note(signal(.saved)), "Direct · effects not in path")

        let bypassed = AudioSignalStrip.blocks(signal(.bypassed))
        XCTAssertEqual(bypassed.first { $0.kind == .equalizer }?.state, .bypassed)

        let locked = AudioSignalStrip.blocks(signal(.saved, inspect: false))
        XCTAssertEqual(locked.first { $0.kind == .equalizer }?.state, .unavailable)
        XCTAssertEqual(AudioSignalStrip.spoken(applied[1]), "Volume, 80%, Applied")
        XCTAssertEqual(AudioSignalStrip.spoken(applied[0]), "App, Music", "the strip's ends carry no state")
        let noEqualizer = AudioSignalStrip.blocks(signal(.applied, eq: nil)).first { $0.kind == .equalizer }
        XCTAssertEqual(noEqualizer.map(AudioSignalStrip.spoken), "Equalizer, Off", "no second Off")
    }

    // MARK: Smart guides (N11)

    func testGuidesSnapToANeighboursEdgeOnWholePixels() {
        let result = AnnotationSmartGuides.snap(moving: CGRect(x: 10, y: 10, width: 20, height: 20),
                                                others: [CGRect(x: 33, y: 10, width: 20, height: 20)],
                                                canvas: CGSize(width: 400, height: 300), tolerance: 5, scale: 2)
        XCTAssertEqual(result.offset.width, 3)
        XCTAssertEqual(result.offset.height, 0)
        XCTAssertTrue(result.guides.contains { $0.axis == .vertical && $0.position == 33 })
        XCTAssertEqual(result.distance?.label, "↔ 0 px")
    }

    func testEqualSpacingWhenNoEdgeIsNear() {
        let result = AnnotationSmartGuides.snap(moving: CGRect(x: 21, y: 0, width: 10, height: 10),
                                                others: [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 50, y: 0, width: 10, height: 10)],
                                                canvas: CGSize(width: 200, height: 200), tolerance: 5, scale: 1)
        XCTAssertEqual(result.offset.width, 4)
        XCTAssertTrue(result.guides.contains { $0.axis == .vertical && $0.position == 30 })
    }

    func testDistanceIsInPixelsAndBaselinesFlip() {
        let gap = AnnotationSmartGuides.nearestGap(CGRect(x: 0, y: 0, width: 10, height: 10),
                                                   others: [CGRect(x: 26, y: 0, width: 10, height: 10)], scale: 2)
        XCTAssertEqual(gap?.label, "↔ 32 px")
        XCTAssertEqual(AnnotationSmartGuides.pixelAligned(0.3, origin: 10, scale: 2), 0.5)
        XCTAssertEqual(AnnotationSmartGuides.baselines(fromNormalized: [CGRect(x: 0, y: 0.25, width: 1, height: 0.1)], imageHeight: 100), [75])
    }
}
