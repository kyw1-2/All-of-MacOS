import Foundation

/// 9.4 (U15): "Set App Volume" has the percent the mixer shows. A step from
/// before has a part of the gain, and sounds as it did.
extension ActionParameters {
    var appVolumePercent: Double? {
        get { levelPercent.map { volumeByEar == true ? $0 : (AOMVolumeScale.shown($0 / 100) * 100).rounded() } }
        set {
            levelPercent = newValue
            volumeByEar = true
        }
    }

    /// 0…4, as the mixer keeps it.
    var appVolumeGain: Double {
        let level = (levelPercent ?? 100) / 100
        return volumeByEar == true ? AOMVolumeScale.gain(shown: level) : AOMVolumeScale.clamped(level)
    }
}
