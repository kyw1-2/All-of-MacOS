import XCTest
@testable import AOMCore

/// 9.3 (U1): what a task's row says and offers, and when the list has it.
@MainActor
final class AOM93JobsTests: XCTestCase {
    private var time: TimeInterval = 100

    private func makeList() -> AOMJobs { AOMJobs(now: { [unowned self] in self.time }, wakes: false) }

    // MARK: Words

    nonisolated func testProgressIsSaidInTheWorksOwnUnits() {
        XCTAssertEqual(AOMJobProgress(done: 13, total: 19).text, "13 of 19 files")
        XCTAssertEqual(AOMJobProgress("Copying", done: 1, total: 1, unit: .items).text, "Copying 1 of 1 item")
        XCTAssertEqual(AOMJobProgress("Reading", done: 1_204, unit: .items).text, "Reading \(1_204.formatted()) items…")
        XCTAssertEqual(AOMJobProgress("Reading").text, "Reading…")
        XCTAssertEqual(AOMJobProgress().text, "Working…")
        let bytes = AOMJobProgress("Extracting", done: 1_000_000, total: 3_000_000, unit: .bytes).text
        XCTAssertEqual(bytes, "Extracting \(AOMJobUnit.bytes.count(1_000_000)) of \(AOMJobUnit.bytes.count(3_000_000))")
        // Never more than there is.
        XCTAssertEqual(AOMJobProgress(done: 20, total: 19).text, "19 of 19 files")
        XCTAssertEqual(AOMJobProgress(done: 20, total: 19).fraction, 1)
        XCTAssertNil(AOMJobProgress(done: 20).fraction)
        XCTAssertEqual(AOMJobProgress(done: 5, total: 10, part: 0.25).fraction, 0.25, "one bar for copying and checking")
    }

    nonisolated func testTimeLeftMovesInSteps() {
        XCTAssertEqual(AOMJobPace.words(AOMJobPace.step(for: 20, shown: nil)), "Less than a minute left")
        XCTAssertEqual(AOMJobPace.words(AOMJobPace.step(for: 60, shown: nil)), "About 1 minute left")
        XCTAssertEqual(AOMJobPace.words(AOMJobPace.step(for: 470, shown: nil)), "About 10 minutes left")
        XCTAssertEqual(AOMJobPace.words(AOMJobPace.step(for: 3_500, shown: nil)), "About 1 hour left")
        XCTAssertEqual(AOMJobPace.words(AOMJobPace.step(for: 5_000, shown: nil)), "About 1.5 hours left")
        XCTAssertEqual(AOMJobPace.words(AOMJobPace.step(for: 9_000, shown: nil)), "About 3 hours left")
        // A little over the step shown changes nothing, well over does.
        XCTAssertEqual(AOMJobPace.step(for: 5.4 * 60, shown: 5), 5)
        XCTAssertEqual(AOMJobPace.step(for: 6 * 60, shown: 5), 10)
        XCTAssertEqual(AOMJobPace.step(for: 2.9 * 60, shown: 5), 3)
        XCTAssertEqual(AOMJobPace.step(for: 55, shown: 0), 0)
    }

    nonisolated func testThePaceIsOfTheLastHalfMinute() throws {
        var pace = AOMJobPace()
        pace.note(0, at: 0)
        pace.note(0.02, at: 2)
        XCTAssertNil(pace.words, "too soon to tell")
        pace.note(0.1, at: 10)
        XCTAssertEqual(try XCTUnwrap(pace.seconds(at: 10)), 90, accuracy: 0.01)
        XCTAssertEqual(pace.words, "About 2 minutes left")
        // It slowed down to a tenth: what it did before is forgotten.
        for second in 11...60 { pace.note(0.1 + Double(second - 10) * 0.001, at: Double(second)) }
        XCTAssertEqual(try XCTUnwrap(pace.seconds(at: 60)), 850, accuracy: 30)
        // A new pass starts over.
        pace.note(0, at: 61)
        XCTAssertNil(pace.words)
    }

