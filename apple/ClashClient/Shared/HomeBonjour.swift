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

/// Browsing is dynamic. Advertising is limited to the types declared in both plists.
enum HomeBonjourTypes {
    static let airPlay: Set<String> = ["_airplay._tcp", "_raop._tcp"]
    static let supported: Set<String> = [
        "_airplay._tcp", "_raop._tcp", "_smb._tcp", "_adisk._tcp",
        "_device-info._tcp", "_ipp._tcp", "_ipps._tcp", "_printer._tcp",
        "_pdl-datastream._tcp", "_scanner._tcp", "_uscan._tcp", "_uscans._tcp",
        "_http._tcp", "_https._tcp", "_webdav._tcp", "_webdavs._tcp",
        "_ssh._tcp", "_sftp-ssh._tcp", "_afpovertcp._tcp", "_rfb._tcp",
        "_googlecast._tcp", "_spotify-connect._tcp", "_androidtvremote2._tcp", "_sonysmarthome._tcp",
        "_miot-central._tcp", "_trim._tcp", "_trim_music._tcp", "_trim_media._tcp",
        "_nut._tcp", "_hap._tcp", "_companion-link._tcp", "_mediaremotetv._tcp",
        "_homekit._tcp", "_mqtt._tcp", "_secure-mqtt._tcp", "_daap._tcp",
        "_touch-able._tcp", "_dacp._tcp", "_hap._udp", "_matter._udp",
        "_matterc._udp", "_matterd._udp", "_meshcop._udp", "_coap._udp",
        "_coaps._udp",
    ]
    static let limit = 256
    static let publishLimit = 48

    static func valid(_ type: String) -> Bool {
        guard type.hasSuffix("._tcp") || type.hasSuffix("._udp") else { return false }
        let label = type.utf8.dropLast(5)
        func alphanumeric(_ byte: UInt8) -> Bool {
            (97...122).contains(byte) || (48...57).contains(byte)
        }
        return (2...63).contains(label.count) && label.first == 95 &&
            alphanumeric(label[label.index(after: label.startIndex)]) &&
            label.dropFirst().allSatisfy { alphanumeric($0) || $0 == 95 || $0 == 45 }
    }
}

struct HomeBonjourService: Codable, Hashable, Sendable {
    let type: String
    let name: String
    let address: String
    let port: Int
    let txt: String
    var txtOmitted: Bool? = nil

    var identity: String { type + "/" + name.lowercased() }
    var canPublish: Bool { HomeBonjourTypes.supported.contains(type) && txtOmitted != true && port > 0 }

    // Do not send receiver TXT metadata to the UI.
    var summary: Self {
        .init(type: type, name: name, address: address, port: port, txt: "", txtOmitted: txtOmitted)
    }

    func valid(on network: UInt32) -> Bool {
        guard HomeBonjourTypes.valid(type),
              (1...63).contains(name.utf8.count), name.rangeOfCharacter(from: .controlCharacters) == nil,
              let ip = HomeBonjourPairing.ipv4(address), (ip ^ network) >> 8 == 0,
              (1...254).contains(ip & 255), (0...65535).contains(port),
              txt.utf8.count <= 2732, let data = Data(base64Encoded: txt),
              (1...2048).contains(data.count) else { return false }
        var cursor = 0
        while cursor < data.count { cursor += 1 + Int(data[cursor]) }
        return cursor == data.count
    }
}

struct HomeBonjourResponse: Codable, Sendable {
    let version: Int
    let services: [HomeBonjourService]
    // Old relays omit these fields. Old clients ignore them and see AirPlay only.
    var catalog: [HomeBonjourService]? = nil
    var truncated: Bool? = nil

    static func decode(_ raw: String, for relay: HomeBonjourPairing) -> Self? {
        guard raw.utf8.count <= 96 * 1024, relay.valid, let ip = HomeBonjourPairing.ipv4(relay.address),
              let response = try? JSONDecoder().decode(Self.self, from: Data(raw.utf8)),
              response.version == 1, response.services.count <= 32,
              response.services.count + (response.catalog?.count ?? 0) <= HomeBonjourTypes.limit else { return nil }
        var keys = Set<String>()
        for service in response.services {
            guard HomeBonjourTypes.airPlay.contains(service.type), service.canPublish,
                  service.valid(on: ip), keys.insert(service.identity).inserted else { return nil }
        }
        for service in response.catalog ?? [] {
            guard !HomeBonjourTypes.airPlay.contains(service.type),
                  service.valid(on: ip), keys.insert(service.identity).inserted else { return nil }
        }
        return response
    }

    var combined: [HomeBonjourService] { services + (catalog ?? []) }

    static func validated(_ raw: String, for relay: HomeBonjourPairing) -> [HomeBonjourService]? {
        decode(raw, for: relay)?.combined
    }

    func toPublish(allowing types: Set<String>) -> [HomeBonjourService] {
        combined.filter { $0.canPublish && types.contains($0.type) }
    }
}

struct HomeBonjourSnapshot: Codable, Sendable {
    let state: String
    let published: Int
    let error: String?
    let services: [HomeBonjourService]
    var publishedIndices: [Int]? = nil
    var limited: Bool? = nil
    var legacy: Bool? = nil
    var refreshing: Bool? = nil
}
