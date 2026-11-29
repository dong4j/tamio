//
//  MachineGeoLocator.swift
//  TamioModule
//
//  Lightweight, non-blocking public-IP geolocation to automatically populate
//  country flags and map coordinates for servers whose name/hostname gives no
//  region clue. Strictly skips private/LAN/Tailscale/loopback addresses.
//

import Darwin
import Foundation

public actor MachineGeoLocator {
    public static let shared = MachineGeoLocator()

    private var cache: [String: String?] = [:]
    private var inFlight: Set<String> = []
    private var backfilledMachineIDs: Set<UUID> = []

    /// Resolves `address` (IPv4, IPv6, or public hostname) to an ISO 3166-1 alpha-2 country code.
    /// Returns `nil` immediately for private, loopback, link-local, or CGNAT/Tailscale addresses.
    public func lookupRegionCode(for rawAddress: String) async -> String? {
        let host = Self.cleanHost(rawAddress)
        guard !host.isEmpty, !Self.isLocalHostname(host) else { return nil }

        if let cached = cache[host] {
            return cached
        }
        guard !inFlight.contains(host) else { return nil }
        inFlight.insert(host)
        defer { inFlight.remove(host) }

        guard let ip = await Self.resolvePublicIP(for: host) else {
            cache[host] = nil
            return nil
        }

        let code = await Self.queryGeoIP(ip: ip)
        cache[host] = code
        return code
    }

    /// Resolves and persists `regionCode` on a newly added or edited server if it has no known region yet.
    public func resolveAndPersistIfNeeded(machineID: RDMachine.ID, in store: TamioStore) async {
        let snapshot: (address: String, needsLookup: Bool) = await MainActor.run {
            guard let m = store.machineGroup.machines.first(where: { $0.id == machineID }) else {
                return ("", false)
            }
            return (m.remoteAddress, m.detectedRegionCode == nil)
        }
        guard snapshot.needsLookup, !snapshot.address.isEmpty else { return }

        guard let code = await lookupRegionCode(for: snapshot.address) else { return }
        await MainActor.run {
            guard var current = store.machineGroup.machines.first(where: { $0.id == machineID }),
                  current.regionCode == nil
            else { return }
            current.regionCode = code
            store.machineGroup.insert(current)
        }
    }

    /// One-time background backfill for existing public-IP servers that have no inferred region code yet.
    public func backfillMissingRegions(in store: TamioStore) async {
        let candidates: [(id: RDMachine.ID, address: String)] = await MainActor.run {
            store.machineGroup.machines
                .filter { $0.detectedRegionCode == nil && !$0.remoteAddress.isEmpty }
                .map { ($0.id, $0.remoteAddress) }
        }
        let pending = candidates.filter { !backfilledMachineIDs.contains($0.id) }
        guard !pending.isEmpty else { return }

        for item in pending {
            backfilledMachineIDs.insert(item.id)
        }

        let resolved: [(RDMachine.ID, String)] = await withTaskGroup(of: (RDMachine.ID, String?).self) { group in
            for item in pending.prefix(12) {
                group.addTask { [self] in
                    let code = await self.lookupRegionCode(for: item.address)
                    return (item.id, code)
                }
            }
            var updates: [(RDMachine.ID, String)] = []
            for await (id, code) in group {
                if let code {
                    updates.append((id, code))
                }
            }
            return updates
        }

        // Batch all resolved regions into a single store mutation instead of firing
        // one full-store objectWillChange per server while the user is on Home.
        guard !resolved.isEmpty else { return }
        await MainActor.run {
            var group = store.machineGroup
            var changed = false
            for (id, code) in resolved {
                guard var current = group.machines.first(where: { $0.id == id }),
                      current.regionCode == nil
                else { continue }
                current.regionCode = code
                group.insert(current)
                changed = true
            }
            if changed {
                store.machineGroup = group
            }
        }
    }

    // MARK: - IP Resolution & Privacy Guard

    static func cleanHost(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("["), let close = s.firstIndex(of: "]") {
            s = String(s[s.index(after: s.startIndex) ..< close])
        } else if let colon = s.firstIndex(of: ":"), s.lastIndex(of: ":") == colon {
            s = String(s[..<colon])
        }
        return s.lowercased()
    }

    static func isLocalHostname(_ host: String) -> Bool {
        host == "localhost"
            || host.hasSuffix(".local")
            || host.hasSuffix(".lan")
            || host.hasSuffix(".home")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".arpa")
    }

    /// Returns true only for globally routable public IPv4 / IPv6 addresses.
    public static func isPublicRoutableIP(_ ip: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, ip, &v4) == 1 {
            let addr = UInt32(bigEndian: v4.s_addr)
            let b0 = (addr >> 24) & 0xFF
            let b1 = (addr >> 16) & 0xFF
            if b0 == 0 || b0 == 10 || b0 == 127 { return false }
            if b0 == 100 && (b1 >= 64 && b1 <= 127) { return false } // CGNAT / Tailscale
            if b0 == 169 && b1 == 254 { return false } // Link-local
            if b0 == 172 && (b1 >= 16 && b1 <= 31) { return false } // RFC1918
            if b0 == 192 && b1 == 168 { return false } // RFC1918
            if b0 >= 224 { return false } // Multicast / reserved
            return true
        }

        var v6 = in6_addr()
        if inet_pton(AF_INET6, ip, &v6) == 1 {
            let bytes = withUnsafeBytes(of: v6) { Array($0) }
            guard bytes.count == 16 else { return false }
            // :: / ::1
            if bytes.prefix(15).allSatisfy({ $0 == 0 }) && (bytes[15] == 0 || bytes[15] == 1) { return false }
            // fc00::/7 (ULA)
            if (bytes[0] & 0xFE) == 0xFC { return false }
            // fe80::/10 (link-local)
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false }
            // ff00::/8 (multicast)
            if bytes[0] == 0xFF { return false }
            return true
        }

        return false
    }

    private static func resolvePublicIP(for host: String) async -> String? {
        if isPublicRoutableIP(host) {
            return host
        }
        // Reject literal private IPs without calling DNS
        var v4 = in_addr()
        var v6 = in6_addr()
        if inet_pton(AF_INET, host, &v4) == 1 || inet_pton(AF_INET6, host, &v6) == 1 {
            return nil
        }

        return await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_socktype = SOCK_STREAM
            hints.ai_family = AF_UNSPEC
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else {
                return nil
            }
            defer { freeaddrinfo(first) }

            var ptr: UnsafeMutablePointer<addrinfo>? = first
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            while let current = ptr {
                let family = current.pointee.ai_family
                if family == AF_INET, let sa = current.pointee.ai_addr {
                    var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    if inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count)) != nil {
                        let ip = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        if isPublicRoutableIP(ip) { return ip }
                    }
                } else if family == AF_INET6, let sa = current.pointee.ai_addr {
                    var addr = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                    if inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count)) != nil {
                        let ip = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        if isPublicRoutableIP(ip) { return ip }
                    }
                }
                ptr = current.pointee.ai_next
            }
            return nil
        }.value
    }

    // MARK: - Lightweight HTTPS GeoIP Providers

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.0
        config.timeoutIntervalForResource = 5.0
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private static func queryGeoIP(ip: String) async -> String? {
        guard let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }

        // Provider 1: api.country.is (tiny JSON, fast global CDN)
        if let url = URL(string: "https://api.country.is/\(encoded)"),
           let code = await fetchCountryCode(from: url, keys: ["country"])
        {
            return code
        }

        // Provider 2: ipwho.is fallback
        if let url = URL(string: "https://ipwho.is/\(encoded)"),
           let code = await fetchCountryCode(from: url, keys: ["country_code"])
        {
            return code
        }

        return nil
    }

    private static func fetchCountryCode(from url: URL, keys: [String]) async -> String? {
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200 ... 299).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        for key in keys {
            if let raw = obj[key] as? String,
               let code = RDMachine.normalizedISO2(raw)
            {
                return code
            }
        }
        return nil
    }
}