    nonisolated func testTheListAtAGlance() {
        var running = AOMJobState(startedAt: 0, progress: AOMJobProgress(done: 1, total: 4))
        var other = AOMJobState(startedAt: 0)
        XCTAssertEqual(AOMJobsGlance([running, other]).text, "2 running")
        XCTAssertEqual(AOMJobsGlance([running, other]).fraction, 0.25)
        running.phase = .asking(AOMJobQuestion("“a” is taken.", choices: []))
        other.phase = .ended(AOMJobEnd(.done, "1 file copied", failures: [AOMJobFailure("b", "no room")]))
        XCTAssertEqual(AOMJobsGlance([running, other]).text, "1 needs an answer, 1 with problems")
        XCTAssertTrue(AOMJobsGlance().isEmpty)
        XCTAssertEqual(AOMJobState.retryTitle(AOMJobEnd(.done, "", failures: [AOMJobFailure("b", "no room")])), "Retry 1 Failed")
        XCTAssertEqual(AOMJobState.retryTitle(AOMJobEnd(.failed, "Couldn't connect")), "Try Again")
    }

    // MARK: When

    func testShortWorkShowsNothingAndLongWorkGoesToTheList() {
        let list = makeList()
        let job = list.start(.archive, "Extract 3 Files")
        XCTAssertFalse(job.state.isShown)
        time += 0.9; list.look()
        XCTAssertFalse(job.state.isShown)
        time += 0.1; list.look()
        XCTAssertTrue(job.state.isShown)
        XCTAssertTrue(list.listed.isEmpty)
        time += 9; list.look()
        XCTAssertEqual(list.listed.map(\.id), [job.id])
        XCTAssertEqual(list.glance.running, 1)

        let short = list.start(.archive, "Extract 1 File")
        short.end(AOMJobEnd(.done, "1 file extracted"))
        XCTAssertEqual(list.listed.map(\.id), [job.id])
        XCTAssertEqual(list.all.map(\.id), [job.id], "over before anybody waited for it")
    }

    func testASuccessStaysUntilItIsSeenAndATroubleUntilItIsCleared() {
        let list = makeList()
        let good = list.start(.convert, "Convert 2 Files"), bad = list.start(.server, "Upload 4 Files")
        time += 10; list.look()
        good.end(AOMJobEnd(.done, "2 files converted"))
        bad.end(AOMJobEnd(.done, "3 files uploaded", failures: [AOMJobFailure("d", "no permission")]))
        XCTAssertEqual(list.listed.map(\.id), [bad.id, good.id], "the newest first")
        list.seen()
        XCTAssertEqual(list.listed.map(\.id), [bad.id])
        list.clearEnded()
        XCTAssertTrue(list.listed.isEmpty)
        XCTAssertTrue(list.glance.isEmpty)
    }

    /// A tool's model is kept by its task's buttons only while somebody can press them.
    func testATaskLetsItsToolGo() {
        final class Tool {}
        let list = makeList()
        func start(_ watched: Bool) -> (AOMJob, () -> Bool) {
            let tool = Tool(), job = list.start(.compare, "Copy 2 Items")
            if watched { job.watch() }
            job.onOpen = { _ = tool }
            job.onRetry = { _ = tool }
            return (job, { [weak tool] in tool != nil })
        }
        // Seen in its window, which then closes.
        let (seen, seenIsKept) = start(true)
        seen.end(AOMJobEnd(.done, "2 items copied"))
        XCTAssertTrue(seenIsKept(), "its row is still there")
        seen.unwatch()
        XCTAssertFalse(seenIsKept())
        // Over after the window closed: the list keeps the way back.
        let (left, leftIsKept) = start(true)
        time += 2; list.look()
        left.unwatch()
        left.end(AOMJobEnd(.done, "2 items copied"))
        XCTAssertTrue(leftIsKept())
        list.seen()
        XCTAssertFalse(leftIsKept())
        // Nobody waited for it.
        let (dropped, droppedIsKept) = start(false)
        var stops = 0
        dropped.onStop = { stops += 1 }
        XCTAssertFalse(dropped.isLong)
        time += 10
        XCTAssertTrue(dropped.isLong)
        dropped.drop()
        XCTAssertEqual(stops, 1)
        XCTAssertTrue(dropped.line.isStopped)
        XCTAssertFalse(droppedIsKept())
        XCTAssertTrue(list.all.isEmpty)
    }

