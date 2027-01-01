import AOMCore
import Foundation
import Darwin
import AppKit
import PDFKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import AVFoundation

/// Why a system tool did not do what its tile says. Until 3.3.1 Flush DNS
/// ignored the exit status of its commands and Empty Trash dropped every
/// per-item error, so both could announce success after doing nothing
/// (audit 2026-10-28 F09).
enum SystemToolError: LocalizedError, Equatable {
    /// A helper command ran and exited unsuccessfully.
    case commandFailed(command: String, status: Int32, message: String)
    /// macOS keeps AOM out of the Trash folder (Full Disk Access).
    case trashNotReadable
    /// A Finder preference could not be written.
    case finderSettingNotSaved(String)
    /// Finder didn't quit, so it goes on with the setting it had.
    case finderNotRestarted
    /// A Dock, screenshot or global preference could not be written.
    case settingNotSaved(String)
    /// The tool needs input it didn't get (an empty clipboard, a bad port).
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .commandFailed(let command, let status, let message):
            let detail = message.isEmpty ? "" : ": \(message)"
            return "\(command) failed (exit status \(status))\(detail)"
        case .trashNotReadable:
            return "macOS doesn't let All of MacOS read the Trash. Turn on All of MacOS in System Settings › Privacy & Security › Full Disk Access, or empty the Trash in Finder."
        case .finderSettingNotSaved(let key):
            return "Finder's \(key) setting could not be changed, so nothing was toggled."
        case .finderNotRestarted:
            return "The setting is saved, but Finder is busy and didn't restart. It shows the change once Finder starts again."
        case .settingNotSaved(let key):
            return "The \(key) setting could not be changed, so nothing was changed."
        case .invalidInput(let message):
            return message
        }
    }

    /// macOS refused the command for lack of privileges (restarting the
    /// system DNS resolver needs an administrator). Run by anyone but root,
    /// `killall` only looks at the caller's own processes, so for
    /// mDNSResponder it answers "No matching processes belonging to you were
    /// found" (exit 1) rather than a permission error.
    var needsAdministrator: Bool {
        guard case .commandFailed(_, _, let message) = self else { return false }
        let text = message.lowercased()
        return text.contains("not permitted") || text.contains("permission denied")
            || text.contains("no matching processes belonging to you")
    }
}

/// System maintenance and file utility suite replicating MacMagic 2.0 features inside AOM.
final class MacMagicSystemToolService {
    static let shared = MacMagicSystemToolService()

    struct LockingProcess: Identifiable, Equatable {
        var id: String { "\(pid):\(command)" }
        let command: String
        let pid: pid_t
        let user: String
        let fileDescriptor: String
    }

    /// One helper command a tool runs.
    struct ToolCommand: Equatable {
        let path: String
        let arguments: [String]
        var name: String { URL(fileURLWithPath: path).lastPathComponent }
    }

    /// What Empty Trash actually did.
    struct TrashResult: Equatable {
        var deleted = 0
        /// "name: reason" for every item that could not be deleted.
        var failures: [String] = []
        var succeeded: Bool { failures.isEmpty }

        /// The message for the user; never "emptied" when anything was left.
        var summary: String {
            if failures.isEmpty {
                return deleted == 0 ? "Trash was already empty" : "Trash emptied (\(deleted) item\(deleted == 1 ? "" : "s"))"
            }
            let kept = failures.count
            return "Deleted \(deleted) item\(deleted == 1 ? "" : "s"); \(kept) could not be deleted: "
                + failures.prefix(3).joined(separator: "; ") + (kept > 3 ? "; …" : "")
        }
    }

    init() {}

    // MARK: - Finder Tweaks

    /// Reads a Finder boolean the way Finder does: a missing key means
    /// `fallback`. `bool(forKey:) ?? fallback` never reaches the fallback,
    /// because UserDefaults answers false for a missing key — so the first
    /// Desktop Icons toggle on a Mac with the default setting wrote true and
    /// changed nothing (audit 2026-10-28 F10).
    static func finderFlag(_ key: String, in defaults: UserDefaults?, default fallback: Bool) -> Bool {
        guard let defaults, defaults.object(forKey: key) != nil else { return fallback }
        return defaults.bool(forKey: key)
    }

