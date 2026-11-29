import AppKit

/// The Apple `networkQuality` speed test and quitting a process. 7.29: the
/// port lookup (lsof) left with its tiles in 7.2.2; its code went in 7.29.
enum NetworkTools {
    // MARK: Processes

    /// Asks a process to quit (SIGTERM, so it can clean up). Apps get the
    /// normal terminate request. Another user's process is refused by macOS
    /// and reported.
    static func quit(pid: pid_t) throws {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited {
            guard app.terminate() else { throw SystemToolError.invalidInput("\(app.localizedName ?? "The app") didn't accept the quit request.") }
            return
        }
        guard kill(pid, SIGTERM) == 0 else {
            throw SystemToolError.invalidInput("Process \(pid) could not be stopped: \(String(cString: strerror(errno))).")
        }
    }

    // MARK: Speed test

    struct SpeedResult: Equatable {
        /// Bits per second.
        let download: Double?
        let upload: Double?
        /// Round trips per minute under load (Apple's responsiveness score).
        let responsiveness: Double?
        /// Idle latency in milliseconds.
        let idleLatency: Double?
        let interface: String?

        var summary: String {
            var parts: [String] = []
            if let download { parts.append("↓ \(Self.megabits(download))") }
            if let upload { parts.append("↑ \(Self.megabits(upload))") }
            if let responsiveness { parts.append("\(Int(responsiveness.rounded())) RPM") }
            if let idleLatency { parts.append("\(Int(idleLatency.rounded())) ms idle") }
            return parts.isEmpty ? "No result" : parts.joined(separator: " · ")
        }

        static func megabits(_ bitsPerSecond: Double) -> String {
            let value = bitsPerSecond / 1_000_000
            return value >= 100 ? "\(Int(value.rounded())) Mbps" : String(format: "%.1f Mbps", value)
        }
    }

    /// `networkQuality -c` JSON. A full run has `responsiveness`; a run
    /// without the upload phase only `dl_responsiveness`.
    static func parseSpeedTest(_ json: String) -> SpeedResult? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        func number(_ key: String) -> Double? { (object[key] as? NSNumber)?.doubleValue }
        let result = SpeedResult(download: number("dl_throughput"), upload: number("ul_throughput"),
                                 responsiveness: number("responsiveness") ?? number("dl_responsiveness"),
                                 idleLatency: number("base_rtt"), interface: object["interface_name"] as? String)
        return result.download == nil && result.upload == nil ? nil : result
    }

    /// About 20 seconds of real traffic to Apple's test servers.
    static func runSpeedTest(maxSeconds: Int = 20) throws -> SpeedResult {
        let output = try SystemToolsCommand.run("/usr/bin/networkQuality", ["-c", "-M", String(maxSeconds)])
        guard output.succeeded, let result = parseSpeedTest(output.stdout) else {
            let message = output.stderr.isEmpty ? "networkQuality returned no measurement (is the Mac online?)" : output.stderr
            throw SystemToolError.commandFailed(command: "networkQuality", status: output.status, message: message)
        }
        return result
    }
}
