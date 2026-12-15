import AppKit
import UniformTypeIdentifiers

/// Explicitly stages attachments before handing their local paths to the main
/// application. Provider URLs can expire as soon as this request completes.
final class ShareViewController: NSViewController {
    private let status = NSTextField(labelWithString: "Open shared images in All of MacOS")
    private var busy = false
    /// 7.35 (P2-01): the preparation in progress, so Cancel stops it.
    private var work: Task<Void, Never>?
    private var pending: AOMSharedImageStaging.Request?

    override func loadView() {
        let annotate = NSButton(title: "Annotate", target: self, action: #selector(annotateImages))
        let pin = NSButton(title: "Pin to Screen", target: self, action: #selector(pinImages))
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelRequest))
        let buttons = NSStackView(views: [cancel, pin, annotate])
        buttons.spacing = 12
        let stack = NSStackView(views: [status, buttons])
        stack.orientation = .vertical
        stack.spacing = 20
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        view = stack
        preferredContentSize = NSSize(width: 440, height: 130)
    }

    @objc private func annotateImages() { send(mode: "annotate") }
    @objc private func pinImages() { send(mode: "pin") }
    @objc private func cancelRequest() {
        // A provider may never complete its pending load.
        work?.cancel()
        pending?.cancel()
        pending = nil
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private func send(mode: String) {
        guard !busy else { return }
        busy = true
        status.stringValue = "Preparing images…"
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }.prefix(8)
        work = Task { @MainActor in
            defer { pending = nil }
            do {
                try Task.checkCancellation()
                guard !providers.isEmpty else { throw CocoaError(.fileReadUnsupportedScheme) }
                let batch = try AOMSharedImageStaging.Request()
                pending = batch
                for provider in providers {
                    try Task.checkCancellation()
                    let imageType = provider.registeredTypeIdentifiers.first {
                        UTType($0)?.conforms(to: .image) == true
                    }
                    var staged: URL?
                    var lastError: Error?
                    let types = (provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                        ? [UTType.fileURL.identifier] : []) + [imageType].compactMap { $0 }
                    for type in types {
                        do {
                            let item = try await load(provider, type: type)
                            try Task.checkCancellation()
                            if let file = try batch.stage(item) {
                                staged = file; break
                            }
                        } catch {
                            try Task.checkCancellation()
                            lastError = error
                        }
                    }
                    guard staged != nil else { throw lastError ?? CocoaError(.fileReadCorruptFile) }
                }
                try Task.checkCancellation()
                try batch.handOff { files in
                    var link = URLComponents()
                    link.scheme = "aom"
                    link.host = "share-images"
                    link.queryItems = [URLQueryItem(name: "mode", value: mode)]
                        + files.map { URLQueryItem(name: "file", value: $0.path) }
                    guard let url = link.url else { return false }
                    return NSWorkspace.shared.open(url)
                }
                extensionContext?.completeRequest(returningItems: nil)
            } catch {
                pending?.cancel()
                busy = false
                if !(error is CancellationError) {
                    status.stringValue = "Could not open images: \(error.localizedDescription)"
                }
            }
        }
    }

    private func load(_ provider: NSItemProvider, type: String) async throws -> NSSecureCoding {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, error in
                if let error { continuation.resume(throwing: error) }
                else if let item { continuation.resume(returning: item) }
                else { continuation.resume(throwing: CocoaError(.fileReadCorruptFile)) }
            }
        }
    }
}