    /// The state the Desktop Icons tool switches to: Finder draws desktop
    /// icons unless `CreateDesktop` is false.
    static func nextDesktopIconsState(in defaults: UserDefaults?) -> Bool {
        !finderFlag("CreateDesktop", in: defaults, default: true)
    }

    /// Toggles visibility of hidden files in Finder and restarts Finder to apply.
    /// Returns the new state; throws when the setting could not be written.
    @discardableResult
    func toggleHiddenFiles() async throws -> Bool {
        let key = "AppleShowAllFiles"
        let next = !Self.finderFlag(key, in: UserDefaults(suiteName: "com.apple.finder"), default: false)
        try writeFinderFlag(key, next)
        guard await restartFinder() else { throw SystemToolError.finderNotRestarted }
        return next
    }

    /// Toggles desktop icons on macOS and restarts Finder. Returns the new
    /// state; throws when the setting could not be written.
    @discardableResult
    func toggleDesktopIcons() async throws -> Bool {
        let next = Self.nextDesktopIconsState(in: UserDefaults(suiteName: "com.apple.finder"))
        try writeFinderFlag("CreateDesktop", next)
        guard await restartFinder() else { throw SystemToolError.finderNotRestarted }
        return next
    }

    /// Writes a Finder boolean through cfprefsd (the mechanism the capture
    /// menu's Hide Desktop Icons uses) and reports a failed synchronise
    /// instead of claiming the new state.
    private func writeFinderFlag(_ key: String, _ value: Bool) throws {
        let domain = "com.apple.finder" as CFString
        CFPreferencesSetAppValue(key as CFString, value as CFBoolean, domain)
        guard CFPreferencesAppSynchronize(domain) else { throw SystemToolError.finderSettingNotSaved(key) }
    }

    /// Runs a helper to completion and returns its exit status and standard
    /// error (standard output is discarded).
    static func run(_ command: ToolCommand) throws -> (status: Int32, message: String) {
        // 7.27: the shared runner, with a time limit.
        let result = AOMProcessRunner.run(command.path, command.arguments, timeout: 300, outputLimit: 1 << 20)
        if let launchError = result.launchError {
            throw SystemToolError.commandFailed(command: URL(fileURLWithPath: command.path).lastPathComponent,
                                                status: -1, message: launchError)
        }
        let message = result.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        return (result.timedOut ? -1 : result.status, result.timedOut ? "Stopped after 300 seconds. " + message : message)
    }

