import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Vision

func say(_ s: String) { print("PROBE " + s); fflush(stdout) }
func attr(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func str(_ e: AXUIElement, _ a: String) -> String? { attr(e, a) as? String }
func kids(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func post(_ code: Int, _ flags: CGEventFlags = []) {
    let s = CGEventSource(stateID: .privateState)
    for down in [true, false] { let e = CGEvent(keyboardEventSource: s, virtualKey: CGKeyCode(code), keyDown: down)!; e.flags = flags; e.post(tap: .cgSessionEventTap) }
}
func find(_ e: AXUIElement, _ depth: Int, _ test: (AXUIElement) -> Bool) -> AXUIElement? {
    if test(e) { return e }
    guard depth > 0 else { return nil }
    for k in kids(e) { if let f = find(k, depth - 1, test) { return f } }
    return nil
}
func wait<T>(_ s: Double, _ f: () -> T?) -> T? { let end = Date().addingTimeInterval(s); repeat { if let v = f() { return v }; usleep(50_000) } while Date() < end; return f() }
func selected(_ e: AXUIElement, _ depth: Int, _ path: String) {
    if (attr(e, kAXSelectedAttribute) as? Bool) == true {
        var words: [String] = []
        func gather(_ x: AXUIElement, _ d: Int) { for a in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXFilenameAttribute] { if let s = str(x, a), !s.isEmpty { words.append(a + "=" + s) } }; if d > 0 { kids(x).forEach { gather($0, d - 1) } } }
        gather(e, 3); say("  selected \(path)/\(str(e, kAXRoleAttribute) ?? "?") id=\(str(e, kAXIdentifierAttribute) ?? "-") \(words)")
        return
    }
    guard depth > 0 else { return }
    for k in kids(e) { selected(k, depth - 1, path + "/" + (str(e, kAXRoleAttribute) ?? "?")) }
}

let containers: Set<String> = ["AXList", "AXOutline", "AXTable", "AXGrid"]
var asked = 0
func chosen(_ root: AXUIElement) -> [String] {
    var found: [String] = [], queue: [(AXUIElement, Int)] = [(root, 0)]; asked = 0
    while !queue.isEmpty, asked < 600 {
        let (e, d) = queue.removeFirst(); asked += 1
        let role = str(e, kAXRoleAttribute) ?? ""
        if containers.contains(role) {
            for a in [kAXSelectedChildrenAttribute, kAXSelectedRowsAttribute, "AXSelectedCells"] {
                guard let items = attr(e, a) as? [AXUIElement], !items.isEmpty else { continue }
                for item in items.prefix(3) {
                    var words: [String] = []
                    func gather(_ x: AXUIElement, _ depth: Int) { for n in ["AXFilename", kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] { if let s = str(x, n), !s.isEmpty { words.append("\(n)=\(s)") } }; if let u = attr(x, kAXURLAttribute) { words.append("path=\((u as! NSURL).filePathURL?.path ?? "nil")") }; words.append("\(str(x, kAXRoleAttribute) ?? "?").enabled=\((attr(x, kAXEnabledAttribute) as? Bool).map(String.init) ?? "nil")"); if depth > 0 { kids(x).prefix(12).forEach { gather($0, depth - 1) } } }
                    gather(item, 4); found.append("\(role).\(a) \(str(item, kAXRoleAttribute) ?? "?") \(words)")
                }
            }
            continue
        }
        if d < 12 { queue += kids(e).map { ($0, d + 1) } }
    }
    return found
}

enum FilesPath { static func key(_ p: String) -> String { URL(fileURLWithPath: p).standardizedFileURL.resolvingSymlinksInPath().path } }
enum FilesAX {
    static let timeout: Float = 0.25
    static func value(_ e: AXUIElement, _ a: String) -> CFTypeRef? { AXUIElementSetMessagingTimeout(e, timeout); return attr(e, a) }
    static func string(_ e: AXUIElement, _ a: String) -> String? { value(e, a) as? String }
    /// Role, subrole, identifier, title, role description and children in one
    /// round trip.
    public static func basics(_ element: AXUIElement) -> (role: String?, subrole: String?, identifier: String?,
                                                    title: String?, roleDescription: String?, children: [AXUIElement]) {
        AXUIElementSetMessagingTimeout(element, timeout)
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute, kAXTitleAttribute,
                     kAXRoleDescriptionAttribute, kAXChildrenAttribute] as CFArray
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
              let list = values as? [Any], list.count == 6 else {
            return (nil, nil, nil, nil, nil, [])
        }
        func text(_ index: Int) -> String? { list[index] as? String }
        return (text(0), text(1), text(2), text(3), text(4), list[5] as? [AXUIElement] ?? [])
    }

}
/// What is selected in a dialog, as Accessibility tells it.
struct FilesDialogSelection: Equatable {
    var path: String?
    var names: Set<String> = []