    func testDetailsHaveEveryReason() {
        var state = AOMJobState(startedAt: 0)
        state.phase = .ended(AOMJobEnd(.done, "1 of 3 files copied", failures: [AOMJobFailure("a", "no room"), AOMJobFailure("b", "gone")]))
        XCTAssertEqual(state.details(of: "Copy 3 Files"), "Copy 3 Files\n1 of 3 files copied\na: no room\nb: gone")
    }

    func testAWindowThatClosesLeavesItsWorkInTheList() {
        let list = makeList()
        let job = list.start(.compare, "Copy 2 Items")
        job.watch()
        time += 2; list.look()
        XCTAssertTrue(list.listed.isEmpty)
        job.unwatch()
        XCTAssertEqual(list.listed.map(\.id), [job.id])

        // One whose window showed the end isn't kept.
        let seen = list.start(.compare, "Copy 5 Items")
        seen.watch()
        time += 20; list.look()
        XCTAssertEqual(list.listed.count, 2)
        seen.end(AOMJobEnd(.done, "5 items copied"))
        XCTAssertEqual(list.listed.map(\.id), [job.id])

        // Nor is a failure that was read there.
        let failed = list.start(.compare, "Copy 1 Item")
        failed.watch()
        failed.end(AOMJobEnd(.failed, "The disk is full"))
        XCTAssertTrue(failed.state.isShown)
        failed.unwatch()
        XCTAssertEqual(list.all.map(\.id), [job.id])
    }

    func testStopIsSaidAtOnceAndForceStopComesAfterTenSeconds() {
        let list = makeList()
        let job = list.start(.backup, "Back Up Documents")
        var asked = 0, letGo = 0
        job.onStop = { asked += 1 }
        job.onLetGo = { letGo += 1 }
        time += 3; list.look()
        XCTAssertFalse(job.line.isStopped)
        job.stop(); job.stop()
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(job.line.isStopped)
        XCTAssertEqual(job.state.text, "Stopping…")
        XCTAssertFalse(job.state.canForceStop)
        job.report(AOMJobProgress("Copying", done: 4, total: 9))
        XCTAssertEqual(job.state.text, "Stopping…", "what it still does isn't news")
        time += 10; list.look()
        XCTAssertTrue(job.state.canForceStop)
        job.forceStop()
        XCTAssertEqual(letGo, 1)
        XCTAssertEqual(job.state.end?.kind, .stopped)
        XCTAssertFalse(job.end(AOMJobEnd(.done, "9 files copied")), "it was let go")
        XCTAssertEqual(job.state.end?.kind, .stopped)
    }

    func testAQuestionIsAskedInTheRow() {
        let list = makeList()
        let job = list.start(.transfer, "Copy 3 Items to Desktop")
        var answer: String?
        job.ask(AOMJobQuestion("“a.txt” is already in Desktop.", choices: [.init("replace", "Replace"), .init("skip", "Skip")])) { answer = $0 }
        XCTAssertEqual(list.listed.map(\.id), [job.id], "a question is in the list at once")
        XCTAssertEqual(list.glance.asking, 1)
        job.answer("skip"); job.answer("replace")
        XCTAssertEqual(answer, "skip")
        XCTAssertEqual(job.state.phase, .running)

        // Behind another of its tool until its turn comes.
        job.wait()
        XCTAssertEqual(job.state.text, "Waiting")
        job.begin()
        XCTAssertEqual(job.state.phase, .running)

        // Stop instead of an answer.
        answer = nil
        job.ask(AOMJobQuestion("“b.txt” is already in Desktop.", choices: [.init("skip", "Skip")])) { answer = $0 }
        job.stop(); job.answer("skip")
        XCTAssertNil(answer)
        XCTAssertEqual(job.state.phase, .stopping)
    }

