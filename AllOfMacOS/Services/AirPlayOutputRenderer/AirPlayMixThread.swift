import AOMCore
import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// The local 48 kHz mix clock for one AirPlay output. A GCD timer was delayed
/// by up to 110 ms under load on a MacBook Air, and the old policy discarded
/// the whole PCM bridge after 100 ms — an audible gap each time. This thread
/// uses the Mach time-constraint (realtime) policy, renders 10 ms blocks on a
/// fixed host-clock schedule and, when it is late, catches up from the
/// apps' own capture queues (see `AirPlayMixSchedule`) instead of dropping audio.
/// It records its own start-up and every wake-up in `timeline`.
final class AirPlayMixThread {
    static let blockFrames = 480
    static let periodNanoseconds: UInt64 = 10_000_000
    /// Beyond this lateness (sleep, debugger) the schedule is realigned.
    static let realignNanoseconds: UInt64 = 1_000_000_000
    /// Overdue blocks always rendered per wake (the 3.3.0 fixed burst).
    static let burstBlocks = 4
    /// Extra catch-up time per wake beyond `burstBlocks` while the thread
    /// really runs realtime; stays inside the 9 ms realtime constraint. A
    /// release build renders a block in ~0.05 ms, so 4 ms covers 80 blocks.
    static let burstBudgetNanoseconds: UInt64 = 4_000_000
    /// No wake renders more than the realign horizon (1 s of audio).
    static let maximumBurstBlocks = 100

    static func schedule(start: UInt64, ticks: (UInt64) -> UInt64) -> AirPlayMixSchedule {
        AirPlayMixSchedule(start: start, period: ticks(periodNanoseconds), realign: ticks(realignNanoseconds),
                           minimumBurst: burstBlocks, burstBudget: ticks(burstBudgetNanoseconds),
                           maximumBurst: maximumBurstBlocks)
    }

    let delayedMixResets = AudioAtomicCounter()
    let maximumMixDelay = AudioAtomicCounter()
    let catchUpBlocks = AudioAtomicCounter()
    let timeline = AirPlayMixTimeline()
    private let running = AudioAtomicCounter(1)
    private let realtime = AudioAtomicCounter()
    private let finished = DispatchSemaphore(value: 0)
    private let bus: AppAudioRenderBus
    private let bridge: AirPlayPCMBridge
    private let scratch: UnsafeMutablePointer<Float>
    private var thread: Thread?

    init(bus: AppAudioRenderBus, bridge: AirPlayPCMBridge) {
        self.bus = bus
        self.bridge = bridge
        scratch = .allocate(capacity: Self.blockFrames * 2)
        scratch.initialize(repeating: 0, count: Self.blockFrames * 2)
    }
    deinit { scratch.deallocate() }

    /// The realtime promotion was accepted. Whether the scheduler honours it
    /// is `timeline.scheduling`.
    var isRealtime: Bool { realtime.load() == 1 }

    func start() {
        timeline.startRequested.store(AirPlayMixTimeline.now())
        let thread = Thread { [self] in
            run()
            finished.signal()
        }
        thread.name = "com.kyw.aom.airplay.mix"
        thread.qualityOfService = .userInteractive
        thread.stackSize = 512 * 1024
        self.thread = thread
        thread.start()
    }

    /// Blocks until the thread has left its loop (at most one period).
    func stop() {
        guard running.load() == 1 else { return }
        running.store(0)
        if thread != nil { _ = finished.wait(timeout: .now() + 2) }
        thread = nil
    }

