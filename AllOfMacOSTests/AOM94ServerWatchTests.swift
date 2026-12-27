@testable import AllOfMacOS
@testable import AOMCore
import XCTest

/// 9.4: Server watch. What different Linux systems answer, and what is said of it.
final class AOM94ServerWatchTests: XCTestCase {
    private static let ubuntu = """
    @system
    Linux
    @load
    0.42 0.31 0.25 2/512 81234
    @cores
    4
    @memory
    MemTotal:        8000000 kB
    MemFree:          400000 kB
    MemAvailable:    5000000 kB
    Buffers:          100000 kB
    Cached:          4000000 kB
    @uptime
    3542400.12 12000000.50
    @disks
    Filesystem     1024-blocks      Used Available Capacity Mounted on
    udev               3950000         0   3950000       0% /dev
    tmpfs               800000      2000    798000       1% /run
    /dev/sda1        100000000  71000000  29000000      71% /
    /dev/loop3           60000     60000         0     100% /snap/core20/1974
    /dev/sda15          106858    104000      2858      98% /boot/efi
    /dev/sdb1        500000000 460000000  40000000      92% /srv/my photos
    overlay          100000000  71000000  29000000      71% /var/lib/docker/overlay2/a/merged
    /dev/sda1        100000000  71000000  29000000      71% /var/lib/kubelet
    @services
    active
    failed
    @containers
    running
    exited
    running
    @before
    cpu  1000 0 1000 8000 0 0 0 0 0 0
    @after
    cpu  1010 0 1010 8070 10 0 0 0 0 0
    @end
    """

    func testAnUbuntuServer() throws {
        let health = try ServerHealth.read(Self.ubuntu, services: ["nginx", "cron"])
        XCTAssertEqual(health.load, 0.42)
        XCTAssertEqual(health.cores, 4)
        XCTAssertEqual(try XCTUnwrap(health.memory), 0.375, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(health.processor), 0.2, accuracy: 0.001)
        XCTAssertEqual(health.disks, [.init(place: "/srv/my photos", used: 0.92), .init(place: "/", used: 0.71)])
        XCTAssertEqual(health.services, [.init(name: "cron", state: "failed"), .init(name: "nginx", state: "active")])
        XCTAssertEqual(health.containers?.running, 2)
        XCTAssertEqual(health.containers?.all, 3)
        XCTAssertEqual(health.trouble, "cron stopped")
        XCTAssertEqual(health.line, "2 of 3 containers run · Load 0.42 on 4 cores · up 41 days")
    }

    /// Alpine has no systemd; its root is an overlay in a container. An old
    /// CentOS doesn't tell MemAvailable.
    func testOthersTellLess() throws {
        let alpine = try ServerHealth.read("""
        @system
        Linux
        @load
        1.50 0.10 0.05 1/90 77
        @cores
        1
        @memory
        MemTotal: 1000 kB
        MemFree: 100 kB
        Buffers: 100 kB
        Cached: 300 kB
        @uptime
        3000.0 10.0
        @disks
        Filesystem           1024-blocks    Used Available Capacity Mounted on
        overlay               61202244  30601122  30601122  50% /
        tmpfs                    65536         0     65536   0% /dev
        @services
        @containers
        @before
        @after
        @end
        """, services: ["nginx"])
        XCTAssertEqual(alpine.disks, [.init(place: "/", used: 0.5)])
        XCTAssertEqual(try XCTUnwrap(alpine.memory), 0.5, accuracy: 0.001)
        XCTAssertNil(alpine.processor)
        XCTAssertTrue(alpine.services.isEmpty)
        XCTAssertNil(alpine.containers)
        XCTAssertEqual(alpine.line, "Load 1.50 on 1 core · up 50 minutes")
        XCTAssertThrowsError(try ServerHealth.read("@system\nFreeBSD\n", services: [])) { XCTAssertEqual($0 as? ServerHealth.Failure, .notLinux("FreeBSD")) }
        for silent in ["", "This service allows sftp connections only.\n", "@system\n"] {
            XCTAssertThrowsError(try ServerHealth.read(silent, services: [])) { XCTAssertEqual($0 as? ServerHealth.Failure, .noAnswer) }
        }
    }

    /// Nothing but names goes into the command.
    func testOnlyNamesOfServicesAreAskedFor() {
        for name in ["nginx", "getty@tty1.service", "my_app-2"] { XCTAssertTrue(ServerHealth.isServiceName(name), name) }
        for name in ["", "-a", "a b", "a;reboot", "$(x)", "`x`", "a'b", "서버", "a/b", "a\nb"] { XCTAssertFalse(ServerHealth.isServiceName(name), name) }
        let typed = ServerHealth.services(typed: "nginx, cron nginx;reboot\npostgresql,, cron")
        XCTAssertEqual(typed.names, ["nginx", "cron", "postgresql"])
        XCTAssertEqual(typed.refused, ["nginx;reboot"])
        let command = ServerHealth.command(services: ["nginx", "x; rm -rf /", "cron"])
        XCTAssertTrue(command.contains("systemctl is-active nginx cron;"))
        XCTAssertFalse(command.contains("rm -rf"))
        XCTAssertEqual(command.filter { $0 == "'" }.count, 2, "the server's shell takes it as one word")
        XCTAssertFalse(ServerHealth.command(services: []).contains("systemctl"))
        let arguments = SFTPClient(destination: "me@home", port: 2222).healthArguments(services: [], in: URL(fileURLWithPath: "/tmp"))
        XCTAssertTrue(arguments.contains("BatchMode=yes") && arguments.contains("ConnectTimeout=15"))
        XCTAssertEqual(Array(arguments.suffix(3).prefix(2)), ["--", "me@home"])
        XCTAssertEqual(arguments.firstIndex(of: "-p").map { arguments[$0 + 1] }, "2222")
    }