    func testRetryMakesRoomForTheNewOne() {
        let list = makeList()
        let job = list.start(.server, "Upload 4 Files", isOnItsOwn: true)
        var retried = 0
        job.onRetry = { retried += 1 }
        job.retry()
        XCTAssertEqual(retried, 0, "it still runs")
        job.end(AOMJobEnd(.failed, "The server didn't answer"))
        XCTAssertEqual(list.listed.map(\.id), [job.id])
        job.retry()
        XCTAssertEqual(retried, 1)
        XCTAssertTrue(list.listed.isEmpty)
    }

    func testRetryIsConsumedOnceEvenWhileOldRowIsWatched() {
        let list = makeList(), job = list.start(.server, "Upload", isOnItsOwn: true)
        job.watch()
        defer { job.unwatch() }
        var count = 0
        job.onRetry = { count += 1 }
        job.end(AOMJobEnd(.failed, "Unavailable"))
        job.retry(); job.retry()
        XCTAssertEqual(count, 1)
    }

    func testAStaleQuestionOrUnlistedAnswerDoesNotReleaseAJob() {
        let list = makeList(), job = list.start(.transfer, "Copy")
        let a = AOMJobQuestion("First file?", choices: [.init("replace", "Replace")])
        let b = AOMJobQuestion("Second file?", choices: [.init("replace", "Replace")])
        var answers: [String] = []
        job.ask(a) { answers.append($0) }
        job.ask(b) { answers.append($0) }
        job.answer("replace", for: a); job.answer("not-a-choice", for: b)
        XCTAssertEqual(answers, [])
        XCTAssertEqual(job.state.question, b)
        job.answer("replace", for: b)
        XCTAssertEqual(answers, ["replace"])
    }

