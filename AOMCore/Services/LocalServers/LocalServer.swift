import Darwin
import Foundation

/// 9.4 (Local Servers): one program that answers on this Mac, with what tells
/// it from another "node": its script, its folder and since when.
public struct LocalServer: Identifiable, Equatable, Sendable {
    public var pid: pid_t
    /// With the PID, this one and not a later program with its number.
    public var started: UInt64
    public var name: String
    public var ports: [ListeningPort]
    public var endpoints: [ListeningEndpoint]
    /// The project's folder: the nearest one over the working folder with a
    /// project file in it, else the working folder.
    public var folder: String?
    /// Part of macOS or of an app, not something started for a project.
    public var isSystem: Bool
    public var isProtected: Bool

    public var id: String { "\(pid).\(started)" }

    public init(pid: pid_t, started: UInt64, name: String, ports: [ListeningPort], folder: String?, isSystem: Bool, isProtected: Bool, endpoints: [ListeningEndpoint] = []) {
        self.pid = pid; self.started = started; self.name = name; self.ports = ports
        self.folder = folder; self.isSystem = isSystem; self.isProtected = isProtected; self.endpoints = endpoints
    }

    public var startDate: Date { Date(timeIntervalSince1970: Double(started) / 1_000_000) }
    public var project: String? { folder.map { ($0 as NSString).lastPathComponent } }

    /// 9.16: a database or a cache: a browser can show nothing of it, so its
    /// address is for copying.
    public var isDatabase: Bool {
        let program = name.split(separator: " ").first.map { $0.lowercased() } ?? ""
        return ["postgres", "mysqld", "mariadbd", "redis-server", "valkey-server", "memcached", "mongod"].contains(program)
    }

    /// What a program is given: "localhost:5432", or the whole URL.
    public func address(_ port: UInt16) -> String { isDatabase ? "localhost:\(port)" : Self.url(port).absoluteString }

    public static func url(_ port: UInt16) -> URL { URL(string: "http://localhost:\(port)")! }

    /// "8 s", "12 min", "3 h 5 min", "2 d 4 h".
    public static func running(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        switch total {
        case ..<60: return "\(total) s"
        case ..<3600: return "\(total / 60) min"
        case ..<86_400: return total / 60 % 60 == 0 ? "\(total / 3600) h" : "\(total / 3600) h \(total / 60 % 60) min"
        default: return total / 3600 % 24 == 0 ? "\(total / 86_400) d" : "\(total / 86_400) d \(total / 3600 % 24) h"
        }
    }

    public func matches(_ query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces)
        return needle.isEmpty || ([name, folder ?? ""] + ports.map { String($0.port) }).contains { $0.localizedCaseInsensitiveContains(needle) }
    }

    // MARK: What it is

    /// Pure: a project's file or folder; the nearest folder over the working
    /// one that has one is the project, never the home folder or one over it.
    static let projectMarks = [".git", "package.json", "pyproject.toml", "Cargo.toml", "go.mod", "Gemfile", "composer.json",
                               "Package.swift", "pom.xml", "build.gradle", "deno.json", "requirements.txt", "mix.exs"]

    public static func project(of folder: String, home: String = NSHomeDirectory(),
                               exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> String {
        var current = folder as NSString
        for _ in 0..<12 where current as String != home && current.length > 1 {
            if projectMarks.contains(where: { exists(current.appendingPathComponent($0)) }) { return current as String }
            current = current.deletingLastPathComponent as NSString
        }
        return folder
    }

    /// Pure: programs that run someone else's script are named by the script:
    /// "vite (node)", "http.server (python3)".
    static let runners = ["node", "bun", "deno", "python", "ruby", "perl", "php", "java", "uv", "npx", "tsx"]

    public static func name(program: String, arguments: [String]) -> String {
        guard runners.contains(where: { program.lowercased().hasPrefix($0) }) else { return program }
        var rest = arguments.dropFirst()
        while let next = rest.first {
            rest = rest.dropFirst()
            if next == "-m" || next == "-jar", let module = rest.first { return "\((module as NSString).lastPathComponent) (\(program))" }
            if next.hasPrefix("-") || next == "run" { continue }
            let script = ((next as NSString).lastPathComponent as NSString).deletingPathExtension
            // "…/next/dist/bin/next" says it; "…/my-app/server.js" does too.
            return script.isEmpty ? program : "\(script) (\(program))"
        }
        return program
    }

    /// Pure: macOS's own programs, and those inside an app.
    public static func isSystem(path: String?) -> Bool {
        guard let path else { return true }
        if path.contains(".app/") && !path.contains("/Developer/") && !path.contains("Python.app") { return true }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/", "/Library/PrivilegedHelperTools/"].contains { path.hasPrefix($0) }
    }

    /// The words a process was started with; its environment is left unread.
    public static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size, size < 4 << 20 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return [] }
        return arguments(in: Array(bytes.prefix(size)))
    }

    /// Pure: their number, the program's path, padding, then the words.
    static func arguments(in bytes: [UInt8]) -> [String] {
        guard bytes.count > 4 else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard count > 0 else { return [] }
        var index = 4
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        return bytes[index...].split(separator: 0, maxSplits: count, omittingEmptySubsequences: false).prefix(count)
            .map { String(decoding: $0, as: UTF8.self) }
    }
}