    /// Pure: `file` is among them. An item that tells its path is judged by it
    /// alone: another file may have the same name.
    static func holds(_ file: URL, in items: [FilesDialogSelection]) -> Bool {
        let key = FilesPath.key(file.path), name = file.lastPathComponent
        return items.contains { item in
            if let path = item.path { return FilesPath.key(path) == key }
            return item.names.contains(name)
        }
    }

    /// Icons, the list and the columns each keep their selection in a list of
    /// their own; a long folder is never walked through.
    static func read(in dialog: AXUIElement) -> [FilesDialogSelection] {
        var found: [FilesDialogSelection] = [], queue = [(dialog, 0)], index = 0
        while index < queue.count, index < 300 {
            let (element, depth) = queue[index]
            index += 1
            let info = FilesAX.basics(element)
            if let role = info.role, ["AXList", "AXOutline", "AXTable", "AXGrid"].contains(role) {
                for attribute in [kAXSelectedChildrenAttribute, kAXSelectedRowsAttribute] {
                    let items = FilesAX.value(element, attribute) as? [AXUIElement] ?? []
                    found += items.prefix(8).map(item)
                }
            } else if depth < 10 {
                queue += info.children.prefix(80).map { ($0, depth + 1) }
            }
        }
        return found
    }

    private static func item(_ root: AXUIElement) -> FilesDialogSelection {
        var item = FilesDialogSelection(), queue = [(root, 0)], index = 0
        while index < queue.count, index < 24 {
            let (element, depth) = queue[index]
            index += 1
            if item.path == nil, let url = FilesAX.value(element, kAXURLAttribute) as? NSURL { item.path = url.filePathURL?.path }
            for name in ["AXFilename", kAXValueAttribute, kAXTitleAttribute] {
                if let text = FilesAX.string(element, name), !text.isEmpty { item.names.insert(text) }
            }
            if depth < 4 { queue += FilesAX.basics(element).children.prefix(12).map { ($0, depth + 1) } }
        }
        return item
    }
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
say("os \(ProcessInfo.processInfo.operatingSystemVersionString) trusted \(AXIsProcessTrusted()) post \(CGPreflightPostEventAccess())")

final class Run: NSObject, NSOpenSavePanelDelegate {}
var results: [String] = []
func trial(_ name: String, view: Int, target: URL, done: @escaping () -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = true
    panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
    var ended: String?
    NSApp.activate(ignoringOtherApps: true)
    panel.begin { r in ended = r == .OK ? "OPENED \(panel.urls.map(\.lastPathComponent))" : "cancelled" }
    DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) {
        let me = AXUIElementCreateApplication(getpid())
        let window = attr(me, kAXFocusedWindowAttribute) as! AXUIElement?
        say("\(name): window \(window.flatMap { str($0, kAXIdentifierAttribute) } ?? "nil")")
        post(view, .maskCommand); usleep(700_000)
        post(kVK_ANSI_G, [.maskCommand, .maskShift])
        let sheet = wait(2) { () -> AXUIElement? in
            guard let f = attr(me, kAXFocusedWindowAttribute) as! AXUIElement? else { return nil }
            if str(f, kAXIdentifierAttribute) == "GoToWindow" { return f }
            return window.flatMap { find($0, 3) { str($0, kAXIdentifierAttribute) == "GoToWindow" } }
        }
        let field = sheet.flatMap { s in wait(1) { find(s, 5) { str($0, kAXIdentifierAttribute) == "PathTextField" } } }
        say("\(name): sheet \(sheet != nil) field \(field != nil)")
        if let field {
            let ok = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, target.path as CFString)
            usleep(150_000)
            say("\(name): set \(ok.rawValue) value \(str(field, kAXValueAttribute) ?? "nil")")
            post(kVK_Return)
        }
        for i in 1...2 {
            usleep(400_000)
            DispatchQueue.main.sync { say("\(name): +\(Double(i) * 0.4)s ended=\(ended ?? "no") visible=\(panel.isVisible) dir=\(panel.directoryURL?.lastPathComponent ?? "-") urls=\(panel.urls.map(\.lastPathComponent))") }
        }
        if let window {
            let t = Date(), items = FilesDialogSelection.read(in: window), ms = Int(Date().timeIntervalSince(t) * 1000)
            let other = target.deletingLastPathComponent().appendingPathComponent("a.txt")
            say("RESULT \(name): right=\(FilesDialogSelection.holds(target, in: items)) wrong=\(FilesDialogSelection.holds(other, in: items)) \(ms) ms \(items.map { "\($0.path ?? "-") \($0.names.sorted().prefix(3))" })")
            for round in 1...2 {
            func lists(_ e: AXUIElement, _ d: Int) -> [AXUIElement] { (["AXList", "AXOutline"].contains(str(e, kAXRoleAttribute) ?? "") ? [e] : []) + (d > 0 ? kids(e).prefix(30).flatMap { lists($0, d - 1) } : []) }
            for l in lists(window, 9) {
                var n: CFArray?; AXUIElementCopyAttributeNames(l, &n)
                let k = kids(l), on = k.filter { (attr($0, kAXSelectedAttribute) as? Bool) == true }
                let deep = k.prefix(3).flatMap { kids($0) }.prefix(6).map { "\(str($0, kAXRoleAttribute) ?? "?")/\(str($0, kAXSubroleAttribute) ?? "-")/\(kids($0).count)/sel=\((attr($0, kAXSelectedAttribute) as? Bool).map(String.init) ?? "nil")" }
                say("LIST \(round) \(str(l, kAXRoleAttribute)!)/\(str(l, kAXSubroleAttribute) ?? "-") id=\(str(l, kAXIdentifierAttribute) ?? "-") kids=\(k.count) \(k.first.flatMap { str($0, kAXRoleAttribute) } ?? "-") on=\(on.count) selKids=\((attr(l, kAXSelectedChildrenAttribute) as? [AXUIElement])?.count ?? -1) names=\((n as? [String] ?? []).filter { $0.contains("elect") || $0.contains("ontents") || $0.contains("isible") }) deep=\(deep)")
            }
            let f = attr(AXUIElementCreateApplication(getpid()), kAXFocusedUIElementAttribute) as! AXUIElement?
            say("FOCUS \(f.flatMap { str($0, kAXRoleAttribute) } ?? "nil") selKids=\(f.flatMap { (attr($0, kAXSelectedChildrenAttribute) as? [AXUIElement])?.count } ?? -1)")
            sleep(1)
            }
        }
        DispatchQueue.main.async { if ended == nil { panel.cancel(nil) }; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { done() } }
    }
}
func faces(_ path: String) {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { say("no picture"); return }
    let r = VNDetectFaceRectanglesRequest()
    do { try VNImageRequestHandler(cgImage: i).perform([r]); say("faces \(r.results?.count ?? -1) of \(i.width)x\(i.height) \(r.results?.map { $0.boundingBox } ?? [])") } catch { say("faces failed \(error)") }
}
app.finishLaunching()
DispatchQueue.main.async {
    let pdf = dir.appendingPathComponent("보고서 final.pdf")
    trial("icons", view: kVK_ANSI_1, target: pdf) {
        trial("list", view: kVK_ANSI_2, target: pdf) {
            trial("columns", view: kVK_ANSI_3, target: pdf) {
                trial("list, below 400", view: kVK_ANSI_2, target: dir.appendingPathComponent("shot.png")) { say("end"); exit(0) }
            }
        }
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { say("timeout"); exit(1) }
app.run()