    static func promoteCurrentThreadToRealtime(period: UInt64, computation: UInt64, constraint: UInt64) -> Bool {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.numer > 0 else { return false }
        func ticks(_ nanoseconds: UInt64) -> UInt32 {
            UInt32(min(Double(UInt32.max), Double(nanoseconds) * Double(timebase.denom) / Double(timebase.numer)))
        }
        var policy = thread_time_constraint_policy_data_t(
            period: ticks(period), computation: ticks(computation),
            constraint: ticks(constraint), preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &policy) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()),
                                  thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
        return status == KERN_SUCCESS
    }

    private func run() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let numer = UInt64(max(1, timebase.numer)), denom = UInt64(max(1, timebase.denom))
        func ticks(_ nanoseconds: UInt64) -> UInt64 { nanoseconds * denom / numer }
        func nanoseconds(_ ticks: UInt64) -> UInt64 { ticks * numer / denom }
        timeline.threadRunning.store(AirPlayMixTimeline.now())
        if Self.promoteCurrentThreadToRealtime(period: Self.periodNanoseconds,
                                               computation: 2_000_000, constraint: 9_000_000) {
            realtime.store(1)
        }
        // What the scheduler made of the request: it can accept the policy
        // and still run the thread timeshare (see AirPlayMixScheduling).
        var scheduling = AirPlayMixScheduling.current()
        timeline.note(scheduling)
        let burstPause = ticks(1_000_000)
        let lateWake = ticks(AirPlayMixTimeline.lateWakeNanoseconds)
        var schedule = Self.schedule(start: mach_absolute_time(), ticks: ticks)
        var totalBlocks: UInt64 = 0
        var wakes: UInt64 = 0
        while running.load() == 1 {
            var now = mach_absolute_time()
            if now < schedule.next {
                mach_wait_until(schedule.next)
                continue
            }
            let wake = schedule.wake(at: now)
            wakes += 1
            // The bridge sizes its buffer from how late this clock runs (a
            // realign after sleep is not scheduling lateness).
            if wake.late > 0 && !wake.realigned { bridge.noteMixLateness(nanoseconds(wake.late)) }
            let throttled = wake.late > lateWake
            if throttled {
                timeline.lateWakes.add()
                // The mix thread is the bus's only renderer: its ring's producer.
                bus.events.push(.mixLate, value: nanoseconds(wake.late) / 1000)
            }
            // The host can demote or restore the thread at any time (App Nap,
            // a background clamp): read it again after a late wake-up and
            // every 100 wake-ups (about once a second on time).
            if throttled || wakes % 100 == 0 {
                scheduling = AirPlayMixScheduling.current()
                timeline.note(scheduling)
            }
            let runsRealtime = scheduling?.realtime ?? isRealtime
            maximumMixDelay.raise(to: nanoseconds(wake.late))
            // After sleep the backlog is stale; the per-app queues trim their
            // own excess. Never clear audio the bridge still holds.
            if wake.realigned { delayedMixResets.add() }
            let burstStart = now
            var rendered = 0
            while running.load() == 1 && schedule.shouldRender(now: now, burstStart: burstStart, rendered: rendered,
                                                                 realtime: runsRealtime) {
                var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers:
                    AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(Self.blockFrames * 8), mData: scratch))
                withUnsafeMutablePointer(to: &buffers) { bus.render(frames: Self.blockFrames, output: $0, allowWaiting: true) }
                bridge.push(scratch, frames: Self.blockFrames)
                schedule.didRender()
                rendered += 1
                totalBlocks += 1
                now = mach_absolute_time()
                if totalBlocks == 1 { timeline.firstMix.store(nanoseconds(now)) }
            }
            if rendered > 1 { catchUpBlocks.add(UInt64(rendered - 1)) }
            // A burst cut short by stop() is not a supply sample.
            guard running.load() == 1 else { break }
            let behind = schedule.next <= now
            if behind { timeline.budgetLimitedWakes.add() }
            timeline.record(.init(at: nanoseconds(burstStart), late: nanoseconds(wake.late), rendered: rendered,
                                  totalBlocks: totalBlocks, burst: nanoseconds(now - burstStart),
                                  lagAfter: nanoseconds(schedule.lag(at: now)), realtime: runsRealtime,
                                  realigned: wake.realigned))
            if behind {
                // Still behind after the budget: yield briefly, then continue.
                mach_wait_until(schedule.resume(after: now, pause: burstPause))
            }
        }
    }
}
