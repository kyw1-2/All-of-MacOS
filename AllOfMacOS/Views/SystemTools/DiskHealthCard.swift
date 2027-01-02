import AOMCore
import SwiftUI

/// 9.5: how worn the SSD is and how much was written to it, on the Mac page's
/// disk and in the Startup Disk sheet.
struct DiskHealthCard: View {
    /// Only the main System Tools page folds the raw counters; the dedicated disk sheet keeps its layout.
    var compactDetails = false
    @State private var reading: DiskHealthReader.Reading?
    @State private var expanded: Set<String> = []

    var body: some View {
        AOMSection("SSD Health",
                   help: "What the disk itself counts. Life left is measured by the amount of writing it was made for; most disks go on after that. A disk in a USB case can’t be asked: macOS gets no answer through it.") {
            if let reading {
                if reading.disks.isEmpty, reading.silent.isEmpty {
                    Text("No disk of this Mac says how it is.").aomText(AOMFont.callout, AOMColor.textGuide).aomRowInset()
                }
                ForEach(reading.disks) { disk in rows(disk) }
                ForEach(reading.silent) { disk in
                    AOMSettingRow(disk.name, detail: "It doesn’t say how it is. Most disks in a USB case don’t.", symbol: "externaldrive") { EmptyView() }
                }
            } else {
                AOMSettingRow("Asking the disk") { ProgressView().controlSize(.small) }
            }
        }
        .task { await read() }
        .aomEvery(30) { Task { await read() } }
    }

    private func read() async {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview { reading = .sample; return }
#endif
        let now = await Task.detached(priority: .utility) { DiskHealthReader.read() }.value
        if now != reading { reading = now }
    }

    @ViewBuilder private func rows(_ disk: DiskHealth) -> some View {
        AOMSettingRow(disk.name, detail: Self.words(disk.verdict), symbol: disk.isInternal ? "internaldrive" : "externaldrive") {
            Self.pill(disk.verdict)
        }
        value("Life left", detail: nil, "\(disk.lifeLeft)%")
        if compactDetails {
            // The verdict and unreadable-data warning stay visible even while
            // the lifetime counters are folded.
            if disk.mediaErrors > 0 { value("Data it couldn’t read back", detail: "Keep a backup", disk.mediaErrors.formatted()) }
            AOMSettingRow("Drive Details", detail: "Writing, reads, temperature and uptime", indent: true) {
                AOMFoldButton("Details", isExpanded: Binding(get: { expanded.contains(disk.id) }, set: { shown in
                    if shown { expanded.insert(disk.id) } else { expanded.remove(disk.id) }
                }))
                .accessibilityLabel("Details for \(disk.name)")
            }
            if expanded.contains(disk.id) { counters(disk, showErrors: disk.mediaErrors == 0) }
        } else {
            counters(disk, showErrors: true)
        }
    }

    @ViewBuilder private func counters(_ disk: DiskHealth, showErrors: Bool) -> some View {
        value("Written", detail: "Since the disk was new", Self.amount(disk.bytesWritten))
        value("Read", detail: nil, Self.amount(disk.bytesRead))
        if let celsius = disk.celsius { value("Temperature", detail: nil, "\(celsius) °C") }
        value("In use", detail: "Switched on \(disk.timesOn.formatted()) times", "\(disk.hoursOn.formatted()) hours")
        if showErrors { value("Data it couldn’t read back", detail: nil, disk.mediaErrors == 0 ? "None" : disk.mediaErrors.formatted()) }
    }

    private func value(_ title: String, detail: String?, _ text: String) -> some View {
        AOMSettingRow(title, detail: detail, indent: true) {
            Text(text).font(AOMFont.body.monospacedDigit()).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    static func amount(_ bytes: Double) -> String { AOMFormatters.fileSize(Int64(min(max(bytes, 0), 9e18))) }

    static func words(_ verdict: DiskHealth.Verdict) -> String {
        switch verdict {
        case .good: return "Nothing is wrong with it"
        case .watch(let words), .replace(let words): return words
        }
    }

    @ViewBuilder private static func pill(_ verdict: DiskHealth.Verdict) -> some View {
        switch verdict {
        case .good: AOMStatusPill("Good", tone: .success)
        case .watch: AOMStatusPill("Keep an eye on it", tone: .warning, symbol: "exclamationmark.triangle")
        case .replace: AOMStatusPill("Replace", tone: .danger, symbol: "exclamationmark.triangle")
        }
    }
}

#if DEBUG || AOM_INTERNAL_PREVIEWS
extension DiskHealthReader.Reading {
    static let sample: Self = {
        var log = [UInt8](repeating: 0, count: DiskHealth.logSize)
        func put(_ value: UInt64, at offset: Int) { for byte in 0..<8 { log[offset + byte] = UInt8(truncatingIfNeeded: value >> (8 * UInt64(byte))) } }
        (log[1], log[2], log[3], log[4], log[5]) = (66, 1, 100, 99, 6)
        put(666_000_000, at: 32); put(152_000_000, at: 48); put(673, at: 112); put(3_501, at: 128)
        return Self(disks: DiskHealth(log: log, id: "disk0", name: "Built-in SSD", isInternal: true).map { [$0] } ?? [],
                    silent: [SilentDisk(id: "disk4", name: "Samsung PSSD T7")])
    }()
}
#endif
