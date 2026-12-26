import Foundation
import SystemConfiguration

/// Keeps an uninstall from cutting off the internet.
///
/// Blockers, VPNs and debugging tools can make macOS send all traffic through themselves. If such an app is
/// quit or removed without switching that off first, no website loads any more. Poof only reads these settings;
/// it never changes them.
public struct ConnectionGuard: Sendable {
    /// Local ports macOS currently sends web traffic to.
    public var proxyPorts: Set<Int>
    /// True if macOS looks up names through a server on this Mac.
    public var usesLocalDNS: Bool

    public init(proxyPorts: Set<Int>, usesLocalDNS: Bool = false) {
        self.proxyPorts = proxyPorts
        self.usesLocalDNS = usesLocalDNS
    }

    public static func current() -> ConnectionGuard {
        let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
        let store = SCDynamicStoreCreate(nil, "Poof" as CFString, nil, nil)
        let dns = store.flatMap { SCDynamicStoreCopyValue($0, "State:/Network/Global/DNS" as CFString) } as? [String: Any]
        return ConnectionGuard(proxyPorts: localPorts(proxies),
                               usesLocalDNS: (dns?["ServerAddresses"] as? [String] ?? []).contains(where: isLocal))
    }

    public static func localPorts(_ proxies: [String: Any]) -> Set<Int> {
        var ports: Set<Int> = []
        for kind in ["HTTP", "HTTPS", "SOCKS"] where proxies["\(kind)Enable"] as? Int == 1 {
            if let host = proxies["\(kind)Proxy"] as? String, isLocal(host), let port = proxies["\(kind)Port"] as? Int {
                ports.insert(port)
            }
        }
        if proxies["ProxyAutoConfigEnable"] as? Int == 1,
           let url = (proxies["ProxyAutoConfigURLString"] as? String).flatMap(URL.init(string:)),
           let host = url.host, isLocal(host) {
            ports.insert(url.port ?? 80)
        }
        return ports
    }

    private static func isLocal(_ host: String) -> Bool {
        host == "localhost" || host == "::1" || host.hasPrefix("127.")
    }

    /// True if removing the app now could cut the connection.
    /// `files` is the app and everything that would go with it.
    public func dependsOn(_ app: InstalledApp, files: () -> [URL], isRunning: Bool) -> Bool {
        // A VPN or filter that is open may be connected, or may block everything once it closes.
        if isRunning && app.controlsNetwork { return true }
        guard !proxyPorts.isEmpty || usesLocalDNS else { return false }

        let files = files()
        var owners: [String?] = proxyPorts.flatMap { Self.programs(["-iTCP:\($0)", "-sTCP:LISTEN"]) }
        if usesLocalDNS { owners += Self.programs(["-iUDP:53"]) }
        if owners.contains(where: { path in path.map { p in files.contains { p == $0.path || p.hasPrefix($0.path + "/") } } ?? false }) {
            return true
        }
        // Programs run by the system are invisible to us. If one is in charge and this app installs one, assume it is that one.
        let unknown = owners.isEmpty || owners.contains { $0 == nil }
        return unknown && (app.controlsNetwork || files.contains {
            ["LaunchDaemons", "PrivilegedHelperTools"].contains($0.deletingLastPathComponent().lastPathComponent)
        })
    }

    /// True if web traffic goes to a program on this Mac that is no longer there.
    public var isBroken: Bool { proxyPorts.contains { !Self.answers($0) } }

    /// The programs holding a port, nil for one whose path is hidden from us.
    private static func programs(_ filter: [String]) -> [String?] {
        guard let result = try? Shell.run("/usr/sbin/lsof", ["-nP", "-a", "-Fp"] + filter) else { return [] }
        return result.output.split(separator: "\n").filter { $0.hasPrefix("p") }.compactMap { Int32($0.dropFirst()) }.map { pid in
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
        }
    }

    /// Knocks on a port of this Mac. Nothing is sent, and nothing leaves the Mac.
    private static func answers(_ port: Int) -> Bool {
        guard let port = UInt16(exactly: port) else { return false }
        func knock(_ family: Int32, _ connect: (Int32) -> Int32) -> Bool {
            let fd = socket(family, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            return connect(fd) == 0
        }
        var v4 = sockaddr_in()
        v4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        v4.sin_family = sa_family_t(AF_INET)
        v4.sin_port = port.bigEndian
        v4.sin_addr.s_addr = inet_addr("127.0.0.1")
        var v6 = sockaddr_in6()
        v6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        v6.sin6_family = sa_family_t(AF_INET6)
        v6.sin6_port = port.bigEndian
        v6.sin6_addr = in6addr_loopback
        return knock(AF_INET) { fd in
            withUnsafePointer(to: &v4) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        } || knock(AF_INET6) { fd in
            withUnsafePointer(to: &v6) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
        }
    }
}
