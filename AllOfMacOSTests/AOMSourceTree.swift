import Foundation

/// Walk both product source roots. The independent AOMTextProcessing target
/// is nested under AOMCore, so it is still visited exactly once.
enum AOMSourceTree {
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let modules = ["AllOfMacOS", "AOMCore"].map { repository.appendingPathComponent($0) }

    /// Every Swift file under `folder` ("" for everything, or "Views") of both roots.
    static func swiftFiles(under folder: String = "") -> [URL] {
        modules.flatMap { module -> [URL] in
            let base = folder.isEmpty ? module : module.appendingPathComponent(folder)
            return FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        }
    }
}
