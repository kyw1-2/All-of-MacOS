import AOMCore
import SwiftUI

/// 9.4, on Audio › Devices & Effects: sound that goes down by itself (C4, C1),
/// and Music that stays closed (C3).
struct AudioQuietSections: View {
    @AppStorage(MusicGuard.insteadKey) private var instead = ""

    var body: some View {
        AOMModuleSection("Quiet by Itself",
                   help: "The limit only ever lowers the volume. Choosing another output yourself changes nothing, and a volume set by hand is kept. A short sound, like a message coming in, doesn’t lower music.") {
            AOMExtraSwitchRow(.volumeLimit)
            AOMExtraOptions(.volumeLimit) {
                AOMVolumeCapRow(title: "After waking, at most", symbol: "powersleep", isOnKey: VolumeLimit.wakeKey, percentKey: VolumeLimit.wakePercentKey,
                                usual: VolumeLimit.usualWakePercent)
                AOMVolumeCapRow(title: "When headphones go away, at most", symbol: "headphones", isOnKey: VolumeLimit.unplugKey,
                                percentKey: VolumeLimit.unplugPercentKey, usual: VolumeLimit.usualUnplugPercent)
                AOMStoredToggleRow("On every output", detail: "Off, only the Mac’s own speakers are lowered", symbol: "hifispeaker.2", key: VolumeLimit.everyOutputKey, usual: false)
            }
            if #available(macOS 14.2, *) {
                AOMExtraSwitchRow(.duckMusic, help: "Listens to how loud the other apps are, for as long as music plays beside them; nothing is recorded. Music and Spotify change their own volume, which works for a HomePod too; other apps go down in AOM’s mixer. A volume you change meanwhile stays.")
                AOMExtraOptions(.duckMusic) {
                    AOMDuckWayRow()
                    AOMExtraAppsRow("Music apps", empty: "Music and Spotify, and no others", list: DuckMusic.musicApps)
                    AOMExtraAppsRow("Not for the sound of", empty: "Any app lowers music", list: DuckMusic.ignored)
                }
            } else {
                AOMSettingRow(AOMExtra.duckMusic.title, detail: "Needs macOS 14.2 or later", symbol: AOMExtra.duckMusic.symbol) { EmptyView() }
            }
        }
        AOMModuleSection("Music App", help: "Without a key or earphones that explain it, Music was opened by you and opens as usual.") {
            AOMExtraSwitchRow(.musicGuard)
            AOMExtraAccessNotice(.musicGuard)
            AOMExtraOptions(.musicGuard) {
                AOMStoredToggleRow("Keep Music closed always", detail: "Hold ⇧ while opening it to let it open", symbol: "lock", key: MusicGuard.alwaysKey, usual: false)
                AOMSettingRow("Open instead", symbol: "arrow.up.forward.app", indent: true) {
                    AOMAppField("", none: "Nothing", bundleID: Binding(get: { instead }, set: {
                        instead = $0
                        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
                    }))
                }
            }
        }
    }
}

/// How far music goes down, or that it pauses.
struct AOMDuckWayRow: View {
    @AppStorage(DuckMusic.pausesKey) private var pauses = false
    @AppStorage(DuckMusic.levelKey) private var level = DuckMusic.usualLevel

    var body: some View {
        AOMSettingRow("Music meanwhile", detail: pauses ? "Music and Spotify pause; other apps go to \(Int(level.rounded()))%" : nil, symbol: "speaker.wave.1", indent: true) {
            AOMPopUp("Music meanwhile", selection: Binding(get: { pauses ? -1 : Int(level.rounded()) }, set: { new in
                pauses = new < 0
                if new >= 0 { level = Double(new) }
                NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
            })) {
                ForEach([10, 25, 40, 50], id: \.self) { Text("At \($0)%").tag($0) }
                Divider()
                Text("Paused").tag(-1)
            }
            .labelsHidden()
        }
    }
}

/// A limit in percent, or none.
struct AOMVolumeCapRow: View {
    let title: String
    let symbol: String
    let percentKey: String
    @AppStorage private var isOn: Bool
    @AppStorage private var percent: Double

    init(title: String, symbol: String, isOnKey: String, percentKey: String, usual: Double) {
        self.title = title
        self.symbol = symbol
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
        AOMSettingRow(title, symbol: symbol, indent: true) {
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
