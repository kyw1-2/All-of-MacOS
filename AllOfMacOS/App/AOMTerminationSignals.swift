import AppKit
import Darwin
import Foundation

/// 8.10 (analysis report P1-4): `kill`, `killall` and launchd send SIGTERM,
/// which ended AOM at once: no `applicationWillTerminate`, so process taps,
/// key remaps, a dimmed screen and the output route were left as they were.
/// SIGTERM and SIGINT now quit AOM the normal way. If the quit has not ended
/// the process within `graceSeconds` (a hung main thread), it exits anyway,
/// as the signal would have before.
enum AOMTerminationSignals {
    static let signals: [Int32] = [SIGTERM, SIGINT]
    static let graceSeconds: TimeInterval = 8

    @MainActor private static var sources: [DispatchSourceSignal] = []
    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.termination-signals")

    @MainActor
    static func install() {
        guard sources.isEmpty else { return }
        for number in signals {
            // The default action would end the process before the source runs.
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler {
                queue.asyncAfter(deadline: .now() + graceSeconds) { _exit(0) }
                DispatchQueue.main.async { MainActor.assumeIsolated { AOMQuitQuestion.isSignalled = true; NSApp.terminate(nil) } }
            }
            source.resume()
            sources.append(source)
        }
    }
}
