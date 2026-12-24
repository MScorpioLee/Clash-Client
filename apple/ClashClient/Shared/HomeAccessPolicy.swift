import Foundation

/// The only proxy fields that can leave the profile are its display name and endpoint.
struct HomeAccessNode: Codable, Hashable, Sendable {
    let name: String
    let server: String
    let port: Int

    private static func candidate(_ row: [String: Any]) -> Self? {
        guard (row["type"] as? String)?.lowercased() == "openvpn",
              let name = row["name"] as? String, let server = row["server"] as? String,
              let value = row["port"], let port = Int(String(describing: value)) else { return nil }
        let node = Self(name: name, server: server, port: port)
        return node.valid ? node : nil
    }

    static func candidates(in root: [String: Any]) -> [Self] {
        let proxies = root["proxies"] as? [[String: Any]] ?? []
        let names = Dictionary(grouping: proxies.compactMap { $0["name"] as? String }, by: { $0 })
        return proxies.compactMap(candidate).filter { names[$0.name]?.count == 1 }
    }

    private struct CatalogPage: Decodable {
        struct Proxy: Decodable { let type: String? }
        let proxies: [String: Proxy]
        let next: String?
    }

    enum ReadFailure: Error { case invalidCatalog }

    /// Read the published proxy table, including nodes moved out of YAML into the library.
    /// Resolve only matching local nodes. Never copy full node mappings into the UI or a grant.
    static func catalogCandidates(page: (String) throws -> String,
                                  details: (String) throws -> String) throws -> [Self] {
        var after = ""
        var seen = Set<String>()
        var names = Set<String>()
        let decoder = JSONDecoder()
        repeat {
            try Task.checkCancellation()
            guard seen.insert(after).inserted else { throw ReadFailure.invalidCatalog }
            let result = try decoder.decode(CatalogPage.self, from: Data(try page(after).utf8))
            for (name, row) in result.proxies where row.type?.lowercased() == "openvpn" {
                guard names.insert(name).inserted else { throw ReadFailure.invalidCatalog }
            }
            after = result.next ?? ""
        } while !after.isEmpty
        return try names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
            try Task.checkCancellation()
            let data = Data(try details(name).utf8)
            guard let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  reply["found"] as? Bool == true, reply["provider"] as? String == "",
                  let config = reply["config"] as? [String: Any], let node = candidate(config),
                  node.name == name else { throw ReadFailure.invalidCatalog }
            return node
        }
    }

    var valid: Bool {
        (1...65535).contains(port) && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !server.isEmpty &&
            name.utf8.count <= 512 && server.utf8.count <= 255 &&
            name.rangeOfCharacter(from: .controlCharacters) == nil &&
            server.rangeOfCharacter(from: .whitespacesAndNewlines) == nil &&
            server.rangeOfCharacter(from: .controlCharacters) == nil &&
            !server.contains("@") && !server.contains("/")
    }
}

struct HomeAccessPolicy: Codable, Equatable, Sendable {
    enum Problem: LocalizedError {
        case node, sources, ports, empty, storage, pairing
        var errorDescription: String? {
            switch self {
            case .node: return "请在当前配置中选择家庭 OpenVPN 节点。"
            case .sources: return "请填写 1 至 16 个家庭内网 IPv4 地址或网段。可用 10、172.16 至 172.31、192.168 开头的私有地址。"
            case .ports: return "每种协议最多 64 个端口，范围为 1024 至 65535。请避开 1900、4500、5000、5353、7000、7100 和 62078。"
            case .empty: return "请填写本机服务端口，或开启家庭设备发现。"
            case .pairing: return "请检查配对文件，并将中继地址加入允许的家庭设备。"
            case .storage: return "无法保存本机授权，请检查应用组权限。"
            }
        }
    }

    private struct Wire: Codable, Equatable, Sendable {
        let node: String
        let server: String
        let port: Int
        let sources: [String]
        let tcp: [Int]
        let udp: [Int]
        let discovery: Bool?
    }
    let profileID: String
    let pairing: HomeBonjourPairing?
    // Kept beside this pairing, never in subscription YAML or the core's inbound grant.
    private let publishedTypes: [String]?
    var allowedTypes: Set<String> { publishedTypes.map(Set.init) ?? HomeBonjourTypes.airPlay }
    private let spec: Wire
    var selected: HomeAccessNode { .init(name: spec.node, server: spec.server, port: spec.port) }
    var sources: String { spec.sources.joined(separator: ", ") }
    var tcp: String { spec.tcp.map(String.init).joined(separator: ", ") }
    var udp: String { spec.udp.map(String.init).joined(separator: ", ") }

