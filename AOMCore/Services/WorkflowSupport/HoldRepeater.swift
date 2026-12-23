import AppKit
import SwiftUI
import IOKit.ps

/// Monotonic deadlines, no catch-up bursts, and at most one action in flight.
/// Tests inject a clock and drive tick(), without relying on wall-clock scheduling.
///
/// 9.2 (re-review 13-24): it wakes for the next repeat. A key or button let go
/// ends it at once from outside (`cancel`); ten looks a second in between are
/// for a release nobody told about. There were fifty all the while.
public final class HoldRepeater {
    private let delay: TimeInterval
    private let interval: TimeInterval
    private let isHeld: () -> Bool
    private let perform: (@escaping (Bool) -> Void) -> Void
    private let now: () -> TimeInterval
    private let automatic: Bool
    private var timer: DispatchSourceTimer?
    private var finish: (() -> Void)?
    private var running = false
    private var started = false
    private var cancelled = false
    private var iteration = 0
    private var next = TimeInterval.infinity
    public init(delayMs: Int, intervalMs: Int, isHeld: @escaping () -> Bool,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         automatic: Bool = true, perform: @escaping (@escaping (Bool) -> Void) -> Void) {
        delay = Double(max(100, delayMs)) / 1000
        interval = Double(max(50, intervalMs)) / 1000
        self.isHeld = isHeld; self.perform = perform; self.now = now; self.automatic = automatic
    }
    public func start(completion: @escaping () -> Void) {
        guard !started, !cancelled else { return }
        started = true; finish = completion
        guard isHeld() else { cancel(); return }
        next = now() + delay
        if automatic {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.setEventHandler { [weak self] in self?.tick(); self?.wakeForNext() }
            self.timer = timer
            wakeForNext()
            timer.resume()
        }
        run(first: true)
    }

    private func wakeForNext() {
        timer?.schedule(deadline: .now() + wait, leeway: .milliseconds(3))
    }

    /// How long nothing is to be done.
    var wait: TimeInterval { running ? 0.1 : min(0.1, max(0, next - now())) }

    public func tick() {
        guard started, !cancelled else { return }
        guard isHeld() else { cancel(); return }
        if !running, now() >= next { run(first: false) }
    }
    private func run(first: Bool) {
        guard !cancelled, isHeld() else { cancel(); return }
        running = true; iteration += 1
        let token = iteration
        let startedAt = now()
        // The first repeat is anchored to the original press, subsequent repeats
        // to their start. Slow actions get a full interval after completion.
        if !first { next = startedAt + interval }
        perform { [weak self] ok in
            let complete = { [weak self] in
                guard let self, !self.cancelled, self.running, self.iteration == token else { return }
                self.running = false
                guard ok, self.isHeld() else { self.cancel(); return }
                if self.now() > self.next { self.next = self.now() + self.interval }
                self.wakeForNext()
            }
            if Thread.isMainThread { complete() } else { DispatchQueue.main.async(execute: complete) }
        }
    }
    public func cancel() {
        guard !cancelled else { return }; cancelled = true
        timer?.cancel(); timer = nil
        let callback = finish; finish = nil; callback?()
    }
    deinit { timer?.cancel() }
}
