import Foundation

extension PresetCodec.Failure: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .invalidFormat: return "The file is not an All of MacOS preset, or it is damaged."
        case .unsupportedVersion: return "This preset was made by a newer version of All of MacOS. Update the app, then import it again."
        case .duplicateID: return "The preset contains duplicate items and was not imported."
        case .incompleteDecode: return "Some automations in the preset could not be read, so nothing was imported."
        }
    }
}
