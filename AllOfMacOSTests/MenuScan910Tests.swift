import AppKit
import XCTest
@testable import AllOfMacOS

final class MenuScan910Tests: XCTestCase {
    private struct App {
        let processIdentifier: pid_t
        let bundleIdentifier: String?
        let localizedName: String?
        let activationPolicy: NSApplication.ActivationPolicy
    }

    private func reference(_ running: [App]) -> [AOMMenuShelfApp] {
        running.filter { $0.processIdentifier > 0 }
            .sorted { a, b in
                func rank(_ app: App) -> Int {
                    let id = app.bundleIdentifier ?? ""
                    // Gemini 7.9: macOS 27's MenuBarAgent hosts Battery, Sound, Control
                    // Center and the clock; read it first, before any deadline.
                    if id.hasPrefix("com.apple.MenuBarAgent") || id.hasPrefix("com.apple.controlcenter")
                        || id.hasPrefix("com.apple.systemuiserver") { return 0 }
                    return app.activationPolicy == .prohibited ? 2 : 1
                }
                return rank(a) != rank(b) ? rank(a) < rank(b) : (a.localizedName ?? "") < (b.localizedName ?? "")
            }
            .map { AOMMenuShelfApp(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier ?? "pid:\($0.processIdentifier)",
                                   name: $0.localizedName ?? $0.bundleIdentifier ?? "App") }
    }
    func testScanOrderIncludingUnnamedAndTiedApps() {
        var running: [App] = []
        for i in 0..<240 {
            let bundle: String? = i % 5 == 0 ? nil : "test.\(i)"
            let name: String? = i % 7 == 0 ? nil : "Name-\(i * 73 % 51)"
            running.append(App(processIdentifier: pid_t(i), bundleIdentifier: bundle, localizedName: name,
                               activationPolicy: i % 4 == 0 ? .prohibited : .regular))
        }
        for id in ["com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver"] {
            running.append(App(processIdentifier: pid_t(running.count), bundleIdentifier: id, localizedName: nil, activationPolicy: .prohibited))
        }
        func ordered() -> [AOMMenuShelfApp] {
            AOMMenuShelfPolicy.orderApps(running, pid: { $0.processIdentifier }, bundle: { $0.bundleIdentifier },
                                         name: { $0.localizedName }, prohibited: { $0.activationPolicy == .prohibited })
        }
        let old = reference(running), next = ordered()
        XCTAssertEqual(old.map(\.pid), next.map(\.pid))
        XCTAssertEqual(old.map(\.bundleID), next.map(\.bundleID))
        XCTAssertEqual(old.map(\.name), next.map(\.name))
        Speed99.compare("menu-pre-AX-243", before: { self.reference(running).map(\.pid) },
                        after: { ordered().map(\.pid) })
    }
}
