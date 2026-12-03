import AppKit
import SwiftUI
import IOKit.ps

// 7.27: split out of WorkflowSupport.swift (one type per file).

/// A process-lifetime lease prevents installed and development copies from
/// both observing hardware. Kernel cleanup also releases it after a crash.
public final class SingleInstanceLease {
    private let descriptor: Int32
    public init?(path: String) {
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        descriptor = fd
    }
    deinit { flock(descriptor, LOCK_UN); close(descriptor) }
}
