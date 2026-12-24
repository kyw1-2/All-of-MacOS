import AOMCore
import SwiftUI

/// 9.4, on Audio › Devices & Effects: sound that goes down by itself (C4), and
/// Music that stays closed (C3).
struct AudioQuietSections: View {
    @AppStorage(MusicGuard.insteadKey) private var instead = ""

    var body: some View {
        AOMSection("Quiet by Itself",
                   help: "The limit only ever lowers the volume. Choosing another output yourself changes nothing, and a volume set by hand is kept.") {
            AOMExtraSwitchRow(.volumeLimit)
            AOMExtraOptions(.volumeLimit) {
                AOMVolumeCapRow(title: "After waking, at most", isOnKey: VolumeLimit.wakeKey, percentKey: VolumeLimit.wakePercentKey,
                                usual: VolumeLimit.usualWakePercent)
                AOMVolumeCapRow(title: "When headphones go away, at most", isOnKey: VolumeLimit.unplugKey,
                                percentKey: VolumeLimit.unplugPercentKey, usual: VolumeLimit.usualUnplugPercent)
                AOMSettingRow("On every output", detail: "Off, only the Mac’s own speakers are lowered", indent: true) {
                    AOMStoredSwitch(title: "On every output", key: VolumeLimit.everyOutputKey, usual: false)
                }
            }
        }
        AOMSection("Music App", help: "Without a key or earphones that explain it, Music was opened by you and opens as usual.") {
            AOMExtraSwitchRow(.musicGuard)
            AOMExtraAccessNotice(.musicGuard)
            AOMExtraOptions(.musicGuard) {
                AOMSettingRow("Keep Music closed always", detail: "Hold ⇧ while opening it to let it open", indent: true) {
                    AOMStoredSwitch(title: "Keep Music closed always", key: MusicGuard.alwaysKey, usual: false)
                }
                AOMSettingRow("Open instead", indent: true) {
                    AOMAppField("", none: "Nothing", bundleID: Binding(get: { instead }, set: {
                        instead = $0
                        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
                    }))
                }
            }
        }
    }
}

/// A limit in percent, or none.
struct AOMVolumeCapRow: View {
    let title: String
    let percentKey: String
    @AppStorage private var isOn: Bool
    @AppStorage private var percent: Double

    init(title: String, isOnKey: String, percentKey: String, usual: Double) {
        self.title = title
        self.percentKey = percentKey
        _isOn = AppStorage(wrappedValue: true, isOnKey)
        _percent = AppStorage(wrappedValue: usual, percentKey)
    }

    /// Those offered, and the one that is set where it is none of them.
    static func choices(with now: Double) -> [Int] {
        let usual = [10, 20, 30, 40, 50, 60, 70]
        let set = Int(now.rounded())
        return usual.contains(set) ? usual : (usual + [set]).sorted()
    }

    var body: some View {
        AOMSettingRow(title, indent: true) {
            AOMPopUp(title, selection: Binding(get: { isOn ? Int(percent.rounded()) : -1 }, set: { new in
                isOn = new >= 0
                if new >= 0 { percent = Double(new) }
                NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
            })) {
                ForEach(Self.choices(with: percent), id: \.self) { Text("\($0)%").tag($0) }
                Divider()
                Text("No Limit").tag(-1)
            }
            .labelsHidden()
        }
    }
}
