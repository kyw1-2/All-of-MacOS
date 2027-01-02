import Darwin
import Foundation

/// 9.4 (Local Servers): the TCP ports a process answers on, read from the
/// kernel (`proc_pidfdinfo`) without a program of its own like `lsof`. macOS
/// tells of a person's own processes only.
public struct ListeningPort: Hashable, Comparable, Sendable {
    public var port: UInt16
    /// A non-loopback binding was observed, not proof of network reachability.
    public var isOpenToNetwork: Bool

    public init(port: UInt16, isOpenToNetwork: Bool) { self.port = port; self.isOpenToNetwork = isOpenToNetwork }

    public static func < (a: Self, b: Self) -> Bool { a.port < b.port }

    /// The same port on IPv4 and IPv6 is one, open when either is.
    static func merged(_ found: [ListeningPort]) -> [ListeningPort] {
        Dictionary(found.map { ($0.port, $0) }, uniquingKeysWith: { $0.isOpenToNetwork ? $0 : $1 }).values.sorted()
    }
}

/// The actual numeric bind address observed in socket_fdinfo. This says
/// nothing about firewall policy or whether another machine can reach it.
public struct ListeningEndpoint: Hashable, Comparable, Sendable {
    public enum Scope: String, Sendable { case loopback = "Loopback only", wildcard = "Wildcard bind", specific = "Specific address", unknown = "Unknown bind" }
    public let port: UInt16
    public let address: String?
    public let scope: Scope

    public init(port: UInt16, address: String?, scope: Scope) {
        self.port = port; self.address = address; self.scope = scope
    }

    public static func < (a: Self, b: Self) -> Bool { (a.port, a.address ?? "") < (b.port, b.address ?? "") }
}

public enum ListeningSockets {
    public static func ports(of pid: pid_t) -> [ListeningPort] {
        ports(from: endpoints(of: pid))
    }

    public static func ports(from endpoints: [ListeningEndpoint]) -> [ListeningPort] {
        ListeningPort.merged(endpoints.map { ListeningPort(port: $0.port, isOpenToNetwork: $0.scope == .wildcard || $0.scope == .specific) })
    }

    public static func endpoints(of pid: pid_t) -> [ListeningEndpoint] {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        // A few more, for files opened between the two calls.
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let read = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        guard read > 0 else { return [] }
        return Array(Set(files.prefix(Int(read) / stride).compactMap { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return nil }
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size else { return nil }
            return endpoint(of: info)
        })).sorted()
    }

    static func port(of info: socket_fdinfo) -> ListeningPort? {
        endpoint(of: info).flatMap { ports(from: [$0]).first }
    }

    static func endpoint(of info: socket_fdinfo) -> ListeningEndpoint? {
        guard info.psi.soi_kind == Int32(SOCKINFO_TCP) else { return nil }
        let tcp = info.psi.soi_proto.pri_tcp
        guard tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { return nil }
        let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
        guard port > 0 else { return nil }
        let address = tcp.tcpsi_ini.insi_laddr
        let flags = Int32(tcp.tcpsi_ini.insi_vflag)
        // Preserve the actual socket family when both availability flags
        // are set. IPv4 mapped addresses are classified by their bytes.
        if flags & INI_IPV6 != 0 && (flags & INI_IPV4 == 0 || info.psi.soi_family == AF_INET6) {
            var ip = address.ina_6
            let bytes = withUnsafeBytes(of: &ip) { Array($0) }
            return ListeningEndpoint(port: port, address: numeric(family: AF_INET6, value: &ip), scope: scope(ipv6: bytes))
        }
        if flags & INI_IPV4 != 0 {
            var ip = address.ina_46.i46a_addr4
            let host = UInt32(bigEndian: ip.s_addr)
            return ListeningEndpoint(port: port, address: numeric(family: AF_INET, value: &ip),
                                     scope: host == 0 ? .wildcard : host >> 24 == 127 ? .loopback : .specific)
        }
        return ListeningEndpoint(port: port, address: nil, scope: .unknown)
    }

    private static func numeric<T>(family: Int32, value: inout T) -> String? {
        var result = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let capacity = socklen_t(result.count)
        let ok = withUnsafePointer(to: &value) { pointer in
            result.withUnsafeMutableBufferPointer { buffer in
                inet_ntop(family, UnsafeRawPointer(pointer), buffer.baseAddress, capacity) != nil
            }
        }
        return ok ? String(cString: result) : nil
    }

    static func scope(ipv6: [UInt8]) -> ListeningEndpoint.Scope {
        guard ipv6.count == 16 else { return .unknown }
        if ipv6.allSatisfy({ $0 == 0 }) { return .wildcard }
        if isLoopback(ipv6) { return .loopback }
        if ipv6.prefix(10).allSatisfy({ $0 == 0 }), ipv6[10] == 0xff, ipv6[11] == 0xff,
           ipv6.suffix(4).allSatisfy({ $0 == 0 }) { return .wildcard }
        return .specific
    }

    /// Pure: ::1, or 127.x.x.x written as an IPv6 address.
    static func isLoopback(_ address: [UInt8]) -> Bool {
        guard address.count == 16 else { return false }
        if address.dropLast().allSatisfy({ $0 == 0 }) { return address[15] == 1 }
        return address.prefix(10).allSatisfy { $0 == 0 } && address[10] == 0xff && address[11] == 0xff && address[12] == 127
    }
}
