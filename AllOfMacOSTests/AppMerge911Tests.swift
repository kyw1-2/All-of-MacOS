import XCTest
@testable import AllOfMacOS

final class AppMerge911Tests: XCTestCase {
    typealias App = PaletteApplications.App

    private func previous(_ installed: [App], running: [URL], known: Set<String>) -> [App] {
        var known = known
        var extra: [App] = []
        for url in running where url.pathExtension == "app" {
            let path = url.standardizedFileURL.path
            // The system's own apps are listed from /System/Applications; an
            // app inside another app's bundle is that app's helper.
            guard !path.hasPrefix("/System/"), !PaletteApplications.isInsideAnotherBundle(path), known.insert(path).inserted else { continue }
            extra.append(App(name: url.deletingPathExtension().lastPathComponent, url: url))
        }
        return extra.isEmpty ? installed : installed + extra
    }

    func testKnownPathsHelpersAndExternalCopies() {
        func app(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }
        let installed = (0..<300).map { App(name: "Item \($0)", url: app("/Applications/Item \($0).app")) }
        var known = Set(installed.map { $0.url.standardizedFileURL.path })
        known.insert("/Volumes/Work/Already.app")
        let extra = ["/Applications/Tool.APP/Contents/Other.app", "/Volumes/Work/Already.app",
                     "/Volumes/Work/Other.app", "/Volumes/Work/Other.app", "/System/Library/Finder.app",
                     "/Applications/업무/메모.app", "/usr/libexec/helper"].map(app)
        let running = installed.prefix(40).map(\.url) + extra
        for input in [[], extra, running, Array(running.reversed())] {
            XCTAssertEqual(previous(installed, running: input, known: known),
                           PaletteApplications.merged(installed, running: input, known: known))
        }
        Speed99.compare("launcher-app-merge-47", before: { self.previous(installed, running: running, known: known) },
                        after: { PaletteApplications.merged(installed, running: running, known: known) })
    }
}
