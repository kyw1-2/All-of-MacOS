#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit

/// Isolated previews only (`--aom-preview-bench <out.json>`): visits every
/// page a few times and records how long the main thread stays busy after
/// each switch — from the selection change to the first time the run loop
/// is about to wait again (view update, layout and the display commit).
/// Accessibility stays off, unlike timing the window from another process.
/// `cpu_ms` is the main thread's own CPU time (user + system) over the same
/// interval as `ms`, so it does not grow when other work on the Mac delays
/// the main thread. `ms` is not the moment pixels reach the screen, nor the
/// delay a person's input sees.
///
/// 7.37 (B1): each switch says what it cost. `kind` is "first" (the page is
/// built for the first time in this process), "rebuilt" (it was built before
/// and fell out of the five pages kept alive) or "cached" (still alive, as in
/// A → B → A). The default plan visits every page once, goes round twice more
/// (pages fall out of the five kept and are rebuilt), then visits each page,
/// Workspace and the page again (cached). `first` stays for older summaries.
@MainActor
enum AOMPageSwitchBench {
    enum Kind: String { case first, rebuilt, cached }

    struct Step: Equatable {
        let phase: String
        let tab: AOMMainTab
    }

    /// Pure: what a switch to `tab` costs, given the pages alive now and the
    /// pages built before in this process.
    nonisolated static func kind(of tab: AOMMainTab, alive: Set<AOMMainTab>, built: Set<AOMMainTab>) -> Kind {
        if alive.contains(tab) { return .cached }
        return built.contains(tab) ? .rebuilt : .first
    }

    /// Pure: the default plan from the page shown at launch.
    nonisolated static func plan(start: AOMMainTab = .home) -> [Step] {
        let others = AOMMainTab.allCases.filter { $0 != start }
        var steps = (others + [start]).map { Step(phase: "first", tab: $0) }
        for _ in 0..<2 { steps += (others + [start]).map { Step(phase: "rounds", tab: $0) } }
        for tab in others {
            steps += [Step(phase: "revisit", tab: tab), Step(phase: "revisit", tab: start), Step(phase: "revisit", tab: tab)]
        }
        return steps
    }

    /// Pure: `--aom-preview-bench-only <page>` alternates that page with
    /// another (`--aom-preview-bench-other <page>`; Workspace, or Automation
    /// for Workspace itself). With `--aom-preview-keep-alive 1` every switch
    /// builds its page, for profiling one page's build.
    nonisolated static func profilePlan(_ page: AOMMainTab, other: AOMMainTab?) -> [Step] {
        let partner = other.flatMap { $0 == page ? nil : $0 } ?? (page == .home ? .gestures : .home)
        return (0..<12).flatMap { _ in [Step(phase: "profile", tab: page), Step(phase: "profile", tab: partner)] }
    }

    private static func page(titled title: String) -> AOMMainTab? {
        AOMMainTab.allCases.first { $0.title == title }
    }

    static func runIfRequested(_ appState: AppState) {
        let args = ProcessInfo.processInfo.arguments
        guard PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-bench"),
              args.indices.contains(index + 1) else { return }
        let output = args[index + 1]
        var plan: [Step]
        if let only = args.firstIndex(of: "--aom-preview-bench-only"), args.indices.contains(only + 1),
           let profiled = Self.page(titled: args[only + 1]) {
            let partner = args.firstIndex(of: "--aom-preview-bench-other")
                .flatMap { args.indices.contains($0 + 1) ? Self.page(titled: args[$0 + 1]) : nil }
            plan = Self.profilePlan(profiled, other: partner)
        } else {
            plan = Self.plan(start: appState.selectedMainTab)
        }
        var results: [[String: Any]] = []
        var built: Set<AOMMainTab> = [appState.selectedMainTab]
        // `--aom-preview-bench-reopen`: after visiting every page, hide and
        // show the main window a few times (what the menu bar's "Open All of
        // MacOS" does) and record the main thread's CPU time and its longest
        // stall in the 1.5 s after each show.
        if args.contains("--aom-preview-bench-reopen") {
            // `--aom-preview-bench-reopen-home` reopens with Workspace alone alive.
            plan = (args.contains("--aom-preview-bench-reopen-home") ? [.home]
                : AOMMainTab.allCases.filter { $0 != .home } + [.home]).map { Step(phase: "reopen", tab: $0) }
        }
        func finish() {
            let data = try? JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted])
            try? data?.write(to: URL(fileURLWithPath: output))
            NSApp.terminate(nil)
        }
        func reopen(_ cycle: Int) {
            guard cycle < Self.reopenCycles, let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })
                    ?? NSApp.windows.first(where: { $0.canBecomeMain }) else {
                finish()
                return
            }
            window.orderOut(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let startCPU = mainThreadCPUSeconds()
                let start = CACurrentMediaTime()
                var last = start
                var worst: CFTimeInterval = 0
                let probe = Timer(timeInterval: 0.008, repeats: true) { _ in
                    let now = CACurrentMediaTime()
                    worst = max(worst, now - last)
                    last = now
                }
                RunLoop.main.add(probe, forMode: .common)
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    probe.invalidate()
                    results.append(["reopen": cycle, "page": appState.selectedMainTab.title,
                                    "cpu_ms": (mainThreadCPUSeconds() - startCPU) * 1000,
                                    "worst_stall_ms": worst * 1000,
                                    "elapsed_ms": (CACurrentMediaTime() - start) * 1000])
                    reopen(cycle + 1)
                }
            }
        }
        func step(_ position: Int) {
            guard position < plan.count else {
                if args.contains("--aom-preview-bench-reopen") { reopen(0); return }
                finish()
                return
            }
            let next = plan[position]
            let switchKind = Self.kind(of: next.tab, alive: AOMNavigation.shared.createdPages, built: built)
            let startCPU = mainThreadCPUSeconds()
            let start = CACurrentMediaTime()
            appState.selectedMainTab = next.tab
            built.insert(next.tab)
            settle { busy in
                let cpu = mainThreadCPUSeconds() - startCPU
                results.append(["step": position, "phase": next.phase, "page": next.tab.title, "kind": switchKind.rawValue,
                                "ms": (busy - start) * 1000, "cpu_ms": cpu * 1000, "first": switchKind == .first])
                // Let timers and deferred work of the page run before moving on.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { step(position + 1) }
            }
        }
        // 7.37: the drawn sample captures are made before timing starts, so
        // Capture's first visit measures the page, not the preview's samples.
        CapturePreviewSamples.seedIfRequested(into: CaptureHistory.shared)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { step(0) }
    }

    /// Window reopenings per `--aom-preview-bench-reopen` run.
    nonisolated static let reopenCycles = 6

    /// The calling thread's user + system CPU time, in seconds.
    private static func mainThreadCPUSeconds() -> Double {
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let seconds = info.user_time.seconds + info.system_time.seconds
        let microseconds = info.user_time.microseconds + info.system_time.microseconds
        return Double(seconds) + Double(microseconds) / 1_000_000
    }

    /// Calls back the first time the main run loop is about to sleep.
    private static func settle(_ done: @escaping (CFTimeInterval) -> Void) {
        var observer: CFRunLoopObserver?
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, Int.max) { _, _ in
            if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
            done(CACurrentMediaTime())
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
#endif