    /// The bundle is one a shell takes, and every part of it is answered.
    func testTheCommandRunsInAShell() async throws {
        let result = await AOMProcessRunner.run("/bin/sh", ["-c", ServerHealth.command(services: ["nginx"])], timeout: 20)
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.stdoutText.contains("@system\nDarwin"), result.stdoutText)
        XCTAssertTrue(result.stdoutText.contains("@end"))
        XCTAssertThrowsError(try ServerHealth.read(result.stdoutText, services: ["nginx"])) { XCTAssertEqual($0 as? ServerHealth.Failure, .notLinux("Darwin")) }
    }

    func testEachThingIsSaidOnce() {
        var news = ServerNews()
        let id = UUID()
        func health(_ state: String, disk: Double) -> ServerHealth {
            var health = ServerHealth()
            health.services = [.init(name: "nginx", state: state)]
            health.disks = [.init(place: "/", used: disk)]
            return health
        }
        XCTAssertEqual(news.read(health("active", disk: 0.5), id: id, name: "Home"), [])
        XCTAssertEqual(news.read(health("failed", disk: 0.915), id: id, name: "Home"),
                       [.stopped(service: "nginx", server: "Home"), .full(place: "/", percent: 91, server: "Home")])
        XCTAssertEqual(news.read(health("failed", disk: 0.95), id: id, name: "Home"), [])
        // A little under the limit isn't over yet.
        XCTAssertEqual(news.read(health("active", disk: 0.89), id: id, name: "Home"), [])
        XCTAssertEqual(news.read(health("inactive", disk: 0.91), id: id, name: "Home"), [.stopped(service: "nginx", server: "Home")])
        XCTAssertEqual(news.read(health("active", disk: 0.5), id: id, name: "Home"), [])
        XCTAssertEqual(news.read(health("active", disk: 0.9), id: id, name: "Home"), [.full(place: "/", percent: 90, server: "Home")])
        // Told before AOM was started again.
        var again = ServerNews(told: news.told)
        XCTAssertEqual(again.read(health("active", disk: 0.9), id: id, name: "Home"), [])
        XCTAssertEqual(news.missed(id: id, name: "Home", isOnline: true), [])
        XCTAssertEqual(news.missed(id: id, name: "Home", isOnline: true), [.away(server: "Home")])
        XCTAssertEqual(news.missed(id: id, name: "Home", isOnline: true), [])
        // Without the internet nothing counts.
        var quiet = ServerNews()
        for _ in 0..<5 { XCTAssertEqual(quiet.missed(id: id, name: "Home", isOnline: false), []) }
        XCTAssertEqual(quiet.missed(id: id, name: "Home", isOnline: true), [])
        XCTAssertEqual(ServerWatch.words(.full(place: "/srv", percent: 92, server: "Home")).detail, "/srv on Home")
    }

    @MainActor
    func testItAsksOnlyWhileItsRowsAreShown() async throws {
        let suite = "aom94-servers-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = RemoteConnection(name: "Home", kind: .sftp, address: "home"), store = RemoteConnection(name: "S3", kind: .s3, address: "https://s3")
        let asked = Counter(), ended = Counter()
        let watch = ServerWatch(defaults: defaults, connections: { [server, store] }, ask: { asking, _ in
            XCTAssertEqual(asking.name, "Home")
            asked.add()
            do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { ended.add(); throw error }
            return ServerHealth()
        }, isOnline: { true }, say: { _ in XCTFail("nothing to say") })
        watch.shown(true)
        await settle()
        XCTAssertEqual(asked.count, 0, "off, it asks nobody")
        watch.start()
        try await wait { asked.count == 1 }
        XCTAssertEqual(ended.count, 0)
        // The page is left: what was asked is called off.
        watch.shown(false)
        try await wait { ended.count == 1 }
        XCTAssertNil(watch.states[server.id])
        watch.stop()
    }

    @MainActor
    func testTheAlertsSayWhatIsWrong() async throws {
        let suite = "aom94-servers-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = RemoteConnection(name: "Home", kind: .sftp, address: "home")
        defaults.set([server.id.uuidString: ["nginx"]], forKey: ServerWatch.servicesKey)
        defaults.set(true, forKey: ServerWatch.alertsKey)
        var said: [ServerNews.Item] = []
        let watch = ServerWatch(defaults: defaults, connections: { [server] }, ask: { _, services in
            XCTAssertEqual(services, ["nginx"])
            var health = ServerHealth()
            health.services = [.init(name: "nginx", state: "failed")]
            return health
        }, isOnline: { true }, say: { said.append($0) })
        watch.start()
        try await wait { !said.isEmpty }
        await watch.readAll()
        XCTAssertEqual(said, [.stopped(service: "nginx", server: "Home")])
        XCTAssertEqual(watch.states[server.id]?.health?.trouble, "nginx stopped")
        XCTAssertEqual(defaults.stringArray(forKey: ServerWatch.toldKey)?.count, 1)
        watch.stop()
        XCTAssertTrue(watch.states.isEmpty)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    @MainActor private func settle() async { for _ in 0..<20 { await Task.yield() } }

    @MainActor private func wait(_ isTrue: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !isTrue(), Date() < end { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(isTrue())
    }
}
