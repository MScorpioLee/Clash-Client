import Foundation

@main
struct DiscoveryChecks {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = String(repeating: "ab", count: 32)
        let pin = String(repeating: "10", count: 32)
        let relay = HomeBonjourPairing(version: 1, address: "192.168.43.9", port: 18784, pin: pin, token: key)
        let node = HomeAccessNode(name: "home", server: "home.example", port: 1194)
        func policy(_ source: String, types: [String]? = nil) throws -> HomeAccessPolicy {
            try HomeAccessPolicy(profileID: "example", node: node, sources: source, tcp: "", udp: "",
                                 pairing: relay, publishedTypes: types)
        }
        let valid = try policy(relay.address)
        precondition(valid.tcp.isEmpty && valid.udp.isEmpty)
        precondition((try? policy("192.168.43.8")) == nil)
        precondition((try? policy("192.168.43.0/24")) != nil)
        precondition((try? policy("192.168.43.0/29")) == nil)
        precondition((try? policy("192.168.43.8/31")) != nil)
        try HomeAccessPolicy.save(valid, in: directory)
        precondition(HomeAccessPolicy.load(in: directory) == valid)
        let json = HomeAccessPolicy.json(in: directory, for: "example")
        precondition(!json.contains(key) && !json.contains(pin) && json.contains("\"discovery\":true"))
        precondition(HomeAccessPolicy.json(in: directory, for: "other").isEmpty)
        precondition(valid.allowedTypes == ["_airplay._tcp", "_raop._tcp"])
        // An old pairing never opts in to publishing additional types on upgrade.
        let oldGrant = try JSONEncoder().encode(valid)
        var fields = try JSONSerialization.jsonObject(with: oldGrant) as! [String: Any]
        fields.removeValue(forKey: "publishedTypes")
        let legacy = try JSONDecoder().decode(HomeAccessPolicy.self, from: JSONSerialization.data(withJSONObject: fields))
        precondition(legacy.allowedTypes == valid.allowedTypes)
        for types in [[], ["_smb._tcp", "_hap._udp", "_trim_music._tcp"]] {
            let grant = try policy(relay.address, types: types)
            try HomeAccessPolicy.save(grant, in: directory)
            let restored = HomeAccessPolicy.load(in: directory)
            precondition(restored?.allowedTypes == Set(types))
            precondition(restored?.pairing == relay && restored?.selected == node)
            precondition(restored?.tcp == "" && restored?.udp == "")
            precondition(HomeAccessPolicy.json(in: directory, for: "example") == json)
        }
        precondition((try? policy(relay.address, types: ["_unknown._tcp"])) == nil)
        precondition((try? policy("192.168.43.8", types: ["_smb._tcp"])) == nil)
        precondition((try? HomeAccessPolicy(profileID: "example", node: node, sources: relay.address, tcp: "8080",
                                            udp: "", publishedTypes: ["_smb._tcp"])) == nil)
        for host in ["127.0.0.1", "198.18.0.2", "172.32.1.1", "192.168.043.9", "10.255.255.255", "example.org"] {
            precondition(!HomeBonjourPairing(version: 1, address: host, port: 18784, pin: pin, token: key).valid)
        }
        func decode(_ services: [HomeBonjourService], catalog: [HomeBonjourService]? = nil,
                    truncated: Bool? = nil) throws -> [HomeBonjourService]? {
            let bytes = try JSONEncoder().encode(HomeBonjourResponse(version: 1, services: services,
                                                                      catalog: catalog, truncated: truncated))
            return HomeBonjourResponse.validated(String(decoding: bytes, as: UTF8.self), for: relay)
        }
        func item(_ ip: String = "192.168.43.12", _ txt: String = "AA==", _ type: String = "_airplay._tcp",
                  name: String = "TV", port: Int = 7000) -> HomeBonjourService {
            .init(type: type, name: name, address: ip, port: port, txt: txt)
        }
        let accepted = try decode([item()])
        precondition(accepted == [item()] && accepted?[0].summary.txt == "")
        let empty = try decode([])
        precondition(empty == [])
        for batch in [[item("192.168.42.1")], [item("127.0.0.1")], [item("192.168.43.2", "Bg==")],
                      [item("192.168.43.2", "AA==", "_ssh._tcp")], [item(), item(name:"tv")], [item(port: 0)],
                      [item(name: "a\u{0}b")], [item(port: 65536)], (0...32).map {item(name:"TV \($0)")} ] {
            let result = try decode(batch)
            precondition(result == nil)
        }
        func service(_ type: String, _ name: String = "测试设备", _ port: Int = 445) -> HomeBonjourService {
            item("192.168.43.13", "AA==", type, name: name, port: port)
        }
        let supported = ["_smb._tcp", "_hap._udp", "_ipp._tcp", "_trim_music._tcp", "_androidtvremote2._tcp"]
        let common = supported.map { service($0) }
        let unknown = service("_custom-9._udp")
        let noPort = service("_device-info._tcp", "设备信息", 0)
        let mixed = try decode([item()], catalog: common + [unknown, noPort], truncated: true)
        precondition(mixed?.count == common.count + 3)
        for entry in mixed ?? [] {
            precondition(entry.summary.txt.isEmpty)
            precondition(entry.canPublish == (entry.type == "_airplay._tcp" || supported.contains(entry.type)))
        }
        let omitted = #"{"version":1,"services":[],"catalog":[{"type":"_ipp._tcp","name":"Printer","address":"192.168.43.10","port":631,"txt":"AA==","txtOmitted":true}]}"#
        let browseOnly = HomeBonjourResponse.validated(omitted, for: relay)
        precondition(browseOnly?.count == 1 && browseOnly?.first?.canPublish == false)
        let reply = HomeBonjourResponse(version: 1, services: [item()], catalog: common + [unknown, noPort] + browseOnly!)
        precondition(reply.toPublish(allowing: []).isEmpty)
        precondition(reply.toPublish(allowing: valid.allowedTypes) == [item()])
        precondition(reply.toPublish(allowing: ["_smb._tcp"]) == [common[0]])
        precondition(reply.toPublish(allowing: HomeBonjourTypes.supported) == [item()] + common)
        let invalidTypes = ["_airplay._tcp", "_raop._tcp", "_bad._tcp.local.", "_bad._sctp", "_bad._tcp,_sub",
                            "_services._dns-sd._udp", "_a b._tcp", "_-a._tcp", "_a\u{0}._udp",
                            "_" + String(repeating: "a", count: 63) + "._tcp"]
        for type in invalidTypes {
            let invalid = try decode([item()], catalog: [service(type)])
            precondition(invalid == nil, "Accepted malformed or misplaced service type \(type)")
        }
        for batch in [[service("_smb._tcp", "NAS"), service("_smb._tcp", "nas")],
                      [item("192.168.44.2", "AA==", "_ipp._tcp")], [item("192.168.43.3", "Bg==", "_ipp._tcp")],
                      [service("_smb._tcp", "NAS", -1)], [service("_smb._tcp", "NAS", 65536)]] {
            let invalid = try decode([item()], catalog: batch)
            precondition(invalid == nil)
        }
        let full = (0..<256).map { service("_smb._tcp", "NAS-\($0)") }
        let limit = try decode([], catalog: full)
        precondition(limit?.count == 256)
        let overflow = try decode([item()], catalog: full)
        precondition(overflow == nil)
        print("Legacy and general catalogs, custom types, display-only records, selected types and count limits passed")
        try HomeAccessPolicy.save(nil, in: directory)
        precondition(HomeAccessPolicy.load(in: directory) == nil)
        print("Discovery-only grants, pairing validation, isolation, bounded records and revocation passed")
    }
}
