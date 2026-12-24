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
        func policy(_ source: String) throws -> HomeAccessPolicy {
            try HomeAccessPolicy(profileID: "example", node: node, sources: source, tcp: "", udp: "", pairing: relay)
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
        for host in ["127.0.0.1", "198.18.0.2", "172.32.1.1", "192.168.043.9", "10.255.255.255", "example.org"] {
            precondition(!HomeBonjourPairing(version: 1, address: host, port: 18784, pin: pin, token: key).valid)
        }
        func decode(_ services: [HomeBonjourService]) throws -> [HomeBonjourService]? {
            let bytes = try JSONEncoder().encode(HomeBonjourResponse(version: 1, services: services))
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
                      [item("192.168.43.2", "AA==", "_ssh._tcp")], [item(), item(name:"tv")],
                      [item(name: "a\u{0}b")], [item(port: 65536)], (0...32).map {item(name:"TV \($0)")} ] {
            let result = try decode(batch)
            precondition(result == nil)
        }
        try HomeAccessPolicy.save(nil, in: directory)
        precondition(HomeAccessPolicy.load(in: directory) == nil)
        print("Discovery-only grants, pairing validation, isolation, bounded records and revocation passed")
    }
}
