import Foundation

/// 7.38: the app's Swift sources live in two modules — AllOfMacOS (windows,
/// panels, view models) and AOMCore (the layer under them). Checks that read
/// the sources walk both, so moving a file between them never hides it.
enum AOMSourceTree {
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let modules = ["AllOfMacOS", "AOMCore"].map { repository.appendingPathComponent($0) }

    /// Every Swift file under `folder` ("" for everything, or "Views") of both modules.
    static func swiftFiles(under folder: String = "") -> [URL] {
        modules.flatMap { module -> [URL] in
            let base = folder.isEmpty ? module : module.appendingPathComponent(folder)
            return FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        }
    }
}

/// 7.54.1: how a test reads one repository file — it was a private copy in
/// twenty-two test classes.
protocol AOMSourceReading {}

extension AOMSourceReading {
    func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }
}
