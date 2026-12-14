import AOMCore
import Darwin
import Foundation

// AOM 7.41: the HomePod record that outlives the app.
//
// Asked on 2026-12-09 for "the HomePod crash history", the Mac had little to
// give. macOS held no crash report of AOM, and launchd recorded only clean
// exits for three weeks; the one exception, a SIGTRAP on 2026-11-28, was the
// input-source crash 7.23 fixed. What there was: 22 HAL overloads in AOM's
// process on 2026-12-08 between 20:07 and 21:15 while 7.40.1 streamed to a
// HomePod, in the system log only. AOM's own incidents live two hours in
// memory (`AudioIncidentLedger`), so installing 7.40.2 at 21:30 emptied them.
//
// Kept now for 14 days, in Diagnostics/audio-history.json:
// - each incident (a receiver's dropouts under a second apart), each missed
//   deadline (overloads merged across one receiver's streams) with the
//   memory state it came under, and each stable-mode proposal;
// - a marker written while a direct stream plays and removed when the last
//   one stops or AOM quits. Found at the next launch, it means that run
//   ended while it streamed (a crash, a kill, a restart, power lost), and it
//   is recorded with that run's version and how long the stream had played.
// Nothing here changes how audio plays; the file holds no audio and no
// device names (receivers are the hashes `AudioReceiverKey` makes).

/// One line of the HomePod history.
struct AudioHistoryRecord: Codable, Equatable {
    enum Kind: String, Codable {
        case incident, overload, proposal, endedWhileStreaming
    }

    var kind: Kind
    var time: Date
    var receiver: String = ""
    /// The AOM version that recorded it; for `endedWhileStreaming`, the run that ended.
    var version: String = ""
    var detail: String = ""
    /// Incidents: the audio lost, in milliseconds, and the gaps in it.
    var lostMS: Double?
    var gaps: Int?
    var memoryPressure: Bool?

    /// The same event read again (a growing incident, a later write) has
    /// the same key: kind, receiver and time to the millisecond.
    var key: String { "\(kind.rawValue)|\(receiver)|\(Int64((time.timeIntervalSince1970 * 1000).rounded()))" }
}

/// What the marker holds while a direct stream plays.
struct AudioStreamMarker: Codable, Equatable {
    var pid: Int32
    var version: String
    var started: Date
    var receivers: [String]
}

final class AudioIncidentHistory: @unchecked Sendable {
    static let shared = AudioIncidentHistory(directory: AOMSupportDirectory.folder("Diagnostics"))
    static let fileName = "audio-history.json"
    static let markerName = "audio-stream-session.json"
    static let retention: TimeInterval = 14 * 86_400
    static let limit = 500
    /// A burst is one write: the log's state is read this long after the last change.
    static let settle: TimeInterval = 5

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private let directory: URL
    private let version: String
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.audio.history", qos: .utility)
    // Everything below is used on `queue` only.
    private var records: [AudioHistoryRecord] = []
    private var loaded = false
    private var checkedPrevious = false
    private var writeScheduled = false
    private var streams: [UInt64: String] = [:]
    private var streamsSince: Date?
    private weak var log: AudioEventLog?

    init(directory: URL, version: String = AudioIncidentHistory.appVersion) {
        self.directory = directory
        self.version = version
    }

    private var fileURL: URL { directory.appendingPathComponent(Self.fileName) }
    private var markerURL: URL { directory.appendingPathComponent(Self.markerName) }

    // MARK: Pure

    /// `existing` with `adding` in it: a record with a key already there
    /// replaces it (an incident that grew), then anything older than the
    /// retention goes, then the oldest past the limit; oldest first.
    static func merged(_ existing: [AudioHistoryRecord], adding: [AudioHistoryRecord], now: Date,
                       retention: TimeInterval = retention, limit: Int = limit) -> [AudioHistoryRecord] {
        var byKey: [String: AudioHistoryRecord] = [:]
        for record in existing { byKey[record.key] = record }
        for record in adding { byKey[record.key] = record }
        let horizon = now.addingTimeInterval(-retention)
        var result = byKey.values.filter { $0.time >= horizon }
            .sorted { ($0.time, $0.key) < ($1.time, $1.key) }
        if result.count > limit { result.removeFirst(result.count - limit) }
        return result
    }

