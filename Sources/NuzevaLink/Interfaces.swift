import Foundation
import Network
import SystemConfiguration
import NuzevaCore

public enum LinkKind: String, Codable, Sendable, CaseIterable, Comparable {
    case thunderbolt = "Thunderbolt", ethernet = "Ethernet", wifi = "Wi-Fi", other = "Network", local = "This Mac"
    var rank: Int { switch self { case .local: return 0; case .thunderbolt: return 1; case .ethernet: return 2; case .wifi: return 3; case .other: return 4 } }
    public static func < (a: LinkKind, b: LinkKind) -> Bool { a.rank < b.rank }
}

/// A C string that fills a buffer up to its first zero.
private func text(_ b: [CChar]) -> String { String(decoding: b.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) }

public enum Interfaces {
    /// Names each network port the way System Settings does. "Thunderbolt Bridge" and "Thunderbolt 1" are Thunderbolt.
    public static func kinds() -> [String: LinkKind] {
        var out: [String: LinkKind] = ["lo0": .local]
        for i in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] {
            guard let bsd = SCNetworkInterfaceGetBSDName(i) as String? else { continue }
            let label = (SCNetworkInterfaceGetLocalizedDisplayName(i) as String?) ?? "", type = (SCNetworkInterfaceGetInterfaceType(i) as String?) ?? ""
            out[bsd] = classify(bsd: bsd, label: label, type: type)
        }
        return out
    }
    public static func classify(bsd: String, label: String, type: String) -> LinkKind {
        let l = label.lowercased()
        if type == "IEEE80211" || l.contains("wi-fi") { return .wifi }
        if l.contains("thunderbolt") && !l.contains("ethernet") { return .thunderbolt }
        if bsd.hasPrefix("bridge") && l.contains("bridge") { return .thunderbolt }
        if type == "Ethernet" || l.contains("ethernet") || l.contains("lan") { return .ethernet }
        return .other
    }
    public struct Address: Sendable, Equatable { public let host: String, kind: LinkKind, interface: String }
    /// Addresses other Macs can try, fastest port first. Loopback is left out.
    public static func addresses() -> [Address] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        let names = kinds(); var out: [Address] = []; var p = list
        while let a = p {
            defer { p = a.pointee.ifa_next }
            let flags = Int32(a.pointee.ifa_flags)
            guard let sa = a.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let n = String(cString: a.pointee.ifa_name)
            out.append(Address(host: text(buf), kind: names[n] ?? .other, interface: n))
        }
        return out.sorted { $0.kind < $1.kind }
    }
    public static func hostName() -> String { let n = SCDynamicStoreCopyLocalHostName(nil) as String? ?? ProcessInfo.processInfo.hostName; return n.hasSuffix(".local") ? n : n + ".local" }
    public static func reachableNames() -> [String] { [hostName()] + addresses().map(\.host) }
    public static func kind(of path: NWPath?, names: [String: LinkKind] = kinds()) -> LinkKind {
        guard let i = path?.availableInterfaces.first else { return .other }
        if i.type == .loopback { return .local }
        return names[i.name] ?? (i.type == .wifi ? .wifi : i.type == .wiredEthernet ? .ethernet : .other)
    }
}

public struct MacInfo: Codable, Sendable, Equatable {
    public var name: String, chip: String, cores: Int, memoryGB: Int, system: String
    public static func current(name: String? = nil) -> MacInfo {
        func sys(_ k: String) -> String { var n = 0; sysctlbyname(k, nil, &n, nil, 0); guard n > 0 else { return "" }; var b = [CChar](repeating: 0, count: n); sysctlbyname(k, &b, &n, nil, 0); return text(b) }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return MacInfo(name: name ?? (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? Host.current().localizedName ?? "This Mac", chip: sys("machdep.cpu.brand_string").replacingOccurrences(of: "Apple ", with: ""),
                       cores: ProcessInfo.processInfo.processorCount, memoryGB: Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824), system: "macOS \(v.majorVersion).\(v.minorVersion)")
    }
}