    func testCancelledPromotionDoesNotKeepTheOnlySlot() async throws {
        let list = makeList(), turns = AOMJobTurns(1)
        let first = list.start(.server, "First"), second = list.start(.server, "Second"), third = list.start(.server, "Third")
        try await turns.come(first)
        let waiting = Task { try await turns.come(second) }
        for _ in 0..<200 where second.state.phase != .waiting { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertEqual(second.state.phase, .waiting)
        turns.leave(first)
        waiting.cancel() // promotion and cancellation before the main actor yields
        switch await waiting.result {
        case .success: XCTFail("cancelled wait acquired a slot")
        case .failure(let error): XCTAssertTrue(error is CancellationError)
        }
        // An unsuccessful come() did not hand a slot to its caller.
        var admitted = false
        let retry = Task { try await turns.come(third); admitted = true; turns.leave(third) }
        for _ in 0..<200 where !admitted { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertTrue(admitted)
        retry.cancel()
        _ = await retry.result
    }

    func testReportsFromTheWorkArriveTogetherAndTheLastOneAlways() async throws {
        let list = makeList()
        let job = list.start(.archive, "Extract 900 Files")
        var drawn = 0
        let watch = job.$state.dropFirst().sink { _ in drawn += 1 }
        defer { watch.cancel() }
        let line = job.line
        await Task.detached { for file in 1...900 { line.report(AOMJobProgress(done: Int64(file), total: 900)) } }.value
        for _ in 0..<300 where job.state.progress.done < 900 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(job.state.progress.done, 900)
        XCTAssertLessThan(drawn, 100)
        job.end(AOMJobEnd(.done, "900 files extracted"))
        line.report(AOMJobProgress(done: 1, total: 900))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(job.state.progress.done, 900)
    }

    func testOneBarForSeveralItems() {
        var tally = AOMJobTally(bytes: 300, items: 2)
        XCTAssertEqual(tally.part, 0)
        tally.next(100)
        XCTAssertEqual(tally.part, 0, "it has only begun")
        // A clone writes nothing: the item is whole when the next one comes.
        tally.next(200)
        let first = tally.part
        XCTAssertEqual(first, Double(100 + AOMJobTally.item) / Double(300 + 2 * AOMJobTally.item), accuracy: 0.0001)
        tally.add(50)
        XCTAssertGreaterThan(tally.part, first)
        tally.add(1 << 30)
        XCTAssertEqual(tally.part, 1, "never more than the item was said to be")
        // Work that says only a share of the item it is at.
        var share = AOMJobTally(bytes: 0, items: 2)
        share.next(0)
        share.reach(0.5)
        XCTAssertEqual(share.part, 0.25, accuracy: 0.0001)
        share.reach(0.2)
        XCTAssertEqual(share.part, 0.25, accuracy: 0.0001)
        share.reach(.nan)
        share.next(0)
        XCTAssertEqual(share.part, 0.5, accuracy: 0.0001)
        // Less is left than was thought: the bar never goes back.
        var short = AOMJobTally(bytes: 1_000_000, items: 4)
        short.next(500_000)
        short.leave(bytes: 0, items: 1)
        XCTAssertEqual(short.part, 1 - Double(AOMJobTally.item) / Double(1_000_000 + 4 * AOMJobTally.item), accuracy: 0.0001)
        let before = short.part
        short.leave(bytes: 900_000, items: 4)
        XCTAssertEqual(short.part, before)
        XCTAssertEqual(AOMJobTally(bytes: 0, items: 0).part, 0)
    }

    func testTitlesCount() {
        XCTAssertEqual([AOMJobUnit.items.titled(1), AOMJobUnit.files.titled(12)], ["1 Item", "12 Files"])
    }

    func testARetryIsWhereItWasAskedFor() {
        let list = makeList()
        let job = list.start(.compare, "Copy 2 Items")
        time += 11; list.look()
        job.onRetry = { _ = list.start(.compare, "Copy 1 Item") }
        job.end(AOMJobEnd(.done, "1 of 2 items copied", failures: [AOMJobFailure("a", "gone")]))
        job.retry()
        XCTAssertEqual(list.all.map(\.title), ["Copy 1 Item"])
        XCTAssertTrue(list.all[0].state.isOnItsOwn, "pressed in the list, with no window open")
        // In its window the window shows it.
        let seen = list.start(.compare, "Copy 3 Items")
        seen.watch()
        seen.onRetry = { _ = list.start(.compare, "Copy 2 Items") }
        seen.end(AOMJobEnd(.failed, "The disk is full"))
        seen.retry()
        XCTAssertEqual(list.all.last?.state.isOnItsOwn, false)
    }

    func testHowAJobOfSeveralThingsEnds() {
        func words(_ done: Int, _ total: Int, isStopped: Bool = false) -> String {
            AOMJobEnd.counted(done, of: total, "extracted", isStopped: isStopped).summary
        }
        XCTAssertEqual([words(12, 12), words(1, 1), words(10, 12)], ["12 files extracted", "1 file extracted", "10 of 12 files extracted"])
        XCTAssertEqual([words(0, 3, isStopped: true), words(1, 3, isStopped: true)], ["Stopped before anything was extracted", "Stopped after 1 file"])
        XCTAssertEqual(AOMJobEnd.counted(0, of: 2, "copied"), AOMJobEnd(.failed, "Nothing was copied"))
        XCTAssertEqual(AOMJobEnd.counted(0, of: 0, "copied").kind, .done)
    }

    func testFinderShowsWhatWasMadeInOneWindow() {
        func url(_ path: String) -> URL { URL(fileURLWithPath: path) }
        let made = ["/out/Papers/a.txt", "/out/Papers/Sub/b.txt", "/out/note.txt", "/other/c.txt"].map(url)
        XCTAssertEqual(AOMJob.items(of: url("/out"), with: made).map(\.path), ["/out/Papers", "/out/note.txt", "/other/c.txt"])
        XCTAssertEqual(AOMJob.items(of: url("/out"), with: (0..<500).map { url("/out/\($0)") }).count, 100)
        XCTAssertEqual(AOMJob.items(of: url("/out"), with: []), [])
    }
}
