import Darwin
import Foundation

/// 9.4 (Local Servers): the TCP ports a process answers on, read from the
/// kernel (`proc_pidfdinfo`) without a program of its own like `lsof`. macOS
/// tells of a person's own processes only.
public struct ListeningPort: Hashable, Comparable, Sendable {
    public var port: UInt16
    /// Other devices can reach it too, not only this Mac.
    public var isOpenToNetwork: Bool

    public init(port: UInt16, isOpenToNetwork: Bool) { self.port = port; self.isOpenToNetwork = isOpenToNetwork }

    public static func < (a: Self, b: Self) -> Bool { a.port < b.port }

    /// The same port on IPv4 and IPv6 is one, open when either is.
    static func merged(_ found: [ListeningPort]) -> [ListeningPort] {
        Dictionary(found.map { ($0.port, $0) }, uniquingKeysWith: { $0.isOpenToNetwork ? $0 : $1 }).values.sorted()
    }
}

public enum ListeningSockets {
    public static func ports(of pid: pid_t) -> [ListeningPort] {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        // A few more, for files opened between the two calls.
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let read = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        guard read > 0 else { return [] }
        return ListeningPort.merged(files.prefix(Int(read) / stride).compactMap { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return nil }
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size else { return nil }
            return port(of: info)
        })
    }

    static func port(of info: socket_fdinfo) -> ListeningPort? {
        guard info.psi.soi_kind == Int32(SOCKINFO_TCP) else { return nil }
        let tcp = info.psi.soi_proto.pri_tcp
        guard tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { return nil }
        // The port stands in the low two bytes, the high byte first.
        let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
        guard port > 0 else { return nil }
        let address = tcp.tcpsi_ini.insi_laddr
        let isLocal: Bool
        if Int32(tcp.tcpsi_ini.insi_vflag) & INI_IPV4 != 0 {
            isLocal = UInt32(bigEndian: address.ina_46.i46a_addr4.s_addr) >> 24 == 127
        } else {
            isLocal = withUnsafeBytes(of: address.ina_6) { isLoopback(Array($0)) }
        }
        return ListeningPort(port: port, isOpenToNetwork: !isLocal)
    }

    /// Pure: ::1, or 127.x.x.x written as an IPv6 address.
    static func isLoopback(_ address: [UInt8]) -> Bool {
        guard address.count == 16 else { return false }
        if address.dropLast().allSatisfy({ $0 == 0 }) { return address[15] == 1 }
        return address.prefix(10).allSatisfy { $0 == 0 } && address[10] == 0xff && address[11] == 0xff && address[12] == 127
    }
}
