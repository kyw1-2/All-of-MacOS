import Darwin
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.4 (Local Servers): the ports on the list are those that are open.
final class AOM94ServersTests: XCTestCase {
    /// A socket that listens on a free port.
    private func listen(_ family: Int32 = AF_INET, loopback: Bool = true) throws -> (socket: Int32, port: UInt16) {
        let descriptor = socket(family, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        var port: UInt16 = 0
        if family == AF_INET {
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = loopback ? UInt32(0x7f00_0001).bigEndian : 0
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bound = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                    Darwin.bind(descriptor, address, size) == 0 && Darwin.listen(descriptor, 4) == 0 && getsockname(descriptor, address, &size) == 0
                }
            }
            XCTAssertTrue(bound)
            port = UInt16(bigEndian: address.sin_port)
        } else {
            var address = sockaddr_in6()
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_addr = loopback ? in6addr_loopback : in6addr_any
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            var size = socklen_t(MemoryLayout<sockaddr_in6>.size)
            let bound = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                    Darwin.bind(descriptor, address, size) == 0 && Darwin.listen(descriptor, 4) == 0 && getsockname(descriptor, address, &size) == 0
                }
            }
            XCTAssertTrue(bound)
            port = UInt16(bigEndian: address.sin6_port)
        }
        return (descriptor, port)
    }

    func testAnOpenPortIsSeenWithWhoCanReachIt() throws {
        let own = try listen(), open = try listen(loopback: false), six = try listen(AF_INET6)
        defer { [own.socket, open.socket, six.socket].forEach { close($0) } }
        let ports = ListeningSockets.ports(of: getpid())
        XCTAssertTrue(ports.contains(ListeningPort(port: own.port, isOpenToNetwork: false)))
        XCTAssertTrue(ports.contains(ListeningPort(port: open.port, isOpenToNetwork: true)))
        XCTAssertTrue(ports.contains(ListeningPort(port: six.port, isOpenToNetwork: false)))
        close(own.socket)
        XCTAssertFalse(ListeningSockets.ports(of: getpid()).contains { $0.port == own.port })
    }

    /// Three real servers: the same ports and folders as `lsof` tells of.
    @MainActor func testThreeServersAreThoseOfLsof() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("aom-servers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        var started: [Process] = []
        defer { started.forEach { $0.terminate() } }
        for name in ["one", "two", "three"] {
            let folder = base.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("src"), withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("package.json"))
            let server = Process()
            server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            server.arguments = ["-m", "http.server", "0", "--bind", "127.0.0.1"]
            server.currentDirectoryURL = folder.appendingPathComponent("src")
            server.standardOutput = FileHandle.nullDevice
            server.standardError = FileHandle.nullDevice
            try server.run()
            started.append(server)
        }
        let apps = PaletteProcesses.runningApps()
        var mine: [LocalServer] = []
        for _ in 0..<60 {
            mine = LocalServersModel.read(apps: apps).filter { $0.folder?.hasPrefix(base.path) == true || $0.folder?.hasPrefix("/private" + base.path) == true }
            if mine.count == 3 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertEqual(Set(mine.compactMap(\.project)), ["one", "two", "three"])
        XCTAssertTrue(mine.allSatisfy { $0.name.hasPrefix("http.server (") && !$0.isSystem && !$0.isProtected }, "\(mine.map(\.name))")

        let lsof = await AOMProcessRunner.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-a", "-u", "\(getuid())", "-Fpn"], timeout: 20)
        var expected = Set<String>(), pid = ""
        for line in lsof.stdoutText.split(separator: "\n") {
            if line.first == "p" { pid = String(line.dropFirst()) }
            if line.first == "n", let port = line.split(separator: ":").last { expected.insert("\(pid):\(port)") }
        }
        let found = Set(LocalServersModel.read(apps: apps).flatMap { server in server.ports.map { "\(server.pid):\($0.port)" } })
        XCTAssertEqual(found, expected)

        // Stop reaches the one that was asked for, and no other with its number.
        let model = LocalServersModel(mine)
        var newer = mine[0]
        newer.started += 1
        XCTAssertFalse(model.end(newer, with: SIGTERM))
        XCTAssertTrue(started.allSatisfy(\.isRunning))
        XCTAssertTrue(model.end(mine[0], with: SIGTERM))
        for _ in 0..<40 where started.allSatisfy(\.isRunning) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(started.filter(\.isRunning).count, 2)
    }

    func testAScriptGivesTheServerItsName() {
        XCTAssertEqual(LocalServer.name(program: "node", arguments: ["node", "/a/my-app/node_modules/.bin/vite", "--port", "3000"]), "vite (node)")
        XCTAssertEqual(LocalServer.name(program: "node", arguments: ["node", "--inspect", "server.js"]), "server (node)")
        XCTAssertEqual(LocalServer.name(program: "python3.12", arguments: ["python3.12", "-m", "http.server"]), "http.server (python3.12)")
        XCTAssertEqual(LocalServer.name(program: "java", arguments: ["java", "-Xmx1g", "-jar", "/x/app.jar"]), "app.jar (java)")
        XCTAssertEqual(LocalServer.name(program: "postgres", arguments: ["postgres", "-D", "/data"]), "postgres")
        XCTAssertEqual(LocalServer.name(program: "node", arguments: []), "node")
    }

    func testTheProjectIsTheNearestFolderWithAProjectFile() {
        let files: Set = ["/Users/a/dev/app/package.json", "/Users/a/dev/.git", "/Users/a/package.json"]
        XCTAssertEqual(LocalServer.project(of: "/Users/a/dev/app/src/x", home: "/Users/a", exists: files.contains), "/Users/a/dev/app")
        XCTAssertEqual(LocalServer.project(of: "/Users/a/dev/other", home: "/Users/a", exists: files.contains), "/Users/a/dev")
        XCTAssertEqual(LocalServer.project(of: "/Users/a/notes", home: "/Users/a", exists: files.contains), "/Users/a/notes")
    }

    func testAppsAndMacOSStandApart() {
        XCTAssertTrue(LocalServer.isSystem(path: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"))
        XCTAssertTrue(LocalServer.isSystem(path: "/Applications/Figma.app/Contents/MacOS/Figma"))
        XCTAssertTrue(LocalServer.isSystem(path: "/usr/libexec/rapportd"))
        XCTAssertFalse(LocalServer.isSystem(path: "/opt/homebrew/bin/node"))
        XCTAssertFalse(LocalServer.isSystem(path: "/opt/homebrew/Cellar/python@3.12/Frameworks/Python.framework/Resources/Python.app/Contents/MacOS/Python"))
        XCTAssertFalse(LocalServer.isSystem(path: "/Applications/Xcode.app/Contents/Developer/usr/bin/python3"))
    }

    /// 9.16: no browser for a database; its address instead.
    func testADatabaseIsNotOpenedInABrowser() {
        func server(_ name: String) -> LocalServer {
            LocalServer(pid: 1, started: 1, name: name, ports: [], folder: nil, isSystem: false, isProtected: false)
        }
        XCTAssertEqual(server("postgres").address(5432), "localhost:5432")
        XCTAssertEqual(server("redis-server").address(6379), "localhost:6379")
        XCTAssertEqual(server("vite (node)").address(5173), "http://localhost:5173")
        XCTAssertFalse(server("postgrest").isDatabase)
    }

    func testTheTimeIsShort() {
        XCTAssertEqual([5, 61, 3600, 11_100, 86_400, 187_300].map(LocalServer.running), ["5 s", "1 min", "1 h", "3 h 5 min", "1 d", "2 d 4 h"])
        XCTAssertEqual(LocalServer.running(-3), "0 s")
    }

    func testTheWordsOfAProcess() {
        var bytes = withUnsafeBytes(of: Int32(3)) { Array($0) }
        bytes += Array("/bin/x\0\0\0\0x\0-v\0\0SECRET=1\0".utf8)
        XCTAssertEqual(LocalServer.arguments(in: bytes), ["x", "-v", ""])
        XCTAssertEqual(LocalServer.arguments(in: [1, 0]), [])
        XCTAssertFalse(LocalServer.arguments(of: getpid()).isEmpty)
    }

    @MainActor func testStopSaysWhatAndWhere() {
        let server = LocalServer(pid: 9, started: 1, name: "vite (node)", ports: [.init(port: 5173, isOpenToNetwork: false)],
                                 folder: "/x/my-app", isSystem: false, isProtected: false)
        let question = LocalServersModel.question(server)
        XCTAssertEqual(question.title, "Stop vite (node) of my-app?")
        XCTAssertTrue(question.message.contains("port 5173 in /x/my-app"))
    }
}
