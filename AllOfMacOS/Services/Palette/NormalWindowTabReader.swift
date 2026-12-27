import AOMCore
import AppKit
import CoreServices

/// 9.8: tabs of windows that are surely not private. A window's mode is asked
/// before anything in it.
enum NormalWindowTabReader {
    struct Read: Equatable, Sendable {
        var tabs: [OpenTab] = []
        /// Normal windows read whole.
        var windows = 0
        /// Windows whose tabs couldn't be read; private ones aren't counted.
        var failedWindows = 0
        /// Words for the person: "Chrome: allow AOM in System Settings › …".
        var problems: [String] = []
        /// macOS refused control of a browser.
        var isRefused = false
    }

    enum Shown: Equatable, Sendable {
        case shown
        /// Moved, closed or on another page now: read again.
        case changed
        case failed(String)
    }

    /// The names of the running browsers that can be read this way.
    private struct Session {
        let browser: PaletteBrowserTabs.Browser
        let pid: pid_t
        let launched: TimeInterval
        var id: String { "\(pid):\(launched)" }
    }

    @MainActor private static func sessions() -> [Session] {
        PaletteBrowserTabs.browsers.compactMap { browser -> Session? in
            guard !browser.isSafari else { return nil }
            let live = NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID)
                .filter { !$0.isTerminated }
            guard live.count == 1, let app = live.first, let date = app.launchDate else { return nil }
            return Session(browser: browser, pid: app.processIdentifier, launched: date.timeIntervalSince1970)
        }
    }

    @MainActor static func running() -> [String] { sessions().map { $0.browser.name } }

    static func read() async -> Read {
        var result = Read()
        for session in await sessions() {
            guard !Task.isCancelled else { return Read() }
            let browser = session.browser
            switch await query(session, operation: "read") {
            case .success(let response):
                guard response.status == "ok" else {
                    result.problems.append("\(browser.name): read again")
                    continue
                }
                let part = response.read(browser: browser, session: session.id)
                result.tabs += part.tabs
                result.windows += part.windows
                result.failedWindows += part.failedWindows
                if part.failedWindows > 0 {
                    result.problems.append("\(browser.name): couldn't read \(part.failedWindows) window(s)")
                }
            case .failure(let failure):
                result.isRefused = result.isRefused || failure == .permission
                result.problems.append("\(browser.name): \(failure.message)")
            }
        }
        return result
    }

    static func show(_ tab: OpenTab) async -> Shown {
        guard QuoteFormatter.isAddress(tab.url),
              let session = await sessions().first(where: { $0.browser.bundleID == tab.browserID && $0.id == tab.session })
        else { return .changed }
        switch await query(session, operation: "show", tab: tab) {
        case .success(let answer): return answer.status == "shown" ? .shown : .changed
        case .failure(let failure): return .failed(failure.message)
        }
    }

    static func active(in bundleID: String) async -> OpenTab? {
        guard let session = await sessions().first(where: { $0.browser.bundleID == bundleID }),
              await isFront(session),
              case .success(let response) = await query(session, operation: "active"),
              response.status == "ok", response.windows.count == 1,
              await isFront(session) else { return nil }
        let result = response.read(browser: session.browser, session: session.id)
        return result.tabs.count == 1 ? result.tabs.first : nil
    }

    @MainActor private static func isFront(_ session: Session) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == session.pid
    }

    struct Response: Decodable {
        struct Window: Decodable {
            var mode: String
            var id: String
            var number: Int
            var ids: [String]
            var titles: [String]
            var urls: [String]
            var first: Int
        }
        var status: String
        var windows: [Window]
        var failed: Int

        func read(browser: PaletteBrowserTabs.Browser, session: String) -> Read {
            var result = Read()
            result.failedWindows = failed
            for w in windows {
                guard w.mode == "normal", !w.id.isEmpty, w.number > 0, w.first > 0,
                      w.ids.count == w.titles.count, w.ids.count == w.urls.count,
                      Set(w.ids).count == w.ids.count, !w.ids.contains("") else {
                    result.failedWindows += 1
                    continue
                }
                result.windows += 1
                for i in w.ids.indices where QuoteFormatter.isAddress(w.urls[i]) {
                    let title = w.titles[i]
                    let safeTitle = title.isEmpty || title.contains(w.urls[i]) ? (URL(string: w.urls[i])?.host ?? browser.name) : title
                    result.tabs.append(OpenTab(browserID: browser.bundleID, browser: browser.name, session: session,
                                               windowID: w.id, tabID: w.ids[i], window: w.number, index: w.first + i,
                                               title: safeTitle, url: w.urls[i]))
                }
            }
            return result
        }
    }

    private enum Failure: Error {
        case permission, timeout, failed
        var message: String {
            switch self {
            case .permission: "allow AOM in System Settings › Privacy & Security › Automation"
            case .timeout: "the browser didn't answer"
            case .failed: "couldn't read the browser"
            }
        }
    }

    private static func query(_ session: Session, operation: String, tab: OpenTab? = nil) async -> Result<Response, Failure> {
        guard !Task.isCancelled else { return .failure(.failed) }
        let target = NSAppleEventDescriptor(bundleIdentifier: session.browser.bundleID)
        guard let descriptor = target.aeDesc else { return .failure(.failed) }
        let permission = AEDeterminePermissionToAutomateTarget(descriptor, AEEventClass(typeWildCard),
                                                              AEEventID(typeWildCard), operation == "read")
        guard permission == noErr else { return .failure(permission == OSStatus(procNotFound) ? .failed : .permission) }
        guard !Task.isCancelled else { return .failure(.failed) }
        let args: [String: Any] = ["bundle": session.browser.bundleID, "pid": session.pid, "start": session.launched,
                                   "action": operation, "arc": session.browser.isArc, "window": tab?.windowID ?? "",
                                   "tab": tab?.tabID ?? "", "url": tab?.url ?? "", "index": tab?.index ?? 0,
                                   "number": tab?.window ?? 0]
        guard let encoded = try? JSONSerialization.data(withJSONObject: args) else { return .failure(.failed) }
        // Keep the address out of process arguments and diagnostics.
        let input = Data(("const request = " + String(decoding: encoded, as: UTF8.self) + ";\n" + script).utf8)
        let result = await AOMProcessRunner.run("/usr/bin/osascript", ["-l", "JavaScript", "-"],
                                                timeout: operation == "active" ? 2 : 10, input: input)
        if result.timedOut { return .failure(.timeout) }
        guard result.succeeded, !Task.isCancelled,
              let response = try? JSONDecoder().decode(Response.self, from: Data(result.stdoutText.utf8)) else {
            return .failure(result.stderrText.contains("-1743") ? .permission : .failed)
        }
        if response.status == "refused" { return .failure(.permission) }
        return .success(response)
    }

    static let script = """
    ObjC.import('AppKit');
    function runQuery(q) {
      const answer = {status: "changed", windows: [], failed: 0};
      function sameRun() {
        const proc = $.NSRunningApplication.runningApplicationWithProcessIdentifier(q.pid);
        return proc && !proc.isTerminated && ObjC.unwrap(proc.bundleIdentifier) === q.bundle &&
          Math.abs(proc.launchDate.timeIntervalSince1970 - q.start) < 0.001;
      }
      function id(value) {
        if (value == null || !String(value)) throw Error();
        return String(value);
      }
      if (!sameRun()) return answer;
      const app = Application(q.bundle);
      if (!app.running() || !sameRun()) return answer;
      const all = app.windows();
      const reading = q.action === "read";
      const active = q.action === "active";
      for (let i = 0; i < all.length; ++i) {
        if (active && i > 0) break;
        const w = all[i];
        try {
          const mode = w.mode();
          if (mode === "incognito" || mode === "private") continue;
          if (mode !== "normal") { answer.failed++; continue; }
          const wid = id(w.id());
          if (active) {
            const n = w.activeTabIndex();
            const t = w.activeTab();
            const tid = id(t.id());
            const title = t.title(), url = t.url();
            if (w.mode() !== "normal" || id(w.activeTab().id()) !== tid || w.activeTabIndex() !== n ||
                w.activeTab().url() !== url || !app.frontmost()) return answer;
            answer.windows.push({mode, id:wid, number:i+1, first:n, ids:[tid], titles:[title], urls:[url]});
          } else if (reading) {
            const ids = w.tabs.id().map(id);
            const titles = w.tabs.title(), urls = w.tabs.url();
            if (w.mode() !== "normal" || wid !== id(w.id()) ||
                JSON.stringify(ids) !== JSON.stringify(w.tabs.id().map(id)) ||
                titles.length !== ids.length || urls.length !== ids.length ||
                titles.concat(urls).some(x => typeof x !== 'string')) { answer.failed++; continue; }
            answer.windows.push({mode, id:wid, number:i+1, first:1, ids, titles, urls});
          } else if (wid === q.window) {
            const ids = w.tabs.id().map(id), k = ids.indexOf(q.tab);
            if (i+1 !== q.number || k < 0 || k+1 !== q.index || ids.lastIndexOf(q.tab) !== k ||
                !sameRun() || w.mode() !== "normal" || id(w.id()) !== q.window ||
                id(w.tabs[k].id()) !== q.tab || w.tabs[k].url() !== q.url) return answer;
            if (q.arc) w.tabs[k].select();
            else { w.activeTabIndex = k+1; w.index = 1; }
            if (!sameRun() || w.mode() !== "normal" || id(w.activeTab().id()) !== q.tab ||
                w.activeTab().url() !== q.url) return answer;
            app.activate();
            answer.status = "shown";
            return answer;
          }
        } catch (e) {
          if (e.errorNumber === -1743) { answer.status = "refused"; return answer; }
          if (!reading) return answer;
          answer.failed++;
        }
      }
      if ((active || reading) && sameRun()) answer.status = "ok";
      return answer;
    }
    JSON.stringify(runQuery(request));
    """
}
