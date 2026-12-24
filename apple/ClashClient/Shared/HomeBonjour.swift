import Foundation

struct HomeBonjourPairing: Codable, Equatable, Sendable {
    let version: Int
    let address: String
    let port: Int
    let pin: String
    let token: String

    static func ipv4(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var ip: UInt32 = 0
        for part in parts {
            guard let octet = UInt8(part), String(octet) == part else { return nil }
            ip = ip << 8 | UInt32(octet)
        }
        guard ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 else { return nil }
        return ip
    }

    var valid: Bool {
        guard version == 1, (1024...65535).contains(port), let ip = Self.ipv4(address),
              (1...254).contains(ip & 255) else { return false }
        return [pin, token].allSatisfy { key in
            key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
    }

    func allowed(by networks: [String]) -> Bool {
        guard valid, let ip = Self.ipv4(address) else { return false }
        return networks.contains { net in
            let parts = net.split(separator: "/")
            guard parts.count == 2, let addr = Self.ipv4(String(parts[0])),
                  let mask = Int(parts[1]), (8...32).contains(mask) else { return false }
            return (addr ^ ip) >> (32 - mask) == 0
        }
    }
}

struct HomeBonjourService: Codable, Hashable, Sendable {
    let type: String
    let name: String
    let address: String
    let port: Int
    let txt: String

    // The UI never needs arbitrary receiver TXT metadata.
    var summary: Self { .init(type: type, name: name, address: address, port: port, txt: "") }

    fileprivate func valid(on network: UInt32) -> Bool {
        guard ["_airplay._tcp", "_raop._tcp"].contains(type),
              (1...63).contains(name.utf8.count), name.rangeOfCharacter(from: .controlCharacters) == nil,
              let ip = HomeBonjourPairing.ipv4(address), (ip ^ network) >> 8 == 0,
              (1...254).contains(ip & 255), (1...65535).contains(port),
              let data = Data(base64Encoded: txt), (1...2048).contains(data.count) else { return false }
        var cursor = 0
        while cursor < data.count { cursor += 1 + Int(data[cursor]) }
        return cursor == data.count
    }
}

struct HomeBonjourResponse: Codable, Sendable {
    let version: Int
    let services: [HomeBonjourService]

    static func validated(_ raw: String, for relay: HomeBonjourPairing) -> [HomeBonjourService]? {
        guard raw.utf8.count <= 96 * 1024, relay.valid, let ip = HomeBonjourPairing.ipv4(relay.address),
              let response = try? JSONDecoder().decode(Self.self, from: Data(raw.utf8)),
              response.version == 1, response.services.count <= 32 else { return nil }
        var keys = Set<String>()
        for service in response.services {
            guard service.valid(on: ip), keys.insert(service.type + "/" + service.name.lowercased()).inserted else { return nil }
        }
        return response.services
    }
}

struct HomeBonjourSnapshot: Codable, Sendable {
    let state: String
    let published: Int
    let error: String?
    let services: [HomeBonjourService]
}