    /// The marker left by a run that didn't stop its streams: that run ended
    /// while it streamed. Nil for no marker, or one this process wrote.
    static func endedWhileStreaming(_ marker: AudioStreamMarker?, currentPID: Int32, now: Date) -> AudioHistoryRecord? {
        guard let marker, marker.pid != currentPID else { return nil }
        let minutes = max(0, now.timeIntervalSince(marker.started)) / 60
        let receivers = marker.receivers.filter { !$0.isEmpty }
        return AudioHistoryRecord(kind: .endedWhileStreaming, time: marker.started,
                                  receiver: receivers.first ?? "", version: marker.version,
                                  detail: "AOM \(marker.version) (pid \(marker.pid)) ended while streaming to "
                                      + "\(receivers.isEmpty ? "a receiver" : receivers.joined(separator: ", ")); "
                                      + "found at the next launch, \(Int(minutes.rounded())) min after the stream began")
    }

    /// The log's incidents, merged overloads and proposals as records.
    static func records(incidents: [AudioIncident], overloads: [AudioIncidents.MergedOverload],
                        proposals: [AudioStableModeProposal], version: String) -> [AudioHistoryRecord] {
        var result: [AudioHistoryRecord] = []
        for incident in incidents {
            var detail = "\(incident.gaps.count) gap\(incident.gaps.count == 1 ? "" : "s"), "
                + String(format: "%.1f ms lost", incident.missingMS)
            if !incident.overloads.isEmpty { detail += ", \(incident.overloads.count) overload\(incident.overloads.count == 1 ? "" : "s")" }
            result.append(AudioHistoryRecord(kind: .incident, time: incident.start, receiver: incident.receiver, version: version,
                                             detail: detail, lostMS: AudioIncident.hundredths(incident.missingMS),
                                             gaps: incident.gaps.count, memoryPressure: incident.underMemoryPressure))
        }
        for overload in overloads {
            result.append(AudioHistoryRecord(kind: .overload, time: overload.time, receiver: overload.receiver, version: version,
                                             detail: overload.detail, memoryPressure: overload.memoryPressure))
        }
        for proposal in proposals {
            result.append(AudioHistoryRecord(kind: .proposal, time: proposal.time, receiver: proposal.receiver, version: version,
                                             detail: proposal.detail))
        }
        return result
    }

    /// One sentence for ⌘K › Check HomePod Audio, or nil with nothing kept.
    static func summary(_ records: [AudioHistoryRecord], now: Date, days: Int = 14) -> String? {
        let recent = records.filter { $0.time <= now && now.timeIntervalSince($0.time) <= Double(days) * 86_400 }
        let overloads = recent.filter { $0.kind == .overload }
        let incidents = recent.filter { $0.kind == .incident }
        let ended = recent.filter { $0.kind == .endedWhileStreaming }
        guard !overloads.isEmpty || !incidents.isEmpty || !ended.isEmpty else { return nil }
        var parts: [String] = []
        if !overloads.isEmpty {
            let short = overloads.filter { $0.memoryPressure == true }.count
            parts.append("\(overloads.count) missed deadline\(overloads.count == 1 ? "" : "s")"
                         + (short > 0 ? " (\(short) while memory was short)" : ""))
        }
        if !incidents.isEmpty {
            let lost = incidents.reduce(0.0) { $0 + ($1.lostMS ?? 0) }
            parts.append("\(incidents.count) dropout\(incidents.count == 1 ? "" : "s")" + String(format: " (%.0f ms of audio)", lost))
        }
        // The marker records when streaming began, not when the process stopped.
        if let last = ended.max(by: { $0.time < $1.time }) {
            let when = last.time.formatted(date: .abbreviated, time: .shortened)
            parts.append("AOM ended while streaming \(ended.count == 1 ? "once" : "\(ended.count) times"). "
                         + "Last stream started \(when) with AOM \(last.version) (end time unknown)")
        } else {
            parts.append("no interrupted stream was recorded")
        }
        return "In the last \(days) days: " + parts.joined(separator: "; ") + "."
    }

    // MARK: Live

