@testable import AllOfMacOS
@testable import AOMCore
import AppKit
import XCTest

/// 9.6.2: the audit of 9.6.0. Made-up files and names; nothing of a Mac is touched.
@MainActor
final class AOM962Tests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM962-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // MARK: Files

    func testAFileThatCameMeanwhileStays() throws {
        let folder = try folder(), place = folder.appendingPathComponent("a.txt"), slot = AOMFileSlot(place), staged = slot.staged()
        try Data("new".utf8).write(to: staged)
        try Data("somebody else's".utf8).write(to: place)
        XCTAssertThrowsError(try slot.publish(staged)) { XCTAssertEqual($0 as? AOMFileSlot.Failure, .changed("a.txt")) }
        XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), "somebody else's")
        // Chosen anew, the one that is there now may be replaced.
        try AOMFileSlot(place).publish(staged)
        XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), "new")
        let other = folder.appendingPathComponent("b.txt")
        try Data("other".utf8).write(to: other)
        XCTAssertThrowsError(try AOMFileSlot.nameNew(other.path, place.path))
        XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), "new")
    }

    func testASaveThatWaitsForTheDiskSaysWhatWentWrong() throws {
        let folder = try folder(), file = folder.appendingPathComponent("scenes/list.json")
        try FilesAtomicWriter.writeNow(Data("[]".utf8), to: file)
        XCTAssertEqual(try Data(contentsOf: file), Data("[]".utf8))
        XCTAssertThrowsError(try FilesAtomicWriter.writeNow(Data(), to: file.appendingPathComponent("below-a-file")))
    }

    // MARK: Private text

    func testAPrivateKeyIsCoveredWhole() {
        let body = ["MIIEvQIBADANBgkqhkiG9w0BAQEFAASC", "BKcwggSjAgEAAoIBAQC7VJTUt9Us8cKj"]
        let whole = ["Notes", "-----BEGIN PRIVATE KEY-----"] + body + ["-----END PRIVATE KEY-----", "Lunch at noon"]
        XCTAssertEqual(SensitiveTextScanner.privateLines(whole).map(\.index), [1, 2, 3, 4])
        // An edge of the picture took one end away.
        XCTAssertEqual(SensitiveTextScanner.keyLines(["-----BEGIN RSA PRIVATE KEY-----"] + body + ["Lunch at noon"]), [0, 1, 2])
        XCTAssertEqual(SensitiveTextScanner.keyLines(["Lunch at noon"] + body + ["-----END PRIVATE KEY-----"]), [1, 2, 3])
        XCTAssertEqual(SensitiveTextScanner.keyLines(["Public key", "Lunch"]), [])
    }

    func testOnlyKeysForWhatIsRecordedAreShown() {
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertTrue(ScreenRecordingService.isTyped(in: CGRect(x: 700, y: 100, width: 400, height: 300), recording: area))
        XCTAssertFalse(ScreenRecordingService.isTyped(in: CGRect(x: 1_920, y: 100, width: 400, height: 300), recording: area))
        XCTAssertTrue(ScreenRecordingService.isTyped(in: nil, recording: area))
    }

    func testAWordUnderAnotherWindowIsNotMarked() {
        let window = CGRect(x: 100, y: 100, width: 400, height: 200), size = CGSize(width: 800, height: 400)
        let left = CGRect(x: 0, y: 0, width: 80, height: 40), right = CGRect(x: 700, y: 0, width: 80, height: 40)
        let cover = [CGRect(x: 400, y: 0, width: 300, height: 300)]
        XCTAssertTrue(ScreenFind.shows(left, of: size, over: window, under: cover))
        XCTAssertFalse(ScreenFind.shows(right, of: size, over: window, under: cover))
    }

    func testAPageTakenOutStaysOutAfterReadingAgain() {
        var found = SceneReader.sample
        guard let at = found.contents.browsers.firstIndex(where: { !$0.tabs.isEmpty }) else { return XCTFail("a browser") }
        let bundleID = found.contents.browsers[at].bundleID, secret = found.contents.browsers[at].tabs[0]
        let model = SaveOpenModel(found)
        guard let item = model.items.first(where: { $0.kind == .page(bundleID) && $0.title == secret.title }) else { return XCTFail("its line") }
        model.toggle(item)
        // Another page comes before it.
        var other = secret
        other.title = "Other"
        other.url = "https://other.example/"
        found.contents.browsers[at].tabs.insert(other, at: 0)
        model.take(found)
        let kept = model.scene?.contents
        XCTAssertEqual(kept?.browsers.first { $0.bundleID == bundleID }?.tabs.contains { $0.url == secret.url }, false)
        XCTAssertEqual(kept?.browsers.first { $0.bundleID == bundleID }?.tabs.contains { $0.url == other.url }, true)
        XCTAssertFalse(kept?.windows.contains { $0.bundleID == bundleID && !secret.title.isEmpty && $0.title.contains(secret.title) } ?? true)
        XCTAssertEqual(SaveOpenModel.ids(["a", "b", "a"], "page"), ["page.a", "page.b", "page.a#1"])
    }

    // MARK: Automations

    private func step(_ type: ActionType, _ change: (inout ActionParameters) -> Void = { _ in }) -> TriggerAction {
        var action = TriggerAction(actionType: type)
        change(&action.parameters)
        return action
    }

    func testOnlyTheStepThatFailedIsTriedAgain() async {
        let first = step(.playPause), second = step(.nextTrack), third = step(.previousTrack)
        let group = step(.actionGroup) { $0.children = [first, second, third]; $0.retriesOnFailure = true }
        var ran: [UUID] = []
        let runner = ActionSequenceRunner(perform: { action, done in
            ran.append(action.id)
            done(action.id != second.id || ran.filter { $0 == second.id }.count > 1)
        })
        let ok = await withCheckedContinuation { next in runner.run([group]) { next.resume(returning: $0) } }
        XCTAssertTrue(ok)
        XCTAssertEqual(ran, [first.id, second.id, second.id, third.id])
    }

    func testARepeatGoesOnWhereItFailed() async {
        let often = step(.playPause) { $0.repeatCount = 3; $0.retriesOnFailure = true }
        var turns = 0
        let runner = ActionSequenceRunner(perform: { _, done in turns += 1; done(turns != 3) })
        let ok = await withCheckedContinuation { next in runner.run([often]) { next.resume(returning: $0) } }
        XCTAssertTrue(ok)
        XCTAssertEqual(turns, 4, "two that ran, the one that failed, and that one again")
    }

    func testASlowDragIsNoClickAsWell() {
        let from = CGPoint(x: 0.1, y: 0.1), to = CGPoint(x: 0.6, y: 0.6)
        func events(_ held: TimeInterval) -> [MacroRecordedEvent] {
            [.init(time: 0, kind: .click(button: 0, count: 1, normalized: from, modifiers: 0, target: ClickTarget())),
             .init(time: held, kind: .drag(from: from, start: ClickTarget(), to: to, end: ClickTarget(), modifiers: 0))]
        }
        let quick = MacroRecording.steps(events(0.3)).map(\.actionType)
        XCTAssertFalse(quick.contains(.leftClick))
        XCTAssertEqual(MacroRecording.steps(events(4)).map(\.actionType), quick)
    }

    func testRunsAreReadBeforeTheyAreAskedFor() throws {
        let runs = AutomationRuns(file: nil)
        XCTAssertFalse(runs.isReady)
        var told = 0
        runs.whenReady { told += 1 }
        XCTAssertEqual(told, 1)
        XCTAssertTrue(runs.isReady)
    }

    // MARK: Windows and rows

    func testAWindowOfAOMsCoversWhatIsUnderIt() {
        let point = CGPoint(x: 50, y: 50), place = CGRect(x: 0, y: 0, width: 100, height: 100)
        let other = OnScreenWindow(pid: 7, layer: 0, bounds: place, alpha: 1)
        XCTAssertNil(OnScreenWindow.owner(at: point, in: [.init(pid: 1, layer: 0, bounds: place, alpha: 1), other], excluding: 1))
        XCTAssertEqual(OnScreenWindow.owner(at: point, in: [.init(pid: 1, layer: 25, bounds: place, alpha: 1), other], excluding: 1), 7)
    }

    func testNewsOfRowsThatAreGoneChoosesNothing() {
        var chosen = AOMListSelection(Set(["a", "b"]), cursor: "a")
        chosen.adopt(["b", "c"], in: [])
        XCTAssertNil(chosen.cursor)
        XCTAssertEqual(chosen.chosen, [])
        chosen = AOMListSelection("a")
        chosen.adopt(["x"], in: ["b"])
        XCTAssertNil(chosen.cursor)
        XCTAssertEqual(chosen.chosen, [])
    }

    // MARK: Devices

    func testTheOtherOptionKeyDoesntHoldTheMicrophoneOpen() {
        var tracker = PushToTalkTracker(key: .rightOption)
        XCTAssertEqual(tracker.handle(keyCode: 61, flags: 0x40), .pressed)
        XCTAssertNil(tracker.poll(flags: .option))
        XCTAssertNil(tracker.poll(flags: .option, keyIsDown: true))
        XCTAssertEqual(tracker.poll(flags: .option, keyIsDown: false), .released)
    }

    func testAScreenIsLitOnceItIsSeenLit() {
        XCTAssertTrue(BuiltInDisplayOff.isLit(0.5, taken: false, isLast: false))
        XCTAssertFalse(BuiltInDisplayOff.isLit(0, taken: true, isLast: true))
        XCTAssertFalse(BuiltInDisplayOff.isLit(nil, taken: true, isLast: false))
        XCTAssertTrue(BuiltInDisplayOff.isLit(nil, taken: true, isLast: true))
    }

    func testAResetKeepsWhatTimeTrackingWasTold() {
        for key in [TimeTracker.Key.projects, TimeTracker.Key.categories, TimeTracker.Key.excluded, TimeTracker.Key.titles, WindowManager.unreadLayoutsKey] {
            XCTAssertFalse(PreferenceResetRegistry.resets(key), key)
        }
        XCTAssertTrue(PreferenceResetRegistry.resets(TimeTracker.Key.idleMinutes))
    }

    // MARK: Pictures and films

    func testAMomentThatWasCutOutPlaysNowhere() {
        let clips = [AOMStudioClip(start: 0, end: 2), AOMStudioClip(start: 5, end: 8), AOMStudioClip(start: 0, end: 2)]
        XCTAssertEqual(AOMStudioClip.outputTime(of: 6, clips: clips, near: 0), 3)
        XCTAssertNil(AOMStudioClip.outputTime(of: 3, clips: clips, near: 0))
        XCTAssertEqual(AOMStudioClip.outputTime(of: 1, clips: clips, near: 5), 6, "the one that plays now")
    }

    func testMovieNamesAvoidUnrelatedTracksAndSourceLinks() throws {
        let folder = try folder(), source = folder.appendingPathComponent("Film.mp4")
        try Data("film".utf8).write(to: source)
        func next() -> URL { RecordingExportService.outputURL(for: source, suffix: "Recovered", extension: "mp4") }
        let first = next()
        try Data([1]).write(to: AOMCursorTrack.sidecarURL(for: first))
        let second = next()
        XCTAssertNotEqual(first, second)
        let link = AOMStudioSourceLink.url(for: second)
        try Data([2]).write(to: link)
        XCTAssertNotEqual(next(), second)
        XCTAssertThrowsError(try AOMStudioSourceLink.write(presentation: second, source: source))
        XCTAssertEqual(try Data(contentsOf: link), Data([2]))
        let third = next()
        try AOMStudioSourceLink.write(presentation: third, source: source)
        try AOMStudioSourceLink.write(presentation: third, source: source)
        XCTAssertEqual(AOMStudioSourceLink.resolve(third), source)
    }

    func testAnExportTakesTheFirstFreeName() throws {
        let folder = try folder(), source = folder.appendingPathComponent("Film.mp4")
        try Data("film".utf8).write(to: source)
        var names = Set<String>()
        for turn in 0..<2 {
            let staged = RecordingExportService.staged(beside: source)
            try Data("\(turn)".utf8).write(to: staged)
            let made = try RecordingExportService.publish(staged, for: source, suffix: "Trim")
            XCTAssertEqual(try String(contentsOf: made, encoding: .utf8), "\(turn)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
            names.insert(made.lastPathComponent)
        }
        XCTAssertEqual(names.count, 2)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "film")
    }

    func testTextReadsOnEveryAccent() {
        let accents: [NSColor] = [.systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemGray, .systemTeal]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                for accent in accents {
                    let fill = AOMContrast.fill(accent)
                    XCTAssertGreaterThanOrEqual(AOMContrast.ratio(fill, AOMContrast.controlInk(on: fill)), AOMContrast.enough, "\(accent) \(name.rawValue)")
                    XCTAssertGreaterThanOrEqual(AOMContrast.ratio(accent, AOMContrast.ink(on: accent)), AOMContrast.enough, "\(accent)")
                }
            }
        }
    }

    // MARK: What is said

    func testMoneyIsReadWithEitherDecimalMark() {
        for (text, plain) in ["12,50": "12.50", "1,250": "1250", "1.250,50": "1250.50", "1,250.50": "1250.50", "1,234,567": "1234567", "$12,5": "$12.5", "100": "100"] {
            XCTAssertEqual(AOMCurrency.plainNumber(text), plain, text)
        }
        for text in ["12,34,5", "1,25.50,3"] { XCTAssertNil(AOMCurrency.plainNumber(text), text) }
    }

    func testAnHourWithoutItsDegreesDoesntMoveTheOthers() throws {
        let json = #"{"current":{"time":"2026-12-27T01:15","temperature_2m":3,"weather_code":1,"is_day":1},"hourly":{"time":["2026-12-27T00:00","2026-12-27T01:00","2026-12-27T02:00"],"temperature_2m":[null,4,5],"weather_code":[0,3,null],"is_day":[0,0,0]}}"#
        let city = WeatherCity(id: 1, name: "Test", admin: nil, country: nil, timezone: "UTC", latitude: 0, longitude: 0)
        let reading = try MenuBarWeather.parseForecast(Data(json.utf8), city: city, unit: .celsius, now: Date())
        XCTAssertEqual(reading.hours?.map(\.time), ["2026-12-27T01:00", "2026-12-27T02:00"])
        XCTAssertEqual(reading.hours?.map(\.code), [3, -1], "not told isn't clear")
    }

    func testABatteryThatIsFullIsntOnBattery() {
        func note(_ percent: Int, charging: Bool, limit: Int? = nil, onPower: Bool?) -> String {
            AOMPanelStatus.battery(.init(percent: percent, charging: charging, limit: limit, onPower: onPower)).note
        }
        XCTAssertEqual(note(100, charging: false, onPower: true), "Fully charged")
        XCTAssertEqual(note(83, charging: false, onPower: true), "Not charging")
        XCTAssertEqual(note(80, charging: false, limit: 80, onPower: true), "Limit 80%")
        XCTAssertEqual(note(60, charging: false, limit: 80, onPower: false), "On battery")
    }

    func testAClockSaysWhichDayItIsThere() throws {
        let seoul = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul")), york = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // New Year's Day, one in the morning in Seoul.
        let night = try Date("2026-12-31T16:00:00Z", strategy: .iso8601)
        XCTAssertEqual(PanelCalendarCard.day(night, york, local: seoul), "Yesterday")
        XCTAssertEqual(PanelCalendarCard.day(night, seoul, local: york), "Tomorrow")
        XCTAssertNil(PanelCalendarCard.day(night, seoul, local: seoul))
    }

    func testEveryUtilityIsFoundByItsName() {
        for link in AOMUtilityLink.all { XCTAssertEqual(AOMUtilityLink.matching(link.title).filter { $0.id == link.id }.count, 1, link.title) }
        for (words, id) in ["용량 줄이기": "fitSize", "카메라": "mirror", "변환 영상": "convert"] {
            XCTAssertTrue(AOMUtilityLink.matching(words).contains { $0.id == id }, words)
        }
        XCTAssertTrue(AOMUtilityLink.matching(" ").isEmpty)
    }

    func testABraceInANameIsNoToken() {
        XCTAssertEqual(BatchRename.expand("{name} {nn} {x}", name: "report-{n}", number: 3, dateText: { "d" }), "report-{n} 03 {x}")
    }

    func testHeatFromBeforeSleepDoesntCount() {
        let start = Date(timeIntervalSince1970: 0)
        var heat = SensorThreshold()
        XCTAssertFalse(heat.record(over: true, at: start, duration: 300))
        XCTAssertFalse(heat.record(over: true, at: start.addingTimeInterval(3_600), duration: 300))
    }

    // MARK: Programs

    func testAProgramCancelledBeforeItsStartDoesntRun() throws {
        let mark = try folder().appendingPathComponent("ran"), handle = AOMProcessRunner.Handle()
        handle.cancel()
        let result = AOMProcessRunner.run("/usr/bin/touch", [mark.path], timeout: 5, handle: handle)
        XCTAssertTrue(result.cancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark.path))
    }

    func testALineTooLongIsLetGoAndTheNextIsRead() {
        let reader = AgentPipeReader(lineLimit: 8)
        XCTAssertEqual(reader.appendOutput(Data("ab".utf8)), [])
        XCTAssertEqual(reader.appendOutput(Data("c\n12345".utf8)), ["abc"])
        XCTAssertEqual(reader.appendOutput(Data("67890".utf8)), [])
        XCTAssertEqual(reader.appendOutput(Data("more\nnext".utf8)), [])
        XCTAssertEqual(reader.finishOutput(Data()), ["next"])
    }

    func testAWindowTooLongToBeOneIsUnknown() {
        XCTAssertNil(AgentLimits.minutes(1e300))
        XCTAssertNil(AgentLimits.minutes(0))
        XCTAssertEqual(AgentLimits.minutes(300), 300)
        XCTAssertEqual(AgentLimit(agent: .codex, minutes: 90, used: 1, resets: nil, seen: Date()).short, "90m")
    }

    // MARK: The second round

    func testANameIsFoundInItsFolderAmongManyElsewhere() throws {
        let root = try folder()
        for name in ["crowd", "zz/wanted"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true) }
        for number in 0..<5_050 { FileManager.default.createFile(atPath: root.path + "/crowd/note\(number).txt", contents: nil) }
        FileManager.default.createFile(atPath: root.path + "/zz/wanted/note.txt", contents: nil)
        let index = try XCTUnwrap(FileNameIndex.build(root: root.path, sparing: [], event: 1)), term = try XCTUnwrap(FileNameTerm("wanted/note"))
        for readers in [1, 4] {
            let found = index.search(term, readers: readers)
            XCTAssertEqual(found.hits.map { ($0.path as NSString).lastPathComponent }, ["note.txt"])
            XCTAssertEqual(found.total, 1)
        }
    }

    func testAStepThatDidntRunSaysSo() {
        let steps = [PasteRecipeStep(.findReplace, usesPattern: false), PasteRecipeStep(.findReplace, usesPattern: false)]
        let trace = PasteRecipeEngine.preview(PasteRecipe(name: "Test", steps: steps), input: "text").trace
        XCTAssertEqual(trace.last?.status, .notRun)
        let many = PasteRecipe(name: "Many", steps: (0...PasteRecipeEngine.maxSteps).map { _ in PasteRecipeStep(.findReplace, usesPattern: false) })
        XCTAssertTrue(PasteRecipeEngine.preview(many, input: "text").trace.allSatisfy { $0.status == .notRun })
    }

    func testAPageKeepsItsAddress() {
        XCTAssertEqual(SceneContents.key("https://a.com/b/"), "https://a.com/b/")
        XCTAssertEqual(SceneContents.key("https://a.com/?next=/"), "https://a.com/?next=/")
    }

    func testAColourNeedsAllThreeNumbers() {
        XCTAssertNotNil(PinnedColor.parse("rgb(255, 0, 0)"))
        for text in ["rgb(255,,0,0)", "rgb(255,0,0,x)", "rgb(255,0)"] { XCTAssertNil(PinnedColor.parse(text), text) }
    }

    func testAWordWithAndWithoutItsSpaceIsFoundTwice() {
        let line = TextLayoutLine(text: "회의 자료 / 회의자료", box: CGRect(x: 0, y: 0, width: 400, height: 20))
        XCTAssertEqual(ScreenFindMatches.boxes(of: "회의자료", in: [line]).count, 2)
        XCTAssertEqual(ScreenFindMatches.boxes(of: "회의 자료", in: [line]).count, 2)
        XCTAssertEqual(ScreenFindMatches.boxes(of: "자료", in: [line]).count, 2)
    }

    func testTheHourOfADayTheClocksChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let day = try Date("2026-03-08T17:00:00Z", strategy: .iso8601)
        XCTAssertEqual(calendar.component(.hour, from: AOMDayRibbon.date(10, day: day, calendar: calendar)), 10)
        XCTAssertEqual(AOMDayRibbon.date(24, day: day, calendar: calendar), try Date("2026-03-09T04:00:00Z", strategy: .iso8601))
    }

    func testALocationIsTakenOutOfAPhotoDoneBefore() throws {
        let file = try folder().appendingPathComponent("Photo.jpg")
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(context.makeImage()), [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 1.0, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        func hasLocation() -> Bool {
            CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyGPSDictionary] != nil
        }
        FolderRuleMetadata.setAttribute(FolderRuleMetadata.optimizedAttribute, Data("1".utf8), at: file.path)
        XCTAssertTrue(hasLocation())
        for (strips, result) in [(false, FolderRuleStepRecord.Result.skipped), (true, .done), (true, .skipped)] {
            let info = try XCTUnwrap(FolderRuleFileReader.read(file))
            let step = try FolderRulesImageOptimizer.optimize(file, info: info, options: .init(stripLocation: strips, original: .overwrite), environment: .live)
            XCTAssertEqual(step.record.result, result)
            XCTAssertEqual(hasLocation(), !strips)
        }
    }

    func testSoundIsLookedAtAgainSoonAndThenAMinuteLater() {
        XCTAssertEqual(FocusIdleExclusion.audioUnknown.endsUntold, !FocusSystemProbes.isAudioCheckUnsupported)
    }

    func testAnObjectTooLargeToPasteIsntCopied() {
        let board = NSPasteboard(name: .init("AOM962-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("kept", forType: .string)
        var object = AnnotationObject(kind: .text, rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        object.text = String(repeating: "x", count: AnnotationObjectClipboard.maximumBytes)
        XCTAssertFalse(AnnotationObjectClipboard.write([object], image: nil, scale: 1, to: board))
        XCTAssertEqual(board.string(forType: .string), "kept")
    }
}
