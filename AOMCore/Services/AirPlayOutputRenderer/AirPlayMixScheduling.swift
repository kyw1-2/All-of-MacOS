import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// How the scheduler really runs the calling thread. `thread_policy_set`
/// accepts a time-constraint request even when the host clamps the whole
/// process (a tool started by a background agent or launchd job, App Nap):
/// the request is stored, but the thread runs timeshare at the clamp's
/// priority and its timers are coalesced.
///
/// Audit F12, measured on the build Mac (work/audit-20261028/s3/
/// RealtimeStateProbe.out): under the agent's policy the promotion returned
/// success, yet the scheduler ran the thread timeshare at priority 4 and 2 ms
/// waits woke ~120 ms late; neither a latency-critical NSProcessInfo activity
/// nor leaving darwin-background changed that. Under the application policy
/// the same thread runs round-robin at priority 97 and wakes within 0.05 ms,
/// and the installed app's mix thread shows as 97R in `ps -M`.
public enum AirPlayMixScheduling {
    public struct Reading: Equatable {
        /// The realtime band: fixed priority at or above BASEPRI_RTQUEUES.
        public var realtime: Bool
        /// The thread's current scheduling priority (-1 when unknown).
        public var priority: Int32
        /// The highest priority the host allows this thread (-1 when
        /// unknown): 4 (MAXPRI_THROTTLE) in a background-clamped process,
        /// 63 for an application. Read on an ordinary thread, it says whether
        /// the host clamps the process at all, independently of the mix code.
        public var maximumPriority: Int32 = -1

    }

    /// The scheduler's view of the calling thread; nil if the kernel does not
    /// answer. Two Mach calls, nothing allocated: safe on the mix thread.
    public static func current() -> Reading? {
        let port = pthread_mach_thread_np(pthread_self())
        var basic = thread_basic_info_data_t()
        var basicCount = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let basicStatus = withUnsafeMutablePointer(to: &basic) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) {
                thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), $0, &basicCount)
            }
        }
        guard basicStatus == KERN_SUCCESS else { return nil }
        var extended = thread_extended_info_data_t()
        var extendedCount = mach_msg_type_number_t(MemoryLayout<thread_extended_info_data_t>.size / MemoryLayout<integer_t>.size)
        let extendedStatus = withUnsafeMutablePointer(to: &extended) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(extendedCount)) {
                thread_info(port, thread_flavor_t(THREAD_EXTENDED_INFO), $0, &extendedCount)
            }
        }
        let priority: Int32 = extendedStatus == KERN_SUCCESS ? extended.pth_curpri : -1
        let maximum: Int32 = extendedStatus == KERN_SUCCESS ? extended.pth_maxpriority : -1
        // THREAD_BASIC_INFO reports every non-timeshare mode as round-robin;
        // the priority tells the realtime band (97 and up) apart.
        return Reading(realtime: basic.policy != POLICY_TIMESHARE && (priority < 0 || priority >= 97),
                       priority: priority, maximumPriority: maximum)
    }

    /// One word, so a reader never pairs one reading's state with another's
    /// priority: bits 0–7 state (1 realtime, 2 timeshare; 0 none), 8–15 and
    /// 16–23 the priorities plus one.
    public static func pack(_ reading: Reading?) -> UInt64 {
        guard let reading else { return 0 }
        func byte(_ value: Int32) -> UInt64 { UInt64(min(max(value + 1, 0), 255)) }
        return (reading.realtime ? 1 : 2) | byte(reading.priority) << 8 | byte(reading.maximumPriority) << 16
    }

    public static func unpack(_ word: UInt64) -> Reading? {
        let state = word & 0xFF
        guard state == 1 || state == 2 else { return nil }
        return Reading(realtime: state == 1, priority: Int32(word >> 8 & 0xFF) - 1,
                       maximumPriority: Int32(word >> 16 & 0xFF) - 1)
    }
}