    init(profileID: String, node: HomeAccessNode, sources: String, tcp: String, udp: String, pairing: HomeBonjourPairing? = nil, publishedTypes: [String]? = nil) throws {
        guard !profileID.isEmpty, node.valid else { throw Problem.node }
        let networks = try Self.tokens(sources).map(Self.network)
        guard (1...16).contains(networks.count) else { throw Problem.sources }
        let stream = try Self.ports(tcp), datagram = try Self.ports(udp)
        if let pairing, !pairing.allowed(by: networks) { throw Problem.pairing }
        if let types = publishedTypes {
            guard pairing != nil, types.count <= HomeBonjourTypes.supported.count,
                  Set(types).isSubset(of: HomeBonjourTypes.supported) else { throw Problem.pairing }
            self.publishedTypes = Set(types) == HomeBonjourTypes.airPlay ? nil : Set(types).sorted()
        } else {
            self.publishedTypes = nil
        }
        self.pairing = pairing
        guard pairing != nil || !stream.isEmpty || !datagram.isEmpty else { throw Problem.empty }
        self.profileID = profileID
        spec = Wire(node: node.name, server: node.server, port: node.port,
                    sources: Set(networks).sorted(), tcp: stream, udp: datagram, discovery: pairing == nil ? nil : true)
    }

    private static func tokens(_ text: String) -> [Substring] {
        text.split { $0 == "," || $0 == "，" || $0.isWhitespace }
    }

    private static func number(_ s: Substring) -> Int? {
        guard let n = Int(s), n >= 0, String(n) == s else { return nil }
        return n
    }

    private static func ports(_ text: String) throws -> [Int] {
        let list = tokens(text)
        guard list.count <= 64 else { throw Problem.ports }
        return try Set(list.map { token -> Int in
            guard let p = number(token), (1024...65535).contains(p),
                  ![1900, 4500, 5000, 5353, 7000, 7100, 62078].contains(p) else { throw Problem.ports }
            return p
        }).sorted()
    }

    private static func network(_ token: Substring) throws -> String {
        let parts = token.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let prefix = parts.count == 1 ? 32 : number(parts[1]),
              (8...32).contains(prefix) else { throw Problem.sources }
        let raw = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let octets = raw.compactMap(number)
        guard raw.count == 4, octets.count == 4, octets.allSatisfy({ $0 < 256 }),
              octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]) && prefix >= 12)
                || (octets[0] == 192 && octets[1] == 168 && prefix >= 16) else { throw Problem.sources }
        let value = octets.reduce(0) { ($0 << 8) | $1 }
        // Do not silently widen a single-host entry into a network.
        guard value % (1 << (32 - prefix)) == 0 else { throw Problem.sources }
        return String(parts[0]) + "/" + String(prefix)
    }

    // Never take this grant from imported YAML, a shared profile, or an iCloud backup.
    private static func location(_ container: URL) -> URL {
        container.appendingPathComponent("Library/Application Support/HomeAccess/local.json")
    }

    static func load(in container: URL?) -> Self? {
        guard let container, let data = try? Data(contentsOf: location(container)), data.count <= 16_384,
              let saved = try? JSONDecoder().decode(Self.self, from: data),
              let checked = try? Self(profileID: saved.profileID, node: saved.selected, sources: saved.sources,
                                      tcp: saved.tcp, udp: saved.udp, pairing: saved.pairing, publishedTypes: saved.publishedTypes), checked == saved else { return nil }
        return checked
    }

    static func save(_ value: Self?, in container: URL?) throws {
        guard let container else { throw Problem.storage }
        let file = location(container)
        let fm = FileManager.default
        guard let value else {
            do { try fm.removeItem(at: file) }
            catch CocoaError.fileNoSuchFile { }
            return
        }
        var dir = file.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try dir.setResourceValues(flags)
        try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func json(in container: URL?, for profileID: String?) -> String {
        guard let profileID, let saved = load(in: container), saved.profileID == profileID else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(saved.spec) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
