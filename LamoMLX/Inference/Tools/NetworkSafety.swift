import Foundation

#if canImport(Darwin)
    import Darwin
#endif

/// Validates web URLs and resolved addresses before a network tool uses them.
/// The model can put any string into `open_link`, so the app must not become a
/// bridge into localhost, the LAN or reserved ranges.
nonisolated enum NetworkSafety {
    /// Only ordinary web ports: the tools have no reason to reach anything else.
    static let allowedPorts: Set<Int> = [80, 443]

    /// Cheap, synchronous checks: scheme, credentials, host syntax and IP
    /// literals. DNS names still need `isPublicHost(_:)`.
    static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            url.user == nil, url.password == nil,
            let host = url.host, !host.isEmpty,
            !isLocalHostname(host)
        else { return false }

        if let port = url.port, !allowedPorts.contains(port) {
            return false
        }

        if let blocked = isBlocked(ipLiteral: host) {
            return !blocked
        }
        return true
    }

    /// Resolves the name and rejects it unless every address is global unicast.
    /// An unresolvable name is rejected as well: the request cannot be checked.
    static func isPublicHost(_ host: String) async -> Bool {
        if isLocalHostname(host) { return false }
        if let blocked = isBlocked(ipLiteral: host) { return !blocked }

        let addresses = await Task.detached(priority: .userInitiated) {
            resolve(host)
        }.value

        guard let addresses, !addresses.isEmpty else { return false }
        return addresses.allSatisfy { address in
            guard let blocked = isBlocked(ipLiteral: address) else { return false }
            return !blocked
        }
    }

    /// Returns `nil` when the string is not an IP literal. `localhost.`,
    /// `*.localhost`, `*.local` and private/reserved ranges count as blocked.
    static func isBlocked(ipLiteral host: String) -> Bool? {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        if let zone = value.firstIndex(of: "%") {
            value = String(value[..<zone])
        }

        var ipv4 = in_addr()
        if value.withCString({ inet_pton(AF_INET, $0, &ipv4) }) == 1 {
            return isBlockedIPv4(withUnsafeBytes(of: &ipv4) { Array($0) })
        }

        var ipv6 = in6_addr()
        if value.withCString({ inet_pton(AF_INET6, $0, &ipv6) }) == 1 {
            return isBlockedIPv6(withUnsafeBytes(of: &ipv6) { Array($0) })
        }

        return nil
    }

    static func isLocalHostname(_ host: String) -> Bool {
        var value = host.lowercased()
        while value.hasSuffix(".") {
            value.removeLast()
        }
        return value == "localhost"
            || value.hasSuffix(".localhost")
            || value.hasSuffix(".local")
    }

    // MARK: - Address ranges

    private static func isBlockedIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return true }
        switch bytes[0] {
        case 0, 10, 127:
            return true
        case 100:
            return (bytes[1] & 0xC0) == 64  // 100.64.0.0/10, CGNAT
        case 169:
            return bytes[1] == 254  // link-local, cloud metadata
        case 172:
            return (16...31).contains(Int(bytes[1]))  // 172.16.0.0/12
        case 192:
            if bytes[1] == 168 { return true }
            if bytes[1] == 0, bytes[2] == 0 { return true }  // 192.0.0.0/24
            if bytes[1] == 0, bytes[2] == 2 { return true }  // 192.0.2.0/24
            if bytes[1] == 88, bytes[2] == 99 { return true }  // 192.88.99.0/24
            return false
        case 198:
            if bytes[1] == 18 || bytes[1] == 19 { return true }  // 198.18.0.0/15
            if bytes[1] == 51, bytes[2] == 100 { return true }  // 198.51.100.0/24
            return false
        case 203:
            return bytes[1] == 0 && bytes[2] == 113  // 203.0.113.0/24
        case 224...255:
            return true  // multicast and reserved
        default:
            return false
        }
    }

    private static func isBlockedIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return true }

        if bytes.allSatisfy({ $0 == 0 }) { return true }  // ::
        if bytes[0..<15].allSatisfy({ $0 == 0 }), bytes[15] == 1 { return true }  // ::1

        // IPv4-mapped (::ffff:0:0/96) and NAT64 (64:ff9b::/96).
        if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            return isBlockedIPv4(Array(bytes[12..<16]))
        }
        if bytes[0] == 0x00, bytes[1] == 0x64, bytes[2] == 0xFF, bytes[3] == 0x9B,
            bytes[4..<12].allSatisfy({ $0 == 0 })
        {
            return isBlockedIPv4(Array(bytes[12..<16]))
        }

        // 64:ff9b:1::/48 is the local-use NAT64 prefix; the well-known
        // 64:ff9b::/96 form is handled above.
        if bytes[0] == 0x00, bytes[1] == 0x64, bytes[2] == 0xFF, bytes[3] == 0x9B,
            bytes[4] == 0x00, bytes[5] == 0x01
        {
            return true
        }

        if (bytes[0] & 0xFE) == 0xFC { return true }  // fc00::/7 ULA
        if bytes[0] == 0xFE, (bytes[1] & 0xC0) == 0x80 { return true }  // fe80::/10
        if bytes[0] == 0xFE, (bytes[1] & 0xC0) == 0xC0 { return true }  // fec0::/10 site-local
        if bytes[0] == 0xFF { return true }  // multicast
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x0D, bytes[3] == 0xB8 { return true }
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x00, bytes[3] == 0x00 {
            return true  // 2001:0000::/32 Teredo
        }
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x00, bytes[3] == 0x02 {
            return true  // 2001:2::/48 benchmarking
        }
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x00,
            (bytes[3] & 0xF0) == 0x10
        {
            return true  // 2001:0010::/28 ORCHID
        }
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x00,
            (bytes[3] & 0xF0) == 0x20
        {
            return true  // 2001:0020::/28 ORCHIDv2
        }
        if bytes[0] == 0x20, bytes[1] == 0x02 { return true }  // 2002::/16 6to4
        if bytes[0] == 0x01, bytes[1] == 0x00, bytes[2..<8].allSatisfy({ $0 == 0 }) { return true }

        return false
    }

    // MARK: - Resolution

    /// Resolves all A/AAAA records so a name that points at a private address
    /// (including decimal or rebinding tricks) cannot slip through.
    private static func resolve(_ host: String) -> [String]? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_flags = AI_ADDRCONFIG

        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else {
            return nil
        }
        defer { freeaddrinfo(first) }

        var addresses: [String] = []
        var pointer: UnsafeMutablePointer<addrinfo>? = first
        while let info = pointer {
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if let address = info.pointee.ai_addr,
                getnameinfo(
                    address,
                    info.pointee.ai_addrlen,
                    &name,
                    socklen_t(name.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                ) == 0
            {
                let text = String(
                    decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                    as: UTF8.self)
                addresses.append(text.split(separator: "%").first.map(String.init) ?? text)
            }
            pointer = info.pointee.ai_next
        }
        return addresses
    }
}