    /// At launch: a marker left by the last run becomes a record, then the
    /// log's incidents are followed. Off in tests and previews.
    func start(log: AudioEventLog = .shared, now: Date = Date()) {
        queue.async { [self] in
            self.log = log
            checkPreviousRun(now: now)
        }
        log.observeIncidents { [weak self] in self?.scheduleWrite() }
    }

    /// A direct stream started playing to `receiver`.
    func streamStarted(session: UInt64, receiver: String, now: Date = Date()) {
        queue.async { [self] in
            // A stream can start before `start()`: the last run's marker is
            // read before this run writes its own.
            checkPreviousRun(now: now)
            if streams.isEmpty { streamsSince = now }
            streams[session] = receiver
            writeMarker()
        }
    }

    /// A direct stream stopped; the marker goes with the last one.
    func streamStopped(session: UInt64) {
        queue.async { [self] in
            guard streams.removeValue(forKey: session) != nil else { return }
            if streams.isEmpty {
                streamsSince = nil
                try? FileManager.default.removeItem(at: markerURL)
            } else {
                writeMarker()
            }
        }
    }

    /// At quit (after the streams were asked to stop): writes what the log
    /// holds now and removes the marker, so a clean quit isn't counted.
    func closeCleanly() {
        queue.sync { [self] in
            streams.removeAll()
            streamsSince = nil
            try? FileManager.default.removeItem(at: markerURL)
            if log != nil {
                captureFromLog(now: Date())
                save()
            }
        }
    }

    /// The records kept, oldest first.
    func snapshot() -> [AudioHistoryRecord] {
        queue.sync { [self] in
            loadIfNeeded()
            return records
        }
    }

    private func scheduleWrite() {
        queue.async { [self] in
            guard !writeScheduled else { return }
            writeScheduled = true
            queue.asyncAfter(deadline: .now() + Self.settle) { [self] in
                writeScheduled = false
                captureFromLog(now: Date())
                save()
            }
        }
    }

    /// On the queue, once, before this run's first marker.
    private func checkPreviousRun(now: Date) {
        guard !checkedPrevious else { return }
        checkedPrevious = true
        loadIfNeeded()
        guard let record = Self.endedWhileStreaming(readMarker(), currentPID: getpid(), now: now) else { return }
        try? FileManager.default.removeItem(at: markerURL)
        records = Self.merged(records, adding: [record], now: now)
        save()
    }

    /// On the queue.
    private func captureFromLog(now: Date) {
        guard let log else { return }
        loadIfNeeded()
        let snapshot = log.snapshot()
        let overloads = snapshot.events.filter { $0.kind == .overload }
            .map { AudioIncidents.Overload(time: $0.time, source: $0.source, receiver: $0.receiver, detail: $0.detail) }
        let fresh = Self.records(incidents: snapshot.grouping.incidents, overloads: AudioIncidents.mergeOverloads(overloads),
                                 proposals: snapshot.proposals, version: version)
        records = Self.merged(records, adding: fresh, now: now)
    }

    /// On the queue.
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: fileURL), let saved = try? Self.decoder.decode([AudioHistoryRecord].self, from: data) {
            records = saved
        } else if FileManager.default.fileExists(atPath: fileURL.path) {
            // 7.60 (line audit W16): history that can't be read is set aside,
            // not replaced by the next save.
            try? FileManager.default.moveItem(at: fileURL, to: fileURL.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
        }
    }

    /// On the queue.
    private func readMarker() -> AudioStreamMarker? {
        guard let data = try? Data(contentsOf: markerURL) else { return nil }
        return try? Self.decoder.decode(AudioStreamMarker.self, from: data)
    }

    /// On the queue.
    private func writeMarker() {
        let marker = AudioStreamMarker(pid: getpid(), version: version, started: streamsSince ?? Date(),
                                       receivers: Array(Set(streams.values)).sorted())
        write(marker, to: markerURL)
    }

    /// On the queue.
    private func save() {
        write(records, to: fileURL)
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL) {
        guard let data = try? Self.encoder.encode(value) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
        } catch { /* A diagnostics file must never interrupt playback. */ }
    }

    /// Seconds since 1970 with their fraction: a record read back keeps the
    /// key it was written with (ISO 8601 would drop the milliseconds).
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}