    /// Restarts the Finder process cleanly. False while Finder is still
    /// running after eight seconds (it is copying, or asks something).
    ///
    /// 9.3.1: it was given 0.3 s. One that took longer still counted as
    /// running, so it wasn't opened again, and macOS doesn't start a Finder
    /// that was asked to quit: the desktop and its icons were gone.
    @discardableResult
    func restartFinder() async -> Bool {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == "com.apple.finder" }
        for app in apps {
            app.askToQuit()
        }
        if await Self.openFinder(after: apps, seconds: 8) { return true }
        // It may still quit when it is done.
        Task.detached { _ = await Self.openFinder(after: apps, seconds: 600) }
        return false
    }

    /// Opens Finder once `apps` have quit, unless it is there again already.
    private static func openFinder(after apps: [NSRunningApplication], seconds: Int) async -> Bool {
        var waits = seconds * 5
        while apps.contains(where: { !$0.isTerminated }), waits > 0 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            waits -= 1
        }
        guard apps.allSatisfy(\.isTerminated) else { return false }
        // 7.27: the current API (launchApplication(withBundleIdentifier:) is deprecated).
        if !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.apple.finder" && !$0.isTerminated }),
           let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: finder, configuration: configuration)
        }
        return true
    }

    // MARK: - System Network & DNS

    static let dnsFlushCommands = [
        ToolCommand(path: "/usr/bin/dscacheutil", arguments: ["-flushcache"]),
        ToolCommand(path: "/usr/bin/killall", arguments: ["-HUP", "mDNSResponder"])
    ]

    /// Flushes macOS local DNS resolver cache and sends HUP to mDNSResponder.
    /// Every step must exit 0; the first one that does not is thrown with its
    /// exit status and standard error. AOM runs as the user, not root, so
    /// `killall` cannot signal mDNSResponder (even for an administrator
    /// account); `needsAdministrator` then tells the caller to offer
    /// `flushDNSCacheAsAdministrator()` instead of announcing success.
    func flushDNSCache(commands: [ToolCommand] = MacMagicSystemToolService.dnsFlushCommands) async throws {
        for command in commands {
            let result = try Self.run(command)
            guard result.status == 0 else {
                throw SystemToolError.commandFailed(command: command.name, status: result.status, message: result.message)
            }
        }
    }

    enum AdministratorResult: Equatable { case done, cancelled, failed(String) }

    /// The same flush with an administrator password, through the standard
    /// macOS authorization prompt. Only ever started by the user.
    func flushDNSCacheAsAdministrator() async -> AdministratorResult {
        await SystemToolsCommand.runAsAdministrator(Self.dnsFlushCommands, wish: "flush the DNS cache")
    }

    // MARK: - File Maintenance & Attributes

    /// Identifies all processes currently locking or holding open file descriptors for a target path.
    func findProcessesLockingFile(at url: URL) async throws -> [LockingProcess] {
        // 7.27: lsof's field output (-F), so a command with spaces ("Google
        // Chrome Helper") parses, through the shared runner (stderr drained,
        // a time limit) instead of a blocking wait on the async pool.
        let result = await AOMProcessRunner.run("/usr/sbin/lsof", ["-F", "pcLf", "--", url.path], timeout: 20)
        if let launchError = result.launchError {
            throw SystemToolError.commandFailed(command: "lsof", status: -1, message: launchError)
        }
        // Not "nothing has it open": it wasn't finished looking.
        if result.timedOut {
            throw SystemToolError.commandFailed(command: "lsof", status: result.status, message: "It took longer than 20 seconds.")
        }
        return Self.parseLsofFields(result.stdoutText)
    }

    /// Pure: `lsof -F pcLf` output (one field per line: p pid, c command,
    /// L login, f descriptor) as one entry per open descriptor.
    static func parseLsofFields(_ text: String) -> [LockingProcess] {
        var results: [LockingProcess] = []
        var pid: pid_t?
        var command = "", user = ""
        for line in text.split(whereSeparator: \.isNewline) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": pid = pid_t(value); command = ""; user = ""
            case "c": command = value
            case "L": user = value
            case "f":
                if let pid { results.append(LockingProcess(command: command, pid: pid, user: user, fileDescriptor: value)) }
            default: continue
            }
        }
        return results
    }

    // MARK: - PDF Tools

    /// Merges in name order. 7.2.2 (audit B05): a PDF that can't be read or
    /// is locked is no longer dropped silently — its name is returned so the
    /// result says so, and nothing is written when none could be read.
    @discardableResult
    func combinePDFs(urls: [URL], to destination: URL) throws -> [String] {
        let slot = AOMFileSlot(destination)
        let merged = PDFDocument()
        var index = 0
        var skipped: [String] = []
        for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else {
                skipped.append(url.lastPathComponent)
                continue
            }
            for page in 0..<document.pageCount {
                guard let page = document.page(at: page) else { continue }
                merged.insert(page, at: index)
                index += 1
            }
        }
        guard merged.pageCount > 0 else { throw SystemToolError.invalidInput("None of the PDFs could be read (\(skipped.joined(separator: ", ")))") }
        try PDFTools.write(merged, over: slot) { PDFDocument(url: $0)?.pageCount == index }
        return skipped
    }

    /// 7.2.2 (audit N02, B04): two ways to make a PDF smaller.
    enum PDFCompression: String, CaseIterable, Identifiable {
        /// Text, links and vector drawings stay; only the images inside are
        /// recompressed as JPEG at screen resolution.
        case keepText
        /// Every page becomes one JPEG image (MacMagic's compresspdfs): the
        /// smallest for scans, but the text can no longer be selected or searched.
        case pagesAsImages

        var title: String { self == .keepText ? "Keep Text" : "Pages as Images" }
        var detail: String {
            self == .keepText ? "Text stays selectable; images are recompressed."
                              : "Each page becomes a picture; text can't be selected or searched."
        }
    }

    func compressPDF(url: URL, to destination: URL, mode: PDFCompression = .keepText, quality: Double = 0.65, dpi: Double = 150) throws {
        guard let source = PDFDocument(url: url) else { throw CocoaError(.fileReadUnknown) }
        guard !source.isLocked else { throw SystemToolError.invalidInput("The PDF is password-protected. Remove the password first.") }
        switch mode {
        case .keepText:
            let options: [PDFDocumentWriteOption: Any] = [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]
            guard source.write(to: destination, withOptions: options) else { throw CocoaError(.fileWriteUnknown) }
        case .pagesAsImages:
            let output = PDFDocument()
            for index in 0..<source.pageCount {
                // 7.27: one pool per page (a 100-page PDF piled up every
                // page's bitmaps until the end), and the page is drawn into a
                // bitmap and encoded once, not through a TIFF round trip.
                try autoreleasepool {
                    guard let page = source.page(at: index) else { return }
                    // 150 dpi (7.2.1 drew at 72 dpi, which blurred small text).
                    let bounds = page.bounds(for: .mediaBox).size
                    let scale = min(dpi / 72.0, 4_000 / max(bounds.width, bounds.height, 1))
                    // Upright (the page's rotation applied), white behind, as PDFTools renders.
                    let dpi = max(1, Int((72 * scale).rounded()))
                    let data = NSMutableData()
                    guard let rendered = PDFTools.render(page, dpi: dpi),
                          let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    CGImageDestinationAddImage(destination, rendered, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                    guard CGImageDestinationFinalize(destination), let image = NSImage(data: data as Data) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    image.size = CGSize(width: CGFloat(rendered.width) * 72 / CGFloat(dpi),
                                        height: CGFloat(rendered.height) * 72 / CGFloat(dpi))
                    guard let pageImage = PDFPage(image: image) else { throw CocoaError(.fileWriteUnknown) }
                    output.insert(pageImage, at: output.pageCount)
                }
            }
            guard output.pageCount == source.pageCount else { throw CocoaError(.fileWriteUnknown) }
            guard output.write(to: destination) else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    /// Pure: "Report (compressed).pdf", then "(compressed 2)" … — never an
    /// existing file (7.2.1 overwrote "Report.compressed.pdf", audit B03).
    static func freeName(nextTo source: URL, suffix: String, ext: String = "pdf",
                         exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let folder = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let label = number == 1 ? suffix : "\(suffix) \(number)"
            let candidate = folder.appendingPathComponent("\(base) (\(label)).\(ext)")
            if !exists(candidate) { return candidate }
            number += 1
        }
    }

    // MARK: - Media Tools

    enum ImageFormat: String, CaseIterable { case png, jpeg, heic, webp }

    /// Converts an image file to another format, returning the new file URL.
    ///
    /// 7.3 (Codex 7.2.3 audit, reproduced; 7.2.1 B03): PNG, JPEG and HEIC
    /// were written straight to "Photo-png.png", replacing a file already
    /// there. Every format is now written to a hidden temporary file next
    /// to the image and then renamed to a free name with RENAME_EXCL
    /// ("Photo-png 2.png" when taken), so an existing file — or the result
    /// of a second conversion running at the same time — is never replaced.
    /// 9.2: the pixels are turned upright first, as in the media converter: a
    /// portrait photo came out on its side.
    func convertImage(url: URL, to format: ImageFormat, quality: Double = 0.85) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = MediaConverter.uprightImage(source) else {
            throw CocoaError(.fileReadUnknown)
        }
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let temporary = folder.appendingPathComponent(".aom-convert-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let preferredName: String
        let ext: String
        if format == .webp {
            guard let bytes = WebPEncoder.encode(image: image, quality: quality) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try bytes.write(to: temporary, options: .withoutOverwriting)
            preferredName = base
            ext = "webp"
        } else {
            let type: UTType
            switch format {
            case .png: type = .png
            case .jpeg: type = .jpeg
            case .heic: type = .heic
            case .webp: throw CocoaError(.fileWriteUnknown) // handled by the bundled encoder above
            }
            guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
            CGImageDestinationAddImage(destination, image, options as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            preferredName = "\(base)-\(format.rawValue)"
            ext = type.preferredFilenameExtension ?? format.rawValue
        }
        return try Self.commitExclusive(temporary, in: folder, base: preferredName, ext: ext, avoiding: url)
    }

    /// Renames a finished temporary file to "base.ext", "base 2.ext" … — the
    /// first name free at the moment of the rename (never `avoiding`, the source).
    static func commitExclusive(_ temporary: URL, in folder: URL, base: String, ext: String, avoiding source: URL? = nil) throws -> URL {
        for number in 1...999 {
            let name = number == 1 ? "\(base).\(ext)" : "\(base) \(number).\(ext)"
            let candidate = folder.appendingPathComponent(name)
            if let source, BatchRename.key(candidate) == BatchRename.key(source) { continue }
            if renamex_np(temporary.path, candidate.path, UInt32(RENAME_EXCL)) == 0 { return candidate }
            let code = errno
            // exFAT drives and SMB shares don't support RENAME_EXCL (ENOTSUP):
            // FileManager's move, which never replaces a file, to a name free now.
            if code == ENOTSUP || code == EXDEV {
                if FileManager.default.fileExists(atPath: candidate.path) { continue }
                do {
                    try FileManager.default.moveItem(at: temporary, to: candidate)
                    return candidate
                } catch where (error as NSError).code == NSFileWriteFileExistsError {
                    continue
                }
            }
            guard code == EEXIST else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                              userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Generates a QR code image for the text at the given scale.
    func generateQRCode(text: String, scale: CGFloat = 12) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    /// Converts a video to H.264 MP4 (or another preset) via AVAssetExportSession.
    ///
    /// 7.2.3 (audit B06): `export()` never throws, so a failed export was
    /// reported as converted. `export(to:as:)` throws on failure and
    /// cancellation; the export goes to a temporary file first, is checked
    /// for a video track, and only then takes the destination's place, so a
    /// failed or partial export leaves nothing behind (and an existing file
    /// the save panel agreed to replace is replaced, not left as it was).
    func convertVideo(url: URL, to destination: URL, preset: String = AVAssetExportPresetHighestQuality) async throws {
        try await convertVideo(url: url, over: AOMFileSlot(destination), preset: preset)
    }

    func convertVideo(url: URL, over slot: AOMFileSlot, preset: String) async throws {
        let destination = slot.url
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw CocoaError(.fileReadUnknown)
        }
        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: destination.deletingLastPathComponent(), create: true)
        defer { try? files.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent(destination.lastPathComponent)
        try await session.export(to: temporary, as: .mp4)
        try await Self.checkConvertedVideo(temporary)
        try Task.checkCancellation()
        try slot.publish(temporary)
    }

    /// A finished export is a non-empty file with a video track.
    static func checkConvertedVideo(_ url: URL) async throws {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "The export finished without writing a video."])
        }
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "The exported file has no video in it."])
        }
    }

    // MARK: - System Management

    /// The user's Caches folder (~/Library/Caches). 7.36: Free Up Space scans
    /// it read-only (`CleanupTools.caches`) and moves only what the user
    /// checks to the Trash; nothing here deletes a cache permanently.
    func diskCacheSize() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
    }

    // MARK: - File Management

    /// Empties the user Trash directory and reports what it deleted and what
    /// it could not (a locked item, an item owned by another user). Until
    /// 3.3.1 every per-item error was dropped, so "Trash emptied" could follow
    /// a run that deleted nothing. `trash` is injectable for tests.
    func forceEmptyTrash(at trash: URL? = nil) async throws -> TrashResult {
        let trashURL = trash ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        let parent = open(trashURL.deletingLastPathComponent().path, Self.trashFlags)
        guard parent >= 0 else { throw SystemToolError.trashNotReadable }
        defer { close(parent) }
        var home = stat()
        let root = openat(parent, trashURL.lastPathComponent, Self.trashFlags)
        guard root >= 0 else { throw SystemToolError.trashNotReadable }
        defer { close(root) }
        var info = stat()
        guard fstat(parent, &home) == 0, fstat(root, &info) == 0, home.st_dev == info.st_dev,
              let names = try? Self.trashNames(root) else { throw SystemToolError.trashNotReadable }
        var result = TrashResult()
        for (name, inode) in names {
            try Task.checkCancellation()
            do {
                try Self.removeTrashed(name, inode: inode, in: root, device: info.st_dev, depth: 0)
                // 9.3.1: Finder's own notes are no item of anybody's: an empty
                // Trash was "emptied (1 item)".
                if name != ".DS_Store" { result.deleted += 1 }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.failures.append("\(name): \(Self.reason(error))")
            }
        }
        return result
    }

    private static let trashFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    private static func trashNames(_ directory: Int32) throws -> [(String, ino_t)] {
        let copy = dup(directory)
        guard copy >= 0 else { throw POSIXError(.EMFILE) }
        guard let stream = fdopendir(copy) else {
            close(copy)
            throw POSIXError(.EIO)
        }
        defer { closedir(stream) }
        var names: [(String, ino_t)] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                guard errno == 0 else { throw POSIXError(.EIO) }
                return names
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: length + 1) { String(validatingUTF8: $0) }
            }
            guard let name else { throw POSIXError(.EILSEQ) }
            if name != ".", name != ".." { names.append((name, entry.pointee.d_ino)) }
        }
    }

    // Never descend through a substituted link or onto a volume mounted in Trash.
    private static func removeTrashed(_ name: String, inode: ino_t, in parent: Int32, device: dev_t, depth: Int) throws {
        try Task.checkCancellation()
        guard depth < 256 else { throw POSIXError(.ENAMETOOLONG) }
        var item = stat()
        guard fstatat(parent, name, &item, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard item.st_dev == device else { throw POSIXError(.EXDEV) }
        guard item.st_ino == inode else { throw POSIXError(.ESTALE) }
        let directory = item.st_mode & S_IFMT == S_IFDIR
        if directory {
            let child = openat(parent, name, trashFlags)
            guard child >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { close(child) }
            var opened = stat()
            guard fstat(child, &opened) == 0, opened.st_dev == device, opened.st_ino == item.st_ino else {
                throw POSIXError(.ESTALE)
            }
            for (leaf, id) in try trashNames(child) {
                try removeTrashed(leaf, inode: id, in: child, device: device, depth: depth + 1)
            }
        }
        var current = stat()
        guard fstatat(parent, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
              current.st_dev == device, current.st_ino == item.st_ino else { throw POSIXError(.ESTALE) }
        guard unlinkat(parent, name, directory ? AT_REMOVEDIR : 0) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// The POSIX reason behind a file error ("Operation not permitted"),
    /// which says more than Foundation's generic sentence.
    private static func reason(_ error: Error) -> String {
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        if let underlying, underlying.domain == NSPOSIXErrorDomain,
           let code = POSIXErrorCode(rawValue: Int32(underlying.code)) {
            return String(cString: strerror(code.rawValue))
        }
        return error.localizedDescription
    }
}
