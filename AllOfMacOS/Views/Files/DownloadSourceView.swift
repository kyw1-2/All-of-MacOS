import AOMCore
import AppKit
import SwiftUI

@MainActor
enum DownloadSourceWindow {
    static func pick() {
        guard let file = AOMFileToolsLauncher.pick("Choose a downloaded file to check its recorded source.", contentTypes: [])?.first else { return }
        show(file)
    }

    static func show(_ file: URL) {
        let window = "download-source-" + UUID().uuidString
        AOMToolWindows.shared.show(window, title: "Download Source", size: NSSize(width: 590, height: 400),
                                   minSize: NSSize(width: 440, height: 300), autosave: "AOMDownloadSourceWindow") {
            DownloadSourceView(file: file)
        }
    }
}

private struct DownloadSourceView: View {
    let file: URL
    @State private var snapshot: DownloadSource.Snapshot?
    @State private var message = "Checking the file’s recorded source…"
    @State private var busy = false
    @State private var active = true
    @State private var pending: DownloadSource.Candidate?
    @State private var confirmsFull = false

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text(file.lastPathComponent).aomText(AOMFont.section, AOMColor.text)
            Text("These addresses were recorded with the file. They are not proof of its origin. No websites are checked.").aomText(AOMFont.callout, AOMColor.textGuide)
            if let snapshot, !snapshot.candidates.isEmpty {
                Text("Recorded URLs").aomText(AOMFont.headline, AOMColor.text)
                ScrollView {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) {
                        ForEach(snapshot.candidates, id: \.self) { candidate in
                            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                                Text(candidate.address.absoluteString).textSelection(.enabled).aomText(AOMFont.body, AOMColor.text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if candidate.cleaned {
                                    Text("Cleaned address; credentials, query or fragment may have been left out.").aomText(AOMFont.caption, AOMColor.textGuide)
                                }
                                HStack {
                                    Button("Copy") { perform(candidate, full: false, open: false) }
                                    Button("Open in Browser") { perform(candidate, full: false, open: true) }
                                    if candidate.withQuery != nil {
                                        Button("Copy Full Address…") { pending = candidate; confirmsFull = true }
                                    }
                                }.disabled(busy)
                            }
                            Divider()
                        }
                    }
                }
                Text("The address itself may contain private identifiers. Share it only when intended.").aomText(AOMFont.caption, AOMColor.textGuide)
            }
            Text(message).aomText(AOMFont.callout, AOMColor.textGuide)
            Spacer(minLength: 0)
        }
        .padding(AOMSpace.x4)
        .task {
            active = true
            let file = self.file
            let result = await Task.detached(priority: .utility) { Result { try DownloadSource.read(file) } }.value
            guard !Task.isCancelled, active else { return }
            switch result {
            case .success(let found):
                snapshot = found
                message = found.candidates.isEmpty ? "No web source was recorded with this file." : ""
            case .failure(let error): message = error.localizedDescription
            }
        }
        .onDisappear { active = false; snapshot = nil; pending = nil }
        .alert("Include the query and fragment?", isPresented: $confirmsFull) {
            Button("Cancel", role: .cancel) { pending = nil }
            Button("Copy Full Address") {
                if let pending { perform(pending, full: true, open: false) }
                pending = nil
            }
        } message: {
            Text("These parts can include access tokens or private information. Only copy them if you need the original address. Username and password are never included.")
        }
    }

    private func perform(_ candidate: DownloadSource.Candidate, full: Bool, open: Bool) {
        guard let snapshot, !busy else { return }
        busy = true
        let clipboard = NSPasteboard.general.changeCount
        Task {
            let matches = await Task.detached(priority: .utility) { snapshot.stillMatches() }.value
            guard active else { return }
            busy = false
            guard matches else { self.snapshot = nil; message = "The file or its source changed. Open Download Source again."; return }
            let url = full ? candidate.withQuery ?? candidate.address : candidate.address
            if open {
                // Open only in a browser, intentionally without the router's
                // short-link resolver or desktop-app deep links.
                let router = PaletteLinkRouter.shared
                let target = PaletteLinkRouter.destination(for: url, settings: router.settings)
                let preferred = target.isApp ? (router.currentBrowserBundleID ?? router.settings.fallbackBrowserBundleID) : target.bundleID
                let app = AOMApp.isOwn(preferred) ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: preferred)
                guard let app = app ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else { message = "No browser was available. Copy the address instead."; return }
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                    DispatchQueue.main.async {
                        if active { message = error == nil ? "Address handed to the browser." : "The browser could not open the address." }
                    }
                }
            } else if NSPasteboard.general.changeCount != clipboard {
                message = "The clipboard changed while checking. Copy again if you still want this address."
            } else {
                message = AOMPlainText.write(url.absoluteString) ? "Address copied." : "Couldn't copy the address."
            }
        }
    }
}
